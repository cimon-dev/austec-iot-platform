import { OAuth2Client } from 'google-auth-library';

export interface VerifiedGoogleProfile {
  googleId: string;
  email: string;
  emailVerified: boolean;
  fullName: string;
  avatarUrl?: string;
}

export class GoogleAuthService {
  public static getAllowedClientIds(): string[] {
    return [
      process.env.GOOGLE_WEB_CLIENT_ID,
      process.env.GOOGLE_ANDROID_CLIENT_ID,
      process.env.GOOGLE_IOS_CLIENT_ID,
    ]
      .map(v => (v || '').trim())
      .filter(Boolean);
  }

  public static isConfigured(): boolean {
    return this.getAllowedClientIds().length > 0;
  }

  public static getWebClientId(): string {
    return (process.env.GOOGLE_WEB_CLIENT_ID || '').trim();
  }

  public static getIosClientId(): string {
    return (process.env.GOOGLE_IOS_CLIENT_ID || '').trim();
  }

  public static async verifyIdToken(idToken: string): Promise<VerifiedGoogleProfile> {
    const audiences = this.getAllowedClientIds();
    if (audiences.length === 0) {
      throw new Error(
        'Hệ thống chưa cấu hình Google OAuth (GOOGLE_WEB_CLIENT_ID trong backend/.env). Vui lòng điền key để kích hoạt đăng nhập Google.'
      );
    }

    if (!idToken || !idToken.trim()) {
      throw new Error('Thiếu mã xác thực Google (idToken).');
    }

    const client = new OAuth2Client(audiences[0]);
    let ticket;
    try {
      ticket = await client.verifyIdToken({
        idToken: idToken.trim(),
        audience: audiences,
      });
    } catch (err: any) {
      throw new Error(`Mã xác thực Google không hợp lệ hoặc đã hết hạn: ${err.message}`);
    }

    const payload = ticket.getPayload();
    if (!payload || !payload.sub || !payload.email) {
      throw new Error('Không đọc được thông tin tài khoản Gmail từ Google.');
    }

    if (!payload.email_verified) {
      throw new Error('Địa chỉ Gmail này chưa được Google xác minh.');
    }

    return {
      googleId: payload.sub,
      email: payload.email.trim().toLowerCase(),
      emailVerified: true,
      fullName: (payload.name || payload.email.split('@')[0] || 'Người dùng Austec').trim(),
      avatarUrl: payload.picture || undefined,
    };
  }

  public static async verifyAccessToken(accessToken: string): Promise<VerifiedGoogleProfile> {
    const audiences = this.getAllowedClientIds();
    if (audiences.length === 0) {
      throw new Error('Hệ thống chưa cấu hình Google OAuth (GOOGLE_WEB_CLIENT_ID).');
    }
    if (!accessToken || !accessToken.trim()) {
      throw new Error('Thiếu mã xác thực Google (accessToken).');
    }

    const cleanToken = accessToken.trim();

    // BẢO MẬT: Kiểm tra audience (aud / azp) qua Google tokeninfo để từ chối token sinh từ app bên thứ 3
    const infoRes = await fetch(
      `https://oauth2.googleapis.com/tokeninfo?access_token=${encodeURIComponent(cleanToken)}`
    );
    if (!infoRes.ok) {
      throw new Error('Mã phiên Google không hợp lệ hoặc đã hết hạn.');
    }
    const tokenInfo: any = await infoRes.json();
    const tokenAud = String(tokenInfo?.aud || tokenInfo?.azp || '').trim();
    if (!tokenAud || !audiences.includes(tokenAud)) {
      throw new Error('Mã phiên Google không thuộc ứng dụng Austec (sai OAuth Client ID).');
    }

    const res = await fetch('https://www.googleapis.com/oauth2/v3/userinfo', {
      headers: { Authorization: `Bearer ${cleanToken}` },
    });
    if (!res.ok) {
      throw new Error('Mã phiên Google không hợp lệ hoặc đã hết hạn.');
    }
    const payload: any = await res.json();
    if (!payload || !payload.sub || !payload.email) {
      throw new Error('Không đọc được thông tin tài khoản Gmail từ Google.');
    }
    if (payload.email_verified === false) {
      throw new Error('Địa chỉ Gmail này chưa được Google xác minh.');
    }

    return {
      googleId: String(payload.sub),
      email: String(payload.email).trim().toLowerCase(),
      emailVerified: true,
      fullName: (payload.name || String(payload.email).split('@')[0] || 'Người dùng Austec').trim(),
      avatarUrl: payload.picture || undefined,
    };
  }

  public static async verifyCredential(params: {
    idToken?: string;
    accessToken?: string;
  }): Promise<VerifiedGoogleProfile> {
    if (params.idToken && params.idToken.trim()) {
      return this.verifyIdToken(params.idToken);
    }
    if (params.accessToken && params.accessToken.trim()) {
      return this.verifyAccessToken(params.accessToken);
    }
    throw new Error('Thiếu mã xác thực Google (idToken hoặc accessToken).');
  }
}
