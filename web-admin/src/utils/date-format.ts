/**
 * Tiện ích định dạng ngày giờ chuẩn Việt Nam dùng chung cho toàn bộ Web Admin & User:
 * - formatDateVN: DD/MM/YYYY (VD: 24/11/2028)
 * - formatDateTimeVN: DD/MM/YYYY HH:mm (VD: 24/11/2028 08:28)
 * Xử lý an toàn mọi chuỗi PostgreSQL timestamp ("2028-11-24 08:28:48.984687+00"),
 * ISO string ("2028-11-24T08:28:48.000Z"), ngày ngắn ("2028-11-24"), và dạng cũ ("12/2028").
 */

function parseSafeDate(value?: string | number | Date | null): Date | null {
  if (value === null || value === undefined || value === "") return null;
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? null : value;
  }
  if (typeof value === "number") {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  const raw = String(value).trim();
  if (!raw || raw === "---" || raw === "-" || raw.toLowerCase() === "null") return null;

  // Chuẩn hóa PostgreSQL timestamp "YYYY-MM-DD HH:mm:ss.ffffff+00" -> ISO
  const pgIso = raw.replace(/^(\d{4}-\d{2}-\d{2})\s+(\d{2}:\d{2}:\d{2}(?:\.\d+)?)(.*)$/, "$1T$2$3");
  const normalized = pgIso.replace(/([+-]\d{2})$/, "$1:00");
  const parsed = new Date(normalized);
  if (!Number.isNaN(parsed.getTime())) {
    return parsed;
  }
  return null;
}

export function formatDateVN(value?: string | number | Date | null, fallback = "---"): string {
  if (value === null || value === undefined || value === "") return fallback;
  const raw = String(value).trim();
  if (!raw || raw === "---") return fallback;

  // Giữ nguyên định dạng ngắn dạng "12/2028" hoặc "DD/MM/YYYY" đã chuẩn
  if (/^\d{1,2}\/\d{4}$/.test(raw) || /^\d{2}\/\d{2}\/\d{4}$/.test(raw)) {
    return raw;
  }

  const d = parseSafeDate(value);
  if (!d) return raw;
  const dd = String(d.getDate()).padStart(2, "0");
  const mm = String(d.getMonth() + 1).padStart(2, "0");
  const yyyy = d.getFullYear();
  return `${dd}/${mm}/${yyyy}`;
}

export function formatDateTimeVN(value?: string | number | Date | null, fallback = "---"): string {
  if (value === null || value === undefined || value === "") return fallback;
  const raw = String(value).trim();
  if (!raw || raw === "---") return fallback;

  if (/^\d{1,2}\/\d{4}$/.test(raw)) return raw;

  const d = parseSafeDate(value);
  if (!d) return raw;
  const dd = String(d.getDate()).padStart(2, "0");
  const mm = String(d.getMonth() + 1).padStart(2, "0");
  const yyyy = d.getFullYear();
  const hh = String(d.getHours()).padStart(2, "0");
  const mi = String(d.getMinutes()).padStart(2, "0");
  return `${dd}/${mm}/${yyyy} ${hh}:${mi}`;
}

