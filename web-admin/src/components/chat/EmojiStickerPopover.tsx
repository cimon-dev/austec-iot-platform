"use client";

import React, { useState, useMemo } from "react";
import { Sparkles, Smile, Search } from "lucide-react";
import { CHAT_STICKER_PACKS, ChatStickerItem } from "./chat-types";

const EMOJI_CATEGORIES: { id: string; icon: string; name: string; emojis: string[] }[] = [
  {
    id: "popular",
    icon: "🔥",
    name: "Phổ biến",
    emojis: ["❤️", "👍", "😂", "🥰", "😍", "😊", "🙏", "🎉", "🔥", "👌", "👏", "😢", "😭", "😮", "😡", "🤔", "🤗", "😎", "🥳", "✨", "💯", "🙌", "🤝", "💪"],
  },
  {
    id: "faces",
    icon: "😀",
    name: "Biểu cảm",
    emojis: ["😀", "😃", "😄", "😁", "😆", "😅", "🤣", "🙂", "😉", "😇", "😘", "😗", "😋", "😛", "😜", "🤪", "🤨", "🧐", "🤓", "🤩", "😏", "😒", "😞", "😔", "😟", "😕", "🙁", "😣", "😖", "😫", "😩", "🥺", "😤", "😠", "🤯", "😳", "🥵", "🥶", "😱", "😨", "😰", "😓", "🤭", "🤫", "🤥", "😶", "😴", "🤒"],
  },
  {
    id: "gestures",
    icon: "👋",
    name: "Cử chỉ",
    emojis: ["👋", "🤚", "🖐️", "✋", "🖖", "👌", "🤌", "🤏", "✌️", "🤞", "🤟", "🤘", "🤙", "👈", "👉", "👆", "👇", "☝️", "👍", "👎", "✊", "👊", "🤛", "🤜", "👏", "🙌", "🫶", "👐", "🤲", "🤝", "🙏", "✍️"],
  },
  {
    id: "hearts",
    icon: "💖",
    name: "Trái tim & Biểu tượng",
    emojis: ["❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "🤎", "💔", "❤️‍🔥", "💕", "💞", "💓", "💗", "💖", "💘", "💝", "⭐", "🌟", "💫", "✨", "⚡", "🔥", "☀️", "🌈", "🍀", "🌸", "🌹", "🎁", "🎈", "🏆"],
  },
  {
    id: "work",
    icon: "🏠",
    name: "Nhà thông minh & Công việc",
    emojis: ["🏠", "🚪", "🔐", "🔑", "📷", "📹", "💡", "🔌", "🔋", "⚡", "📱", "💻", "🛠️", "🔧", "⚙️", "📦", "🚚", "📍", "📞", "💬", "✅", "❌", "⚠️", "🔔", "⏰", "📅", "📝", "📎", "☕", "🧋", "🍜", "🎂"],
  },
];

export function EmojiStickerPopover({
  onSelectEmoji,
  onSelectSticker,
  onClose,
}: {
  onSelectEmoji: (emoji: string) => void;
  onSelectSticker: (sticker: ChatStickerItem) => void;
  onClose: () => void;
}) {
  const [tab, setTab] = useState<"sticker" | "emoji">("sticker");
  const [packIdx, setPackIdx] = useState(0);
  const [emojiCatIdx, setEmojiCatIdx] = useState(0);
  const [search, setSearch] = useState("");

  const activePack = CHAT_STICKER_PACKS[packIdx] || CHAT_STICKER_PACKS[0];

  const filteredStickers = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (!q) return activePack.stickers;
    return CHAT_STICKER_PACKS.flatMap((p) => p.stickers).filter((s) =>
      s.label.toLowerCase().includes(q)
    );
  }, [activePack, search]);

  return (
    <div
      className="w-[332px] max-w-[92vw] rounded-2xl border border-black/[0.1] dark:border-white/[0.12] bg-white dark:bg-[#161D2B] shadow-2xl overflow-hidden flex flex-col"
      onClick={(e) => e.stopPropagation()}
    >
      {/* Top Tabs */}
      <div className="px-2.5 py-2 border-b border-black/[0.07] dark:border-white/[0.08] flex items-center justify-between gap-2 bg-slate-50/80 dark:bg-[#111723]">
        <div className="flex items-center gap-1">
          <button
            type="button"
            onClick={() => setTab("sticker")}
            className={`px-2.5 py-1 rounded-full text-xs font-semibold flex items-center gap-1.5 transition-colors cursor-pointer ${
              tab === "sticker"
                ? "bg-[#0068FF] text-white"
                : "text-slate-600 dark:text-slate-300 hover:bg-black/[0.05] dark:hover:bg-white/[0.06]"
            }`}
          >
            <Sparkles className="w-3.5 h-3.5" />
            <span>Sticker</span>
          </button>
          <button
            type="button"
            onClick={() => setTab("emoji")}
            className={`px-2.5 py-1 rounded-full text-xs font-semibold flex items-center gap-1.5 transition-colors cursor-pointer ${
              tab === "emoji"
                ? "bg-[#0068FF] text-white"
                : "text-slate-600 dark:text-slate-300 hover:bg-black/[0.05] dark:hover:bg-white/[0.06]"
            }`}
          >
            <Smile className="w-3.5 h-3.5" />
            <span>Emoji</span>
          </button>
        </div>

        {tab === "sticker" && (
          <div className="flex items-center gap-1">
            {CHAT_STICKER_PACKS.map((p, idx) => (
              <button
                key={p.id}
                type="button"
                title={p.name}
                onClick={() => {
                  setPackIdx(idx);
                  setSearch("");
                }}
                className={`p-1 rounded-lg border transition-all cursor-pointer ${
                  packIdx === idx && !search
                    ? "border-[#0068FF] bg-[#0068FF]/12"
                    : "border-transparent hover:bg-black/[0.05] dark:hover:bg-white/[0.06]"
                }`}
              >
                <img src={p.coverSrc} alt={p.name} className="w-6 h-6 object-contain" />
              </button>
            ))}
          </div>
        )}
      </div>

      {tab === "sticker" ? (
        <>
          <div className="px-2.5 pt-2">
            <div className="relative">
              <Search className="w-3.5 h-3.5 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
              <input
                type="text"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Tìm sticker (chào, cảm ơn, ok...)"
                className="w-full h-7 pl-8 pr-2.5 rounded-lg bg-slate-100 dark:bg-[#1E2738] text-[11.5px] text-slate-800 dark:text-white focus:outline-none"
              />
            </div>
          </div>
          <div className="p-2.5 h-[240px] overflow-y-auto grid grid-cols-4 gap-2 content-start">
            {filteredStickers.map((stk) => (
              <button
                key={stk.id}
                type="button"
                onClick={() => {
                  onSelectSticker(stk);
                  onClose();
                }}
                className="group p-1.5 rounded-xl bg-slate-50/90 dark:bg-white/[0.04] hover:bg-[#0068FF]/10 border border-black/[0.05] dark:border-white/[0.06] flex flex-col items-center gap-1 transition-all cursor-pointer"
              >
                <img
                  src={stk.src}
                  alt={stk.label}
                  className="w-14 h-14 object-contain group-hover:scale-110 transition-transform"
                />
                <span className="text-[9.5px] font-semibold text-slate-600 dark:text-slate-300 truncate w-full text-center">
                  {stk.label}
                </span>
              </button>
            ))}
          </div>
        </>
      ) : (
        <>
          <div className="px-2 py-1.5 border-b border-black/[0.06] dark:border-white/[0.06] flex items-center gap-1 overflow-x-auto">
            {EMOJI_CATEGORIES.map((cat, idx) => (
              <button
                key={cat.id}
                type="button"
                title={cat.name}
                onClick={() => setEmojiCatIdx(idx)}
                className={`px-2 py-1 rounded-lg text-sm transition-colors cursor-pointer ${
                  emojiCatIdx === idx
                    ? "bg-[#0068FF]/15 ring-1 ring-[#0068FF]/40"
                    : "hover:bg-black/[0.05] dark:hover:bg-white/[0.06]"
                }`}
              >
                {cat.icon}
              </button>
            ))}
          </div>
          <div className="p-2.5 h-[236px] overflow-y-auto">
            <div className="text-[10.5px] font-semibold text-slate-400 mb-1.5 px-1">
              {EMOJI_CATEGORIES[emojiCatIdx].name}
            </div>
            <div className="grid grid-cols-8 gap-1">
              {EMOJI_CATEGORIES[emojiCatIdx].emojis.map((em, i) => (
                <button
                  key={`${em}-${i}`}
                  type="button"
                  onClick={() => onSelectEmoji(em)}
                  className="h-9 rounded-lg hover:bg-slate-100 dark:hover:bg-white/[0.08] flex items-center justify-center text-xl transition-transform hover:scale-115 cursor-pointer"
                >
                  {em}
                </button>
              ))}
            </div>
          </div>
        </>
      )}
    </div>
  );
}

