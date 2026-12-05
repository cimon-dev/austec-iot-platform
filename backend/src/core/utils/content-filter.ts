/**
 * Bộ lọc từ ngữ thô tục / xúc phạm (Tiếng Việt có dấu & không dấu + Tiếng Anh)
 * Tự động thay từ vi phạm bằng "***" theo ranh giới từ (không chặn gửi tin nhắn).
 */

const VIETNAMESE_CHAR_MAP: Record<string, string> = {
  à: 'a', á: 'a', ả: 'a', ã: 'a', ạ: 'a',
  ă: 'a', ằ: 'a', ắ: 'a', ẳ: 'a', ẵ: 'a', ặ: 'a',
  â: 'a', ầ: 'a', ấ: 'a', ẩ: 'a', ẫ: 'a', ậ: 'a',
  đ: 'd',
  è: 'e', é: 'e', ẻ: 'e', ẽ: 'e', ẹ: 'e',
  ê: 'e', ề: 'e', ế: 'e', ể: 'e', ễ: 'e', ệ: 'e',
  ì: 'i', í: 'i', ỉ: 'i', ĩ: 'i', ị: 'i',
  ò: 'o', ó: 'o', ỏ: 'o', õ: 'o', ọ: 'o',
  ô: 'o', ồ: 'o', ố: 'o', ổ: 'o', ỗ: 'o', ộ: 'o',
  ơ: 'o', ờ: 'o', ớ: 'o', ở: 'o', ỡ: 'o', ợ: 'o',
  ù: 'u', ú: 'u', ủ: 'u',ũ: 'u', ụ: 'u',
  ư: 'u', ừ: 'u', ứ: 'u', ử: 'u', ữ: 'u', ự: 'u',
  ỳ: 'y', ý: 'y', ỷ: 'y', ỹ: 'y', ỵ: 'y',
};

function stripDiacriticsPreserveLength(input: string): string {
  let out = '';
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    const lower = ch.toLowerCase();
    out += VIETNAMESE_CHAR_MAP[lower] ?? lower;
  }
  return out;
}

// Danh sách từ/cụm từ thô tục, chửi bới phổ biến (đã bỏ dấu, chữ thường)
// Tránh từ ngắn dễ dính nhầm tiếng Việt bình thường
const BANNED_PHRASES: string[] = [
  // Tiếng Việt
  'du ma',
  'du me',
  'dit me',
  'dit con me',
  'dit cu',
  'dmm',
  'dm',
  'dcm',
  'dkm',
  'dcmm',
  'vcl',
  'vkl',
  'vlon',
  'vai lon',
  'vcc',
  'vl',
  'cc',
  'clmm',
  'clm',
  'cmm',
  'cmn',
  'djt me',
  'djt',
  'con di',
  'do cho',
  'thang cho',
  'con cho',
  'mat day',
  'vo hoc',
  'oc cho',
  'ngu nhu cho',
  'cai lon',
  'con cac',
  'cai buoi',
  'buoi',
  'lon',
  'cac',
  'dit',
  'deo',
  // Tiếng Anh
  'motherfucker',
  'fuck',
  'fucking',
  'fucker',
  'shit',
  'bullshit',
  'bitch',
  'asshole',
  'bastard',
  'dickhead',
  'cunt',
  'whore',
  'slut',
  'porn',
  'nigger',
  'faggot',
];

// Từ có dấu cụ thể bắt buộc phân biệt nghĩa (tránh chặn "lớn", "cách", "đeo", "bưởi")
const ACCENT_SENSITIVE_PATTERNS: RegExp[] = [
  /(?<![\p{L}\p{N}])(lồn|cặc|địt|đéo|đụ|buồi|chó đẻ|con đĩ|thằng chó|óc chó|mất dạy)(?![\p{L}\p{N}])/giu,
];

// Cụm/từ không dấu an toàn (không trùng từ thông thường tiếng Việt)
const SAFE_ASCII_PHRASES: string[] = BANNED_PHRASES.filter(
  (p) => !['lon', 'cac', 'dit', 'deo', 'buoi'].includes(p)
);

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

const ASCII_REGEX = new RegExp(
  `(?<![a-z0-9])(${SAFE_ASCII_PHRASES.map(escapeRegex).join('|')})(?![a-z0-9])`,
  'gi'
);

/**
 * Thay thế toàn bộ từ thô tục / phản cảm thành "***" nhưng giữ nguyên phần nội dung hợp lệ.
 */
export function filterProfanity(text: string | null | undefined): string {
  if (!text || typeof text !== 'string') return '';
  let result = text;

  // 1. Khớp từ có dấu nhạy cảm chính xác (để không chặn "lớn", "bưởi", "đeo")
  for (const re of ACCENT_SENSITIVE_PATTERNS) {
    result = result.replace(re, '***');
  }

  // 2. Khớp cụm từ không dấu / tiếng Anh theo vị trí index gốc
  const normalized = stripDiacriticsPreserveLength(result);
  const ranges: Array<[number, number]> = [];
  ASCII_REGEX.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = ASCII_REGEX.exec(normalized)) !== null) {
    ranges.push([match.index, match.index + match[0].length]);
  }

  if (ranges.length === 0) return result;

  // Thay từ phải sang trái để không lệch chỉ số
  let finalStr = result;
  for (let i = ranges.length - 1; i >= 0; i--) {
    const [start, end] = ranges[i];
    finalStr = finalStr.slice(0, start) + '***' + finalStr.slice(end);
  }
  return finalStr;
}
