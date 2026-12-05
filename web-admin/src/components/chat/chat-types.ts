import { getApiBaseUrl } from "@/context/apiConfig";

export interface ChatParticipant {
  userId: string;
  fullName: string;
  email?: string;
  phoneNumber?: string;
  avatarUrl?: string | null;
  role?: string;
  chatRole?: "ADMIN" | "MEMBER" | string;
}

export interface ChatAttachment {
  url: string;
  filename?: string;
  name?: string;
  size?: number;
  mimeType?: string;
  mediaType?: "image" | "video" | "file" | string;
}

export interface ChatReplySnapshot {
  id: number;
  senderId?: string;
  senderName: string;
  content: string;
  messageType?: string;
  attachmentUrl?: string | null;
  stickerId?: string | null;
}

export interface ChatMessage {
  id: number | string;
  conversationId?: string;
  ticketId?: string;
  senderId?: string;
  senderRole?: string;
  sender?: string;
  senderName?: string;
  senderAvatar?: string | null;
  messageType?: "TEXT" | "IMAGE" | "VIDEO" | "FILE" | "STICKER" | "DEVICE_SNAPSHOT" | "SYSTEM" | string;
  content?: string;
  text?: string;
  message?: string;
  attachments?: ChatAttachment[];
  attachmentUrls?: string[];
  images?: string[];
  clientTempId?: string;
  metadata?: Record<string, any>;
  selectedDevice?: any;
  replyToId?: number | null;
  replySnapshot?: ChatReplySnapshot | null;
  reactions?: Record<string, string[]>;
  isPinned?: boolean;
  pinnedBy?: string | null;
  pinnedByName?: string | null;
  isRecalled?: boolean;
  forwardedFrom?: { senderName?: string; conversationTitle?: string } | null;
  createdAt?: string;
  time?: string;
}

export interface ChatConversation {
  id: string;
  type: "CSKH" | "DIRECT" | "GROUP" | string;
  title: string;
  originalTitle?: string;
  customAlias?: string | null;
  avatarUrl?: string | null;
  creatorId?: string;
  lastMessage?: string;
  lastMessageSenderName?: string;
  lastMessageAt?: string;
  memberCount?: number;
  unreadCount?: number;
  pinnedCount?: number;
  participants?: ChatParticipant[];
  members?: ChatParticipant[];
  blockedByMe?: boolean;
  blockedMe?: boolean;
  metadata?: Record<string, any>;
}

export interface ChatStickerItem {
  id: string;
  packId: string;
  label: string;
  src: string;
}

export interface ChatStickerPack {
  id: string;
  name: string;
  coverSrc: string;
  stickers: ChatStickerItem[];
}

export const QUICK_REACTION_EMOJIS = ["❤️", "👍", "😂", "😮", "😢", "😡"];

export const CHAT_STICKER_PACKS: ChatStickerPack[] = [
  {
    id: "mochi",
    name: "Mochi Dễ Thương",
    coverSrc: "/stickers/mochi_hello.svg",
    stickers: [
      { id: "mochi_hello", packId: "mochi", label: "Xin chào!", src: "/stickers/mochi_hello.svg" },
      { id: "mochi_ok", packId: "mochi", label: "OK luôn!", src: "/stickers/mochi_ok.svg" },
      { id: "mochi_love", packId: "mochi", label: "Yêu thương", src: "/stickers/mochi_love.svg" },
      { id: "mochi_haha", packId: "mochi", label: "Cười xỉu", src: "/stickers/mochi_haha.svg" },
      { id: "mochi_thanks", packId: "mochi", label: "Cảm ơn nhé", src: "/stickers/mochi_thanks.svg" },
      { id: "mochi_sorry", packId: "mochi", label: "Xin lỗi nha", src: "/stickers/mochi_sorry.svg" },
      { id: "mochi_wow", packId: "mochi", label: "Tuyệt quá!", src: "/stickers/mochi_wow.svg" },
      { id: "mochi_cry", packId: "mochi", label: "Huhu...", src: "/stickers/mochi_cry.svg" },
      { id: "mochi_fighting", packId: "mochi", label: "Cố lên!", src: "/stickers/mochi_fighting.svg" },
      { id: "mochi_sleep", packId: "mochi", label: "Ngủ ngon", src: "/stickers/mochi_sleep.svg" },
      { id: "mochi_wait", packId: "mochi", label: "Đợi xíu nhé", src: "/stickers/mochi_wait.svg" },
      { id: "mochi_celebrate", packId: "mochi", label: "Chúc mừng!", src: "/stickers/mochi_celebrate.svg" },
    ],
  },
  {
    id: "bot",
    name: "Austec Bot",
    coverSrc: "/stickers/bot_hi.svg",
    stickers: [
      { id: "bot_hi", packId: "bot", label: "Chào bạn!", src: "/stickers/bot_hi.svg" },
      { id: "bot_done", packId: "bot", label: "Đã xong!", src: "/stickers/bot_done.svg" },
      { id: "bot_check", packId: "bot", label: "Đang kiểm tra", src: "/stickers/bot_check.svg" },
      { id: "bot_fast", packId: "bot", label: "Siêu tốc!", src: "/stickers/bot_fast.svg" },
      { id: "bot_love", packId: "bot", label: "Hài lòng", src: "/stickers/bot_love.svg" },
      { id: "bot_door", packId: "bot", label: "Cửa an toàn", src: "/stickers/bot_door.svg" },
      { id: "bot_star", packId: "bot", label: "5 sao!", src: "/stickers/bot_star.svg" },
      { id: "bot_fix", packId: "bot", label: "Hỗ trợ ngay", src: "/stickers/bot_fix.svg" },
      { id: "bot_call", packId: "bot", label: "Liên hệ ngay", src: "/stickers/bot_call.svg" },
      { id: "bot_coffee", packId: "bot", label: "Nghỉ xíu nhé", src: "/stickers/bot_coffee.svg" },
      { id: "bot_thumbsup", packId: "bot", label: "Chuẩn luôn!", src: "/stickers/bot_thumbsup.svg" },
      { id: "bot_gift", packId: "bot", label: "Quà tặng", src: "/stickers/bot_gift.svg" },
    ],
  },
];

const STICKER_BY_ID = new Map<string, ChatStickerItem>();
for (const pack of CHAT_STICKER_PACKS) {
  for (const s of pack.stickers) {
    STICKER_BY_ID.set(s.id, s);
  }
}

export function findChatStickerById(id?: string | null): ChatStickerItem | null {
  if (!id) return null;
  return STICKER_BY_ID.get(id) || null;
}

export function resolveChatMediaUrl(url?: string | null): string {
  if (!url) return "";
  const trimmed = String(url).trim();
  if (!trimmed) return "";
  if (trimmed.includes("ui-avatars.com/api") || trimmed.includes("images.unsplash.com/photo-1534528741775")) {
    return "";
  }
  if (trimmed.startsWith("http://") || trimmed.startsWith("https://") || trimmed.startsWith("data:") || trimmed.startsWith("blob:")) {
    return trimmed;
  }
  const base = getApiBaseUrl().replace(/\/+$/, "");
  return `${base}${trimmed.startsWith("/") ? "" : "/"}${trimmed}`;
}

export function isImageUrl(url?: string): boolean {
  if (!url) return false;
  return /\.(png|jpe?g|gif|webp|bmp|heic|heif)(\?.*)?$/i.test(url);
}

export function extractMessageAttachments(m: ChatMessage): ChatAttachment[] {
  if (m.isRecalled) return [];
  const list: ChatAttachment[] = [];
  const seen = new Set<string>();

  if (Array.isArray(m.attachments)) {
    for (const a of m.attachments) {
      if (typeof a === "string") {
        if (a && !seen.has(a)) {
          seen.add(a);
          list.push({ url: a, name: "Ảnh đính kèm", mediaType: isImageUrl(a) ? "image" : "file" });
        }
      } else if (a && a.url && !seen.has(a.url)) {
        seen.add(a.url);
        list.push({
          ...a,
          name: a.filename || a.name || "Tệp đính kèm",
          mediaType: a.mediaType || (isImageUrl(a.url) ? "image" : "file"),
        });
      }
    }
  }

  for (const arr of [m.attachmentUrls, m.images]) {
    if (Array.isArray(arr)) {
      for (const u of arr) {
        if (typeof u === "string" && u && !seen.has(u)) {
          seen.add(u);
          list.push({ url: u, name: "Hình ảnh", mediaType: isImageUrl(u) ? "image" : "file" });
        }
      }
    }
  }

  return list;
}

export function formatChatFileSize(size?: number): string {
  if (!size || size <= 0) return "";
  if (size < 1024) return `${size} B`;
  if (size < 1024 * 1024) return `${(size / 1024).toFixed(1)} KB`;
  return `${(size / (1024 * 1024)).toFixed(1)} MB`;
}

export function formatMessageTime(m: ChatMessage): string {
  if (m.time) return m.time;
  if (!m.createdAt) return "";
  const d = new Date(m.createdAt);
  if (Number.isNaN(d.getTime())) return "";
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

export function formatDateDividerLabel(iso?: string): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const msgDay = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
  const diffDays = Math.round((today - msgDay) / 86400000);
  if (diffDays === 0) return "Hôm nay";
  if (diffDays === 1) return "Hôm qua";
  return `${String(d.getDate()).padStart(2, "0")}/${String(d.getMonth() + 1).padStart(2, "0")}/${d.getFullYear()}`;
}

export function getDateKey(iso?: string): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;
}

