"use client";

import React from "react";
import { Search, MessageSquare, Clock, CheckCheck } from "lucide-react";
import { Ticket } from "../../types";
import { ChatUserAvatar } from "@/components/chat/ChatAvatar";

interface TicketListPanelProps {
  tickets: Ticket[];
  selectedTicketId: string;
  onSelectTicket: (ticket: Ticket) => void;
  searchQuery: string;
  onSearchChange: (q: string) => void;
}

export const TicketListPanel: React.FC<TicketListPanelProps> = ({
  tickets,
  selectedTicketId,
  onSelectTicket,
  searchQuery,
  onSearchChange,
}) => {
  return (
    <div className="w-full md:w-80 shrink-0 flex flex-col h-full bg-white dark:bg-slate-900 rounded-xl border border-slate-200 dark:border-slate-800 shadow-xs overflow-hidden">
      <div className="p-3 border-b border-slate-200 dark:border-slate-800 bg-slate-50/50 dark:bg-slate-800/40 shrink-0 space-y-2">
        <div className="flex items-center justify-between">
          <span className="text-xs font-bold uppercase tracking-wider text-slate-900 dark:text-white">
            Hộp Thư CSKH
          </span>
          <span className="text-[10.5px] font-semibold text-[#0068FF] bg-[#0068FF]/10 px-2 py-0.5 rounded-full">
            {tickets.length} khách
          </span>
        </div>
        <div className="relative">
          <Search className="w-3.5 h-3.5 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
          <input
            type="text"
            placeholder="Tìm theo tên, SĐT, thiết bị..."
            value={searchQuery}
            onChange={(e) => onSearchChange(e.target.value)}
            className="w-full text-xs pl-8 pr-2.5 py-1.5 rounded-lg border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-950 text-slate-900 dark:text-white focus:outline-none focus:border-[#0068FF]"
          />
        </div>
      </div>

      <div className="flex-1 overflow-y-auto divide-y divide-slate-100 dark:divide-slate-800/60">
        {tickets.length === 0 ? (
          <div className="p-8 text-center text-xs text-slate-400">
            <MessageSquare className="w-8 h-8 mx-auto text-slate-300 dark:text-slate-700 mb-2 opacity-60" />
            <p className="font-semibold text-slate-600 dark:text-slate-400">Chưa có cuộc trò chuyện nào</p>
            <p className="text-[11px] text-slate-400 mt-1">
              Tin nhắn từ khách hàng sẽ tự động xuất hiện tại đây theo thời gian thực.
            </p>
          </div>
        ) : (
          tickets.map((t) => {
            const isSelected = selectedTicketId === t.id;
            const lastMsg = t.messages && t.messages.length > 0 ? t.messages[t.messages.length - 1] : null;
            const lastTime = lastMsg?.time || (t.createdAt ? t.createdAt.substring(11, 16) : "--:--");
            const isCustomerSender = lastMsg
              ? lastMsg.sender === "CUSTOMER" ||
                lastMsg.sender === "user" ||
                lastMsg.senderRole === "CUSTOMER"
              : false;
            const isUnread = isCustomerSender;

            const lastPreview = lastMsg
              ? lastMsg.isRecalled
                ? "Tin nhắn đã được thu hồi"
                : lastMsg.messageType === "STICKER"
                  ? "[Sticker]"
                  : lastMsg.text ||
                    lastMsg.content ||
                    lastMsg.message ||
                    (lastMsg.attachments?.length || lastMsg.attachmentUrls?.length
                      ? "[Đính kèm]"
                      : "Đã gửi tin nhắn")
              : t.subject;

            return (
              <div
                key={t.id}
                onClick={() => onSelectTicket(t)}
                className={`p-2.5 cursor-pointer transition-colors flex items-start gap-2.5 ${
                  isSelected
                    ? "bg-[#0068FF]/10 border-l-[3px] border-[#0068FF]"
                    : isUnread
                      ? "bg-[#0068FF]/[0.03] hover:bg-slate-50 dark:hover:bg-slate-800/40 border-l-[3px] border-sky-400"
                      : "hover:bg-slate-50 dark:hover:bg-slate-800/40 border-l-[3px] border-transparent"
                }`}
              >
                <div className="relative shrink-0 mt-0.5">
                  <ChatUserAvatar
                    name={t.customerName || "Khách hàng"}
                    avatarUrl={t.customerAvatar}
                    size={40}
                  />
                  {isUnread && (
                    <span className="absolute -top-0.5 -right-0.5 w-2.5 h-2.5 rounded-full bg-[#0068FF] ring-2 ring-white dark:ring-slate-900" />
                  )}
                </div>

                <div className="min-w-0 flex-1">
                  <div className="flex items-center justify-between gap-1.5">
                    <span className={`text-xs truncate ${isUnread ? "font-bold text-slate-900 dark:text-white" : "font-semibold text-slate-800 dark:text-slate-200"}`}>
                      {t.customerName}
                    </span>
                    <span className="flex items-center gap-0.5 text-[10px] text-slate-400 shrink-0">
                      {!isUnread && <CheckCheck className="w-3 h-3 text-emerald-500 mr-0.5" />}
                      <Clock className="w-2.5 h-2.5" />
                      {lastTime}
                    </span>
                  </div>

                  <div className={`text-[11.5px] truncate mt-0.5 ${isUnread ? "text-slate-800 dark:text-slate-200 font-medium" : "text-slate-500 dark:text-slate-400"}`}>
                    {lastPreview}
                  </div>

                  <div className="text-[10px] font-mono text-slate-400 mt-1 flex items-center justify-between gap-1">
                    <span className="truncate">{t.customerPhone}</span>
                    {t.selectedDevice && (
                      <span
                        className={`text-[8.5px] font-bold px-1.5 py-0.2 rounded shrink-0 ${
                          t.selectedDevice.isOwned
                            ? "bg-emerald-500/12 text-emerald-600 dark:text-emerald-400"
                            : "bg-amber-500/12 text-amber-600 dark:text-amber-400"
                        }`}
                      >
                        {t.selectedDevice.isOwned ? "ĐÃ SỞ HỮU" : "TƯ VẤN"}
                      </span>
                    )}
                  </div>
                </div>
              </div>
            );
          })
        )}
      </div>
    </div>
  );
};
