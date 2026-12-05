"use client";

import React, { useState } from "react";
import { Flag, X, Send } from "lucide-react";
import { toast } from "sonner";
import { customerApi } from "@/customer/services/customer-api-client";

const REPORT_REASONS = [
  { code: "SPAM", label: "Spam / Quảng cáo rác" },
  { code: "HARASSMENT", label: "Quấy rối / Xúc phạm / Ngôn từ thô tục" },
  { code: "SCAM", label: "Lừa đảo / Giả mạo" },
  { code: "SEXUAL", label: "Nội dung nhạy cảm / Phản cảm" },
  { code: "VIOLENCE", label: "Bạo lực / Đe dọa / Nguy hiểm" },
  { code: "OTHER", label: "Lý do khác" },
] as const;

export interface ReportModalTarget {
  targetType: "MESSAGE" | "USER" | "REVIEW" | "CONVERSATION";
  targetId: string;
  targetUserId?: string;
  conversationId?: string;
  title: string;
  subtitle?: string;
}

export function ReportContentModal({
  target,
  onClose,
}: {
  target: ReportModalTarget | null;
  onClose: () => void;
}) {
  const [reasonCode, setReasonCode] = useState<string>("HARASSMENT");
  const [note, setNote] = useState<string>("");
  const [submitting, setSubmitting] = useState<boolean>(false);

  if (!target) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (submitting) return;
    setSubmitting(true);
    const res = await customerApi.post("/api/reports", {
      targetType: target.targetType,
      targetId: target.targetId,
      targetUserId: target.targetUserId,
      conversationId: target.conversationId,
      reasonCode,
      note: note.trim() || undefined,
    });
    setSubmitting(false);
    if (res.success) {
      toast.success(
        (res as any).message ||
          "Cảm ơn bạn đã báo cáo. Đội ngũ Austec sẽ xem xét và xử lý trong vòng 24 giờ."
      );
      setNote("");
      onClose();
    } else {
      toast.error(res.error || "Không thể gửi báo cáo. Vui lòng thử lại.");
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
      onClick={onClose}
    >
      <form
        onSubmit={handleSubmit}
        onClick={(e) => e.stopPropagation()}
        className="w-full max-w-md rounded-2xl border border-black/[0.1] dark:border-white/[0.1] bg-white dark:bg-[#151A22] p-5 space-y-4 shadow-xl"
      >
        <div className="flex items-start justify-between gap-3">
          <div className="flex items-center gap-2.5">
            <div className="w-9 h-9 rounded-xl bg-rose-500/12 text-rose-500 flex items-center justify-center shrink-0">
              <Flag className="w-4 h-4" />
            </div>
            <div>
              <h3 className="text-sm font-bold text-slate-900 dark:text-white">{target.title}</h3>
              {target.subtitle && (
                <p className="text-[11.5px] text-slate-500 dark:text-slate-400 truncate max-w-[260px]">
                  {target.subtitle}
                </p>
              )}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="p-1 rounded-lg hover:bg-slate-100 dark:hover:bg-white/10 text-slate-400 cursor-pointer"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        <p className="text-xs text-slate-500 dark:text-slate-400">
          Chọn lý do vi phạm. Mọi báo cáo được đội ngũ kiểm duyệt Austec xem xét trong vòng 24 giờ:
        </p>

        <div className="space-y-1.5">
          {REPORT_REASONS.map((r) => (
            <label
              key={r.code}
              className={`flex items-center gap-2.5 px-3 py-2 rounded-xl border text-xs cursor-pointer transition-colors ${
                reasonCode === r.code
                  ? "border-rose-500 bg-rose-500/10 text-slate-900 dark:text-white font-semibold"
                  : "border-black/[0.08] dark:border-white/[0.08] bg-slate-50/70 dark:bg-[#1C232E] text-slate-700 dark:text-slate-300"
              }`}
            >
              <input
                type="radio"
                name="reportReason"
                value={r.code}
                checked={reasonCode === r.code}
                onChange={() => setReasonCode(r.code)}
                className="accent-rose-500"
              />
              <span>{r.label}</span>
            </label>
          ))}
        </div>

        <textarea
          value={note}
          onChange={(e) => setNote(e.target.value)}
          rows={2}
          maxLength={400}
          placeholder="Ghi chú thêm (không bắt buộc)..."
          className="w-full px-3 py-2 rounded-xl border border-black/[0.1] dark:border-white/[0.1] bg-slate-50 dark:bg-[#1C232E] text-xs text-slate-900 dark:text-white focus:outline-none focus:border-rose-500 resize-none"
        />

        <div className="flex justify-end gap-2 pt-1">
          <button
            type="button"
            onClick={onClose}
            className="px-3.5 py-2 rounded-xl text-xs font-semibold text-slate-500 hover:bg-slate-100 dark:hover:bg-white/10 cursor-pointer"
          >
            Hủy
          </button>
          <button
            type="submit"
            disabled={submitting}
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-rose-600 hover:bg-rose-700 text-white text-xs font-bold cursor-pointer disabled:opacity-50"
          >
            <Send className="w-3.5 h-3.5" />
            <span>{submitting ? "Đang gửi..." : "Gửi báo cáo"}</span>
          </button>
        </div>
      </form>
    </div>
  );
}

