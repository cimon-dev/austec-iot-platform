import crypto from 'crypto';
import jwt from 'jsonwebtoken';
import { Request, Response, NextFunction } from 'express';
import { postgresClient } from '../core/database/postgres.client.js';

export type UserRole = 'ADMIN' | 'CSKH' | 'CUSTOMER';
export type TokenAudience = 'admin' | 'customer';

export type StepUpPurpose =
  | 'ADMIN_LOGIN_2FA'
  | 'REGISTER_VERIFY'
  | 'CHANGE_PASSWORD'
  | 'FORGOT_PASSWORD'
  | 'UPDATE_CONTACT'
  | 'UNLINK_GOOGLE'
  | 'DELETE_ACCOUNT'
  | 'TRANSFER_DEVICE'
  | 'UNPAIR_DEVICE'
  | 'RESET_SMART_METER'
  | 'OTA_ADMIN'
  | 'ADMIN_ROLE_CHANGE'
  | 'SYSTEM_SETTINGS';

export const ALLOWED_STEPUP_PURPOSES = new Set<StepUpPurpose>([
  'ADMIN_LOGIN_2FA',
  'REGISTER_VERIFY',
  'CHANGE_PASSWORD',
  'FORGOT_PASSWORD',
  'UPDATE_CONTACT',
  'UNLINK_GOOGLE',
  'DELETE_ACCOUNT',
  'TRANSFER_DEVICE',
  'UNPAIR_DEVICE',
  'RESET_SMART_METER',
  'OTA_ADMIN',
  'ADMIN_ROLE_CHANGE',
  'SYSTEM_SETTINGS',
]);

export const SINGLE_USE_STEPUP_PURPOSES = new Set<StepUpPurpose>([
  'CHANGE_PASSWORD',
  'UPDATE_CONTACT',
  'UNLINK_GOOGLE',
  'DELETE_ACCOUNT',
  'TRANSFER_DEVICE',
  'UNPAIR_DEVICE',
]);

export interface AuthUser {
  id: string;
  email: string;
  role: UserRole;
  fullName: string;
  phoneNumber?: string;
  avatarUrl?: string;
  address?: string;
  province?: string;
  aud?: TokenAudience;
  tv?: number;
}

export interface PreAuthPayload {
  scope: 'ADMIN_2FA_PENDING';
  userId: string;
  email: string;
  role: UserRole;
}

export interface StepUpTokenPayload {
  scope: 'STEPUP_VERIFIED';
  jti: string;
  userId: string;
  purpose: StepUpPurpose;
  channel: 'EMAIL' | 'ZALO' | 'PASSWORD';
  target?: string;
  verifiedAt: string;
}

export interface StreamTokenPayload {
  scope: 'MEDIA_STREAM';
  userId: string;
  hardwareId: string;
  role: UserRole;
}

export interface AuthenticatedRequest extends Request {
  user?: AuthUser;
  stepUp?: StepUpTokenPayload;
}

// Ephemeral fallback ONLY for non-production local/test environments when JWT_SECRET is unset
let ephemeralDevSecret: string | null = null;

function getJwtSecret(): string {
  const configured = (process.env.JWT_SECRET || '').trim();
  if (configured) {
    return configured;
  }
  if (process.env.NODE_ENV === 'production') {
    throw new Error('[AuthService] FATAL: JWT_SECRET environment variable is required in production.');
  }
  if (!ephemeralDevSecret) {
    ephemeralDevSecret = crypto.randomBytes(32).toString('hex');
    console.warn('[AuthService] ⚠️ JWT_SECRET chưa được cấu hình — đang dùng khóa tạm ngẫu nhiên cho môi trường dev.');
  }
  return ephemeralDevSecret;
}

function getStepUpSecret(): string {
  const configured = (process.env.STEPUP_JWT_SECRET || '').trim();
  if (configured) {
    return configured;
  }
  return `${getJwtSecret()}-stepup`;
}

export function getStepUpTtlMinutes(): number {
  const parsed = Number(process.env.STEPUP_TTL_MINUTES || 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 10;
}

// Short-lived in-memory cache of live user status from DB (30s TTL) to enforce immediate revocation
interface CachedUserStatus {
  exists: boolean;
  role: UserRole;
  isActive: boolean;
  approvalStatus: string;
  adminPortalStatus: string;
  tokenVersion: number;
  cachedAt: number;
}

const USER_STATUS_CACHE_TTL_MS = 30_000;
const userStatusCache = new Map<string, CachedUserStatus>();

// Consumed single-use step-up JTI registry (cleaned up periodically)
const consumedStepUpJtis = new Map<string, number>();
const jtiCleanupTimer = setInterval(() => {
  const now = Date.now();
  for (const [jti, exp] of consumedStepUpJtis.entries()) {
    if (exp <= now) consumedStepUpJtis.delete(jti);
  }
  for (const [uid, st] of userStatusCache.entries()) {
    if (now - st.cachedAt > USER_STATUS_CACHE_TTL_MS * 4) userStatusCache.delete(uid);
  }
}, 60_000);
if (typeof jtiCleanupTimer.unref === 'function') {
  jtiCleanupTimer.unref();
}

async function loadLiveUserStatus(userId: string): Promise<CachedUserStatus | null> {
  if (!postgresClient.getConnected()) {
    return null;
  }

  const now = Date.now();
  const cached = userStatusCache.get(userId);
  if (cached && now - cached.cachedAt < USER_STATUS_CACHE_TTL_MS) {
    return cached;
  }

  try {
    const res = await postgresClient.query(
      `SELECT id, role, is_active, approval_status, admin_portal_status,
              COALESCE(token_version, 0) AS token_version
       FROM public.users
       WHERE id = $1
       LIMIT 1`,
      [userId]
    );
    if (res.rows.length === 0) {
      const missing: CachedUserStatus = {
        exists: false,
        role: 'CUSTOMER',
        isActive: false,
        approvalStatus: 'REJECTED',
        adminPortalStatus: 'NONE',
        tokenVersion: 0,
        cachedAt: now,
      };
      userStatusCache.set(userId, missing);
      return missing;
    }
    const row = res.rows[0];
    const entry: CachedUserStatus = {
      exists: true,
      role: (row.role || 'CUSTOMER') as UserRole,
      isActive: row.is_active !== false,
      approvalStatus: String(row.approval_status || 'APPROVED'),
      adminPortalStatus: String(row.admin_portal_status || 'NONE'),
      tokenVersion: Number(row.token_version || 0),
      cachedAt: now,
    };
    userStatusCache.set(userId, entry);
    return entry;
  } catch (e: any) {
    // Graceful degradation if token_version column isn't migrated yet
    if (String(e?.message || '').includes('token_version')) {
      try {
        const res2 = await postgresClient.query(
          `SELECT id, role, is_active, approval_status, admin_portal_status
           FROM public.users WHERE id = $1 LIMIT 1`,
          [userId]
        );
        if (res2.rows.length === 0) {
          return {
            exists: false,
            role: 'CUSTOMER',
            isActive: false,
            approvalStatus: 'REJECTED',
            adminPortalStatus: 'NONE',
            tokenVersion: 0,
            cachedAt: now,
          };
        }
        const row = res2.rows[0];
        const entry: CachedUserStatus = {
          exists: true,
          role: (row.role || 'CUSTOMER') as UserRole,
          isActive: row.is_active !== false,
          approvalStatus: String(row.approval_status || 'APPROVED'),
          adminPortalStatus: String(row.admin_portal_status || 'NONE'),
          tokenVersion: 0,
          cachedAt: now,
        };
        userStatusCache.set(userId, entry);
        return entry;
      } catch (_) {}
    }
    return null;
  }
}

export class AuthService {
  public static invalidateUserCache(userId: string): void {
    if (userId) {
      userStatusCache.delete(userId);
    }
  }

  public static clearAllCaches(): void {
    userStatusCache.clear();
    consumedStepUpJtis.clear();
  }

  public static signToken(
    user: AuthUser,
    options?: { audience?: TokenAudience; tokenVersion?: number }
  ): string {
    const aud: TokenAudience = options?.audience || user.aud || 'customer';
    const tv = options?.tokenVersion ?? user.tv ?? 0;
    const expiresIn = (process.env.JWT_ACCESS_EXPIRES_IN || '7d').trim();

    return jwt.sign(
      {
        id: user.id,
        email: user.email,
        role: user.role,
        fullName: user.fullName,
        phoneNumber: user.phoneNumber,
        avatarUrl: user.avatarUrl,
        aud,
        tv,
      },
      getJwtSecret(),
      { expiresIn: expiresIn as any }
    );
  }

  public static verifyToken(token: string): AuthUser | null {
    try {
      const decoded = jwt.verify(token, getJwtSecret()) as any;
      if (
        !decoded ||
        decoded.scope === 'ADMIN_2FA_PENDING' ||
        decoded.scope === 'STEPUP_VERIFIED' ||
        decoded.scope === 'MEDIA_STREAM'
      ) {
        return null;
      }
      if (!decoded.id || !decoded.role) {
        return null;
      }
      return decoded as AuthUser;
    } catch {
      return null;
    }
  }

  public static signPreAuthToken(user: { id: string; email: string; role: UserRole }): string {
    const payload: PreAuthPayload = {
      scope: 'ADMIN_2FA_PENDING',
      userId: user.id,
      email: user.email,
      role: user.role,
    };
    return jwt.sign(payload, getStepUpSecret(), { expiresIn: '10m' });
  }

  public static verifyPreAuthToken(token: string): PreAuthPayload | null {
    try {
      const decoded = jwt.verify(token, getStepUpSecret()) as PreAuthPayload;
      if (!decoded || decoded.scope !== 'ADMIN_2FA_PENDING' || !decoded.userId) {
        return null;
      }
      return decoded;
    } catch {
      return null;
    }
  }

  public static signStepUpToken(
    userId: string,
    purpose: StepUpPurpose,
    channel: 'EMAIL' | 'ZALO' | 'PASSWORD',
    target?: string
  ): { token: string; expiresInSeconds: number } {
    const ttlMinutes = getStepUpTtlMinutes();
    const jti = `STU-${crypto.randomUUID()}`;
    const payload: StepUpTokenPayload = {
      scope: 'STEPUP_VERIFIED',
      jti,
      userId,
      purpose,
      channel,
      ...(target ? { target } : {}),
      verifiedAt: new Date().toISOString(),
    };
    const token = jwt.sign(payload, getStepUpSecret(), {
      expiresIn: `${ttlMinutes}m`,
    });
    return { token, expiresInSeconds: ttlMinutes * 60 };
  }

  public static verifyStepUpToken(
    token: string,
    expectedUserId: string,
    expectedPurpose: StepUpPurpose,
    consumeIfSingleUse: boolean = false
  ): StepUpTokenPayload | null {
    try {
      const decoded = jwt.verify(token, getStepUpSecret()) as StepUpTokenPayload & { exp?: number };
      if (
        !decoded ||
        decoded.scope !== 'STEPUP_VERIFIED' ||
        decoded.userId !== expectedUserId ||
        decoded.purpose !== expectedPurpose
      ) {
        return null;
      }
      if (decoded.jti && consumedStepUpJtis.has(decoded.jti)) {
        return null;
      }
      if (consumeIfSingleUse && decoded.jti && SINGLE_USE_STEPUP_PURPOSES.has(expectedPurpose)) {
        const expMs = decoded.exp ? decoded.exp * 1000 : Date.now() + getStepUpTtlMinutes() * 60_000;
        consumedStepUpJtis.set(decoded.jti, expMs);
      }
      return decoded;
    } catch {
      return null;
    }
  }

  public static signStreamToken(
    user: { id: string; role: UserRole },
    hardwareId: string,
    expiresInSeconds: number = 900
  ): string {
    const payload: StreamTokenPayload = {
      scope: 'MEDIA_STREAM',
      userId: user.id,
      hardwareId: hardwareId.trim().toLowerCase(),
      role: user.role,
    };
    return jwt.sign(payload, getStepUpSecret(), { expiresIn: expiresInSeconds });
  }

  public static verifyStreamToken(token: string, expectedHardwareId?: string): StreamTokenPayload | null {
    try {
      const decoded = jwt.verify(token, getStepUpSecret()) as StreamTokenPayload;
      if (!decoded || decoded.scope !== 'MEDIA_STREAM' || !decoded.userId || !decoded.hardwareId) {
        return null;
      }
      if (
        expectedHardwareId &&
        decoded.hardwareId.toLowerCase() !== expectedHardwareId.trim().toLowerCase()
      ) {
        return null;
      }
      return decoded;
    } catch {
      return null;
    }
  }

  /**
   * Middleware xác thực Bearer JWT + đối chiếu trạng thái thực tế trong DB (token_version, is_active, role)
   */
  public static async authenticate(
    req: AuthenticatedRequest,
    res: Response,
    next: NextFunction
  ): Promise<void> {
    const authHeader = req.headers.authorization;
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
      res.status(401).json({ success: false, error: 'Unauthorized: Thiếu Bearer Token' });
      return;
    }

    const token = authHeader.split(' ')[1]?.trim();
    if (!token) {
      res.status(401).json({ success: false, error: 'Unauthorized: Token trống' });
      return;
    }

    const user = AuthService.verifyToken(token);
    if (!user) {
      res.status(401).json({
        success: false,
        error: 'Unauthorized: Phiên đăng nhập không hợp lệ hoặc đã hết hạn. Vui lòng đăng nhập lại.',
      });
      return;
    }

    const liveStatus = await loadLiveUserStatus(user.id);
    if (liveStatus) {
      if (!liveStatus.exists) {
        res.status(401).json({
          success: false,
          error: 'Unauthorized: Tài khoản không còn tồn tại trong hệ thống.',
        });
        return;
      }
      if (!liveStatus.isActive) {
        res.status(401).json({
          success: false,
          error: 'Tài khoản của bạn đang bị tạm khóa. Vui lòng liên hệ quản trị viên.',
        });
        return;
      }
      if (liveStatus.approvalStatus === 'PENDING' || liveStatus.approvalStatus === 'REJECTED') {
        res.status(401).json({
          success: false,
          error: 'Tài khoản của bạn chưa được phê duyệt hoặc đã bị từ chối.',
        });
        return;
      }
      const tokenTv = typeof user.tv === 'number' ? user.tv : 0;
      if (tokenTv !== liveStatus.tokenVersion) {
        res.status(401).json({
          success: false,
          error: 'Phiên đăng nhập đã bị thu hồi hoặc mật khẩu vừa thay đổi. Vui lòng đăng nhập lại.',
        });
        return;
      }
      // Luôn dùng role mới nhất từ DB (không tin role cũ đóng băng trong JWT)
      user.role = liveStatus.role;
      // Nếu token mang aud='admin', xác nhận tài khoản vẫn còn quyền admin_portal_status='APPROVED'
      if (user.aud === 'admin') {
        const isStaffApproved =
          (liveStatus.role === 'ADMIN' || liveStatus.role === 'CSKH') &&
          liveStatus.adminPortalStatus !== 'PENDING' &&
          liveStatus.adminPortalStatus !== 'REJECTED';
        if (!isStaffApproved) {
          res.status(403).json({
            success: false,
            error: 'Quyền truy cập Cổng Quản Trị của tài khoản đã bị thu hồi.',
          });
          return;
        }
      }
    }

    req.user = user;
    next();
  }

  /**
   * Middleware phân quyền RBAC đa tầng.
   * Khi route chỉ dành cho nhân sự (ADMIN / CSKH), bắt buộc token phải là phiên Cổng Quản Trị (aud === 'admin')
   * để ngăn hoàn toàn việc dùng token Mobile/Customer (chưa qua 2FA Admin) gọi vào API quản trị.
   */
  public static requireRole(allowedRoles: UserRole[]) {
    const isAdminOnlyRoute = !allowedRoles.includes('CUSTOMER');
    return (req: AuthenticatedRequest, res: Response, next: NextFunction): void => {
      if (!req.user) {
        res.status(401).json({ success: false, error: 'Unauthorized' });
        return;
      }

      if (!allowedRoles.includes(req.user.role)) {
        res.status(403).json({
          success: false,
          error: `Forbidden: Quyền '${req.user.role}' không được phép truy cập chức năng này (Yêu cầu: ${allowedRoles.join(', ')})`,
        });
        return;
      }

      if (isAdminOnlyRoute && req.user.aud && req.user.aud !== 'admin') {
        res.status(403).json({
          success: false,
          error:
            'Forbidden: Phiên đăng nhập khách hàng/di động không được phép gọi API Cổng Quản Trị. Vui lòng đăng nhập qua Cổng Quản Trị (có xác thực 2FA).',
        });
        return;
      }

      next();
    };
  }
}
