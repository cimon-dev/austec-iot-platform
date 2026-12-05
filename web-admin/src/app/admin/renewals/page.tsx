"use client";

import React, { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import {
  CalendarClock,
  AlertTriangle,
  CheckCircle2,
  Infinity as InfinityIcon,
  Search,
  RefreshCw,
  Phone,
  Mail,
  MapPin,
  Cpu,
  MessageSquare,
  Sparkles,
} from "lucide-react";
import { toast } from "sonner";
import { getApiBaseUrl } from "@/context/apiConfig";

interface ExpiringDeviceItem {
  id: string;
  hardwareId: string;
  deviceName: string;
  deviceType: string;
  modelName: string;
  isOnline: boolean;
  addressDisplay: string;
  ownerId: string | null;
  ownerName: string;
  ownerPhone: string;
  ownerEmail: string;
  ownerAddress: string;
  subscriptionType: "LIMITED" | "PERPETUAL";
  subscriptionExpiresAt: string | null;
  subscriptionStatus: "EXPIRED" | "ACTIVE" | "LIFETIME";
  expiryState: "EXPIRED" | "EXPIRING_SOON" | "ACTIVE" | "LIFETIME";
  isPerpetual: boolean;
  isExpired: boolean;
  isExpiringSoon: boolean;
  daysRemaining: number | null;
}

interface ExpirySummary {
  expiredCount: number;
  expiringSoonCount: number;
  activeLimitedCount: number;
  lifetimeCount: number;
  totalAssigned: number;
}

function formatVnDate(iso?: string | null): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (isNaN(d.getTime())) return iso.slice(0, 10);
  return `${String(d.getDate()).padStart(2, "0")}/${String(d.getMonth() + 1).padStart(2, "0")}/${d.getFullYear()}`;
}

export default function AdminHardwareRenewalsPage() {
  const [items, setItems] = useState<ExpiringDeviceItem[]>([]);
  const [summary, setSummary] = useState<ExpirySummary>({
    expiredCount: 0,
    expiringSoonCount: 0,
    activeLimitedCount: 0,
    lifetimeCount: 0,
    totalAssigned: 0,
  });
  const [statusFilter, setStatusFilter] = useState<string>("ATTENTION");
  const [daysWindow, setDaysWindow] = useState<number>(30);
  const [search, setSearch] = useState<string>("");
  const [loading, setLoading] = useState<boolean>(true);
  const [renewingHwId, setRenewingHwId] = useState<string | null>(null);

  const fetchList = useCallback(async () => {
    setLoading(true);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const params = new URLSearchParams({
        status: statusFilter,
        days: String(daysWindow),
      });
      if (search.trim()) params.set("search", search.trim());
      const res = await fetch(`${getApiBaseUrl()}/api/admin/devices/expiring?${params.toString()}`, {
        headers: { Authorization: `Bearer ${token}` },
      });
      const data = await res.json();
      if (res.ok && data.success) {
        setItems(Array.isArray(data.items) ? data.items : []);
        if (data.summary) setSummary(data.summary);
      } else {
        toast.error(data.error || "Không thể tải danh sách thiết bị cần gia hạn.");
      }
    } catch {
      toast.error("Lỗi kết nối máy chủ.");
    } finally {
      setLoading(false);
    }
  }, [statusFilter, daysWindow, search]);

  useEffect(() => {
    const timer = setTimeout(() => {
      fetchList();
    }, 200);
    return () => clearTimeout(timer);
  }, [fetchList]);

  const handleQuickRenew = async (item: ExpiringDeviceItem, months: number, isPerpetual: boolean) => {
    const label = isPerpetual
      ? `nâng cấp "${item.deviceName}" (${item.hardwareId}) lên TRỌN ĐỜI`
      : `gia hạn phần cứng "${item.deviceName}" (${item.hardwareId}) thêm ${months} tháng`;
    if (typeof window !== "undefined" && !window.confirm(`Xác nhận ${label}?`)) return;

    setRenewingHwId(item.hardwareId);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const res = await fetch(`${getApiBaseUrl()}/api/devices/${encodeURIComponent(item.hardwareId)}/renew`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ months, isPerpetual }),
      });
      const data = await res.json();
      if (res.ok && data.success) {
        toast.success(
          isPerpetual
            ? `Đã chuyển ${item.hardwareId} sang hạn Trọn đời!`
            : `Đã gia hạn ${item.hardwareId} thêm ${months} tháng thành công!`
        );
        fetchList();
      } else {
        toast.error(data.error || "Gia hạn thất bại.");
      }
    } catch {
      toast.error("Không thể kết nối máy chủ để gia hạn.");
    } finally {
      setRenewingHwId(null);
    }
  };

  return (
    <div className="flex flex-col h-full min-h-0 gap-3 overflow-hidden">
      {/* Header */}
      <div className="shrink-0 flex flex-wrap items-center justify-between gap-3 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl px-4 py-3">
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl bg-amber-500/12 text-amber-600 dark:text-amber-400 flex items-center justify-center">
            <CalendarClock className="w-5 h-5" />
          </div>
          <div>
            <h1 className="text-base font-bold text-slate-900 dark:text-white">
              Theo dõi Hết hạn &amp; Gia hạn Thiết bị (CSKH)
            </h1>
            <p className="text-xs text-slate-500 dark:text-slate-400">
              Quản lý tập trung khách hàng có thiết bị phần cứng đã hết hạn hoặc sắp hết hạn trong {daysWindow} ngày tới để chủ động liên hệ gia hạn.
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={fetchList}
          disabled={loading}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-slate-100 hover:bg-slate-200 dark:bg-slate-800 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-200 cursor-pointer"
        >
          <RefreshCw className={`w-3.5 h-3.5 ${loading ? "animate-spin" : ""}`} />
          <span>Làm mới</span>
        </button>
      </div>

      {/* KPI Cards */}
      <div className="shrink-0 grid grid-cols-2 lg:grid-cols-4 gap-2.5">
        <button
          type="button"
          onClick={() => setStatusFilter("EXPIRED")}
          className={`text-left p-3 rounded-xl border transition-all cursor-pointer ${
            statusFilter === "EXPIRED"
              ? "bg-rose-50 dark:bg-rose-950/40 border-rose-400"
              : "bg-white dark:bg-slate-900 border-slate-200 dark:border-slate-800 hover:border-rose-300"
          }`}
        >
          <div className="flex items-center justify-between text-xs text-rose-600 dark:text-rose-400 font-semibold">
            <span>Đã hết hạn phần cứng</span>
            <AlertTriangle className="w-4 h-4" />
          </div>
          <div className="text-2xl font-extrabold text-slate-900 dark:text-white mt-1">
            {summary.expiredCount}
          </div>
          <div className="text-[11px] text-slate-500 mt-0.5">Cần CSKH gọi ngay</div>
        </button>

        <button
          type="button"
          onClick={() => setStatusFilter("EXPIRING_SOON")}
          className={`text-left p-3 rounded-xl border transition-all cursor-pointer ${
            statusFilter === "EXPIRING_SOON"
              ? "bg-amber-50 dark:bg-amber-950/40 border-amber-400"
              : "bg-white dark:bg-slate-900 border-slate-200 dark:border-slate-800 hover:border-amber-300"
          }`}
        >
          <div className="flex items-center justify-between text-xs text-amber-600 dark:text-amber-400 font-semibold">
            <span>Sắp hết hạn (≤ {daysWindow} ngày)</span>
            <CalendarClock className="w-4 h-4" />
          </div>
          <div className="text-2xl font-extrabold text-slate-900 dark:text-white mt-1">
            {summary.expiringSoonCount}
          </div>
          <div className="text-[11px] text-slate-500 mt-0.5">Nhắc trước hạn 30 ngày</div>
        </button>

        <button
          type="button"
          onClick={() => setStatusFilter("LIMITED")}
          className={`text-left p-3 rounded-xl border transition-all cursor-pointer ${
            statusFilter === "LIMITED"
              ? "bg-emerald-50 dark:bg-emerald-950/30 border-emerald-400"
              : "bg-white dark:bg-slate-900 border-slate-200 dark:border-slate-800 hover:border-emerald-300"
          }`}
        >
          <div className="flex items-center justify-between text-xs text-emerald-600 dark:text-emerald-400 font-semibold">
            <span>Đang còn hạn (&gt; {daysWindow} ngày)</span>
            <CheckCircle2 className="w-4 h-4" />
          </div>
          <div className="text-2xl font-extrabold text-slate-900 dark:text-white mt-1">
            {summary.activeLimitedCount}
          </div>
          <div className="text-[11px] text-slate-500 mt-0.5">Thiết bị có thời hạn</div>
        </button>

        <button
          type="button"
          onClick={() => setStatusFilter("ALL")}
          className={`text-left p-3 rounded-xl border transition-all cursor-pointer ${
            statusFilter === "ALL"
              ? "bg-blue-50 dark:bg-blue-950/30 border-blue-400"
              : "bg-white dark:bg-slate-900 border-slate-200 dark:border-slate-800 hover:border-blue-300"
          }`}
        >
          <div className="flex items-center justify-between text-xs text-blue-600 dark:text-blue-400 font-semibold">
            <span>Trọn đời / Tổng đã gán</span>
            <InfinityIcon className="w-4 h-4" />
          </div>
          <div className="text-2xl font-extrabold text-slate-900 dark:text-white mt-1">
            {summary.lifetimeCount} <span className="text-sm font-semibold text-slate-400">/ {summary.totalAssigned}</span>
          </div>
          <div className="text-[11px] text-slate-500 mt-0.5">Xem toàn bộ khách hàng</div>
        </button>
      </div>

      {/* Filter Toolbar */}
      <div className="shrink-0 flex flex-wrap items-center gap-2">
        <div className="flex flex-wrap gap-1.5">
          {[
            { id: "ATTENTION", label: `Cần liên hệ (${summary.expiredCount + summary.expiringSoonCount})` },
            { id: "EXPIRED", label: "Đã hết hạn" },
            { id: "EXPIRING_SOON", label: `Sắp hết hạn ≤${daysWindow}N` },
            { id: "LIMITED", label: "Tất cả có thời hạn" },
            { id: "ALL", label: "Tất cả" },
          ].map((f) => (
            <button
              key={f.id}
              type="button"
              onClick={() => setStatusFilter(f.id)}
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors cursor-pointer ${
                statusFilter === f.id
                  ? "bg-blue-600 text-white"
                  : "bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200 dark:border-slate-800 hover:bg-slate-50 dark:hover:bg-slate-800"
              }`}
            >
              {f.label}
            </button>
          ))}
        </div>

        <div className="ml-auto flex flex-wrap items-center gap-2">
          <select
            value={daysWindow}
            onChange={(e) => setDaysWindow(Number(e.target.value))}
            className="text-xs px-2.5 py-1.5 rounded-lg bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 text-slate-700 dark:text-slate-200"
          >
            <option value={15}>Nhắc trước 15 ngày</option>
            <option value={30}>Nhắc trước 30 ngày</option>
            <option value={60}>Nhắc trước 60 ngày</option>
            <option value={90}>Nhắc trước 90 ngày</option>
          </select>

          <div className="relative">
            <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-1/2 -translate-y-1/2" />
            <input
              type="text"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Tìm tên khách, SĐT, email, mã TB..."
              className="pl-8 pr-3 py-1.5 text-xs rounded-lg bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 text-slate-800 dark:text-slate-100 w-64 focus:outline-none focus:border-blue-500"
            />
          </div>
        </div>
      </div>

      {/* Table */}
      <div className="flex-1 min-h-0 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl overflow-hidden flex flex-col">
        <div className="flex-1 overflow-auto">
          {loading ? (
            <div className="h-48 flex items-center justify-center text-xs text-slate-500">
              Đang tải dữ liệu thiết bị &amp; chủ sở hữu...
            </div>
          ) : items.length === 0 ? (
            <div className="h-56 flex flex-col items-center justify-center text-center p-6">
              <CheckCircle2 className="w-10 h-10 text-emerald-500 mb-2" />
              <p className="text-sm font-semibold text-slate-800 dark:text-slate-100">
                Không có thiết bị nào khớp bộ lọc hiện tại
              </p>
              <p className="text-xs text-slate-500 mt-1">
                Thử chuyển sang tab &quot;Tất cả&quot; để xem toàn bộ danh sách thiết bị đang hoạt động.
              </p>
            </div>
          ) : (
            <table className="w-full text-left border-collapse text-xs">
              <thead className="sticky top-0 z-10 bg-slate-50 dark:bg-slate-950 border-b border-slate-200 dark:border-slate-800 text-[11px] uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="py-2.5 px-3 font-semibold">Khách hàng / Chủ sở hữu</th>
                  <th className="py-2.5 px-3 font-semibold">Thiết bị phần cứng</th>
                  <th className="py-2.5 px-3 font-semibold">Hạn &amp; Trạng thái</th>
                  <th className="py-2.5 px-3 font-semibold text-right">Thao tác CSKH &amp; Gia hạn</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80">
                {items.map((item) => {
                  const busy = renewingHwId === item.hardwareId;
                  return (
                    <tr key={item.hardwareId} className="hover:bg-slate-50/70 dark:hover:bg-slate-800/40">
                      {/* Owner Info */}
                      <td className="py-3 px-3 align-top">
                        <div className="font-bold text-slate-900 dark:text-white text-[13px]">
                          {item.ownerName}
                        </div>
                        <div className="mt-1 space-y-0.5 text-[11.5px] text-slate-600 dark:text-slate-400">
                          {item.ownerPhone && (
                            <div className="flex items-center gap-1.5">
                              <Phone className="w-3 h-3 text-emerald-500 shrink-0" />
                              <a
                                href={`tel:${item.ownerPhone.replace(/\s+/g, "")}`}
                                className="font-semibold text-blue-600 dark:text-blue-400 hover:underline"
                              >
                                {item.ownerPhone}
                              </a>
                            </div>
                          )}
                          {item.ownerEmail && (
                            <div className="flex items-center gap-1.5">
                              <Mail className="w-3 h-3 text-slate-400 shrink-0" />
                              <span className="truncate max-w-[220px]">{item.ownerEmail}</span>
                            </div>
                          )}
                          {item.ownerAddress && (
                            <div className="flex items-center gap-1.5">
                              <MapPin className="w-3 h-3 text-slate-400 shrink-0" />
                              <span className="truncate max-w-[240px]">{item.ownerAddress}</span>
                            </div>
                          )}
                        </div>
                      </td>

                      {/* Device Info */}
                      <td className="py-3 px-3 align-top">
                        <div className="flex items-center gap-1.5">
                          <Cpu className="w-3.5 h-3.5 text-blue-500 shrink-0" />
                          <span className="font-bold text-slate-900 dark:text-white">{item.deviceName}</span>
                          <span
                            className={`inline-block w-2 h-2 rounded-full ${
                              item.isOnline ? "bg-emerald-500" : "bg-slate-400"
                            }`}
                            title={item.isOnline ? "Online" : "Offline"}
                          />
                        </div>
                        <div className="mt-1 text-[11px] font-mono text-slate-500 dark:text-slate-400">
                          ID: <span className="text-cyan-600 dark:text-cyan-400 font-semibold">{item.hardwareId}</span>
                        </div>
                        <div className="text-[11px] text-slate-500 mt-0.5">
                          {item.deviceType} • {item.modelName}
                        </div>
                      </td>

                      {/* Expiry Info */}
                      <td className="py-3 px-3 align-top">
                        {item.expiryState === "LIFETIME" ? (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-indigo-500/12 text-indigo-600 dark:text-indigo-400">
                            <InfinityIcon className="w-3.5 h-3.5" />
                            Trọn đời
                          </span>
                        ) : item.expiryState === "EXPIRED" ? (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-rose-500/15 text-rose-600 dark:text-rose-400">
                            <AlertTriangle className="w-3 h-3" />
                            {item.daysRemaining !== null && item.daysRemaining < 0
                              ? `Quá hạn ${Math.abs(item.daysRemaining)} ngày`
                              : "Đã hết hạn"}
                          </span>
                        ) : item.expiryState === "EXPIRING_SOON" ? (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-amber-500/18 text-amber-700 dark:text-amber-300">
                            <CalendarClock className="w-3 h-3" />
                            Còn {item.daysRemaining ?? 0} ngày
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-emerald-500/12 text-emerald-600 dark:text-emerald-400">
                            <CheckCircle2 className="w-3 h-3" />
                            Còn {item.daysRemaining ?? "—"} ngày
                          </span>
                        )}
                        <div className="text-[11.5px] text-slate-600 dark:text-slate-400 mt-1.5">
                          Hết hạn: <strong className="text-slate-800 dark:text-slate-200">{formatVnDate(item.subscriptionExpiresAt)}</strong>
                        </div>
                      </td>

                      {/* Quick Actions */}
                      <td className="py-3 px-3 align-top text-right">
                        <div className="flex flex-wrap items-center justify-end gap-1.5">
                          <button
                            type="button"
                            disabled={busy}
                            onClick={() => handleQuickRenew(item, 12, false)}
                            className="px-2.5 py-1 rounded-md text-[11px] font-bold bg-blue-600 hover:bg-blue-700 text-white cursor-pointer disabled:opacity-50"
                          >
                            +12 tháng
                          </button>
                          <button
                            type="button"
                            disabled={busy}
                            onClick={() => handleQuickRenew(item, 24, false)}
                            className="px-2.5 py-1 rounded-md text-[11px] font-bold bg-cyan-600 hover:bg-cyan-700 text-white cursor-pointer disabled:opacity-50"
                          >
                            +24 tháng
                          </button>
                          {!item.isPerpetual && (
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => handleQuickRenew(item, 0, true)}
                              className="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] font-semibold border border-indigo-300 dark:border-indigo-700 text-indigo-600 dark:text-indigo-400 hover:bg-indigo-50 dark:hover:bg-indigo-950/40 cursor-pointer disabled:opacity-50"
                            >
                              <Sparkles className="w-3 h-3" />
                              Trọn đời
                            </button>
                          )}
                          <Link
                            href="/admin/cskh"
                            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-md text-[11px] font-semibold bg-slate-100 hover:bg-slate-200 dark:bg-slate-800 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-200"
                          >
                            <MessageSquare className="w-3 h-3" />
                            CSKH
                          </Link>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          )}
        </div>
      </div>
    </div>
  );
}
