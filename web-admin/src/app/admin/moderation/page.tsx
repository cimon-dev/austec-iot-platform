"use client";

import React, { useCallback, useEffect, useState } from "react";
import {
  Flag,
  ShieldAlert,
  CheckCircle2,
  XCircle,
  EyeOff,
  Lock,
  RefreshCw,
  Clock,
  MessageSquare,
  User as UserIcon,
  Star,
  Users,
} from "lucide-react";
import { toast } from "sonner";
import { getApiBaseUrl } from "@/context/apiConfig";

interface ContentReport {
  id: number;
  reporterId: string;
  reporterName: string;
  reporterEmail: string;
  targetType: "MESSAGE" | "USER" | "REVIEW" | "CONVERSATION";
  targetId: string;
  targetUserId: string | null;
  targetUserName: string | null;
  targetUserEmail: string | null;
  targetUserActive: boolean | null;
  conversationId: string | null;
  reasonCode: string;
  note: string | null;
  snapshot: Record<string, any> | null;
  status: "OPEN" | "RESOLVED" | "DISMISSED";
  actionTaken: string | null;
  resolutionNote: string | null;
  resolvedByName: string | null;
  resolvedAt: string | null;
  createdAt: string;
}

const REASON_LABELS: Record<string, string> = {
  SPAM: "Spam / Quảng cáo rác",
  HARASSMENT: "Quấy rối / Xúc phạm / Thô tục",
  SCAM: "Lừa đảo / Giả mạo",
  SEXUAL: "Nội dung nhạy cảm / Phản cảm",
  VIOLENCE: "Bạo lực / Đe dọa",
  OTHER: "Lý do khác",
};

const TARGET_LABELS: Record<string, string> = {
  MESSAGE: "Tin nhắn",
  USER: "Người dùng",
  REVIEW: "Đánh giá SP",
  CONVERSATION: "Nhóm chat",
};

function getSlaRemainingText(createdAt: string): { text: string; overdue: boolean } {
  const created = new Date(createdAt).getTime();
  if (isNaN(created)) return { text: "—", overdue: false };
  const deadline = created + 24 * 60 * 60 * 1000;
  const diffHours = Math.round((deadline - Date.now()) / (60 * 60 * 1000));
  if (diffHours < 0) return { text: `Quá hạn SLA ${Math.abs(diffHours)}h`, overdue: true };
  return { text: `Còn ${diffHours}h (SLA 24h)`, overdue: diffHours <= 4 };
}

export default function AdminModerationPage() {
  const [reports, setReports] = useState<ContentReport[]>([]);
  const [openCount, setOpenCount] = useState(0);
  const [statusFilter, setStatusFilter] = useState<string>("OPEN");
  const [typeFilter, setTypeFilter] = useState<string>("ALL");
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<number | null>(null);

  const fetchReports = useCallback(async () => {
    setLoading(true);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const params = new URLSearchParams({
        status: statusFilter,
        targetType: typeFilter,
      });
      const res = await fetch(`${getApiBaseUrl()}/api/admin/reports?${params.toString()}`, {
        headers: { Authorization: `Bearer ${token}` },
      });
      const data = await res.json();
      if (res.ok && data.success) {
        setReports(Array.isArray(data.reports) ? data.reports : []);
        setOpenCount(Number(data.openCount || 0));
      } else {
        toast.error(data.error || "Không thể tải danh sách báo cáo.");
      }
    } catch {
      toast.error("Lỗi kết nối máy chủ.");
    } finally {
      setLoading(false);
    }
  }, [statusFilter, typeFilter]);

  useEffect(() => {
    fetchReports();
  }, [fetchReports]);

  const handleResolve = async (report: ContentReport, action: "DISMISS" | "HIDE_CONTENT" | "LOCK_USER") => {
    const confirmMsg =
      action === "LOCK_USER"
        ? `Xác nhận KHÓA tài khoản "${report.targetUserName || report.targetUserId}" và ẩn nội dung vi phạm?`
        : action === "HIDE_CONTENT"
          ? "Xác nhận ẩn/gỡ nội dung bị báo cáo này?"
          : "Đánh dấu bỏ qua báo cáo này?";
    if (typeof window !== "undefined" && !window.confirm(confirmMsg)) return;

    setBusyId(report.id);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const res = await fetch(`${getApiBaseUrl()}/api/admin/reports/${report.id}`, {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ action }),
      });
      const data = await res.json();
      if (res.ok && data.success) {
        toast.success(
          action === "LOCK_USER"
            ? "Đã khóa tài khoản vi phạm và gỡ nội dung."
            : action === "HIDE_CONTENT"
              ? "Đã ẩn nội dung vi phạm thành công."
              : "Đã đánh dấu bỏ qua báo cáo."
        );
        fetchReports();
      } else {
        toast.error(data.error || "Xử lý báo cáo thất bại.");
      }
    } catch {
      toast.error("Lỗi kết nối khi xử lý báo cáo.");
    } finally {
      setBusyId(null);
    }
  };

  return (
    <div className="flex flex-col h-full min-h-0 gap-3 overflow-hidden">
      {/* Header */}
      <div className="shrink-0 flex flex-wrap items-center justify-between gap-3 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl px-4 py-3">
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl bg-rose-500/10 text-rose-600 dark:text-rose-400 flex items-center justify-center">
            <Flag className="w-5 h-5" />
          </div>
          <div>
            <h1 className="text-base font-bold text-slate-900 dark:text-white flex items-center gap-2">
              <span>Kiểm duyệt nội dung &amp; Báo cáo vi phạm</span>
              {openCount > 0 && (
                <span className="px-2 py-0.5 rounded-full text-xs font-bold bg-rose-500 text-white">
                  {openCount} chờ xử lý
                </span>
              )}
            </h1>
            <p className="text-xs text-slate-500 dark:text-slate-400">
              Cam kết kiểm duyệt &amp; xử lý nội dung người dùng báo cáo trong vòng 24 giờ (Apple Guideline 1.2 &amp; Google Play UGC).
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={fetchReports}
          disabled={loading}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-slate-100 hover:bg-slate-200 dark:bg-slate-800 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-200 cursor-pointer"
        >
          <RefreshCw className={`w-3.5 h-3.5 ${loading ? "animate-spin" : ""}`} />
          <span>Làm mới</span>
        </button>
      </div>

      {/* Filters */}
      <div className="shrink-0 flex flex-wrap items-center gap-2">
        {[
          { id: "OPEN", label: `Chờ xử lý (${openCount})` },
          { id: "RESOLVED", label: "Đã xử lý" },
          { id: "DISMISSED", label: "Đã bỏ qua" },
          { id: "ALL", label: "Tất cả" },
        ].map((tab) => (
          <button
            key={tab.id}
            type="button"
            onClick={() => setStatusFilter(tab.id)}
            className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors cursor-pointer ${
              statusFilter === tab.id
                ? "bg-blue-600 text-white"
                : "bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200 dark:border-slate-800 hover:bg-slate-50 dark:hover:bg-slate-800"
            }`}
          >
            {tab.label}
          </button>
        ))}

        <div className="ml-auto flex items-center gap-2">
          <select
            value={typeFilter}
            onChange={(e) => setTypeFilter(e.target.value)}
            className="text-xs px-3 py-1.5 rounded-lg bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 text-slate-700 dark:text-slate-200"
          >
            <option value="ALL">Mọi loại nội dung</option>
            <option value="MESSAGE">Tin nhắn Chat</option>
            <option value="USER">Người dùng</option>
            <option value="REVIEW">Đánh giá sản phẩm</option>
            <option value="CONVERSATION">Nhóm chat</option>
          </select>
        </div>
      </div>

      {/* List */}
      <div className="flex-1 min-h-0 overflow-y-auto space-y-2.5 pr-1">
        {loading ? (
          <div className="h-48 flex items-center justify-center text-xs text-slate-500">
            Đang tải danh sách báo cáo...
          </div>
        ) : reports.length === 0 ? (
          <div className="h-56 flex flex-col items-center justify-center bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl text-center p-6">
            <CheckCircle2 className="w-10 h-10 text-emerald-500 mb-2" />
            <p className="text-sm font-semibold text-slate-800 dark:text-slate-100">
              Không có báo cáo nào trong mục này
            </p>
            <p className="text-xs text-slate-500 mt-1">
              Mọi nội dung cộng đồng hiện đang an toàn và đã được xử lý.
            </p>
          </div>
        ) : (
          reports.map((r) => {
            const sla = getSlaRemainingText(r.createdAt);
            const busy = busyId === r.id;
            const snapshotText =
              r.snapshot?.content ||
              r.snapshot?.comment ||
              r.snapshot?.title ||
              r.snapshot?.fullName ||
              `ID: ${r.targetId}`;

            return (
              <div
                key={r.id}
                className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl p-4 space-y-3"
              >
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div className="flex items-center gap-2 flex-wrap">
                    <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[11px] font-bold bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-200">
                      {r.targetType === "MESSAGE" && <MessageSquare className="w-3 h-3" />}
                      {r.targetType === "USER" && <UserIcon className="w-3 h-3" />}
                      {r.targetType === "REVIEW" && <Star className="w-3 h-3" />}
                      {r.targetType === "CONVERSATION" && <Users className="w-3 h-3" />}
                      <span>{TARGET_LABELS[r.targetType] || r.targetType}</span>
                    </span>

                    <span className="px-2 py-0.5 rounded-md text-[11px] font-semibold bg-rose-500/12 text-rose-600 dark:text-rose-400">
                      {REASON_LABELS[r.reasonCode] || r.reasonCode}
                    </span>

                    {r.status === "OPEN" ? (
                      <span
                        className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[11px] font-semibold ${
                          sla.overdue
                            ? "bg-rose-600 text-white"
                            : "bg-amber-500/15 text-amber-700 dark:text-amber-300"
                        }`}
                      >
                        <Clock className="w-3 h-3" />
                        <span>{sla.text}</span>
                      </span>
                    ) : (
                      <span
                        className={`px-2 py-0.5 rounded-md text-[11px] font-semibold ${
                          r.status === "RESOLVED"
                            ? "bg-emerald-500/15 text-emerald-600 dark:text-emerald-400"
                            : "bg-slate-200 dark:bg-slate-800 text-slate-500"
                        }`}
                      >
                        {r.status === "RESOLVED" ? `Đã xử lý (${r.actionTaken || "OK"})` : "Đã bỏ qua"}
                      </span>
                    )}
                  </div>

                  <span className="text-[11px] text-slate-400">
                    #{r.id} • {new Date(r.createdAt).toLocaleString("vi-VN")}
                  </span>
                </div>

                {/* Snapshot content */}
                <div className="p-3 rounded-lg bg-slate-50 dark:bg-slate-950/70 border border-slate-200/80 dark:border-slate-800 text-xs space-y-1">
                  <div className="text-[11px] font-semibold text-slate-500 uppercase tracking-wide">
                    Nội dung bị báo cáo (Snapshot lưu gốc)
                  </div>
                  <p className="text-slate-900 dark:text-slate-100 whitespace-pre-wrap break-words font-medium">
                    {snapshotText}
                  </p>
                  {r.note && (
                    <p className="text-slate-500 dark:text-slate-400 pt-1 border-t border-slate-200/60 dark:border-slate-800">
                      <span className="font-semibold">Ghi chú người báo cáo:</span> {r.note}
                    </p>
                  )}
                </div>

                {/* Reporter & Target User Info + Actions */}
                <div className="flex flex-wrap items-center justify-between gap-3 pt-1 text-xs">
                  <div className="flex flex-wrap gap-x-5 gap-y-1 text-slate-600 dark:text-slate-400">
                    <span>
                      <strong>Người báo cáo:</strong> {r.reporterName}{" "}
                      {r.reporterEmail ? `(${r.reporterEmail})` : ""}
                    </span>
                    {r.targetUserName && (
                      <span>
                        <strong>Đối tượng:</strong> {r.targetUserName}{" "}
                        {r.targetUserEmail ? `(${r.targetUserEmail})` : ""}
                        {r.targetUserActive === false && (
                          <span className="ml-1.5 px-1.5 py-0.5 rounded bg-rose-500/15 text-rose-500 text-[10px] font-bold">
                            ĐÃ KHÓA
                          </span>
                        )}
                      </span>
                    )}
                  </div>

                  {r.status === "OPEN" ? (
                    <div className="flex flex-wrap items-center gap-2">
                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => handleResolve(r, "DISMISS")}
                        className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-semibold border border-slate-300 dark:border-slate-700 text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 cursor-pointer disabled:opacity-50"
                      >
                        <XCircle className="w-3.5 h-3.5" />
                        <span>Bỏ qua</span>
                      </button>
                      {(r.targetType === "MESSAGE" || r.targetType === "REVIEW") && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleResolve(r, "HIDE_CONTENT")}
                          className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-semibold bg-amber-500 hover:bg-amber-600 text-white cursor-pointer disabled:opacity-50"
                        >
                          <EyeOff className="w-3.5 h-3.5" />
                          <span>Ẩn nội dung</span>
                        </button>
                      )}
                      {r.targetUserId && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleResolve(r, "LOCK_USER")}
                          className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-semibold bg-rose-600 hover:bg-rose-700 text-white cursor-pointer disabled:opacity-50"
                        >
                          <Lock className="w-3.5 h-3.5" />
                          <span>Khóa tài khoản</span>
                        </button>
                      )}
                    </div>
                  ) : (
                    <div className="text-[11px] text-slate-400">
                      Xử lý bởi {r.resolvedByName || "Admin"}{" "}
                      {r.resolvedAt ? `lúc ${new Date(r.resolvedAt).toLocaleString("vi-VN")}` : ""}
                    </div>
                  )}
                </div>
              </div>
            );
          })
        )}
      </div>
    </div>
  );
}
