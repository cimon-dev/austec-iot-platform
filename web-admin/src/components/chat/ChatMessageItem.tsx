"use client";

import React, { useState } from "react";
import {
  Reply,
  Pin,
  PinOff,
  Forward,
  Copy,
  Undo2,
  SmilePlus,
  Cpu,
  FileText,
  Film,
  Download,
  Ban,
  CheckCheck,
  Flag,
} from "lucide-react";
import { toast } from "sonner";
import {
  ChatAttachment,
  ChatMessage,
  QUICK_REACTION_EMOJIS,
  extractMessageAttachments,
  findChatStickerById,
  formatChatFileSize,
  formatMessageTime,
  resolveChatMediaUrl,
} from "./chat-types";
import { ChatUserAvatar } from "./ChatAvatar";

function getFileBadge(att: ChatAttachment): { bg: string; label: string } {
  if (att.mediaType === "video") return { bg: "bg-violet-500", label: "VID" };
  const name = att.filename || att.name || "";
  const ext = name.includes(".") ? name.split(".").pop()!.toUpperCase() : "FILE";
  if (ext === "PDF") return { bg: "bg-rose-500", label: "PDF" };
  if (ext === "DOC" || ext === "DOCX") return { bg: "bg-blue-600", label: "DOC" };
  if (ext === "XLS" || ext === "XLSX" || ext === "CSV") return { bg: "bg-emerald-600", label: "XLS" };
  if (ext === "PPT" || ext === "PPTX") return { bg: "bg-orange-500", label: "PPT" };
  if (ext === "ZIP" || ext === "RAR") return { bg: "bg-purple-600", label: "ZIP" };
  return { bg: "bg-sky-600", label: ext.slice(0, 4) };
}

export function ChatMessageItem({
  message,
  isMe,
  currentUserId,
  showAvatar = true,
  showSenderName = true,
  isFirstInGroup = true,
  isLastInGroup = true,
  isHighlighted = false,
  canRecall = false,
  onReply,
  onReact,
  onTogglePin,
  onForward,
  onRecall,
  onReport,
  onJumpToMessage,
  onImageClick,
  onDeviceClick,
}: {
  message: ChatMessage;
  isMe: boolean;
  currentUserId?: string;
  showAvatar?: boolean;
  showSenderName?: boolean;
  isFirstInGroup?: boolean;
  isLastInGroup?: boolean;
  isHighlighted?: boolean;
  canRecall?: boolean;
  onReply?: (m: ChatMessage) => void;
  onReact?: (m: ChatMessage, emoji: string) => void;
  onTogglePin?: (m: ChatMessage) => void;
  onForward?: (m: ChatMessage) => void;
  onRecall?: (m: ChatMessage) => void;
  onReport?: (m: ChatMessage) => void;
  onJumpToMessage?: (messageId: number) => void;
  onImageClick?: (url: string) => void;
  onDeviceClick?: (device: any) => void;
}) {
  const [showReactBar, setShowReactBar] = useState(false);
  const [showManualTime, setShowManualTime] = useState(false);

  const msgType = String(message.messageType || "TEXT").toUpperCase();
  if (msgType === "SYSTEM") {
    return (
      <div className="my-2 flex justify-center">
        <span className="px-3 py-1 rounded-full text-[11px] bg-slate-200/80 dark:bg-white/[0.08] text-slate-600 dark:text-slate-300">
          {message.content || message.text || message.message}
        </span>
      </div>
    );
  }

  const isRecalled = Boolean(message.isRecalled);
  const content = isRecalled ? "" : (message.content ?? message.text ?? message.message ?? "");
  const attachments = extractMessageAttachments(message);
  const imageAtts = attachments.filter((a) => a.mediaType === "image");
  const otherAtts = attachments.filter((a) => a.mediaType !== "image");
  const stickerId = message.metadata?.stickerId;
  const isSticker = !isRecalled && (msgType === "STICKER" || Boolean(stickerId));
  const sticker = isSticker ? findChatStickerById(stickerId) : null;
  const attachedDevice = !isRecalled
    ? message.selectedDevice ||
      message.metadata?.selectedDevice ||
      (message.metadata?.hardwareId ? message.metadata : null)
    : null;
  const numericId = typeof message.id === "number" ? message.id : Number(message.id);
  const hasRealId = Number.isFinite(numericId) && numericId > 0;
  const reactionEntries = Object.entries(message.reactions || {}).filter(
    ([, users]) => Array.isArray(users) && users.length > 0
  );
  const timeStr = formatMessageTime(message);
  const senderName = message.senderName || (isMe ? "Bạn" : "Thành viên");
  const isCskhSender =
    String(message.senderRole || "").toUpperCase() === "CSKH" ||
    String(message.sender || "").toUpperCase() === "CSKH";

  return (
    <div
      id={hasRealId ? `chat-msg-${numericId}` : undefined}
      onMouseLeave={() => setShowReactBar(false)}
      className={`group relative flex items-end gap-2 px-2 py-0.5 rounded-xl transition-colors duration-300 ${
        isMe ? "justify-end" : "justify-start"
      } ${isHighlighted ? "bg-[#0068FF]/15" : ""} ${reactionEntries.length > 0 ? "mb-3.5" : ""}`}
    >
      {/* Left Avatar for received messages */}
      {!isMe && (
        <div className="w-7 shrink-0">
          {showAvatar ? (
            <ChatUserAvatar
              name={senderName}
              avatarUrl={message.senderAvatar}
              size={28}
              isCskh={isCskhSender}
            />
          ) : null}
        </div>
      )}

      {/* Hover Action Bar (Left of bubble when isMe) */}
      {isMe && !isRecalled && (
        <div className="relative opacity-0 group-hover:opacity-100 focus-within:opacity-100 transition-opacity flex items-center gap-0.5 self-center shrink-0">
          {renderActionButtons()}
        </div>
      )}

      {/* Bubble Column */}
      <div className={`flex flex-col max-w-[74%] ${isMe ? "items-end" : "items-start"}`}>
        {!isMe && showSenderName && (
          <span className="text-[11px] font-semibold text-slate-500 dark:text-slate-400 ml-1 mb-0.5">
            {senderName}
          </span>
        )}

        <div className="relative">
          {isRecalled ? (
            <div className="px-3 py-2 rounded-2xl border border-slate-200 dark:border-slate-700 bg-slate-100/80 dark:bg-white/[0.04] text-slate-400 dark:text-slate-500 text-xs italic flex items-center gap-1.5">
              <Ban className="w-3.5 h-3.5 shrink-0" />
              <span>Tin nhắn đã được thu hồi</span>
            </div>
          ) : isSticker ? (
            <div className={`flex flex-col ${isMe ? "items-end" : "items-start"}`}>
              {message.replySnapshot && renderReplyQuote(false)}
              {sticker ? (
                <img
                  src={sticker.src}
                  alt={sticker.label}
                  className="w-[124px] h-[124px] object-contain drop-shadow-xs select-none"
                />
              ) : (
                <div className="w-24 h-24 rounded-2xl bg-slate-100 dark:bg-slate-800 flex items-center justify-center text-4xl">
                  ✨
                </div>
              )}
              <div className="mt-1 px-2 py-0.5 rounded-full bg-black/[0.06] dark:bg-white/[0.08] text-[10px] text-slate-500 dark:text-slate-300 flex items-center gap-1">
                {message.isPinned && <Pin className="w-2.5 h-2.5 text-amber-500" />}
                <span>{timeStr}</span>
                {isMe && <CheckCheck className="w-3 h-3 text-[#0068FF]" />}
              </div>
            </div>
          ) : (
            <div
              onClick={() => {
                if (!isLastInGroup) setShowManualTime((v) => !v);
              }}
              onDoubleClick={() => {
                if (hasRealId && onReact) onReact(message, "❤️");
              }}
              className={`text-[13px] leading-relaxed shadow-xs transition-all select-text ${
                imageAtts.length > 0 && !content && !message.replySnapshot && !attachedDevice
                  ? "p-1.5"
                  : "px-3.5 py-2"
              } ${
                isMe
                  ? `bg-gradient-to-br from-[#0084FF] to-[#0068FF] text-white rounded-l-[18px] ${
                      isFirstInGroup ? "rounded-tr-[18px]" : "rounded-tr-[6px]"
                    } ${isLastInGroup ? (isFirstInGroup ? "rounded-br-[6px]" : "rounded-br-[18px]") : "rounded-br-[6px]"}`
                  : `bg-white dark:bg-[#1E2738] text-slate-900 dark:text-slate-100 rounded-r-[18px] ${
                      isFirstInGroup ? "rounded-tl-[18px]" : "rounded-tl-[6px]"
                    } ${isLastInGroup ? (isFirstInGroup ? "rounded-bl-[6px]" : "rounded-bl-[18px]") : "rounded-bl-[6px]"}`
              }`}
            >
              {/* Forwarded indicator */}
              {message.forwardedFrom && (
                <div
                  className={`flex items-center gap-1 text-[10.5px] italic mb-1 ${
                    isMe ? "text-white/75" : "text-[#0068FF]"
                  }`}
                >
                  <Forward className="w-3 h-3" />
                  <span>Đã chuyển tiếp</span>
                </div>
              )}

              {/* Quoted Reply */}
              {message.replySnapshot && renderReplyQuote(isMe)}

              {/* Multi-Image Grid */}
              {imageAtts.length > 0 && (
                <div
                  className={`grid gap-1.5 ${
                    imageAtts.length === 1 ? "grid-cols-1" : "grid-cols-2"
                  } ${content || otherAtts.length > 0 ? "mb-2" : ""}`}
                >
                  {imageAtts.map((att, idx) => {
                    const fullUrl = resolveChatMediaUrl(att.url);
                    return (
                      <button
                        key={idx}
                        type="button"
                        onClick={() => onImageClick?.(fullUrl)}
                        className="block rounded-xl overflow-hidden border border-black/10 dark:border-white/10 cursor-pointer hover:opacity-95 transition-opacity"
                      >
                        <img
                          src={fullUrl}
                          alt={att.name || "Hình ảnh"}
                          className={
                            imageAtts.length === 1
                              ? "max-w-[260px] max-h-[240px] object-cover"
                              : "w-[126px] h-[116px] object-cover"
                          }
                        />
                      </button>
                    );
                  })}
                </div>
              )}

              {/* Device Card */}
              {attachedDevice && (
                <div
                  onClick={() => onDeviceClick?.(attachedDevice)}
                  className={`mb-2 p-2.5 rounded-xl border text-xs flex items-center gap-2.5 ${
                    onDeviceClick ? "cursor-pointer" : ""
                  } ${
                    isMe
                      ? "bg-white/15 border-white/25 text-white hover:bg-white/20"
                      : "bg-slate-50 dark:bg-[#141B29] border-slate-200 dark:border-white/10 hover:border-[#0068FF]/50"
                  }`}
                >
                  <div
                    className={`w-8 h-8 rounded-lg flex items-center justify-center shrink-0 ${
                      isMe ? "bg-white/20 text-white" : "bg-[#0068FF]/12 text-[#0068FF]"
                    }`}
                  >
                    <Cpu className="w-4 h-4" />
                  </div>
                  <div className="min-w-0 flex-1">
                    <div className="font-bold text-[12px] truncate">
                      {attachedDevice.deviceName || attachedDevice.name || attachedDevice.modelName || "Thiết bị Austec"}
                    </div>
                    <div className="text-[10.5px] opacity-80 truncate font-mono">
                      {attachedDevice.hardwareId || ""}
                      {attachedDevice.isOnline !== undefined
                        ? ` · ${attachedDevice.isOnline ? "Trực tuyến" : "Ngoại tuyến"}`
                        : ""}
                    </div>
                  </div>
                </div>
              )}

              {/* Text Content */}
              {content && (
                <div className="whitespace-pre-wrap break-words">{content}</div>
              )}

              {/* File & Video Attachments */}
              {otherAtts.length > 0 && (
                <div className={`space-y-1.5 ${content ? "mt-2" : ""}`}>
                  {otherAtts.map((att, idx) => {
                    const fullUrl = resolveChatMediaUrl(att.url);
                    const badge = getFileBadge(att);
                    return (
                      <a
                        key={idx}
                        href={fullUrl}
                        target="_blank"
                        rel="noreferrer"
                        className={`flex items-center gap-2.5 px-2.5 py-2 rounded-xl border transition-colors ${
                          isMe
                            ? "bg-white/15 border-white/20 text-white hover:bg-white/22"
                            : "bg-slate-50 dark:bg-[#141B29] border-slate-200 dark:border-white/10 hover:border-[#0068FF]/40"
                        }`}
                      >
                        <div
                          className={`w-8 h-8 rounded-lg ${badge.bg} text-white text-[9.5px] font-bold flex items-center justify-center shrink-0`}
                        >
                          {att.mediaType === "video" ? <Film className="w-4 h-4" /> : badge.label}
                        </div>
                        <div className="min-w-0 flex-1">
                          <div className="text-[12px] font-semibold truncate">
                            {att.filename || att.name || "Tệp đính kèm"}
                          </div>
                          <div className={`text-[10px] ${isMe ? "text-white/75" : "text-slate-400"}`}>
                            {formatChatFileSize(att.size) || badge.label}
                          </div>
                        </div>
                        <Download className="w-3.5 h-3.5 shrink-0 opacity-75" />
                      </a>
                    );
                  })}
                </div>
              )}

              {/* Timestamp + Pin + Read check (shown on last message of cluster or when clicked) */}
              {(isLastInGroup || message.isPinned || showManualTime) && (
                <div
                  className={`mt-1 flex items-center gap-1 text-[10px] ${
                    isMe ? "text-white/75 justify-end" : "text-slate-400 justify-start"
                  }`}
                >
                  {message.isPinned && (
                    <Pin className={`w-2.5 h-2.5 ${isMe ? "text-amber-300" : "text-amber-500"}`} />
                  )}
                  <span>{timeStr}</span>
                  {isMe && <CheckCheck className="w-3 h-3" />}
                </div>
              )}
            </div>
          )}

          {/* Reaction Pills */}
          {reactionEntries.length > 0 && !isRecalled && (
            <div
              className={`absolute -bottom-3.5 ${
                isMe ? "right-2" : "left-2"
              } flex items-center gap-1 px-1.5 py-0.5 rounded-full bg-white dark:bg-[#222B3C] border border-slate-200 dark:border-slate-700 shadow-sm z-10`}
            >
              {reactionEntries.map(([emoji, users]) => {
                const reacted = currentUserId ? users.includes(currentUserId) : false;
                return (
                  <button
                    key={emoji}
                    type="button"
                    onClick={() => onReact?.(message, emoji)}
                    className={`flex items-center gap-0.5 text-[12px] leading-none px-0.5 rounded hover:scale-115 transition-transform cursor-pointer ${
                      reacted ? "text-[#0068FF] font-bold" : "text-slate-600 dark:text-slate-300"
                    }`}
                  >
                    <span>{emoji}</span>
                    {users.length > 1 && <span className="text-[10px]">{users.length}</span>}
                  </button>
                );
              })}
            </div>
          )}
        </div>
      </div>

      {/* Hover Action Bar (Right of bubble when !isMe) */}
      {!isMe && !isRecalled && (
        <div className="relative opacity-0 group-hover:opacity-100 focus-within:opacity-100 transition-opacity flex items-center gap-0.5 self-center shrink-0">
          {renderActionButtons()}
        </div>
      )}
    </div>
  );

  function renderReplyQuote(onBlueBubble: boolean) {
    const snap = message.replySnapshot!;
    const thumb = resolveChatMediaUrl(snap.attachmentUrl);
    const stk = findChatStickerById(snap.stickerId);
    return (
      <button
        type="button"
        onClick={() => snap.id > 0 && onJumpToMessage?.(snap.id)}
        className={`w-full text-left mb-1.5 pl-2.5 pr-2 py-1.5 rounded-lg border-l-[3px] flex items-center gap-2 cursor-pointer transition-opacity hover:opacity-90 ${
          onBlueBubble
            ? "bg-white/15 border-white text-white"
            : "bg-slate-100 dark:bg-white/[0.07] border-[#0068FF] text-slate-700 dark:text-slate-200"
        }`}
      >
        {thumb && (
          <img src={thumb} alt="" className="w-7 h-7 rounded object-cover shrink-0" />
        )}
        {!thumb && stk && (
          <img src={stk.src} alt="" className="w-7 h-7 object-contain shrink-0" />
        )}
        <div className="min-w-0 flex-1">
          <div className={`text-[10.5px] font-bold truncate ${onBlueBubble ? "text-white" : "text-[#0068FF]"}`}>
            {snap.senderName}
          </div>
          <div className="text-[11px] truncate opacity-85">
            {snap.content || "[Đính kèm]"}
          </div>
        </div>
      </button>
    );
  }

  function renderActionButtons() {
    const btnCls =
      "w-6 h-6 rounded-full hover:bg-slate-200/80 dark:hover:bg-white/10 text-slate-400 hover:text-slate-700 dark:hover:text-white flex items-center justify-center transition-colors cursor-pointer";
    return (
      <>
        {hasRealId && onReact && (
          <div className="relative">
            <button
              type="button"
              title="Thả cảm xúc"
              onClick={() => setShowReactBar((v) => !v)}
              className={btnCls}
            >
              <SmilePlus className="w-3.5 h-3.5" />
            </button>
            {showReactBar && (
              <div
                className={`absolute bottom-full mb-1 ${
                  isMe ? "right-0" : "left-0"
                } z-30 flex items-center gap-0.5 px-2 py-1 rounded-full bg-white dark:bg-[#1E2738] border border-slate-200 dark:border-slate-700 shadow-lg`}
              >
                {QUICK_REACTION_EMOJIS.map((em) => (
                  <button
                    key={em}
                    type="button"
                    onClick={() => {
                      setShowReactBar(false);
                      onReact(message, em);
                    }}
                    className="w-7 h-7 rounded-full hover:bg-slate-100 dark:hover:bg-white/10 hover:scale-125 transition-transform text-base flex items-center justify-center cursor-pointer"
                  >
                    {em}
                  </button>
                ))}
              </div>
            )}
          </div>
        )}
        {onReply && (
          <button type="button" title="Trả lời" onClick={() => onReply(message)} className={btnCls}>
            <Reply className="w-3.5 h-3.5" />
          </button>
        )}
        {hasRealId && onTogglePin && (
          <button
            type="button"
            title={message.isPinned ? "Bỏ ghim" : "Ghim tin nhắn"}
            onClick={() => onTogglePin(message)}
            className={btnCls}
          >
            {message.isPinned ? <PinOff className="w-3.5 h-3.5 text-amber-500" /> : <Pin className="w-3.5 h-3.5" />}
          </button>
        )}
        {hasRealId && onForward && (
          <button type="button" title="Chuyển tiếp" onClick={() => onForward(message)} className={btnCls}>
            <Forward className="w-3.5 h-3.5" />
          </button>
        )}
        {content && !isSticker && (
          <button
            type="button"
            title="Sao chép"
            onClick={() => {
              navigator.clipboard?.writeText(content);
              toast.success("Đã sao chép tin nhắn");
            }}
            className={btnCls}
          >
            <Copy className="w-3.5 h-3.5" />
          </button>
        )}
        {hasRealId && canRecall && onRecall && (
          <button
            type="button"
            title="Thu hồi tin nhắn"
            onClick={() => onRecall(message)}
            className="w-6 h-6 rounded-full hover:bg-rose-500/15 text-slate-400 hover:text-rose-500 flex items-center justify-center transition-colors cursor-pointer"
          >
            <Undo2 className="w-3.5 h-3.5" />
          </button>
        )}
        {hasRealId && !isMe && onReport && (
          <button
            type="button"
            title="Báo cáo vi phạm"
            onClick={() => onReport(message)}
            className="w-6 h-6 rounded-full hover:bg-rose-500/15 text-slate-400 hover:text-rose-500 flex items-center justify-center transition-colors cursor-pointer"
          >
            <Flag className="w-3.5 h-3.5" />
          </button>
        )}
      </>
    );
  }
}

