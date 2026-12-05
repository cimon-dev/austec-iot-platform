import { postgresClient, PostgresClient } from '../../core/database/postgres.client.js';
import { UserEntity } from './entities/user.entity.js';
import { DeviceMemberPermission } from '@austec/database';
import { AuthService } from '../../services/auth.service.js';

export class UsersRepository {
  private client: PostgresClient;
  private usersStore: UserEntity[];
  private permissionsStore: DeviceMemberPermission[];
  private onPersist?: () => void;
  private appleColumnEnsured = false;

  private async ensureAppleIdColumn(): Promise<void> {
    if (this.appleColumnEnsured) return;
    try {
      await this.client.query(
        'ALTER TABLE public.users ADD COLUMN IF NOT EXISTS apple_id VARCHAR(255)'
      );
      await this.client.query(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_users_apple_id ON public.users(apple_id) WHERE apple_id IS NOT NULL'
      );
      this.appleColumnEnsured = true;
    } catch (e: any) {
      console.warn('[UsersRepository] ensureAppleIdColumn warning:', e.message);
    }
  }

  constructor(
    usersStore: UserEntity[] = [],
    permissionsStore: DeviceMemberPermission[] = [],
    onPersist?: () => void,
    client: PostgresClient = postgresClient
  ) {
    this.usersStore = usersStore;
    this.permissionsStore = permissionsStore;
    this.onPersist = onPersist;
    this.client = client;
  }

  public getAll(): UserEntity[] {
    return this.usersStore;
  }

  public async getStaff(): Promise<UserEntity[]> {
    try {
      const res = await this.client.query(
        `SELECT * FROM public.users
         WHERE role IN ('ADMIN', 'CSKH')
           AND COALESCE(
             NULLIF(admin_portal_status, 'NONE'),
             COALESCE(approval_status, 'APPROVED')
           ) = 'APPROVED'
         ORDER BY registered_at DESC`
      );
      if (res.rows.length > 0) {
        return res.rows.map(r => this.mapRowToEntity(r));
      }
    } catch (e: any) {
      console.warn('[UsersRepository] getStaff DB query failed, fallback:', e.message);
    }
    return this.usersStore.filter(
      u =>
        (u.role === 'ADMIN' || u.role === 'CSKH') &&
        (u.adminPortalStatus || u.approvalStatus || 'APPROVED') === 'APPROVED'
    );
  }

  public async getPendingStaff(): Promise<UserEntity[]> {
    try {
      const res = await this.client.query(
        `SELECT * FROM public.users
         WHERE admin_portal_status = 'PENDING'
            OR (role IN ('ADMIN', 'CSKH') AND approval_status = 'PENDING')
         ORDER BY updated_at DESC NULLS LAST, registered_at DESC`
      );
      return res.rows.map(r => this.mapRowToEntity(r));
    } catch (e: any) {
      console.warn('[UsersRepository] getPendingStaff DB query failed:', e.message);
      return this.usersStore.filter(
        u =>
          u.adminPortalStatus === 'PENDING' ||
          ((u.role === 'ADMIN' || u.role === 'CSKH') && u.approvalStatus === 'PENDING')
      );
    }
  }

  public async requestAdminPortalAccess(
    id: string,
    extra?: { department?: string; company?: string; phoneNumber?: string }
  ): Promise<UserEntity | null> {
    const today = new Date().toISOString().split('T')[0];
    const cleanPhone = extra?.phoneNumber ? extra.phoneNumber.trim().replace(/[\s.-]/g, '') : null;
    const res = await this.client.query(
      `UPDATE public.users SET
         admin_portal_status = 'PENDING',
         department = COALESCE(NULLIF($1, ''), NULLIF(department, ''), 'Chăm Sóc Khách Hàng'),
         company = COALESCE(NULLIF($2, ''), NULLIF(company, ''), 'AUSTEC GROUP'),
         phone_number = COALESCE(NULLIF(phone_number, ''), NULLIF($3, '')),
         updated_at = $4,
         updated_by = 'Self-Request Admin Access'
       WHERE id = $5
       RETURNING *`,
      [extra?.department?.trim() || '', extra?.company?.trim() || '', cleanPhone || '', today, id]
    );
    if (res.rows.length === 0) return null;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    this.onPersist?.();
    return entity;
  }

  public async approvePendingStaff(
    id: string,
    approverEmail: string,
    empId?: string
  ): Promise<UserEntity | null> {
    const today = new Date().toISOString().split('T')[0];
    const res = await this.client.query(
      `UPDATE public.users SET
         admin_portal_status = 'APPROVED',
         approval_status = 'APPROVED',
         role = CASE WHEN role = 'ADMIN' THEN 'ADMIN' ELSE 'CSKH' END,
         role_title = CASE
           WHEN role = 'ADMIN' THEN COALESCE(NULLIF(role_title, ''), 'Administrator')
           ELSE 'CSKH Support'
         END,
         department = COALESCE(NULLIF(department, ''), 'Chăm Sóc Khách Hàng'),
         company = COALESCE(NULLIF(company, ''), 'AUSTEC GROUP'),
         is_active = true,
         emp_id = COALESCE(emp_id, $1),
         updated_at = $2,
         updated_by = $3
       WHERE id = $4
         AND (admin_portal_status = 'PENDING' OR approval_status = 'PENDING')
       RETURNING *`,
      [empId || null, today, approverEmail, id]
    );
    if (res.rows.length === 0) {
      return null;
    }
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    AuthService.invalidateUserCache(entity.id);
    return entity;
  }

  public async rejectPendingStaff(id: string, approverEmail: string): Promise<boolean> {
    const today = new Date().toISOString().split('T')[0];
    const res = await this.client.query(
      `UPDATE public.users SET
         admin_portal_status = 'REJECTED',
         approval_status = CASE WHEN role = 'CUSTOMER' THEN approval_status ELSE 'REJECTED' END,
         is_active = CASE WHEN role = 'CUSTOMER' THEN is_active ELSE false END,
         token_version = CASE WHEN role = 'CUSTOMER' THEN COALESCE(token_version, 0) ELSE COALESCE(token_version, 0) + 1 END,
         updated_at = $1,
         updated_by = $2
       WHERE id = $3
         AND (admin_portal_status = 'PENDING' OR approval_status = 'PENDING')
       RETURNING *`,
      [today, approverEmail, id]
    );
    if (res.rows.length === 0) return false;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    AuthService.invalidateUserCache(entity.id);
    return true;
  }

  public async getCustomers(): Promise<UserEntity[]> {
    try {
      const res = await this.client.query(
        "SELECT * FROM public.users WHERE role = 'CUSTOMER' ORDER BY registered_at DESC"
      );
      if (res.rows.length > 0) {
        return res.rows.map(r => this.mapRowToEntity(r));
      }
    } catch (e: any) {
      console.warn('[UsersRepository] getCustomers DB query failed, fallback:', e.message);
    }
    return this.usersStore.filter(u => u.role === 'CUSTOMER');
  }

  public findById(id: string): UserEntity | undefined {
    return this.usersStore.find(u => u.id === id || u.empID === id);
  }

  public async findByIdAsync(id: string): Promise<UserEntity | null> {
    try {
      const res = await this.client.query(
        'SELECT * FROM public.users WHERE id = $1 OR emp_id = $1 LIMIT 1',
        [id]
      );
      if (res.rows.length > 0) {
        const entity = this.mapRowToEntity(res.rows[0]);
        this.syncMemoryUser(entity);
        return entity;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] findByIdAsync DB error:', e.message);
    }
    return this.usersStore.find(u => u.id === id || u.empID === id) || null;
  }

  public async findByGoogleIdAsync(googleId: string): Promise<UserEntity | null> {
    if (!googleId) return null;
    try {
      const res = await this.client.query(
        'SELECT * FROM public.users WHERE google_id = $1 LIMIT 1',
        [googleId]
      );
      if (res.rows.length > 0) {
        const entity = this.mapRowToEntity(res.rows[0]);
        this.syncMemoryUser(entity);
        return entity;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] findByGoogleIdAsync DB error:', e.message);
    }
    return this.usersStore.find(u => u.googleId === googleId) || null;
  }

  public async findByAppleIdAsync(appleId: string): Promise<UserEntity | null> {
    if (!appleId) return null;
    await this.ensureAppleIdColumn();
    try {
      const res = await this.client.query(
        'SELECT * FROM public.users WHERE apple_id = $1 LIMIT 1',
        [appleId]
      );
      if (res.rows.length > 0) {
        const entity = this.mapRowToEntity(res.rows[0]);
        this.syncMemoryUser(entity);
        return entity;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] findByAppleIdAsync DB error:', e.message);
    }
    return this.usersStore.find(u => u.appleId === appleId) || null;
  }

  public findByEmailOrPhone(email?: string, phone?: string): UserEntity | undefined {
    const cleanEmail = (email || '').toLowerCase().trim();
    const cleanPhone = (phone || '').replace(/[\s.-]/g, '');
    return this.usersStore.find(
      u =>
        (cleanEmail && u.email && u.email.toLowerCase() === cleanEmail) ||
        (cleanPhone && u.phoneNumber && u.phoneNumber.replace(/[\s.-]/g, '') === cleanPhone)
    );
  }

  public async findByEmailOrPhoneAsync(
    email?: string,
    phone?: string,
    excludeUserId?: string
  ): Promise<UserEntity | null> {
    const cleanEmail = (email || '').toLowerCase().trim();
    const cleanPhone = (phone || '').replace(/[\s.-]/g, '');

    try {
      const res = await this.client.query(
        `SELECT * FROM public.users
         WHERE (
           (LOWER(email) = $1 AND $1 != '')
           OR (REPLACE(REPLACE(phone_number, ' ', ''), '-', '') = $2 AND $2 != '')
         )
         AND ($3 = '' OR id != $3)
         LIMIT 1`,
        [cleanEmail, cleanPhone, excludeUserId || '']
      );
      if (res.rows.length > 0) {
        const entity = this.mapRowToEntity(res.rows[0]);
        this.syncMemoryUser(entity);
        return entity;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] findByEmailOrPhoneAsync error:', e.message);
    }
    return null;
  }

  public async findUserForAuthAsync(identifier: string, cleanPhone: string): Promise<UserEntity | null> {
    const cleanId = (identifier || '').toLowerCase().trim();
    const phone = (cleanPhone || '').replace(/[\s.-]/g, '');

    try {
      const res = await this.client.query(
        `SELECT * FROM public.users
         WHERE (LOWER(email) = $1 AND $1 != '')
            OR (REPLACE(REPLACE(phone_number, ' ', ''), '-', '') = $2 AND $2 != '')
            OR (LOWER(id) = $1 AND $1 != '')
            OR (LOWER(emp_id) = $1 AND $1 != '')
         LIMIT 1`,
        [cleanId, phone]
      );
      if (res.rows.length > 0) {
        const entity = this.mapRowToEntity(res.rows[0]);
        this.syncMemoryUser(entity);
        return entity;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] findUserForAuthAsync DB error:', e.message);
    }

    return (
      this.usersStore.find(
        u =>
          (cleanId && u.email && u.email.toLowerCase() === cleanId) ||
          (phone && u.phoneNumber && u.phoneNumber.replace(/[\s.-]/g, '') === phone) ||
          (cleanId && u.empID && u.empID.toLowerCase() === cleanId) ||
          (cleanId && u.id && u.id.toLowerCase() === cleanId)
      ) || null
    );
  }

  public async add(user: UserEntity): Promise<void> {
    await this.ensureAppleIdColumn();
    try {
      const res = await this.client.query(
        `INSERT INTO public.users (
           id, emp_id, full_name, email, phone_number, company, department, role, role_title,
           password, google_id, apple_id, auth_provider, has_password, email_verified, phone_verified,
           approval_status, admin_portal_status,
           address, province, avatar_url, is_active, token_version, registered_at, updated_at, updated_by, devices
         )
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, 0, $23, $24, $25, $26)
         ON CONFLICT (id) DO NOTHING
         RETURNING id`,
        [
          user.id,
          user.empID || null,
          user.fullName,
          user.email,
          user.phoneNumber || null,
          user.company || null,
          user.department || null,
          user.role,
          user.roleTitle || null,
          user.password ?? null,
          user.googleId || null,
          user.appleId || null,
          user.authProvider || (user.appleId ? 'apple' : user.googleId ? 'google' : 'local'),
          user.hasPassword !== undefined ? user.hasPassword : Boolean(user.password),
          Boolean(user.emailVerified),
          Boolean(user.phoneVerified),
          user.approvalStatus || 'APPROVED',
          user.adminPortalStatus ||
            (user.role === 'ADMIN' || user.role === 'CSKH'
              ? user.approvalStatus || 'APPROVED'
              : 'NONE'),
          user.address || null,
          user.province || null,
          user.avatarUrl || null,
          user.isActive,
          user.registeredAt,
          user.updatedAt || user.registeredAt,
          user.updatedBy || 'System',
          JSON.stringify(user.devices || []),
        ]
      );
      if (res.rows.length === 0) {
        throw new Error('duplicate key: Mã định danh tài khoản đã tồn tại.');
      }
    } catch (e: any) {
      console.error('[UsersRepository] DB add user failed:', e.message);
      throw e;
    }

    this.syncMemoryUser(user, true);
    AuthService.invalidateUserCache(user.id);
  }

  public async incrementTokenVersion(userId: string): Promise<number> {
    let nextTv = 1;
    try {
      const res = await this.client.query(
        `UPDATE public.users
         SET token_version = COALESCE(token_version, 0) + 1,
             updated_at = NOW()::text
         WHERE id = $1
         RETURNING token_version`,
        [userId]
      );
      if (res.rows.length > 0) {
        nextTv = Number(res.rows[0].token_version || 1);
      }
    } catch (e: any) {
      console.warn('[UsersRepository] incrementTokenVersion warning:', e.message);
    }
    const memUser = this.usersStore.find(u => u.id === userId);
    if (memUser) {
      memUser.tokenVersion = nextTv;
    }
    AuthService.invalidateUserCache(userId);
    return nextTv;
  }

  public async update(id: string, updates: Partial<UserEntity>): Promise<UserEntity | null> {
    let user = this.findById(id);
    if (!user) {
      user = (await this.findByIdAsync(id)) || undefined;
    }
    if (user) {
      Object.assign(user, updates);
    }

    try {
      await this.client.query(
        `UPDATE public.users SET
           full_name = COALESCE($1, full_name),
           email = COALESCE($2, email),
           phone_number = COALESCE($3, phone_number),
           company = COALESCE($4, company),
           department = COALESCE($5, department),
           role = COALESCE($6, role),
           role_title = COALESCE($7, role_title),
           password = COALESCE($8, password),
           has_password = COALESCE($9, has_password),
           address = COALESCE($10, address),
           province = COALESCE($11, province),
           avatar_url = COALESCE($12, avatar_url),
           is_active = COALESCE($13, is_active),
           updated_at = NOW()::text
         WHERE id = $14 OR emp_id = $14`,
        [
          updates.fullName ?? null,
          updates.email ? updates.email.trim().toLowerCase() : null,
          updates.phoneNumber ?? null,
          updates.company ?? null,
          updates.department ?? null,
          updates.role ?? null,
          updates.roleTitle ?? null,
          updates.password ?? null,
          updates.password ? true : updates.hasPassword ?? null,
          updates.address ?? null,
          updates.province ?? null,
          updates.avatarUrl ?? null,
          updates.isActive ?? null,
          id,
        ]
      );
    } catch (e: any) {
      console.error('[UsersRepository] DB update user failed:', e.message);
      throw e;
    }

    AuthService.invalidateUserCache(user?.id || id);
    return user || null;
  }

  public async updatePasswordHash(userId: string, passwordHash: string): Promise<void> {
    const res = await this.client.query(
      `UPDATE public.users
       SET password = $1,
           has_password = true,
           token_version = COALESCE(token_version, 0) + 1,
           auth_provider = CASE
             WHEN google_id IS NOT NULL AND google_id != '' THEN 'local+google'
             ELSE 'local'
           END,
           updated_at = NOW()::text
       WHERE id = $2
       RETURNING token_version`,
      [passwordHash, userId]
    );
    const memUser = this.usersStore.find(u => u.id === userId);
    if (memUser) {
      memUser.password = passwordHash;
      memUser.hasPassword = true;
      memUser.authProvider = memUser.googleId ? 'local+google' : 'local';
      if (res.rows[0]?.token_version !== undefined) {
        memUser.tokenVersion = Number(res.rows[0].token_version);
      }
    }
    AuthService.invalidateUserCache(userId);
  }

  public async linkGoogleAccount(
    userId: string,
    googleId: string,
    avatarUrl?: string
  ): Promise<UserEntity | null> {
    const res = await this.client.query(
      `UPDATE public.users SET
         google_id = $1,
         email_verified = true,
         auth_provider = CASE WHEN has_password THEN 'local+google' ELSE 'google' END,
         avatar_url = COALESCE(avatar_url, $2),
         updated_at = NOW()::text
       WHERE id = $3
       RETURNING *`,
      [googleId, avatarUrl || null, userId]
    );
    if (res.rows.length === 0) return null;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    this.onPersist?.();
    return entity;
  }

  public async linkAppleAccount(
    userId: string,
    appleId: string
  ): Promise<UserEntity | null> {
    await this.ensureAppleIdColumn();
    const res = await this.client.query(
      `UPDATE public.users SET
         apple_id = $1,
         email_verified = true,
         auth_provider = CASE
           WHEN has_password THEN 'local+apple'
           WHEN google_id IS NOT NULL AND google_id != '' THEN 'google+apple'
           ELSE 'apple'
         END,
         updated_at = NOW()::text
       WHERE id = $2
       RETURNING *`,
      [appleId, userId]
    );
    if (res.rows.length === 0) return null;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    this.onPersist?.();
    return entity;
  }

  public async unlinkGoogleAccount(userId: string): Promise<UserEntity | null> {
    const res = await this.client.query(
      `UPDATE public.users SET
         google_id = NULL,
         auth_provider = 'local',
         updated_at = NOW()::text
       WHERE id = $1
       RETURNING *`,
      [userId]
    );
    if (res.rows.length === 0) return null;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    this.onPersist?.();
    return entity;
  }

  public async updateContact(
    userId: string,
    data: { email?: string; phoneNumber?: string; emailVerified?: boolean; phoneVerified?: boolean }
  ): Promise<UserEntity | null> {
    const res = await this.client.query(
      `UPDATE public.users SET
         email = COALESCE($1, email),
         phone_number = COALESCE($2, phone_number),
         email_verified = COALESCE($3, email_verified),
         phone_verified = COALESCE($4, phone_verified),
         updated_at = NOW()::text
       WHERE id = $5
       RETURNING *`,
      [
        data.email ? data.email.trim().toLowerCase() : null,
        data.phoneNumber !== undefined ? data.phoneNumber.trim() : null,
        data.emailVerified ?? null,
        data.phoneVerified ?? null,
        userId,
      ]
    );
    if (res.rows.length === 0) return null;
    const entity = this.mapRowToEntity(res.rows[0]);
    this.syncMemoryUser(entity);
    this.onPersist?.();
    return entity;
  }

  /**
   * Chỉ cập nhật thông tin cơ bản (KHÔNG cho phép sửa SĐT/Email qua endpoint này — phải qua /auth/contact có Step-up OTP)
   */
  public async updateProfile(
    userId: string,
    data: { fullName?: string; address?: string; province?: string; avatarUrl?: string }
  ): Promise<UserEntity | null> {
    let user = this.findById(userId);
    if (!user) {
      user = (await this.findByIdAsync(userId)) || undefined;
    }
    if (user) {
      if (data.fullName !== undefined) user.fullName = data.fullName;
      if (data.address !== undefined) user.address = data.address;
      if (data.province !== undefined) user.province = data.province;
      if (data.avatarUrl !== undefined) user.avatarUrl = data.avatarUrl;
    }

    await this.client.query(
      `UPDATE public.users SET
         full_name = COALESCE($1, full_name),
         address = COALESCE($2, address),
         province = COALESCE($3, province),
         avatar_url = COALESCE($4, avatar_url),
         updated_at = NOW()::text
       WHERE id = $5 OR emp_id = $5`,
      [
        data.fullName ?? null,
        data.address ?? null,
        data.province ?? null,
        data.avatarUrl ?? null,
        userId,
      ]
    );

    this.onPersist?.();
    return user || (await this.findByIdAsync(userId));
  }

  private static appleTokenColEnsured = false;

  private async ensureAppleTokenColumn(): Promise<void> {
    if (UsersRepository.appleTokenColEnsured || !this.client.getConnected()) return;
    try {
      await this.client.query(`ALTER TABLE public.users ADD COLUMN IF NOT EXISTS apple_refresh_token TEXT`);
      UsersRepository.appleTokenColEnsured = true;
    } catch (_) {}
  }

  public async saveAppleRefreshToken(userId: string, encryptedToken: string): Promise<void> {
    await this.ensureAppleTokenColumn();
    await this.client
      .query(`UPDATE public.users SET apple_refresh_token = $1 WHERE id = $2`, [encryptedToken, userId])
      .catch(() => {});
  }

  public async getAccountDeletionPreview(userId: string): Promise<{
    ownedDevices: Array<{ hardwareId: string; name: string; deviceType: string }>;
    hasPassword: boolean;
    authProvider: string;
  }> {
    const userRes = await this.client.query(
      `SELECT id, email, phone_number, password, has_password, auth_provider FROM public.users WHERE id = $1 LIMIT 1`,
      [userId]
    );
    if (userRes.rows.length === 0) {
      throw new Error('Không tìm thấy tài khoản người dùng');
    }
    const row = userRes.rows[0];
    const userEmail = (row.email || '').trim().toLowerCase();
    const userPhone = (row.phone_number || '').trim();
    const cleanPhone = userPhone.replace(/[\s.-]/g, '');

    const ownedRes = await this.client.query(
      `SELECT hardware_id, custom_name, device_type
       FROM public.device_instances
       WHERE owner_id = $1
          OR (LOWER(owner_id) = $2 AND $2 != '')
          OR (owner_phone = $3 AND $3 != '')
          OR (REPLACE(REPLACE(owner_phone, ' ', ''), '.', '') = $4 AND $4 != '')`,
      [userId, userEmail, userPhone, cleanPhone]
    );

    return {
      ownedDevices: ownedRes.rows.map((d: any) => ({
        hardwareId: String(d.hardware_id || ''),
        name: String(d.custom_name || d.hardware_id || 'Thiết bị Austec'),
        deviceType: String(d.device_type || 'Thiết bị IoT'),
      })),
      hasPassword: row.has_password !== false && Boolean(row.password),
      authProvider: String(row.auth_provider || 'local'),
    };
  }

  public async deleteOwnAccount(
    userId: string
  ): Promise<{ deletedUserId: string; email: string; appleRefreshToken: string | null; releasedDevicesCount: number }> {
    await this.ensureAppleTokenColumn();
    const userRes = await this.client.query(
      'SELECT id, email, phone_number, role, is_active, apple_refresh_token FROM public.users WHERE id = $1 LIMIT 1',
      [userId]
    );
    if (userRes.rows.length === 0) {
      throw new Error('Không tìm thấy tài khoản người dùng');
    }

    const row = userRes.rows[0];

    if (row.role === 'ADMIN') {
      const adminCountRes = await this.client.query(
        "SELECT COUNT(*)::int AS cnt FROM public.users WHERE role = 'ADMIN' AND is_active = true AND COALESCE(approval_status, 'APPROVED') = 'APPROVED' AND id != $1",
        [userId]
      );
      if ((adminCountRes.rows[0]?.cnt ?? 0) === 0) {
        throw new Error('Không thể xóa tài khoản Quản trị viên duy nhất đang hoạt động của hệ thống.');
      }
    }

    const userEmail = (row.email || '').trim().toLowerCase();
    const userPhone = (row.phone_number || '').trim();
    const cleanPhone = userPhone.replace(/[\s.-]/g, '');
    const appleRefreshToken: string | null = row.apple_refresh_token ? String(row.apple_refresh_token) : null;

    const ownedRes = await this.client.query(
      `SELECT hardware_id
       FROM public.device_instances
       WHERE owner_id = $1
          OR (LOWER(owner_id) = $2 AND $2 != '')
          OR (owner_phone = $3 AND $3 != '')
          OR (REPLACE(REPLACE(owner_phone, ' ', ''), '.', '') = $4 AND $4 != '')`,
      [userId, userEmail, userPhone, cleanPhone]
    );
    const ownedHwIds: string[] = ownedRes.rows.map((d: any) => String(d.hardware_id)).filter(Boolean);

    await this.client.transaction(async client => {
      // 1. Tự động giải phóng quyền sở hữu toàn bộ thiết bị (chỉ thao tác CSDL, không gửi lệnh xuống mạch)
      for (const hwId of ownedHwIds) {
        await client.query('DELETE FROM public.device_permissions WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
        await client.query('DELETE FROM public.device_rf_remotes WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
        await client.query('DELETE FROM public.device_ownership_transfers WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
        await client.query(
          `UPDATE public.device_instances
           SET owner_id = NULL,
               owner_name = 'Chưa gán',
               owner_phone = '---',
               address_display = 'Kho tổng Austec',
               is_online = false,
               last_heartbeat = NULL
           WHERE LOWER(hardware_id) = LOWER($1)`,
          [hwId]
        );
        await client.query(
          `UPDATE public.device_inventory SET status = 'IN_WAREHOUSE' WHERE LOWER(hardware_id) = LOWER($1)`,
          [hwId]
        );
      }

      // 2. Xóa các quyền chia sẻ & dữ liệu riêng tư của tài khoản
      await client.query(
        `DELETE FROM public.device_permissions
         WHERE user_id = $1
            OR (phone_number = $2 AND $2 != '')
            OR (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $3 AND $3 != '')`,
        [userId, userPhone, cleanPhone]
      );
      await client.query('DELETE FROM public.device_ownership_transfers WHERE from_user_id = $1', [
        userId,
      ]);
      await client.query('DELETE FROM public.otp_verifications WHERE user_id = $1', [userId]);
      await client.query('DELETE FROM public.chat_messages WHERE sender_id = $1', [userId]);
      await client.query('DELETE FROM public.chat_participants WHERE user_id = $1', [userId]);
      await client.query('DELETE FROM public.users WHERE id = $1', [userId]);
    });

    // 3. Dọn bảng moderation & ẩn danh đơn hàng (ngoài transaction phòng trường hợp bảng chưa tồn tại)
    await this.client
      .query(`DELETE FROM public.user_blocks WHERE blocker_id = $1 OR blocked_id = $1`, [userId])
      .catch(() => {});
    await this.client
      .query(
        `UPDATE public.store_orders
         SET customer_name = 'Tài khoản đã xóa', customer_phone = '', shipping_address = ''
         WHERE user_id = $1`,
        [userId]
      )
      .catch(() => {});

    const userIdx = this.usersStore.findIndex(u => u.id === userId);
    if (userIdx !== -1) {
      this.usersStore.splice(userIdx, 1);
    }
    for (let i = this.permissionsStore.length - 1; i >= 0; i--) {
      const p = this.permissionsStore[i];
      if (
        p.userId === userId ||
        (cleanPhone && p.phoneNumber && p.phoneNumber.replace(/[\s.-]/g, '') === cleanPhone)
      ) {
        this.permissionsStore.splice(i, 1);
      }
    }
    AuthService.invalidateUserCache(userId);

    return {
      deletedUserId: userId,
      email: row.email,
      appleRefreshToken,
      releasedDevicesCount: ownedHwIds.length,
    };
  }

  public async remove(id: string): Promise<boolean> {
    try {
      await this.client.transaction(async client => {
        await client.query('DELETE FROM public.otp_verifications WHERE user_id = $1', [id]);
        await client.query('DELETE FROM public.chat_messages WHERE sender_id = $1', [id]);
        await client.query('DELETE FROM public.chat_participants WHERE user_id = $1', [id]);
        await client.query('DELETE FROM public.users WHERE id = $1', [id]);
      });
    } catch (e: any) {
      console.error('[UsersRepository] DB delete user failed:', e.message);
      throw e;
    }

    const idx = this.usersStore.findIndex(u => u.id === id || u.empID === id);
    if (idx !== -1) {
      this.usersStore.splice(idx, 1);
    }
    AuthService.invalidateUserCache(id);
    return true;
  }

  public async getRoles(): Promise<any[]> {
    try {
      const roleRes = await this.client.query('SELECT * FROM system_roles ORDER BY id ASC');
      if (roleRes.rows.length > 0) {
        const countRes = await this.client.query(
          "SELECT role, COUNT(*)::int as count FROM public.users WHERE COALESCE(approval_status, 'APPROVED') = 'APPROVED' GROUP BY role"
        );
        const countMap: Record<string, number> = {};
        for (const row of countRes.rows) {
          countMap[row.role] = row.count;
        }

        const roles: any[] = [];
        for (const r of roleRes.rows) {
          const permRes = await this.client.query(
            'SELECT * FROM role_permissions WHERE role_id = $1 ORDER BY id ASC',
            [r.id]
          );
          roles.push({
            id: r.id,
            name: r.role_name,
            roleName: r.role_name,
            roleCode: r.role_code,
            description: r.description,
            isSystem: Boolean(r.is_system),
            userCount:
              countMap[r.role_code] || (r.role_code === 'ROLE_ADMIN' ? countMap['ADMIN'] || 0 : 0),
            permissions: permRes.rows.map(p => ({
              id: p.module_id,
              name: p.module_name,
              view: Boolean(p.can_view),
              create: Boolean(p.can_create),
              update: Boolean(p.can_update),
              delete: Boolean(p.can_delete),
              all: Boolean(p.can_all),
            })),
          });
        }
        return roles;
      }
    } catch (e: any) {
      console.warn('[UsersRepository] getRoles DB failed:', e.message);
    }
    return [];
  }

  public async updateRolePermissions(roleId: number, permissions: any[]): Promise<void> {
    try {
      await this.client.transaction(async client => {
        await client.query('DELETE FROM role_permissions WHERE role_id = $1', [roleId]);
        for (const p of permissions) {
          const modId = p.id || p.moduleId;
          const modName = p.name || p.moduleName || modId;
          const v = Boolean(p.view ?? p.canView);
          const c = Boolean(p.create ?? p.canCreate);
          const u = Boolean(p.update ?? p.canUpdate);
          const d = Boolean(p.delete ?? p.canDelete);
          const a = Boolean(p.all ?? p.canAll);
          await client.query(
            `INSERT INTO role_permissions (role_id, module_id, module_name, can_view, can_create, can_update, can_delete, can_all)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
            [roleId, modId, modName, v, c, u, d, a]
          );
        }
      });
    } catch (e: any) {
      console.warn('[UsersRepository] updateRolePermissions error:', e.message);
      throw e;
    }
  }

  public async saveRoles(roles: any[]): Promise<void> {
    for (const r of roles) {
      if (r.id && Number(r.id) < 1000000000) {
        await this.client.query('UPDATE system_roles SET role_name = $1 WHERE id = $2', [
          r.name || r.roleName,
          r.id,
        ]);
        if (Array.isArray(r.permissions)) {
          await this.updateRolePermissions(Number(r.id), r.permissions);
        }
      } else {
        const code = (
          r.roleCode || `ROLE_${(r.name || 'NEW').toUpperCase().replace(/[^A-Z0-9]/g, '_')}`
        ).slice(0, 50);
        const res = await this.client.query(
          `INSERT INTO system_roles (role_code, role_name, description, is_system, created_at)
           VALUES ($1, $2, $3, false, $4) RETURNING id`,
          [code, r.name || 'Vai trò mới', r.description || '', new Date().toISOString()]
        );
        const newRoleId = res.rows[0].id;
        if (Array.isArray(r.permissions)) {
          await this.updateRolePermissions(newRoleId, r.permissions);
        }
      }
    }
  }

  public async updateRole(
    roleId: number,
    data: { name: string; description?: string }
  ): Promise<any> {
    try {
      const res = await this.client.query(
        `UPDATE system_roles SET
           role_name = COALESCE($1, role_name),
           description = COALESCE($2, description)
         WHERE id = $3
         RETURNING *`,
        [data.name, data.description || null, roleId]
      );
      if (res.rows.length > 0) {
        const r = res.rows[0];
        return {
          id: r.id,
          name: r.role_name,
          roleCode: r.role_code,
          description: r.description,
          isSystem: r.is_system,
        };
      }
    } catch (e: any) {
      console.warn('[UsersRepository] updateRole error:', e.message);
      throw e;
    }
    return { id: roleId, name: data.name };
  }

  public async deleteRole(roleId: number): Promise<boolean> {
    await this.client.transaction(async client => {
      await client.query('DELETE FROM role_permissions WHERE role_id = $1', [roleId]);
      await client.query('DELETE FROM system_roles WHERE id = $1 AND is_system = false', [roleId]);
    });
    return true;
  }

  public async addPermission(permission: DeviceMemberPermission): Promise<void> {
    try {
      await this.client.query(
        `INSERT INTO public.device_permissions (id, hardware_id, user_id, member_name, phone_number, role, can_control, can_view_history, can_child_lock, can_config, schedule_limit_active, access_start_time, access_end_time, access_days, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
         ON CONFLICT (id) DO UPDATE SET
           role = EXCLUDED.role,
           can_control = EXCLUDED.can_control,
           can_view_history = EXCLUDED.can_view_history,
           can_child_lock = EXCLUDED.can_child_lock,
           can_config = EXCLUDED.can_config`,
        [
          permission.id,
          permission.hardwareId,
          permission.userId,
          permission.memberName,
          permission.phoneNumber || null,
          permission.role,
          permission.canControl ?? true,
          permission.canViewHistory ?? true,
          permission.canChildLock ?? true,
          permission.canConfig ?? true,
          permission.scheduleLimitActive ?? false,
          permission.accessStartTime || '00:00',
          permission.accessEndTime || '23:59',
          JSON.stringify(permission.accessDays || [true, true, true, true, true, true, true]),
          permission.createdAt || new Date().toISOString(),
        ]
      );
    } catch (e: any) {
      console.warn('[UsersRepository] DB addPermission failed:', e.message);
    }
    this.permissionsStore.push(permission);
    this.onPersist?.();
  }

  public removePermission(id: string): boolean {
    const idx = this.permissionsStore.findIndex(p => p.id === id);
    if (idx === -1) return false;
    this.permissionsStore.splice(idx, 1);
    this.onPersist?.();
    return true;
  }

  public getPermissions(hardwareId?: string): DeviceMemberPermission[] {
    if (hardwareId) {
      return this.permissionsStore.filter(p => p.hardwareId === hardwareId);
    }
    return this.permissionsStore;
  }

  private syncMemoryUser(entity: UserEntity, prepend = false) {
    const idx = this.usersStore.findIndex(u => u.id === entity.id);
    if (idx >= 0) {
      this.usersStore[idx] = entity;
    } else if (prepend) {
      this.usersStore.unshift(entity);
    } else {
      this.usersStore.push(entity);
    }
  }

  private mapRowToEntity(r: any): UserEntity {
    return {
      id: r.id,
      empID: r.emp_id || undefined,
      fullName: r.full_name,
      email: r.email,
      phoneNumber: r.phone_number || undefined,
      role: r.role,
      roleTitle: r.role_title || undefined,
      company: r.company || undefined,
      department: r.department || undefined,
      password: r.password || undefined,
      googleId: r.google_id || undefined,
      appleId: r.apple_id || undefined,
      authProvider: r.auth_provider || (r.apple_id ? 'apple' : r.google_id ? 'google' : 'local'),
      hasPassword:
        r.has_password !== undefined && r.has_password !== null
          ? Boolean(r.has_password)
          : Boolean(r.password),
      emailVerified: Boolean(r.email_verified),
      phoneVerified: Boolean(r.phone_verified),
      approvalStatus: r.approval_status || 'APPROVED',
      adminPortalStatus:
        r.admin_portal_status ||
        (r.role === 'ADMIN' || r.role === 'CSKH' ? r.approval_status || 'APPROVED' : 'NONE'),
      address: r.address || undefined,
      province: r.province || undefined,
      avatarUrl: r.avatar_url || undefined,
      isActive: r.is_active ?? true,
      tokenVersion: Number(r.token_version || 0),
      registeredAt: r.registered_at || new Date().toISOString(),
      updatedAt: r.updated_at || undefined,
      updatedBy: r.updated_by || undefined,
      devices: typeof r.devices === 'string' ? JSON.parse(r.devices) : r.devices || [],
    };
  }
}
