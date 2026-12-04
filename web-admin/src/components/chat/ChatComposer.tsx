"use client";

import React, { useState, useRef } from "react";
import {
  Send,
  Image as ImageIcon,
  Paperclip,
  Smile,
  X,
  Plus,
  Loader2,
  Cpu,
  FileText,
  Film,
  Reply,
} from "lucide-react";
import { toast } from "sonner";
import { ChatAttachment, ChatMessage, ChatStickerItem, findChatStickerById, resolveChatMediaUrl } from "./chat-types";
import { EmojiStickerPopover } from "./EmojiStickerPopover";

export interface PendingUploadItem {
  localId: string;
  filename: string;
  previewUrl?: string;
  isImage: boolean;
  isUploading: boolean;
  failed?: boolean;
  uploaded?: ChatAttachment;
}

export function ChatComposer({
  value,
  onChange,
  onSend,
  onSendSticker,
  onUploadFile,
  replyingTo,
  onCancelReply,
  pendingDeviceBanner,
  onOpenDevicePicker,
  placeholder = "Nhập tin nhắn...",
  disabled = false,
}: {
  value: string;
  onChange: (val: string) => void;
  onSend: (payload: { text: string; attachments: ChatAttachment[] }) => Promise<void> | void;
  onSendSticker: (sticker: ChatStickerItem) => Promise<void> | void;
  onUploadFile: (file: File) => Promise<ChatAttachment | null>;
  replyingTo?: ChatMessage | null;
  onCancelReply?: () => void;
  pendingDeviceBanner?: React.ReactNode;
  onOpenDevicePicker?: () => void;
  placeholder?: string;
  disabled?: boolean;
}) {
  const [pending, setPending] = useState<PendingUploadItem[]>([]);
  const [showEmojiPicker, setShowEmojiPicker] = useState(false);
  const [sending, setSending] = useState(false);
  const imageInputRef = useRef<HTMLInputElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const textareaRef = useRef<HTMLTextAreaElement>(null);

  const enqueueFiles = async (fileList: FileList | File[]) => {
    const files = Array.from(fileList);
    if (files.length === 0) return;

    const newItems: PendingUploadItem[] = files.map((file, idx) => {
      const isImage = file.type.startsWith("image/");
      return {
        localId: `up-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 6)}`,
        filename: file.name || `photo_${Date.now()}.jpg`,
        previewUrl: isImage ? URL.createObjectURL(file) : undefined,
        isImage,
        isUploading: true,
      };
    });

    setPending((prev) => [...prev, ...newItems]);

    for (let i = 0; i < files.length; i++) {
      const file = files[i];
      const item = newItems[i];
      try {
        const uploaded = await onUploadFile(file);
        setPending((prev) =>
          prev.map((p) =>
            p.localId === item.localId
              ? { ...p, isUploading: false, uploaded: uploaded || undefined, failed: !uploaded }
              : p
          )
        );
        if (!uploaded) {
          toast.error(`Không thể tải "${file.name}". Vui lòng thử lại.`);
        }
      } catch {
        setPending((prev) =>
          prev.map((p) => (p.localId === item.localId ? { ...p, isUploading: false, failed: true } : p))
        );
      }
    }
  };

  const removePending = (localId: string) => {
    setPending((prev) => {
      const target = prev.find((p) => p.localId === localId);
      if (target?.previewUrl) URL.revokeObjectURL(target.previewUrl);
      return prev.filter((p) => p.localId !== localId);
    });
  };

  const handleSubmit = async () => {
    if (disabled || sending) return;
    if (pending.some((p) => p.isUploading)) {
      toast.info("Đang xử lý ảnh, vui lòng đợi giây lát...");
      return;
    }

    const readyAttachments = pending
      .filter((p) => p.uploaded && !p.failed)
      .map((p) => p.uploaded!);
    const cleanText = value.trim();
    if (!cleanText && readyAttachments.length === 0 && !pendingDeviceBanner) return;

    setSending(true);
    try {
      await onSend({ text: cleanText, attachments: readyAttachments });
      pending.forEach((p) => {
        if (p.previewUrl) URL.revokeObjectURL(p.previewUrl);
      });
      setPending([]);
      setShowEmojiPicker(false);
    } finally {
      setSending(false);
    }
  };

  const handlePaste = (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const items = e.clipboardData?.items;
    if (!items) return;
    const pastedImages: File[] = [];
    for (const item of Array.from(items)) {
      if (item.kind === "file" && item.type.startsWith("image/")) {
        const f = item.getAsFile();
        if (f) pastedImages.push(f);
      }
    }
    if (pastedImages.length > 0) {
      e.preventDefault();
      enqueueFiles(pastedImages);
    }
  };

  const insertEmoji = (emoji: string) => {
    onChange(`${value}${emoji}`);
    textareaRef.current?.focus();
  };

  const replySticker = replyingTo?.metadata?.stickerId
    ? findChatStickerById(replyingTo.metadata.stickerId)
    : null;
  const replyImg = replyingTo?.attachments?.find((a) => a.mediaType === "image")?.url;

  const canSend =
    Boolean(value.trim()) ||
    pending.some((p) => p.uploaded && !p.failed) ||
    Boolean(pendingDeviceBanner);

  return (
    <div className="shrink-0 bg-white dark:bg-[#151A22] border-t border-black/[0.08] dark:border-white/[0.08] relative">
      {/* Floating Emoji & Sticker Popover */}
      {showEmojiPicker && (
        <div className="absolute bottom-full left-3 mb-2 z-40">
          <EmojiStickerPopover
            onSelectEmoji={insertEmoji}
            onSelectSticker={(stk) => onSendSticker(stk)}
            onClose={() => setShowEmojiPicker(false)}
          />
        </div>
      )}

      {/* Reply Preview Banner */}
      {replyingTo && (
        <div className="px-3.5 py-2 border-b border-black/[0.06] dark:border-white/[0.06] bg-slate-50/80 dark:bg-[#1B2332]/70 flex items-center gap-2.5">
          <div className="w-1 h-8 rounded-full bg-[#0068FF] shrink-0" />
          {replyImg && (
            <img
              src={resolveChatMediaUrl(replyImg)}
              alt=""
              className="w-8 h-8 rounded-md object-cover shrink-0"
            />
          )}
          {!replyImg && replySticker && (
            <img src={replySticker.src} alt="" className="w-8 h-8 object-contain shrink-0" />
          )}
          <div className="min-w-0 flex-1">
            <div className="text-[11px] font-bold text-[#0068FF] flex items-center gap-1">
              <Reply className="w-3 h-3" />
              <span>Trả lời {replyingTo.senderName || "Thành viên"}</span>
            </div>
            <div className="text-[11.5px] text-slate-600 dark:text-slate-300 truncate">
              {replySticker
                ? `[Sticker] ${replySticker.label}`
                : replyingTo.content || replyingTo.text || "[Đính kèm]"}
            </div>
          </div>
          <button
            type="button"
            onClick={onCancelReply}
            className="p-1 rounded-full hover:bg-black/[0.06] dark:hover:bg-white/[0.08] text-slate-400 cursor-pointer"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* Optional Pending Device Card Banner */}
      {pendingDeviceBanner}

      {/* Pre-Send Image & File Preview Strip */}
      {pending.length > 0 && (
        <div className="px-3.5 pt-2.5 pb-1.5 border-b border-black/[0.06] dark:border-white/[0.06] flex items-center gap-2.5 overflow-x-auto">
          {pending.map((item) =>
            item.isImage ? (
              <div key={item.localId} className="relative shrink-0 w-16 h-16">
                <div
                  className={`w-16 h-16 rounded-xl overflow-hidden border ${
                    item.failed ? "border-rose-500" : "border-black/10 dark:border-white/15"
                  } bg-slate-100 dark:bg-slate-800`}
                >
                  {item.previewUrl && (
                    <img src={item.previewUrl} alt={item.filename} className="w-full h-full object-cover" />
                  )}
                  {item.isUploading && (
                    <div className="absolute inset-0 rounded-xl bg-black/45 flex items-center justify-center">
                      <Loader2 className="w-5 h-5 text-white animate-spin" />
                    </div>
                  )}
                </div>
                <button
                  type="button"
                  onClick={() => removePending(item.localId)}
                  title="Xóa ảnh này"
                  className="absolute -top-1.5 -right-1.5 w-5 h-5 rounded-full bg-slate-900/85 hover:bg-rose-600 text-white border-2 border-white dark:border-[#151A22] flex items-center justify-center cursor-pointer"
                >
                  <X className="w-3 h-3" />
                </button>
              </div>
            ) : (
              <div
                key={item.localId}
                className="shrink-0 flex items-center gap-2 px-2.5 py-1.5 rounded-xl bg-slate-100 dark:bg-[#1E2636] border border-black/[0.07] dark:border-white/[0.08] text-xs"
              >
                {item.isUploading ? (
                  <Loader2 className="w-3.5 h-3.5 text-[#0068FF] animate-spin shrink-0" />
                ) : item.uploaded?.mediaType === "video" ? (
                  <Film className="w-3.5 h-3.5 text-violet-500 shrink-0" />
                ) : (
                  <FileText className="w-3.5 h-3.5 text-[#0068FF] shrink-0" />
                )}
                <span className="max-w-[140px] truncate font-medium">{item.filename}</span>
                <button
                  type="button"
                  onClick={() => removePending(item.localId)}
                  className="p-0.5 rounded hover:text-rose-500 cursor-pointer"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              </div>
            )
          )}

          <button
            type="button"
            onClick={() => imageInputRef.current?.click()}
            title="Thêm ảnh khác"
            className="w-16 h-16 shrink-0 rounded-xl border border-dashed border-slate-300 dark:border-slate-600 hover:border-[#0068FF] text-slate-400 hover:text-[#0068FF] flex items-center justify-center cursor-pointer"
          >
            <Plus className="w-5 h-5" />
          </button>
        </div>
      )}

      {/* Sleek Single-Surface Input Bar */}
      <div className="px-3 py-2 flex items-end gap-1.5">
        <input
          ref={imageInputRef}
          type="file"
          accept="image/*"
          multiple
          className="hidden"
          onChange={(e) => {
            if (e.target.files) enqueueFiles(e.target.files);
            e.target.value = "";
          }}
        />
        <input
          ref={fileInputRef}
          type="file"
          multiple
          className="hidden"
          onChange={(e) => {
            if (e.target.files) enqueueFiles(e.target.files);
            e.target.value = "";
          }}
        />

        <button
          type="button"
          title="Biểu tượng & Sticker"
          onClick={() => setShowEmojiPicker((v) => !v)}
          className={`w-9 h-9 rounded-full flex items-center justify-center shrink-0 transition-colors cursor-pointer ${
            showEmojiPicker
              ? "bg-[#0068FF]/15 text-[#0068FF]"
              : "text-slate-500 hover:bg-slate-100 dark:hover:bg-white/[0.07] hover:text-[#0068FF]"
          }`}
        >
          <Smile className="w-[19px] h-[19px]" />
        </button>

        <button
          type="button"
          title="Chọn hình ảnh"
          onClick={() => imageInputRef.current?.click()}
          className="w-9 h-9 rounded-full text-slate-500 hover:bg-slate-100 dark:hover:bg-white/[0.07] hover:text-[#0068FF] flex items-center justify-center shrink-0 transition-colors cursor-pointer"
        >
          <ImageIcon className="w-[19px] h-[19px]" />
        </button>

        <button
          type="button"
          title="Đính kèm tệp"
          onClick={() => fileInputRef.current?.click()}
          className="w-9 h-9 rounded-full text-slate-500 hover:bg-slate-100 dark:hover:bg-white/[0.07] hover:text-[#0068FF] flex items-center justify-center shrink-0 transition-colors cursor-pointer"
        >
          <Paperclip className="w-[18px] h-[18px]" />
        </button>

        {onOpenDevicePicker && (
          <button
            type="button"
            title="Đính kèm thẻ thiết bị"
            onClick={onOpenDevicePicker}
            className="w-9 h-9 rounded-full text-slate-500 hover:bg-slate-100 dark:hover:bg-white/[0.07] hover:text-[#0068FF] flex items-center justify-center shrink-0 transition-colors cursor-pointer"
          >
            <Cpu className="w-[18px] h-[18px]" />
          </button>
        )}

        {/* Single-surface borderless pill */}
        <div className="flex-1 bg-slate-100 dark:bg-[#1E2636] rounded-2xl px-3.5 py-2 flex items-center">
          <textarea
            ref={textareaRef}
            rows={1}
            value={value}
            disabled={disabled}
            onChange={(e) => onChange(e.target.value)}
            onPaste={handlePaste}
            onKeyDown={(e) => {
              if (e.key === "Enter" && !e.shiftKey) {
                e.preventDefault();
                handleSubmit();
              }
            }}
            placeholder={placeholder}
            className="w-full max-h-28 bg-transparent text-[13px] text-slate-900 dark:text-white placeholder:text-slate-400 resize-none focus:outline-none leading-5"
          />
        </div>

        <button
          type="button"
          disabled={disabled || sending || !canSend}
          onClick={handleSubmit}
          title="Gửi tin nhắn"
          className="w-9 h-9 rounded-full bg-[#0068FF] hover:bg-[#0055D4] disabled:opacity-40 text-white flex items-center justify-center shrink-0 transition-colors cursor-pointer"
        >
          {sending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
        </button>
      </div>
    </div>
  );
}

