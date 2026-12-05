/**
 * Chuẩn hóa tính trạng thái hết hạn phần cứng thiết bị (thống nhất trên toàn hệ thống)
 * - LIFETIME: subscription_type = 'PERPETUAL' hoặc subscription_status = 'LIFETIME'
 * - EXPIRED: subscription_status = 'EXPIRED' HOẶC ngày hết hạn < hiện tại
 * - EXPIRING_SOON: còn hạn nhưng <= 30 ngày
 * - ACTIVE: còn hạn > 30 ngày
 */

export type ComputedExpiryStatus = 'LIFETIME' | 'EXPIRED' | 'EXPIRING_SOON' | 'ACTIVE';

export interface HardwareExpirySummary {
  subscriptionType: 'LIMITED' | 'PERPETUAL';
  subscriptionExpiresAt: string | null;
  subscriptionStatus: 'LIFETIME' | 'EXPIRED' | 'ACTIVE';
  expiryState: ComputedExpiryStatus;
  isPerpetual: boolean;
  isExpired: boolean;
  isExpiringSoon: boolean;
  daysRemaining: number | null;
}

export const EXPIRING_SOON_DAYS = 30;

export function computeHardwareExpiry(input: {
  subscriptionType?: string | null;
  subscriptionExpiresAt?: string | Date | null;
  subscriptionStatus?: string | null;
  warrantyEndAt?: string | Date | null;
}): HardwareExpirySummary {
  const rawType = String(input.subscriptionType || 'LIMITED').trim().toUpperCase();
  const rawStatus = String(input.subscriptionStatus || 'ACTIVE').trim().toUpperCase();
  const isPerpetual = rawType === 'PERPETUAL' || rawStatus === 'LIFETIME';

  if (isPerpetual) {
    return {
      subscriptionType: 'PERPETUAL',
      subscriptionExpiresAt: null,
      subscriptionStatus: 'LIFETIME',
      expiryState: 'LIFETIME',
      isPerpetual: true,
      isExpired: false,
      isExpiringSoon: false,
      daysRemaining: null,
    };
  }

  // Ưu tiên subscription_expires_at; fallback warranty_end_at nếu thiết bị đời cũ chưa ghi subscription_expires_at
  const rawExp = input.subscriptionExpiresAt ?? input.warrantyEndAt ?? null;
  let expiresDate: Date | null = null;
  if (rawExp instanceof Date && !isNaN(rawExp.getTime())) {
    expiresDate = rawExp;
  } else if (typeof rawExp === 'string' && rawExp.trim().length > 0) {
    const trimmed = rawExp.trim();
    // Hỗ trợ định dạng 'MM/YYYY' cũ
    const mmYyyy = /^(\d{1,2})\/(\d{4})$/.exec(trimmed);
    if (mmYyyy) {
      expiresDate = new Date(Number(mmYyyy[2]), Number(mmYyyy[1]), 0, 23, 59, 59);
    } else {
      const parsed = new Date(trimmed);
      if (!isNaN(parsed.getTime())) {
        expiresDate = parsed;
      }
    }
  }

  const now = new Date();
  let daysRemaining: number | null = null;
  let expiredByDate = false;

  if (expiresDate) {
    const diffMs = expiresDate.getTime() - now.getTime();
    daysRemaining = Math.ceil(diffMs / (1000 * 60 * 60 * 24));
    expiredByDate = diffMs < 0;
  }

  const isExpired = rawStatus === 'EXPIRED' || expiredByDate;
  const isExpiringSoon = !isExpired && daysRemaining !== null && daysRemaining <= EXPIRING_SOON_DAYS;

  return {
    subscriptionType: 'LIMITED',
    subscriptionExpiresAt: expiresDate ? expiresDate.toISOString() : null,
    subscriptionStatus: isExpired ? 'EXPIRED' : 'ACTIVE',
    expiryState: isExpired ? 'EXPIRED' : isExpiringSoon ? 'EXPIRING_SOON' : 'ACTIVE',
    isPerpetual: false,
    isExpired,
    isExpiringSoon,
    daysRemaining,
  };
}

