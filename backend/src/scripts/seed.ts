import bcrypt from 'bcryptjs';
import crypto from 'crypto';
import { postgresClient } from '../core/database/postgres.client.js';
import type { UnifiedUser } from '../app.js';

// Không chứa bất kỳ tài khoản hay mật khẩu mặc định nào trong mã nguồn
export const INITIAL_SEED_USERS: UnifiedUser[] = [];

/**
 * Chỉ khởi tạo Super Admin khi quản trị viên chủ động cấu hình SEED_ADMIN_EMAIL và SEED_ADMIN_PASSWORD trong .env.
 * Luôn băm bcrypt trước khi ghi PostgreSQL và dùng ON CONFLICT (email) DO NOTHING.
 */
export async function seedDatabase(): Promise<void> {
  const seedEmail = (process.env.SEED_ADMIN_EMAIL || '').trim().toLowerCase();
  const seedPassword = (process.env.SEED_ADMIN_PASSWORD || '').trim();
  if (!seedEmail || !seedPassword) {
    return;
  }

  const connected = await postgresClient.connect();
  if (!connected) return;

  try {
    const hashed = await bcrypt.hash(seedPassword, 10);
    const fullName = (process.env.SEED_ADMIN_NAME || 'AUSTEC Super Admin').trim();
    const phone = (process.env.SEED_ADMIN_PHONE || '').trim() || null;
    const today = new Date().toISOString().split('T')[0];

    await postgresClient.query(
      `INSERT INTO users (
         id, emp_id, full_name, email, phone_number, company, department,
         role, role_title, password, auth_provider, has_password,
         email_verified, approval_status, admin_portal_status,
         is_active, token_version, registered_at, updated_at, updated_by, devices
       )
       VALUES ($1, 'AUSTEC001', $2, $3, $4, 'AUSTEC GROUP', 'Ban Điều Hành',
               'ADMIN', 'Administrator', $5, 'local', true,
               true, 'APPROVED', 'APPROVED',
               true, 0, $6, $6, 'Seed-Env', '[]'::jsonb)
       ON CONFLICT (email) DO NOTHING`,
      [`ADM-${crypto.randomUUID()}`, fullName, seedEmail, phone, hashed, today]
    );
    console.log(`[Seed] Đã đảm bảo tài khoản Super Admin (${seedEmail}) tồn tại trong PostgreSQL (bcrypt).`);
  } catch (err: any) {
    console.warn('[Seed] Lỗi khi khởi tạo Super Admin từ env:', err.message);
  }
}
