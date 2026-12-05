"use client";

import React, { useState, Suspense } from "react";
import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { useSidebar } from "../context/SidebarContext";
import { useLanguage } from "../context/LanguageContext";
import { useAuth } from "../context/AuthContext";
import { 
  LayoutDashboard, 
  Layers, 
  Cpu, 
  Sliders, 
  Box, 
  FileSpreadsheet, 
  Radio, 
  Headphones, 
  ShieldAlert, 
  Users, 
  ChevronLeft, 
  ChevronRight, 
  ChevronDown,
  LogOut,
  ShieldCheck,
  Server,
  Bell,
  Settings,
  UserCheck,
  KeyRound,
  ShoppingBag,
  UploadCloud,
  BookOpen,
  CalendarClock,
  Flag,
  X
} from "lucide-react";

import { usePermissions } from "../context/PermissionContext";

function SidebarNavigation({ 
  isCollapsed, 
  pathname,
  onNavigate
}: { 
  isCollapsed: boolean; 
  pathname: string;
  onNavigate?: () => void;
}) {
  const { t, language } = useLanguage();
  const { canView } = usePermissions();
  const searchParams = useSearchParams();
  const currentTab = searchParams.get("tab") || "list";

  const [deviceMenuOpen, setDeviceMenuOpen] = useState(true);
  const [userMenuOpen, setUserMenuOpen] = useState(true);

  const deviceSubmodules = [
    { id: "groups", label: language === "vi" ? "Nhóm sản phẩm" : "Product Groups", href: "/admin/devices?tab=groups", perm: canView("mod_dev") },
    { id: "types", label: language === "vi" ? "Loại phần cứng" : "Hardware Types", href: "/admin/devices?tab=types", perm: canView("mod_dev") },
    { id: "properties", label: language === "vi" ? "Từ điển thuộc tính" : "Schema Properties", href: "/admin/devices?tab=properties", perm: canView("mod_dev") },
    { id: "models", label: language === "vi" ? "Mẫu thương phẩm" : "Device Models", href: "/admin/devices?tab=models", perm: canView("mod_dev") },
    { id: "import", label: language === "vi" ? "Nhập kho & Tem QR" : "Excel & QR Decals", href: "/admin/devices?tab=import", perm: canView("mod_dev") },
    { id: "list", label: language === "vi" ? "Danh sách thiết bị" : "Device Inventory", href: "/admin/devices?tab=list", perm: canView("mod_dev") },
    { id: "firmware", label: language === "vi" ? "Quản lý Firmware & OTA" : "Firmware & OTA", href: "/admin/devices/firmware", perm: canView("mod_ota") || canView("mod_dev") },
  ].filter(s => s.perm);

  const userSubmodules = [
    { label: language === "vi" ? "Cán bộ quản trị" : "Admin Staff", href: "/admin/users/admin", perm: canView("mod_user") },
    { label: language === "vi" ? "Vai trò & Phân quyền" : "Roles & Permissions", href: "/admin/users/roles", perm: canView("mod_user") },
    { label: language === "vi" ? "Khách hàng" : "Customers", href: "/admin/customers?tab=accounts", perm: canView("mod_customer") || canView("mod_user") },
    { label: language === "vi" ? "Phân quyền Gia đình & TB" : "Family Access & RBAC", href: "/admin/customers?tab=matrix", perm: canView("mod_customer") || canView("mod_user") },
  ].filter(s => s.perm);

  return (
    <nav className="p-2 space-y-1.5 overflow-y-auto max-h-[calc(100vh-140px)]">
      {/* 1. Main Dashboard */}
      {canView("mod_dash") && (
        <div>
          <Link
            href="/admin/dashboard"
            onClick={onNavigate}
            className={`flex items-center ${isCollapsed ? "justify-center" : "gap-2.5"} px-2.5 py-1.5 rounded-lg text-xs transition-all group relative ${
              pathname === "/admin/dashboard"
                ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
            }`}
          >
            <LayoutDashboard className={`w-4 h-4 shrink-0 ${pathname === "/admin/dashboard" ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
            {!isCollapsed && <span className="truncate">{t("dashboard", "Dashboard Tổng quan")}</span>}
          </Link>
        </div>
      )}

      {/* 2. Device Management (Collapsible) */}
      {(canView("mod_dev") || canView("mod_ota")) && deviceSubmodules.length > 0 && (
        <div>
          {!isCollapsed ? (
            <div>
              <button
                type="button"
                onClick={() => setDeviceMenuOpen(!deviceMenuOpen)}
                className="w-full flex items-center justify-between px-2.5 py-1 text-[11px] font-bold uppercase tracking-wider text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white transition-colors cursor-pointer"
              >
                <span className="flex items-center gap-2">
                  <Radio className={`w-3.5 h-3.5 ${pathname.startsWith("/admin/devices") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  <span>{t("devices", "Quản lý thiết bị")}</span>
                </span>
                <ChevronDown className={`w-3.5 h-3.5 transition-transform duration-200 ${deviceMenuOpen ? "rotate-180" : ""}`} />
              </button>

              {deviceMenuOpen && (
                <div className="mt-0.5 space-y-0.5 pl-2 border-l border-slate-200 dark:border-slate-800 ml-2.5">
                  {deviceSubmodules.map((sub) => {
                    const isSubActive =
                      sub.id === "firmware"
                        ? pathname === "/admin/devices/firmware"
                        : pathname === "/admin/devices" && currentTab === sub.id;
                    return (
                      <Link
                        key={sub.id}
                        href={sub.href}
                        onClick={onNavigate}
                        className={`flex items-center px-2.5 py-1.5 rounded-md text-xs transition-colors ${
                          isSubActive
                            ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                            : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-slate-100 hover:bg-slate-100/80 dark:hover:bg-slate-800/50"
                        }`}
                      >
                        <span className={`w-1.5 h-1.5 rounded-full mr-2 shrink-0 ${isSubActive ? "bg-blue-600 dark:bg-blue-400" : "bg-transparent"}`} />
                        <span className="truncate">{sub.label}</span>
                      </Link>
                    );
                  })}
                </div>
              )}
            </div>
          ) : (
            <Link
              href="/admin/devices?tab=list"
              onClick={onNavigate}
              title="Quản lý thiết bị"
              className={`flex items-center justify-center p-2 rounded-lg transition-colors ${
                pathname.startsWith("/admin/devices")
                  ? "bg-[#EEF1F5] dark:bg-[#1C232E] border border-black/[0.06] dark:border-white/[0.08]"
                  : "text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"
              }`}
            >
              <Radio className={`w-4 h-4 ${pathname.startsWith("/admin/devices") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
            </Link>
          )}
        </div>
      )}

      {/* 3. User & Access Management (Collapsible) */}
      {(canView("mod_user") || canView("mod_customer")) && userSubmodules.length > 0 && (
        <div>
          {!isCollapsed ? (
            <div>
              <button
                type="button"
                onClick={() => setUserMenuOpen(!userMenuOpen)}
                className="w-full flex items-center justify-between px-2.5 py-1 text-[11px] font-bold uppercase tracking-wider text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white transition-colors cursor-pointer"
              >
                <span className="flex items-center gap-2">
                  <Users className={`w-3.5 h-3.5 ${pathname.startsWith("/admin/users") || pathname === "/admin/customers" ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  <span>Người dùng & Quyền</span>
                </span>
                <ChevronDown className={`w-3.5 h-3.5 transition-transform duration-200 ${userMenuOpen ? "rotate-180" : ""}`} />
              </button>

              {userMenuOpen && (
                <div className="mt-0.5 space-y-0.5 pl-2 border-l border-slate-200 dark:border-slate-800 ml-2.5">
                  {userSubmodules.map((sub) => {
                    const isSubActive = sub.href.includes("?tab=")
                      ? pathname === "/admin/customers" && (searchParams.get("tab") || "accounts") === sub.href.split("tab=")[1]
                      : pathname === sub.href;
                    return (
                      <Link
                        key={sub.href}
                        href={sub.href}
                        onClick={onNavigate}
                        className={`flex items-center px-2.5 py-1.5 rounded-md text-xs transition-colors ${
                          isSubActive
                            ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                            : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-slate-100 hover:bg-slate-100/80 dark:hover:bg-slate-800/50"
                        }`}
                      >
                        <span className={`w-1.5 h-1.5 rounded-full mr-2 shrink-0 ${isSubActive ? "bg-blue-600 dark:bg-blue-400" : "bg-transparent"}`} />
                        <span className="truncate">{sub.label}</span>
                      </Link>
                    );
                  })}
                </div>
              )}
            </div>
          ) : (
            <Link
              href="/admin/users/admin"
              onClick={onNavigate}
              title="Quản lý người dùng"
              className={`flex items-center justify-center p-2 rounded-lg transition-colors ${
                pathname.startsWith("/admin/users") || pathname === "/admin/customers"
                  ? "bg-[#EEF1F5] dark:bg-[#1C232E] border border-black/[0.06] dark:border-white/[0.08]"
                  : "text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"
              }`}
            >
              <Users className={`w-4 h-4 ${pathname.startsWith("/admin/users") || pathname === "/admin/customers" ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
            </Link>
          )}
        </div>
      )}

      {/* 4. Notification Center */}
      {canView("mod_noti") && (
        <div>
          <Link
            href="/admin/notifications"
            onClick={onNavigate}
            className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all group ${
              pathname === "/admin/notifications"
                ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
            }`}
          >
            <div className="flex items-center gap-2.5 overflow-hidden">
              <Bell className={`w-4 h-4 shrink-0 ${pathname === "/admin/notifications" ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
              {!isCollapsed && <span className="truncate">Thông Báo (Push Hub)</span>}
            </div>
          </Link>
        </div>
      )}

      {/* 5. Operations & Support */}
      {(canView("mod_cskh") || canView("mod_audit") || canView("mod_store") || canView("mod_guide")) && (
        <div className="pt-1">
          {!isCollapsed && (
            <div className="px-2.5 py-1 text-[11px] font-bold uppercase tracking-wider text-slate-500 dark:text-slate-400">
              {language === "vi" ? "Vận hành & Giám sát" : "Operations & Audit"}
            </div>
          )}

          <div className="space-y-0.5">
            {canView("mod_cskh") && (
              <Link
                href="/admin/cskh"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/cskh")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <Headphones className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/cskh") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && <span className="truncate">{t("cskhHub", "CSKH Hub & Live Chat")}</span>}
                </div>
              </Link>
            )}

            {(canView("mod_cskh") || canView("mod_dev")) && (
              <Link
                href="/admin/renewals"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/renewals")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <CalendarClock className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/renewals") ? "text-amber-600 dark:text-amber-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && (
                    <span className="truncate">
                      {language === "vi" ? "Gia Hạn Thiết Bị (CSKH)" : "Hardware Renewals"}
                    </span>
                  )}
                </div>
              </Link>
            )}

            {(canView("mod_cskh") || canView("mod_audit")) && (
              <Link
                href="/admin/moderation"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/moderation")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <Flag className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/moderation") ? "text-rose-600 dark:text-rose-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && (
                    <span className="truncate">
                      {language === "vi" ? "Kiểm Duyệt Nội Dung" : "Content Moderation"}
                    </span>
                  )}
                </div>
              </Link>
            )}

            {canView("mod_audit") && (
              <Link
                href="/admin/blackbox"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/blackbox")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <ShieldAlert className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/blackbox") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && <span className="truncate">{t("blackbox", "Hộp đen Kiểm toán")}</span>}
                </div>
              </Link>
            )}

            {(canView("mod_store") || canView("mod_dev")) && (
              <Link
                href="/admin/store"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/store")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <ShoppingBag className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/store") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && <span className="truncate">{language === "vi" ? "Gian Hàng & Thương Phẩm" : "Store & Catalog"}</span>}
                </div>
              </Link>
            )}

            {(canView("mod_guide") || canView("mod_dev")) && (
              <Link
                href="/admin/guides"
                onClick={onNavigate}
                className={`flex items-center ${isCollapsed ? "justify-center" : "justify-between"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
                  pathname.startsWith("/admin/guides")
                    ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                    : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                }`}
              >
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <BookOpen className={`w-4 h-4 shrink-0 ${pathname.startsWith("/admin/guides") ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
                  {!isCollapsed && <span className="truncate">{language === "vi" ? "Hướng Dẫn Lắp Đặt & Reset" : "Install & Reset Manuals"}</span>}
                </div>
              </Link>
            )}
          </div>
        </div>
      )}

      {/* 6. Settings */}
      {canView("mod_setting") && (
        <div className="pt-0.5">
          <Link
            href="/admin/settings"
            onClick={onNavigate}
            className={`flex items-center ${isCollapsed ? "justify-center" : "gap-2.5"} px-2.5 py-1.5 rounded-lg text-xs transition-all ${
              pathname === "/admin/settings"
                ? "bg-[#EEF1F5] dark:bg-[#1C232E] text-[#11161F] dark:text-[#F3F5F8] font-semibold border border-black/[0.06] dark:border-white/[0.08]"
                : "text-slate-600 dark:text-slate-400 font-medium hover:text-slate-900 dark:hover:text-white hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
            }`}
          >
            <Settings className={`w-4 h-4 shrink-0 ${pathname === "/admin/settings" ? "text-blue-600 dark:text-blue-400" : "text-slate-500 dark:text-slate-400"}`} />
            {!isCollapsed && <span className="truncate">Cài Đặt Hệ Thống</span>}
          </Link>
        </div>
      )}

      {/* 7. Switch to Customer Smart Home Web */}
      <div className="pt-2 border-t border-slate-200/70 dark:border-slate-800/70">
        <Link
          href="/"
          onClick={onNavigate}
          className="flex items-center gap-2.5 px-2.5 py-1.5 rounded-lg text-xs font-semibold text-blue-600 dark:text-blue-400 hover:bg-blue-500/10 transition-all"
          title="Chuyển sang Giao diện Web Người Dùng (/)"
        >
          <Server className="w-4 h-4 shrink-0" />
          {!isCollapsed && <span className="truncate">Web Người Dùng (/) &rarr;</span>}
        </Link>
      </div>
    </nav>
  );
}

export function Sidebar() {
  const { isCollapsed, toggleSidebar, isMobileOpen, closeMobileSidebar } = useSidebar();
  const { t, language } = useLanguage();
  const { user, logout } = useAuth();
  const pathname = usePathname();

  // Auto-close mobile sidebar when navigating to a new route
  React.useEffect(() => {
    closeMobileSidebar();
  }, [pathname]);

  return (
    <>
      {/* Mobile Backdrop Overlay */}
      {isMobileOpen && (
        <div
          className="fixed inset-0 z-40 bg-slate-950/60 backdrop-blur-xs md:hidden animate-in fade-in duration-200"
          onClick={closeMobileSidebar}
          aria-hidden="true"
        />
      )}

      {/* Responsive Sidebar / Mobile Drawer */}
      <aside
        className={`fixed md:static inset-y-0 left-0 z-50 flex flex-col justify-between transition-all duration-300 ease-in-out border-r
          bg-white/95 dark:bg-slate-950/95 backdrop-blur-md
          border-slate-200/80 dark:border-slate-800/70 shadow-2xl md:shadow-sm
          ${isMobileOpen ? "translate-x-0 w-72" : "-translate-x-full md:translate-x-0"}
          ${isCollapsed ? "md:w-20" : "md:w-64"}`}
      >
        {/* Top Header & Brand */}
        <div className="flex flex-col min-h-0 flex-1">
          <div
            className={`h-12 flex items-center border-b border-slate-200/80 dark:border-slate-800/70 shrink-0 ${
              isCollapsed && !isMobileOpen ? "justify-center px-2" : "justify-between px-3 md:px-4"
            }`}
          >
            <Link
              href="/admin"
              onClick={closeMobileSidebar}
              className="flex items-center gap-2.5 overflow-hidden group py-1"
              title="Austec Green Technology"
            >
              {(!isCollapsed || isMobileOpen) ? (
                <div className="flex items-center gap-2">
                  <img
                    src="/austec_logo_2026.svg"
                    alt="Austec Green Technology"
                    className="h-7 w-auto max-w-[165px] object-contain dark:brightness-110"
                  />
                </div>
              ) : (
                <div className="w-8 h-8 rounded-lg bg-[#1C232E] border border-white/10 flex items-center justify-center p-1 shadow-xs shrink-0">
                  <img
                    src="/logo-app.webp"
                    alt="Austec"
                    className="w-6 h-6 object-contain rounded"
                  />
                </div>
              )}
            </Link>

            {(!isCollapsed || isMobileOpen) && (
              <div className="flex items-center gap-1 shrink-0">
                {/* Close Button on Mobile Drawer */}
                <button
                  type="button"
                  onClick={closeMobileSidebar}
                  title="Đóng thanh điều hướng"
                  className="p-1.5 rounded-lg text-slate-500 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800/80 transition-colors md:hidden cursor-pointer"
                >
                  <X className="w-5 h-5" />
                </button>

                {/* Collapse Sidebar Button (Desktop only) */}
                <button
                  type="button"
                  onClick={toggleSidebar}
                  title={t("collapseSidebar", "Thu gọn sidebar")}
                  className="hidden md:flex p-1.5 rounded-lg text-slate-500 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800/80 transition-colors border border-transparent hover:border-slate-200 dark:hover:border-slate-700/60 cursor-pointer"
                >
                  <ChevronLeft className="w-4 h-4" />
                </button>
              </div>
            )}
          </div>

          {isCollapsed && !isMobileOpen && (
            <div className="hidden md:flex justify-center py-1.5 border-b border-slate-200/70 dark:border-slate-800/70 shrink-0">
              <button
                type="button"
                onClick={toggleSidebar}
                title={t("expandSidebar", "Mở rộng sidebar")}
                className="p-1.5 rounded-lg text-slate-500 hover:text-blue-600 dark:text-slate-400 dark:hover:text-blue-400 hover:bg-slate-100 dark:hover:bg-slate-800/80 transition-colors cursor-pointer"
              >
                <ChevronRight className="w-4 h-4" />
              </button>
            </div>
          )}

          {/* Navigation Items wrapped in Suspense for searchParams safe usage */}
          <Suspense fallback={<div className="p-4 text-xs text-slate-400">Loading nav...</div>}>
            <SidebarNavigation
              isCollapsed={isMobileOpen ? false : isCollapsed}
              pathname={pathname}
              onNavigate={closeMobileSidebar}
            />
          </Suspense>
        </div>

        {/* Bottom Infrastructure & User Identity */}
        <div className="p-2.5 border-t border-slate-200/80 dark:border-slate-800/70 bg-slate-50/80 dark:bg-slate-900/50 space-y-1.5">
          {!isCollapsed || isMobileOpen ? (
            <>
              <div className="flex items-center justify-between px-1 text-[11px] text-slate-500 dark:text-slate-400 font-mono">
                <span className="flex items-center gap-1.5">
                  <span className="w-2 h-2 rounded-full bg-emerald-500"></span>
                  <span>Austec Cloud</span>
                </span>
                <span className="text-emerald-600 dark:text-emerald-400 font-bold">LIVE</span>
              </div>

              <div className="flex items-center justify-between p-2 rounded-lg bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800/80 shadow-xs">
                <div className="flex items-center gap-2.5 overflow-hidden">
                  <div className="w-7 h-7 rounded-lg bg-zinc-950 dark:bg-zinc-100 text-white dark:text-zinc-950 font-bold flex items-center justify-center text-xs shrink-0">
                    {user?.fullName?.charAt(0) || "A"}
                  </div>
                  <div className="truncate">
                    <span className="text-xs font-semibold block text-slate-900 dark:text-slate-100 truncate">
                      {user?.fullName || "AUSTEC Admin"}
                    </span>
                    <span className="text-[10px] text-slate-500 dark:text-slate-400 block font-mono uppercase">
                      {user?.role || "Administrator"}
                    </span>
                  </div>
                </div>

                <button
                  onClick={logout}
                  title="Đăng xuất"
                  className="p-1.5 rounded-lg text-slate-400 hover:text-rose-500 hover:bg-rose-50 dark:hover:bg-rose-950/40 transition-colors shrink-0 cursor-pointer"
                >
                  <LogOut className="w-3.5 h-3.5" />
                </button>
              </div>
            </>
          ) : (
            <div className="flex flex-col items-center gap-2">
              <div 
                title={user?.fullName || "Admin"}
                className="w-8 h-8 rounded-lg bg-zinc-950 dark:bg-zinc-100 text-white dark:text-zinc-950 font-bold flex items-center justify-center text-xs"
              >
                {user?.fullName?.charAt(0) || "A"}
              </div>
              <button
                onClick={logout}
                title="Đăng xuất"
                className="p-2 rounded-lg text-slate-400 hover:text-rose-500 hover:bg-rose-50 dark:hover:bg-rose-950/40 transition-colors cursor-pointer"
              >
                <LogOut className="w-4 h-4" />
              </button>
            </div>
          )}
        </div>
      </aside>
    </>
  );
}
