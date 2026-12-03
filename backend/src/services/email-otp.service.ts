import nodemailer from 'nodemailer';
import { StepUpPurpose } from './auth.service.js';

const PURPOSE_LABELS: Record<StepUpPurpose, string> = {
  ADMIN_LOGIN_2FA: 'Xác thực đăng nhập Quản trị viên (2FA)',
  REGISTER_VERIFY: 'Xác thực đăng ký tài khoản mới Austec',
  CHANGE_PASSWORD: 'Đổi / Thiết lập mật khẩu tài khoản',
  FORGOT_PASSWORD: 'Khôi phục mật khẩu tài khoản',
  UPDATE_CONTACT: 'Thay đổi Email / Số điện thoại định danh',
  UNLINK_GOOGLE: 'Hủy liên kết tài khoản Google',
  DELETE_ACCOUNT: 'Xóa tài khoản vĩnh viễn',
  TRANSFER_DEVICE: 'Chuyển giao quyền sở hữu thiết bị IoT',
  UNPAIR_DEVICE: 'Hủy ghép nối & Khôi phục cài đặt gốc thiết bị',
  RESET_SMART_METER: 'Đặt lại Công tơ điện tử về thông số mặc định',
  OTA_ADMIN: 'Phát hành Firmware / Đẩy chiến dịch OTA',
  ADMIN_ROLE_CHANGE: 'Cấp quyền / Thay đổi tài khoản Quản trị viên',
  SYSTEM_SETTINGS: 'Thay đổi cấu hình hạ tầng MQTT hệ thống',
};

export interface EmailSendResult {
  delivered: boolean;
  devConsoleFallback: boolean;
  provider: string;
}

export class EmailOtpService {
  private static parseFromAddress(rawFrom: string): { name: string; email: string } {
    const trimmed = (rawFrom || '').trim();
    const m = trimmed.match(/^(.+?)\s*<([^>]+)>$/);
    if (m) {
      return {
        name: m[1].replace(/^["']|["']$/g, '').trim() || 'Austec Smart IoT',
        email: m[2].trim(),
      };
    }
    return {
      name: 'Austec Smart IoT',
      email: trimmed || process.env.SMTP_USER?.trim() || 'no-reply@austec.vn',
    };
  }

  public static isConfigured(): boolean {
    const provider = (process.env.EMAIL_PROVIDER || 'auto').toLowerCase();
    const hasWebhook = Boolean(process.env.EMAIL_WEBHOOK_URL?.trim());
    const hasBrevo = Boolean(process.env.BREVO_API_KEY?.trim());
    const hasResend = Boolean(process.env.RESEND_API_KEY?.trim());
    const hasSmtp = Boolean(process.env.SMTP_USER?.trim() && process.env.SMTP_PASS?.trim());

    if (provider === 'apps-script' || provider === 'webhook') return hasWebhook;
    if (provider === 'brevo') return hasBrevo;
    if (provider === 'resend') return hasResend;
    if (provider === 'smtp') return hasSmtp || hasWebhook || hasBrevo || hasResend;
    return hasWebhook || hasBrevo || hasResend || hasSmtp;
  }

  private static async sendViaAppsScript(params: {
    toEmail: string;
    subject: string;
    html: string;
    fromName: string;
  }): Promise<EmailSendResult> {
    const webhookUrl = process.env.EMAIL_WEBHOOK_URL?.trim();
    if (!webhookUrl) {
      throw new Error('Thiếu biến EMAIL_WEBHOOK_URL cho Google Apps Script.');
    }
    const secret = process.env.EMAIL_WEBHOOK_SECRET?.trim() || '';
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 15000);
    try {
      const res = await fetch(webhookUrl, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        redirect: 'follow',
        signal: controller.signal,
        body: JSON.stringify({
          secret,
          to: params.toEmail,
          subject: params.subject,
          html: params.html,
          fromName: params.fromName,
        }),
      });
      const text = await res.text().catch(() => '');
      let parsed: any = null;
      try {
        parsed = JSON.parse(text);
      } catch (_) {}

      if (!res.ok || (parsed && parsed.ok === false)) {
        throw new Error(
          `Không thể gửi email OTP qua Google Apps Script (HTTP ${res.status}): ${
            parsed?.error || text.slice(0, 180)
          }`
        );
      }
      return { delivered: true, devConsoleFallback: false, provider: 'apps-script' };
    } finally {
      clearTimeout(timer);
    }
  }

  private static async sendViaBrevo(params: {
    fromName: string;
    fromEmail: string;
    toEmail: string;
    recipientName?: string;
    subject: string;
    html: string;
  }): Promise<EmailSendResult> {
    const apiKey = process.env.BREVO_API_KEY?.trim();
    if (!apiKey) {
      throw new Error('Thiếu biến BREVO_API_KEY cho Brevo Email API.');
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 15000);
    try {
      const res = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: {
          'api-key': apiKey,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        signal: controller.signal,
        body: JSON.stringify({
          sender: { name: params.fromName, email: params.fromEmail },
          to: [{ email: params.toEmail, name: params.recipientName || params.toEmail }],
          subject: params.subject,
          htmlContent: params.html,
        }),
      });
      if (!res.ok) {
        const errText = await res.text().catch(() => '');
        throw new Error(`Không thể gửi email OTP qua Brevo (HTTP ${res.status}): ${errText}`);
      }
      return { delivered: true, devConsoleFallback: false, provider: 'brevo' };
    } finally {
      clearTimeout(timer);
    }
  }

  private static async sendViaResend(params: {
    from: string;
    toEmail: string;
    subject: string;
    html: string;
  }): Promise<EmailSendResult> {
    const apiKey = process.env.RESEND_API_KEY?.trim();
    if (!apiKey) {
      throw new Error('Thiếu biến RESEND_API_KEY cho Resend Email API.');
    }
    const res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        from: params.from,
        to: [params.toEmail],
        subject: params.subject,
        html: params.html,
      }),
    });
    if (!res.ok) {
      const errText = await res.text().catch(() => '');
      throw new Error(`Không thể gửi email OTP qua Resend (HTTP ${res.status}): ${errText}`);
    }
    return { delivered: true, devConsoleFallback: false, provider: 'resend' };
  }

  public static getPurposeLabel(purpose: StepUpPurpose): string {
    return PURPOSE_LABELS[purpose] || 'Xác thực bảo mật tài khoản';
  }

  public static async sendOtp(params: {
    toEmail: string;
    code: string;
    purpose: StepUpPurpose;
    expiresMinutes: number;
    recipientName?: string;
  }): Promise<EmailSendResult> {
    const { toEmail, code, purpose, expiresMinutes, recipientName } = params;
    const provider = (process.env.EMAIL_PROVIDER || 'smtp').toLowerCase();
    const from = process.env.EMAIL_FROM || `Austec Smart IoT <${process.env.SMTP_USER || 'no-reply@austec.vn'}>`;
    const parsedFrom = this.parseFromAddress(from);
    const actionLabel = this.getPurposeLabel(purpose);
    const subject = `[Austec Security] Mã OTP ${code} - ${actionLabel}`;

    const html = `
      <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 520px; margin: 0 auto; padding: 24px; background: #f8fafc; border-radius: 16px; border: 1px solid #e2e8f0;">
        <div style="text-align: center; margin-bottom: 20px;">
          <h2 style="margin: 0; color: #0f172a; font-size: 20px;">AUSTEC SMART IOT</h2>
          <p style="margin: 4px 0 0; color: #64748b; font-size: 13px;">Hệ thống Xác Thực Bảo Mật Đa Tầng</p>
        </div>
        <div style="background: #ffffff; padding: 24px; border-radius: 12px; border: 1px solid #e2e8f0;">
          <p style="margin: 0 0 12px; color: #334155; font-size: 14px;">Xin chào <strong>${recipientName || 'Quý khách'}</strong>,</p>
          <p style="margin: 0 0 16px; color: #475569; font-size: 14px; line-height: 1.5;">
            Bạn vừa yêu cầu xác thực cho thao tác: <strong style="color: #0f172a;">${actionLabel}</strong>.
          </p>
          <div style="text-align: center; margin: 24px 0; padding: 16px; background: #0f172a; border-radius: 10px;">
            <span style="font-family: monospace; font-size: 32px; font-weight: 700; letter-spacing: 8px; color: #38bdf8;">${code}</span>
          </div>
          <p style="margin: 0 0 8px; color: #475569; font-size: 13px;">
            • Mã có hiệu lực trong <strong>${expiresMinutes} phút</strong> và chỉ sử dụng được 1 lần.<br/>
            • Tuyệt đối không chia sẻ mã này cho bất kỳ ai (kể cả nhân viên Austec).
          </p>
        </div>
        <p style="margin: 16px 0 0; text-align: center; color: #94a3b8; font-size: 11px;">
          Nếu bạn không thực hiện yêu cầu này, hãy đổi mật khẩu ngay lập tức.
        </p>
      </div>
    `;

    const hasWebhook = Boolean(process.env.EMAIL_WEBHOOK_URL?.trim());
    const hasBrevo = Boolean(process.env.BREVO_API_KEY?.trim());
    const hasResend = Boolean(process.env.RESEND_API_KEY?.trim());
    const hasSmtp = Boolean(process.env.SMTP_USER?.trim() && process.env.SMTP_PASS?.trim());

    // 1. Ưu tiên rõ ràng theo EMAIL_PROVIDER khai báo (HTTPS 443 -> luôn hoạt động trên Render Free Tier)
    if ((provider === 'apps-script' || provider === 'webhook') && hasWebhook) {
      return this.sendViaAppsScript({ toEmail, subject, html, fromName: parsedFrom.name });
    }
    if (provider === 'brevo' && hasBrevo) {
      return this.sendViaBrevo({
        fromName: parsedFrom.name,
        fromEmail: parsedFrom.email,
        toEmail,
        recipientName,
        subject,
        html,
      });
    }
    if (provider === 'resend' && hasResend) {
      return this.sendViaResend({ from, toEmail, subject, html });
    }

    // 2. Trên môi trường Render Cloud: tự động ưu tiên HTTPS API nếu đã cấu hình (tránh bị Render Free chặn cổng SMTP 465/587)
    if (process.env.RENDER) {
      if (hasWebhook) {
        return this.sendViaAppsScript({ toEmail, subject, html, fromName: parsedFrom.name });
      }
      if (hasBrevo) {
        return this.sendViaBrevo({
          fromName: parsedFrom.name,
          fromEmail: parsedFrom.email,
          toEmail,
          recipientName,
          subject,
          html,
        });
      }
      if (hasResend) {
        return this.sendViaResend({ from, toEmail, subject, html });
      }
    }

    // 3. Chế độ SMTP (Gmail / Google Workspace) — có timeout rõ ràng & tự fallback HTTPS nếu có
    if (hasSmtp) {
      try {
        const transporter = nodemailer.createTransport({
          host: process.env.SMTP_HOST || 'smtp.gmail.com',
          port: Number(process.env.SMTP_PORT || 465),
          secure: (process.env.SMTP_SECURE || 'true') === 'true',
          connectionTimeout: 8000,
          greetingTimeout: 8000,
          socketTimeout: 10000,
          auth: {
            user: process.env.SMTP_USER!.trim(),
            pass: process.env.SMTP_PASS!.trim(),
          },
        });
        await transporter.sendMail({
          from,
          to: toEmail,
          subject,
          html,
        });
        return { delivered: true, devConsoleFallback: false, provider: 'smtp' };
      } catch (smtpErr: any) {
        if (hasWebhook) {
          return this.sendViaAppsScript({ toEmail, subject, html, fromName: parsedFrom.name });
        }
        if (hasBrevo) {
          return this.sendViaBrevo({
            fromName: parsedFrom.name,
            fromEmail: parsedFrom.email,
            toEmail,
            recipientName,
            subject,
            html,
          });
        }
        if (hasResend) {
          return this.sendViaResend({ from, toEmail, subject, html });
        }
        throw smtpErr;
      }
    }

    // 4. Fallback HTTPS khi không cấu hình SMTP
    if (hasWebhook) {
      return this.sendViaAppsScript({ toEmail, subject, html, fromName: parsedFrom.name });
    }
    if (hasBrevo) {
      return this.sendViaBrevo({
        fromName: parsedFrom.name,
        fromEmail: parsedFrom.email,
        toEmail,
        recipientName,
        subject,
        html,
      });
    }
    if (hasResend) {
      return this.sendViaResend({ from, toEmail, subject, html });
    }

    // 5. Chế độ Dev (NODE_ENV !== 'production') khi chưa điền key gửi mail
    if (process.env.NODE_ENV !== 'production') {
      console.log('\n============================================================');
      console.log(`[DEV EMAIL OTP] To: ${toEmail}`);
      console.log(`[DEV EMAIL OTP] Purpose: ${purpose} (${actionLabel})`);
      console.log(`[DEV EMAIL OTP] CODE: >>> ${code} <<< (hết hạn sau ${expiresMinutes} phút)`);
      console.log('============================================================\n');
      return { delivered: true, devConsoleFallback: true, provider: 'dev-console' };
    }

    throw new Error(
      'Hệ thống chưa cấu hình kênh gửi Email OTP (EMAIL_WEBHOOK_URL, BREVO_API_KEY, RESEND_API_KEY hoặc SMTP_USER/SMTP_PASS).'
    );
  }
}

