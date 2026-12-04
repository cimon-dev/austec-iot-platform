import crypto from 'crypto';
import jwt from 'jsonwebtoken';

export interface VerifiedAppleProfile {
  appleId: string;
  email: string;
  emailVerified: boolean;
  isPrivateEmail: boolean;
  fullName: string;
}

interface AppleJwk {
  kty: string;
  kid: string;
  use?: string;
  alg?: string;
  n: string;
  e: string;
}

const APPLE_KEYS_URL = 'https://appleid.apple.com/auth/keys';
const DEFAULT_APPLE_BUNDLE_ID = 'vn.austec.smarthome.app';
const JWKS_CACHE_TTL_MS = 6 * 60 * 60 * 1000; // 6 hours

export class AppleAuthService {
  private static cachedKeys: AppleJwk[] = [];
  private static cacheExpiresAt = 0;

  public static getAllowedClientIds(): string[] {
    const rawList = [
      ...(process.env.APPLE_CLIENT_IDS || '').split(','),
      process.env.APPLE_CLIENT_ID || '',
      process.env.APPLE_BUNDLE_ID || '',
      process.env.APPLE_SERVICE_ID || '',
    ]
      .map(v => v.trim())
      .filter(Boolean);

    if (rawList.length === 0) {
      return [DEFAULT_APPLE_BUNDLE_ID];
    }
    // Always ensure the native iOS bundle ID is allowed unless explicitly excluded
    if (!rawList.includes(DEFAULT_APPLE_BUNDLE_ID)) {
      rawList.push(DEFAULT_APPLE_BUNDLE_ID);
    }
    return Array.from(new Set(rawList));
  }

  public static isConfigured(): boolean {
    return this.getAllowedClientIds().length > 0;
  }

  private static async fetchAppleJwks(forceRefresh = false): Promise<AppleJwk[]> {
    const now = Date.now();
    if (!forceRefresh && this.cachedKeys.length > 0 && now < this.cacheExpiresAt) {
      return this.cachedKeys;
    }

    const res = await fetch(APPLE_KEYS_URL, {
      headers: { Accept: 'application/json' },
    });
    if (!res.ok) {
      throw new Error(`Không thể kết nối máy chủ khóa công khai Apple (HTTP ${res.status}).`);
    }
    const json: any = await res.json();
    const keys: AppleJwk[] = Array.isArray(json?.keys) ? json.keys : [];
    if (keys.length === 0) {
      throw new Error('Apple JWKS không trả về khóa xác thực hợp lệ.');
    }

    this.cachedKeys = keys;
    this.cacheExpiresAt = now + JWKS_CACHE_TTL_MS;
    return keys;
  }

  private static async getPublicKeyPemByKid(kid: string): Promise<string> {
    let keys = await this.fetchAppleJwks(false);
    let matched = keys.find(k => k.kid === kid);
    if (!matched) {
      keys = await this.fetchAppleJwks(true);
      matched = keys.find(k => k.kid === kid);
    }
    if (!matched) {
      throw new Error('Không tìm thấy khóa công khai Apple phù hợp để xác thực token.');
    }

    const keyObject = crypto.createPublicKey({
      key: matched as unknown as crypto.JsonWebKey,
      format: 'jwk',
    });
    return keyObject.export({ type: 'spki', format: 'pem' }).toString();
  }

  public static async verifyIdentityToken(params: {
    identityToken: string;
    rawNonce?: string;
    fallbackFullName?: string;
    fallbackEmail?: string;
  }): Promise<VerifiedAppleProfile> {
    const cleanToken = (params.identityToken || '').trim();
    if (!cleanToken) {
      throw new Error('Thiếu mã xác thực Apple (identityToken).');
    }

    const decoded = jwt.decode(cleanToken, { complete: true }) as
      | { header?: { kid?: string; alg?: string }; payload?: any }
      | null;
    if (!decoded?.header?.kid) {
      throw new Error('Định dạng mã xác thực Apple không hợp lệ.');
    }

    const publicKeyPem = await this.getPublicKeyPemByKid(decoded.header.kid);
    const allowedAudiences = this.getAllowedClientIds();

    let payload: any;
    try {
      payload = jwt.verify(cleanToken, publicKeyPem, {
        algorithms: ['RS256'],
        issuer: 'https://appleid.apple.com',
        audience: allowedAudiences as [string, ...string[]],
      });
    } catch (err: any) {
      throw new Error(`Mã xác thực Apple không hợp lệ hoặc đã hết hạn: ${err.message}`);
    }

    if (!payload || !payload.sub) {
      throw new Error('Không đọc được mã định danh người dùng từ Apple.');
    }

    if (params.rawNonce && params.rawNonce.trim()) {
      const expectedNonceHash = crypto
        .createHash('sha256')
        .update(params.rawNonce.trim())
        .digest('hex');
      if (payload.nonce && payload.nonce !== expectedNonceHash) {
        throw new Error('Mã kiểm tra phiên (nonce) Apple không khớp.');
      }
    }

    const appleId = String(payload.sub).trim();
    const rawEmail = String(payload.email || params.fallbackEmail || '')
      .trim()
      .toLowerCase();
    const resolvedEmail = rawEmail || `${appleId}@privaterelay.appleid.com`;
    const emailVerified =
      payload.email_verified === true ||
      payload.email_verified === 'true' ||
      Boolean(rawEmail);
    const isPrivateEmail =
      payload.is_private_email === true ||
      payload.is_private_email === 'true' ||
      resolvedEmail.endsWith('@privaterelay.appleid.com');

    const fallbackName = (params.fallbackFullName || '').trim();
    const defaultFromEmail =
      !isPrivateEmail && resolvedEmail.includes('@')
        ? resolvedEmail.split('@')[0]
        : 'Người dùng Apple';

    return {
      appleId,
      email: resolvedEmail,
      emailVerified,
      isPrivateEmail,
      fullName: fallbackName || defaultFromEmail,
    };
  }
}

