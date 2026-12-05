"use client";

import React, { useRef, useEffect, useState, useMemo } from "react";
import { Box, Headphones, Pin, Search, X } from "lucide-react";
import { Ticket, TicketMessage } from "../../types";
import {
  ChatAttachment,
  ChatMessage,
  ChatStickerItem,
  extractMessageAttachments,
  formatDateDividerLabel,
  formatMessageTime,
  getDateKey,
  resolveChatMediaUrl,
} from "@/components/chat/chat-types";
import { ChatUserAvatar } from "@/components/chat/ChatAvatar";
import { ChatMessageItem } from "@/components/chat/ChatMessageItem";
import { ChatComposer } from "@/components/chat/ChatComposer";
import { ChatMediaLightbox, LightboxImageItem } from "@/components/chat/ChatMediaLightbox";

interface ChatConversationAreaProps {
  currentTicket: Ticket | null;
  currentStaffId?: string;
  onSelectProductInfo: (prod: any) => void;
  replyText: string;
  onReplyTextChange: (text: string) => void;
  onSendReply: (payload: {
    text: string;
    attachments: ChatAttachment[];
    replyToId?: number | null;
    replySnapshot?: any;
  }) => Promise<void> | void;
  onSendSticker: (sticker: ChatStickerItem, replyToId?: number | null) => Promise<void> | void;
  onUploadFile: (file: File) => Promise<ChatAttachment | null>;
  onReactMessage: (msg: TicketMessage, emoji: string) => Promise<void> | void;
  onTogglePinMessage: (msg: TicketMessage) => Promise<void> | void;
  onRecallMessage: (msg: TicketMessage) => Promise<void> | void;
  onForwardMessage?: (msg: TicketMessage) => void;
}

export const ChatConversationArea: React.FC<ChatConversationAreaProps> = ({
  currentTicket,
  currentStaffId,
  onSelectProductInfo,
  replyText,
  onReplyTextChange,
  onSendReply,
  onSendSticker,
  onUploadFile,
  onReactMessage,
  onTogglePinMessage,
  onRecallMessage,
  onForwardMessage,
}) => {
  const messagesEndRef = useRef<HTMLDivElement | null>(null);
  const [replyingTo, setReplyingTo] = useState<ChatMessage | null>(null);
  const [highlightedId, setHighlightedId] = useState<number | null>(null);
  const [showPinnedList, setShowPinnedList] = useState(false);
  const [showSearch, setShowSearch] = useState(false);
  const [searchQuery, setSearchQuery] = useState("");
  const [lightbox, setLightbox] = useState<{ open: boolean; index: number }>({
    open: false,
    index: 0,
  });

  useEffect(() => {
    setReplyingTo(null);
    setShowPinnedList(false);
    setShowSearch(false);
    setSearchQuery("");
  }, [currentTicket?.id]);

  useEffect(() => {
    messagesEndRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [currentTicket?.messages?.length, currentTicket?.id]);

  const messages = currentTicket?.messages || [];

  const pinnedMessages = useMemo(
    () => messages.filter((m) => m.isPinned && !m.isRecalled).reverse(),
    [messages]
  );

  const galleryImages: LightboxImageItem[] = useMemo(() => {
    const list: LightboxImageItem[] = [];
    for (const m of messages) {
      if (m.isRecalled) continue;
      for (const att of extractMessageAttachments(m as ChatMessage)) {
        if (att.mediaType === "image") {
          list.push({
            url: resolveChatMediaUrl(att.url),
            name: att.filename || att.name,
            senderName: m.senderName || (m.sender === "CSKH" ? "CSKH Austec" : currentTicket?.customerName),
            time: formatMessageTime(m as ChatMessage),
          });
        }
      }
    }
    return list;
  }, [messages, currentTicket?.customerName]);

  const matchedSearch = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return [];
    return messages
      .filter((m) => !m.isRecalled && (m.text || m.content || m.message || "").toLowerCase().includes(q))
      .reverse();
  }, [messages, searchQuery]);

  const jumpToMessage = (msgId: number) => {
    const el = document.getElementById(`chat-msg-${msgId}`);
    if (el) el.scrollIntoView({ behavior: "smooth", block: "center" });
    setHighlightedId(msgId);
    setTimeout(() => setHighlightedId((curr) => (curr === msgId ? null : curr)), 1800);
  };

  if (!currentTicket) {
    return (
      <div className="flex-1 flex flex-col items-center justify-center p-8 text-center bg-slate-50/50 dark:bg-slate-900/50 rounded-xl border border-slate-200 dark:border-slate-800">
        <div className="w-14 h-14 rounded-2xl bg-[#0068FF]/10 text-[#0068FF] flex items-center justify-center mb-3">
          <Headphones className="w-7 h-7" />
        </div>
        <h3 className="text-sm font-bold text-slate-900 dark:text-white mb-1">
          Chưa Có Cuộc Trò Chuyện Nào Được Chọn
        </h3>
        <p className="text-xs text-slate-500 dark:text-slate-400 max-w-md leading-relaxed">
          Chọn một khách hàng ở cột bên trái để xem lịch sử trò chuyện và hỗ trợ trực tuyến theo thời gian thực.
        </p>
      </div>
    );
  }

  return (
    <div className="flex-1 flex flex-col h-full bg-white dark:bg-slate-900 rounded-xl border border-slate-200 dark:border-slate-800 shadow-xs overflow-hidden">
      {/* Chat Header */}
      <div className="px-3.5 py-2.5 border-b border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 flex items-center justify-between gap-2 shrink-0">
        <div className="flex items-center gap-2.5 min-w-0">
          <ChatUserAvatar
            name={currentTicket.customerName || "Khách hàng"}
            avatarUrl={currentTicket.customerAvatar}
            size={38}
          />
          <div className="min-w-0">
            <div className="font-bold text-slate-900 dark:text-white text-[13.5px] flex items-center gap-2">
              <span className="truncate">{currentTicket.customerName}</span>
              <span className="font-mono text-[11px] text-[#0068FF] font-semibold shrink-0">
                {currentTicket.customerPhone}
              </span>
            </div>
            <div className="text-[11px] text-slate-500 dark:text-slate-400 flex items-center gap-1.5 truncate">
              <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0" />
              <span className="text-emerald-600 dark:text-emerald-400 font-medium">Trực tuyến</span>
              {currentTicket.deviceName && (
                <>
                  <span>·</span>
                  <span className="truncate">{currentTicket.deviceName}</span>
                </>
              )}
            </div>
          </div>
        </div>

        <div className="flex items-center gap-1.5 shrink-0">
          <button
            type="button"
            onClick={() => setShowSearch((v) => !v)}
            title="Tìm tin nhắn"
            className={`w-8 h-8 rounded-lg flex items-center justify-center cursor-pointer transition-colors ${
              showSearch
                ? "bg-[#0068FF]/15 text-[#0068FF]"
                : "text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"
            }`}
          >
            <Search className="w-4 h-4" />
          </button>
          {currentTicket.selectedDevice && (
            <button
              type="button"
              onClick={() => onSelectProductInfo(currentTicket.selectedDevice)}
              className="px-2.5 py-1.5 rounded-lg text-[11px] font-semibold bg-[#0068FF]/10 text-[#0068FF] hover:bg-[#0068FF]/20 flex items-center gap-1 cursor-pointer"
            >
              <Box className="w-3.5 h-3.5" />
              <span>Thiết bị</span>
            </button>
          )}
        </div>
      </div>

      {/* Inline Search */}
      {showSearch && (
        <div className="px-3.5 py-2 border-b border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/60 space-y-1.5 shrink-0">
          <div className="flex items-center gap-2">
            <Search className="w-3.5 h-3.5 text-slate-400 shrink-0" />
            <input
              type="text"
              autoFocus
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Tìm tin nhắn trong hội thoại..."
              className="flex-1 bg-transparent text-xs focus:outline-none"
            />
            <button
              type="button"
              onClick={() => {
                setShowSearch(false);
                setSearchQuery("");
              }}
              className="p-0.5 text-slate-400 hover:text-slate-600 cursor-pointer"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          </div>
          {searchQuery.trim() && (
            <div className="max-h-32 overflow-y-auto divide-y divide-slate-200/70 dark:divide-slate-700/70">
              {matchedSearch.length === 0 ? (
                <div className="text-[11px] text-slate-400 py-1">Không tìm thấy kết quả.</div>
              ) : (
                matchedSearch.slice(0, 8).map((m, i) => (
                  <button
                    key={String(m.id || i)}
                    type="button"
                    onClick={() => jumpToMessage(Number(m.id))}
                    className="w-full py-1 text-left hover:bg-[#0068FF]/10 px-2 rounded text-xs flex justify-between gap-2 cursor-pointer"
                  >
                    <span className="truncate">{m.text || m.content || m.message}</span>
                    <span className="text-[10px] text-slate-400 shrink-0">{m.time}</span>
                  </button>
                ))
              )}
            </div>
          )}
        </div>
      )}

      {/* Pinned Messages Banner */}
      {pinnedMessages.length > 0 && (
        <div className="px-3.5 py-2 border-b border-slate-200 dark:border-slate-800 bg-amber-50/80 dark:bg-amber-500/[0.08] shrink-0">
          <div className="flex items-center justify-between gap-2">
            <button
              type="button"
              onClick={() => jumpToMessage(Number(pinnedMessages[0].id))}
              className="flex items-center gap-2 min-w-0 flex-1 text-left cursor-pointer"
            >
              <Pin className="w-3.5 h-3.5 text-amber-500 shrink-0" />
              <div className="min-w-0">
                <div className="text-[10.5px] font-bold text-amber-600 dark:text-amber-400">
                  Tin nhắn đã ghim · {pinnedMessages[0].senderName || (pinnedMessages[0].sender === "CSKH" ? "CSKH" : currentTicket.customerName)}
                </div>
                <div className="text-xs text-slate-700 dark:text-slate-200 truncate">
                  {pinnedMessages[0].messageType === "STICKER"
                    ? "[Sticker]"
                    : pinnedMessages[0].text || pinnedMessages[0].content || "[Đính kèm]"}
                </div>
              </div>
            </button>
            {pinnedMessages.length > 1 && (
              <button
                type="button"
                onClick={() => setShowPinnedList((v) => !v)}
                className="px-2 py-0.5 rounded-full bg-amber-500/15 text-amber-600 dark:text-amber-400 text-[10.5px] font-bold cursor-pointer shrink-0"
              >
                +{pinnedMessages.length - 1} ghim
              </button>
            )}
          </div>
          {showPinnedList && pinnedMessages.length > 1 && (
            <div className="mt-1.5 pt-1.5 border-t border-amber-500/20 space-y-1 max-h-32 overflow-y-auto">
              {pinnedMessages.slice(1).map((pm, idx) => (
                <button
                  key={String(pm.id || idx)}
                  type="button"
                  onClick={() => jumpToMessage(Number(pm.id))}
                  className="w-full text-left px-2 py-1 rounded hover:bg-amber-500/10 text-xs flex justify-between gap-2 cursor-pointer"
                >
                  <span className="truncate">{pm.text || pm.content || "[Đính kèm]"}</span>
                  <span className="text-[10px] text-slate-400 shrink-0">{pm.time}</span>
                </button>
              ))}
            </div>
          )}
        </div>
      )}

      {/* Messages Stream */}
      <div className="flex-1 overflow-y-auto px-3.5 py-3 space-y-0.5 bg-[#E8EFF7] dark:bg-[#0B111C]">
        {messages.map((m, idx) => {
          const prev = idx > 0 ? messages[idx - 1] : null;
          const next = idx < messages.length - 1 ? messages[idx + 1] : null;
          const isMe = m.sender === "CSKH" || m.senderRole === "CSKH" || m.senderRole === "ADMIN";
          const curKey = getDateKey(m.createdAt);
          const showDate = !prev || (curKey && getDateKey(prev.createdAt) !== curKey);
          const prevIsMe = prev ? (prev.sender === "CSKH" || prev.senderRole === "CSKH" || prev.senderRole === "ADMIN") : null;
          const nextIsMe = next ? (next.sender === "CSKH" || next.senderRole === "CSKH" || next.senderRole === "ADMIN") : null;
          const sameAsPrev = !showDate && prevIsMe === isMe && prev?.messageType !== "SYSTEM";
          const sameAsNext = Boolean(next) && nextIsMe === isMe && next?.messageType !== "SYSTEM" && getDateKey(next?.createdAt) === curKey;
          const numId = Number(m.id);

          const normalizedMsg: ChatMessage = {
            ...m,
            id: m.id ?? m.clientTempId ?? idx,
            replySnapshot: (m.replySnapshot as any) ?? null,
            senderName: m.senderName || (isMe ? "Kỹ thuật viên Austec" : currentTicket.customerName),
            senderAvatar: isMe ? m.senderAvatar : (m.senderAvatar || currentTicket.customerAvatar),
          };

          return (
            <React.Fragment key={String(m.id || m.clientTempId || idx)}>
              {showDate && m.createdAt && (
                <div className="my-2.5 flex justify-center">
                  <span className="px-3 py-0.5 rounded-full text-[10.5px] font-semibold bg-[#DCE6F2] dark:bg-white/[0.08] text-slate-600 dark:text-slate-300">
                    {formatDateDividerLabel(m.createdAt)}
                  </span>
                </div>
              )}
              <ChatMessageItem
                message={normalizedMsg}
                isMe={isMe}
                currentUserId={currentStaffId}
                showAvatar={!sameAsNext}
                showSenderName={!sameAsPrev && !isMe}
                isFirstInGroup={!sameAsPrev}
                isLastInGroup={!sameAsNext}
                isHighlighted={Number.isFinite(numId) && highlightedId === numId}
                canRecall={true}
                onReply={(msg) => setReplyingTo(msg)}
                onReact={(_, emoji) => onReactMessage(m, emoji)}
                onTogglePin={() => onTogglePinMessage(m)}
                onForward={onForwardMessage ? () => onForwardMessage(m) : undefined}
                onRecall={() => onRecallMessage(m)}
                onJumpToMessage={jumpToMessage}
                onDeviceClick={(dev) => onSelectProductInfo(dev)}
                onImageClick={(fullUrl) => {
                  const gIdx = galleryImages.findIndex((i) => i.url === fullUrl);
                  setLightbox({ open: true, index: gIdx >= 0 ? gIdx : 0 });
                }}
              />
            </React.Fragment>
          );
        })}
        <div ref={messagesEndRef} />
      </div>

      {/* Rich Composer with Pre-send Image Preview, Paste, Emoji & Stickers */}
      <ChatComposer
        value={replyText}
        onChange={onReplyTextChange}
        placeholder="Nhập phản hồi cho khách hàng..."
        replyingTo={replyingTo}
        onCancelReply={() => setReplyingTo(null)}
        onUploadFile={onUploadFile}
        onSend={async ({ text, attachments }) => {
          const replyId =
            replyingTo && Number.isFinite(Number(replyingTo.id)) ? Number(replyingTo.id) : null;
          const replySnap =
            replyingTo && replyId
              ? {
                  id: replyId,
                  senderName: replyingTo.senderName || "Khách hàng",
                  content: replyingTo.content || replyingTo.text || "[Đính kèm]",
                  messageType: replyingTo.messageType,
                  stickerId: replyingTo.metadata?.stickerId,
                }
              : null;
          setReplyingTo(null);
          await onSendReply({
            text,
            attachments,
            replyToId: replyId,
            replySnapshot: replySnap,
          });
        }}
        onSendSticker={async (stk) => {
          const replyId =
            replyingTo && Number.isFinite(Number(replyingTo.id)) ? Number(replyingTo.id) : null;
          setReplyingTo(null);
          await onSendSticker(stk, replyId);
        }}
      />

      {lightbox.open && (
        <ChatMediaLightbox
          images={galleryImages}
          initialIndex={lightbox.index}
          onClose={() => setLightbox({ open: false, index: 0 })}
        />
      )}
    </div>
  );
};
