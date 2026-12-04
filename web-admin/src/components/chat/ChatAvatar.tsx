"use client";

import React, { useState } from "react";
import { Headphones, Users, Check } from "lucide-react";
import { ChatConversation, ChatParticipant, resolveChatMediaUrl } from "./chat-types";

const GRADIENTS = [
  "from-[#0068FF] to-[#38BDF8]",
  "from-[#7C3AED] to-[#A78BFA]",
  "from-[#059669] to-[#34D399]",
  "from-[#EA580C] to-[#FB923C]",
  "from-[#DB2777] to-[#F472B6]",
  "from-[#0284C7] to-[#2DD4BF]",
  "from-[#D97706] to-[#FBBF24]",
  "from-[#4F46E5] to-[#818CF8]",
];

function gradientForSeed(seed: string): string {
  let hash = 0;
  for (let i = 0; i < seed.length; i++) {
    hash = (hash * 31 + seed.charCodeAt(i)) & 0x7fffffff;
  }
  return GRADIENTS[hash % GRADIENTS.length];
}

function getInitials(name: string): string {
  const parts = (name || "A").trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return "A";
  if (parts.length === 1) return parts[0].charAt(0).toUpperCase();
  return `${parts[0].charAt(0)}${parts[parts.length - 1].charAt(0)}`.toUpperCase();
}

export function ChatUserAvatar({
  name,
  avatarUrl,
  size = 38,
  isCskh = false,
  ring = false,
}: {
  name: string;
  avatarUrl?: string | null;
  size?: number;
  isCskh?: boolean;
  ring?: boolean;
}) {
  const [imgErr, setImgErr] = useState(false);
  const resolved = resolveChatMediaUrl(avatarUrl);
  const showImage = Boolean(resolved && !imgErr);

  if (isCskh) {
    return (
      <div
        style={{ width: size, height: size }}
        className={`rounded-full bg-gradient-to-br from-[#0068FF] to-[#0EA5E9] text-white flex items-center justify-center shrink-0 ${
          ring ? "ring-2 ring-white dark:ring-[#151A22]" : ""
        }`}
      >
        <Headphones style={{ width: size * 0.5, height: size * 0.5 }} />
      </div>
    );
  }

  return (
    <div
      style={{ width: size, height: size }}
      className={`rounded-full bg-gradient-to-br ${gradientForSeed(name || "A")} text-white font-bold flex items-center justify-center overflow-hidden shrink-0 select-none ${
        ring ? "ring-2 ring-white dark:ring-[#151A22]" : ""
      }`}
    >
      {showImage ? (
        <img
          src={resolved}
          alt={name}
          onError={() => setImgErr(true)}
          className="w-full h-full object-cover"
        />
      ) : (
        <span style={{ fontSize: Math.max(9, Math.round(size * 0.36)) }}>
          {getInitials(name)}
        </span>
      )}
    </div>
  );
}

export function ChatConversationAvatar({
  conversation,
  size = 42,
  currentUserId,
  showOnlineDot = false,
}: {
  conversation: ChatConversation;
  size?: number;
  currentUserId?: string;
  showOnlineDot?: boolean;
}) {
  const type = String(conversation.type || "").toUpperCase();
  const isCskh = type === "CSKH" || conversation.id === "CSKH_LIVE" || conversation.id.startsWith("cskh-");
  const isGroup = type === "GROUP";
  const customAvatar = resolveChatMediaUrl(conversation.avatarUrl);
  const parts: ChatParticipant[] = conversation.participants || conversation.members || [];

  if (isCskh) {
    return (
      <div className="relative shrink-0" style={{ width: size, height: size }}>
        <ChatUserAvatar name="Austec CSKH" size={size} isCskh />
        <span
          style={{ width: Math.max(12, size * 0.32), height: Math.max(12, size * 0.32) }}
          className="absolute -bottom-0.5 -right-0.5 rounded-full bg-emerald-500 text-white ring-2 ring-white dark:ring-[#151A22] flex items-center justify-center"
        >
          <Check className="w-2.5 h-2.5 stroke-[3]" />
        </span>
      </div>
    );
  }

  if (isGroup && !customAvatar) {
    // Zalo-style multi-circle cluster avatar
    const ordered = [...parts].sort((a, b) => {
      if (a.userId === currentUserId && b.userId !== currentUserId) return 1;
      if (b.userId === currentUserId && a.userId !== currentUserId) return -1;
      return 0;
    });
    const totalCount = Math.max(conversation.memberCount || 0, ordered.length);

    if (ordered.length === 0) {
      return (
        <div
          style={{ width: size, height: size }}
          className="rounded-full bg-gradient-to-br from-[#0068FF] to-[#6366F1] text-white flex items-center justify-center shrink-0"
        >
          <Users style={{ width: size * 0.48, height: size * 0.48 }} />
        </div>
      );
    }

    if (ordered.length === 1) {
      return <ChatUserAvatar name={ordered[0].fullName} avatarUrl={ordered[0].avatarUrl} size={size} />;
    }

    if (ordered.length === 2) {
      const sub = Math.round(size * 0.64);
      return (
        <div className="relative shrink-0" style={{ width: size, height: size }}>
          <div className="absolute top-0 left-0">
            <ChatUserAvatar name={ordered[0].fullName} avatarUrl={ordered[0].avatarUrl} size={sub} ring />
          </div>
          <div className="absolute bottom-0 right-0">
            <ChatUserAvatar name={ordered[1].fullName} avatarUrl={ordered[1].avatarUrl} size={sub} ring />
          </div>
        </div>
      );
    }

    if (ordered.length === 3) {
      const sub = Math.round(size * 0.54);
      return (
        <div className="relative shrink-0" style={{ width: size, height: size }}>
          <div className="absolute top-0" style={{ left: (size - sub) / 2 }}>
            <ChatUserAvatar name={ordered[0].fullName} avatarUrl={ordered[0].avatarUrl} size={sub} ring />
          </div>
          <div className="absolute bottom-0 left-0">
            <ChatUserAvatar name={ordered[1].fullName} avatarUrl={ordered[1].avatarUrl} size={sub} ring />
          </div>
          <div className="absolute bottom-0 right-0">
            <ChatUserAvatar name={ordered[2].fullName} avatarUrl={ordered[2].avatarUrl} size={sub} ring />
          </div>
        </div>
      );
    }

    const sub = Math.round(size * 0.52);
    const hasOverflow = totalCount > 4;
    const overflow = totalCount - 3;

    return (
      <div className="relative shrink-0" style={{ width: size, height: size }}>
        <div className="absolute top-0 left-0">
          <ChatUserAvatar name={ordered[0].fullName} avatarUrl={ordered[0].avatarUrl} size={sub} ring />
        </div>
        <div className="absolute top-0 right-0">
          <ChatUserAvatar name={ordered[1].fullName} avatarUrl={ordered[1].avatarUrl} size={sub} ring />
        </div>
        <div className="absolute bottom-0 left-0">
          <ChatUserAvatar name={ordered[2].fullName} avatarUrl={ordered[2].avatarUrl} size={sub} ring />
        </div>
        <div className="absolute bottom-0 right-0">
          {hasOverflow ? (
            <div
              style={{ width: sub, height: sub, fontSize: Math.max(8, Math.round(sub * 0.38)) }}
              className="rounded-full bg-slate-200 dark:bg-slate-700 text-slate-700 dark:text-white font-bold flex items-center justify-center ring-2 ring-white dark:ring-[#151A22]"
            >
              +{overflow > 99 ? 99 : overflow}
            </div>
          ) : (
            <ChatUserAvatar name={ordered[3].fullName} avatarUrl={ordered[3].avatarUrl} size={sub} ring />
          )}
        </div>
      </div>
    );
  }

  // Direct 1-1 or Group with custom uploaded avatar
  const partner = !isGroup
    ? parts.find((p) => !currentUserId || p.userId !== currentUserId)
    : undefined;
  const displayAvatar = isGroup ? customAvatar : (partner?.avatarUrl || customAvatar);
  const displayName = partner?.fullName || conversation.originalTitle || conversation.title;

  return (
    <div className="relative shrink-0" style={{ width: size, height: size }}>
      <ChatUserAvatar name={displayName} avatarUrl={displayAvatar} size={size} />
      {showOnlineDot && !isGroup && (
        <span
          style={{ width: Math.max(9, size * 0.25), height: Math.max(9, size * 0.25) }}
          className="absolute bottom-0 right-0 rounded-full bg-emerald-500 ring-2 ring-white dark:ring-[#151A22]"
        />
      )}
    </div>
  );
}

