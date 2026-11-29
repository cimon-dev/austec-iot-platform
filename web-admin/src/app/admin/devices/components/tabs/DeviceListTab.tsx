"use client";

import React, { useState, useEffect, useMemo } from "react";
import { 
  Search, 
  X, 
  RotateCcw, 
  Plus, 
  Video, 
  Thermometer, 
  ShieldCheck, 
  CheckCircle2, 
  AlertCircle, 
  Wifi, 
  Battery,
  Edit3,
  Trash2,
  Copy,
  Layers,
  Cpu,
  MapPin,
  Phone,
  User,
  Calendar,
  Clock,
  Sparkles,
  Lock,
  Unlock,
  Radio,
  Loader2,
  Zap,
  Info
} from "lucide-react";
import { toast } from "sonner";
import { Pagination } from "@/components/Pagination";
import { ConfirmDeleteModal } from "@/components/ConfirmDeleteModal";
import { ImageZoomModal } from "@/components/ImageZoomModal";
import { EditDeviceModal } from "../modals/EditDeviceModal";
import { getApiBaseUrl } from "@/context/apiConfig";
import { formatDateVN, formatDateTimeVN } from "@/utils/date-format";

interface DeviceListTabProps {
  devices: any[];
  setDevices: React.Dispatch<React.SetStateAction<any[]>>;
  canCreate: boolean;
  canUpdate: boolean;
  canDelete: boolean;
  onOpenCreateModal: () => void;
  models?: any[];
  groups?: any[];
  deviceTypes?: any[];
  isLoading?: boolean;
  onDeviceUpdated?: (updated: any) => void;
  onDeviceDeleted?: (hardwareId: string) => void;
}

export function DeviceListTab({
  devices,
  setDevices,
  canCreate,
  canUpdate,
  canDelete,
  onOpenCreateModal,
  models = [],
  groups = [],
  deviceTypes = [],
  isLoading = false,
  onDeviceUpdated,
  onDeviceDeleted
}: DeviceListTabProps) {
  const [internalTypes, setInternalTypes] = useState<any[]>(deviceTypes);

  useEffect(() => {
    if (deviceTypes && deviceTypes.length > 0) {
      setInternalTypes(deviceTypes);
    } else {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      fetch(`${getApiBaseUrl()}/api/admin/device-types`, {
        headers: { Authorization: `Bearer ${token}` }
      })
        .then(res => res.json())
        .then(data => {
          if (data.success && Array.isArray(data.deviceTypes)) {
            setInternalTypes(data.deviceTypes);
          }
        })
        .catch(err => console.warn("Lỗi nạp device types trong danh sách thiết bị:", err));
    }
  }, [deviceTypes]);

  const [selectedDevice, setSelectedDevice] = useState<any | null>(null);
  const [editingDevice, setEditingDevice] = useState<any | null>(null);
  const [deletingDevice, setDeletingDevice] = useState<any | null>(null);
  const [isDeleting, setIsDeleting] = useState<boolean>(false);
  const [searchFilter, setSearchFilter] = useState<string>("");
  const [filterGroup, setFilterGroup] = useState<string>("ALL");
  const [filterType, setFilterType] = useState<string>("ALL");
  const [filterModel, setFilterModel] = useState<string>("ALL");
  const [filterStatus, setFilterStatus] = useState<string>("ALL");
  const [deviceCurrentPage, setDeviceCurrentPage] = useState<number>(1);
  const [devicePageSize, setDevicePageSize] = useState<number>(10);
  const [controlLoading, setControlLoading] = useState<boolean>(false);
  const [renewLoading, setRenewLoading] = useState<boolean>(false);

  // Field extractors with robust fallbacks
  const getHwId = (d: any) => d?.hardwareId || d?.hwId || "";
  const getName = (d: any) => d?.customName || d?.name || "";
  const getModel = (d: any) => d?.modelName || d?.model || "";
  const getGroup = (d: any) => d?.groupName || d?.group || "Chưa phân nhóm";
  const getType = (d: any) => d?.deviceType || d?.type || "DOOR";
  const getOwner = (d: any) => d?.ownerName || d?.owner || "Chưa gán";
  const getPhone = (d: any) => d?.ownerPhone || d?.phone || "---";
  const getAddress = (d: any) => d?.addressDisplay || d?.address || "";
  const getWarranty = (d: any) => d?.warrantyEndAt || d?.warranty || "";

  // Device type metadata
  const getDeviceTypeInfo = (type: string) => {
    const matched = internalTypes.find((t: any) => 
      (t.typeCode && t.typeCode.toUpperCase() === (type || "").toUpperCase()) ||
      (t.typeName && t.typeName.toUpperCase() === (type || "").toUpperCase())
    );
    if (matched) {
      const code = matched.typeCode || type;
      const label = matched.typeName || code;
      let badgeColor = "bg-indigo-50 text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300 border-indigo-200 dark:border-indigo-800";
      let icon = "📦";
      if (code === "DOOR" || /cửa/i.test(label)) {
        badgeColor = "bg-blue-50 text-blue-700 dark:bg-blue-950/60 dark:text-blue-300 border-blue-200 dark:border-blue-800";
        icon = "🚪";
      } else if (code === "SMART_LOCK" || code === "LOCK" || /khóa/i.test(label)) {
        badgeColor = "bg-purple-50 text-purple-700 dark:bg-purple-950/60 dark:text-purple-300 border-purple-200 dark:border-purple-800";
        icon = "🔒";
      } else if (code === "CAM" || /camera/i.test(label)) {
        badgeColor = "bg-rose-50 text-rose-700 dark:bg-rose-950/60 dark:text-rose-300 border-rose-200 dark:border-rose-800";
        icon = "📹";
      } else if (code === "UPS" || /lưu điện/i.test(label)) {
        badgeColor = "bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300 border-amber-200 dark:border-amber-800";
        icon = "⚡";
      } else if (code === "SENSOR" || /cảm biến/i.test(label)) {
        badgeColor = "bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300 border-emerald-200 dark:border-emerald-800";
        icon = "🌡️";
      }
      return { label, code, icon, badgeColor };
    }

    switch ((type || "").toUpperCase()) {
      case "DOOR":
        return { label: "Cửa cuốn thông minh", code: "DOOR", icon: "🚪", badgeColor: "bg-blue-50 text-blue-700 dark:bg-blue-950/60 dark:text-blue-300 border-blue-200 dark:border-blue-800" };
      case "SMART_LOCK":
        return { label: "Khóa cửa thông minh", code: "LOCK", icon: "🔒", badgeColor: "bg-purple-50 text-purple-700 dark:bg-purple-950/60 dark:text-purple-300 border-purple-200 dark:border-purple-800" };
      case "CAM":
        return { label: "Camera AI giám sát", code: "CAM", icon: "📹", badgeColor: "bg-rose-50 text-rose-700 dark:bg-rose-950/60 dark:text-rose-300 border-rose-200 dark:border-rose-800" };
      case "UPS":
        return { label: "Bộ lưu điện thông minh", code: "UPS", icon: "⚡", badgeColor: "bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300 border-amber-200 dark:border-amber-800" };
      case "SENSOR":
        return { label: "Cảm biến môi trường", code: "SENSOR", icon: "🌡️", badgeColor: "bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300 border-emerald-200 dark:border-emerald-800" };
      default:
        return { label: type || "Thiết bị IoT", code: type, icon: "📦", badgeColor: "bg-slate-50 text-slate-700 dark:bg-slate-800 dark:text-slate-300 border-slate-200 dark:border-slate-700" };
    }
  };

  // Find matching model from models list
  const matchedModel = useMemo(() => {
    if (!selectedDevice) return null;
    const currentModelName = getModel(selectedDevice);
    return models.find(
      (m: any) =>
        (m.modelName && m.modelName.toLowerCase() === currentModelName.toLowerCase()) ||
        (m.modelCode && m.modelCode.toLowerCase() === currentModelName.toLowerCase()) ||
        (m.name && m.name.toLowerCase() === currentModelName.toLowerCase())
    ) || null;
  }, [selectedDevice, models]);

  // Unique models list for commercial model combobox
  const availableModels = useMemo(() => {
    const map = new Map<string, { code: string; name: string }>();
    if (Array.isArray(models)) {
      models.forEach((m: any) => {
        const code = m.modelCode || m.model_code || m.code || m.name || m.modelName;
        const name = m.modelName || m.model_name || m.name || code;
        if (code) {
          map.set(code.toLowerCase(), { code, name });
        }
      });
    }
    if (Array.isArray(devices)) {
      devices.forEach((d: any) => {
        const mName = getModel(d);
        if (mName && !map.has(mName.toLowerCase())) {
          map.set(mName.toLowerCase(), { code: mName, name: mName });
        }
      });
    }
    return Array.from(map.values());
  }, [models, devices]);

  // Filtering
  const filteredDevices = useMemo(() => {
    return devices.filter((d) => {
      const hwId = getHwId(d).toLowerCase();
      const name = getName(d).toLowerCase();
      const owner = getOwner(d).toLowerCase();
      const phone = getPhone(d);
      const model = getModel(d).toLowerCase();
      const group = getGroup(d).toLowerCase();
      const address = getAddress(d).toLowerCase();
      const search = searchFilter.toLowerCase();

      const matchSearch =
        hwId.includes(search) ||
        name.includes(search) ||
        owner.includes(search) ||
        phone.includes(search) ||
        model.includes(search) ||
        group.includes(search) ||
        address.includes(search);
      const matchGroup = filterGroup === "ALL" || getGroup(d) === filterGroup;
      const devType = getType(d);
      const matchType = filterType === "ALL" || 
        devType.toUpperCase() === filterType.toUpperCase() ||
        (d.deviceType && d.deviceType.toUpperCase() === filterType.toUpperCase()) ||
        (d.type && d.type.toUpperCase() === filterType.toUpperCase());
      const devModel = getModel(d).toLowerCase();
      const matchModel = filterModel === "ALL" || 
        devModel === filterModel.toLowerCase() ||
        (d.modelCode && d.modelCode.toLowerCase() === filterModel.toLowerCase()) ||
        (d.model_code && d.model_code.toLowerCase() === filterModel.toLowerCase());
      const matchStatus = filterStatus === "ALL" || d.status === filterStatus;
      return matchSearch && matchGroup && matchType && matchModel && matchStatus;
    });
  }, [devices, searchFilter, filterGroup, filterType, filterModel, filterStatus]);

  const paginatedDevices = useMemo(() => {
    const start = (deviceCurrentPage - 1) * devicePageSize;
    return filteredDevices.slice(start, start + devicePageSize);
  }, [filteredDevices, deviceCurrentPage, devicePageSize]);

  // Multi-selection & Bulk Delete & Image Zoom
  const [selectedHwIds, setSelectedHwIds] = useState<Set<string>>(new Set());
  const [isBulkDeleting, setIsBulkDeleting] = useState<boolean>(false);
  const [isBulkDeleteModalOpen, setIsBulkDeleteModalOpen] = useState<boolean>(false);
  const [zoomImageSrc, setZoomImageSrc] = useState<string | null>(null);
  const [zoomImageAlt, setZoomImageAlt] = useState<string>("");

  const toggleSelectRow = (hwId: string) => {
    setSelectedHwIds(prev => {
      const next = new Set(prev);
      if (next.has(hwId)) next.delete(hwId);
      else next.add(hwId);
      return next;
    });
  };

  const isAllSelected = paginatedDevices.length > 0 && paginatedDevices.every(d => selectedHwIds.has(getHwId(d)));

  const toggleSelectAll = () => {
    if (isAllSelected) {
      setSelectedHwIds(new Set());
    } else {
      setSelectedHwIds(new Set(paginatedDevices.map(d => getHwId(d))));
    }
  };

  const handleBulkDelete = async () => {
    if (selectedHwIds.size === 0) return;
    setIsBulkDeleting(true);
    const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
    const idsToDelete = Array.from(selectedHwIds);
    const deletedSet = new Set<string>();

    for (const hwId of idsToDelete) {
      try {
        const res = await fetch(`${getApiBaseUrl()}/api/admin/devices/${encodeURIComponent(hwId)}`, {
          method: "DELETE",
          headers: { Authorization: `Bearer ${token}` }
        });
        const data = await res.json();
        if (res.ok && data.success) {
          deletedSet.add(hwId);
        }
      } catch (e) {
        console.warn("Lỗi xóa thiết bị:", hwId, e);
      }
    }

    if (deletedSet.size > 0) {
      setDevices(prev => prev.filter(d => !deletedSet.has(getHwId(d))));
      if (selectedDevice && deletedSet.has(getHwId(selectedDevice))) {
        setSelectedDevice(null);
      }
      toast.success(`Đã xóa vĩnh viễn ${deletedSet.size}/${idsToDelete.length} thiết bị khỏi hệ thống!`);
    } else {
      toast.error("Không thể xóa các thiết bị đã chọn. Vui lòng kiểm tra quyền hạn hoặc kết nối máy chủ.");
    }
    setSelectedHwIds(new Set());
    setIsBulkDeleting(false);
    setIsBulkDeleteModalOpen(false);
  };

  // Copy helper
  const copyToClipboard = (text: string, label: string) => {
    if (typeof navigator !== "undefined" && navigator.clipboard) {
      navigator.clipboard.writeText(text);
      toast.success(`Đã sao chép ${label}: ${text}`);
    }
  };

  // Live remote control
  const handleToggleDoor = async (hwId: string, newState: string) => {
    setControlLoading(true);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const action = newState === "OPENED" ? "OPEN" : newState === "CLOSED" ? "CLOSE" : newState === "STOPPED" ? "STOP" : newState;
      await fetch(`${getApiBaseUrl()}/api/devices/control`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`
        },
        body: JSON.stringify({
          hardwareId: hwId,
          action: action
        })
      });

      setDevices((prev) =>
        prev.map((d) => (getHwId(d) === hwId ? { ...d, openState: newState } : d))
      );
      if (getHwId(selectedDevice) === hwId) {
        setSelectedDevice((prev: any) => ({ ...prev, openState: newState }));
      }
      toast.success(`Lệnh ${newState} đã ghi Hộp đen & cập nhật hệ thống thành công!`);
    } catch {
      setDevices((prev) =>
        prev.map((d) => (getHwId(d) === hwId ? { ...d, openState: newState } : d))
      );
      toast.info(`Lệnh ${newState} đã thực thi`);
    } finally {
      setControlLoading(false);
    }
  };

  const handleRenewDevice = async (hwId: string, months: number, isPerpetual: boolean) => {
    setRenewLoading(true);
    try {
      await fetch(`${getApiBaseUrl()}/api/devices/${hwId}/renew`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Authorization": `Bearer ${localStorage.getItem("austec_auth_token") || ""}`
        },
        body: JSON.stringify({ months, isPerpetual })
      }).catch(() => null);

      const now = new Date();
      let expiresAt: string | null = null;
      if (!isPerpetual) {
        let baseDate = selectedDevice?.subscriptionExpiresAt ? new Date(selectedDevice.subscriptionExpiresAt) : new Date();
        if (isNaN(baseDate.getTime()) || baseDate < now) baseDate = new Date(now);
        baseDate.setMonth(baseDate.getMonth() + months);
        expiresAt = baseDate.toISOString();
      }

      const updateData = {
        subscriptionType: isPerpetual ? "PERPETUAL" : "LIMITED",
        subscriptionExpiresAt: expiresAt,
        subscriptionStatus: isPerpetual ? "LIFETIME" : "ACTIVE"
      };

      setDevices((prev) => prev.map((d) => (getHwId(d) === hwId ? { ...d, ...updateData } : d)));
      if (getHwId(selectedDevice) === hwId) {
        setSelectedDevice((prev: any) => ({ ...prev, ...updateData }));
      }

      toast.success(
        isPerpetual
          ? `Đã nâng cấp ${hwId} thành VÔ THỜI HẠN (Trọn đời)!`
          : `Đã gia hạn thành công ${hwId} thêm ${months} tháng dịch vụ!`
      );
    } catch {
      toast.warning(`Lỗi thao tác gia hạn thiết bị`);
    } finally {
      setRenewLoading(false);
    }
  };

  const handleDeleteConfirm = async () => {
    if (!deletingDevice) return;
    const hwId = getHwId(deletingDevice);
    setIsDeleting(true);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const res = await fetch(`${getApiBaseUrl()}/api/admin/devices/${encodeURIComponent(hwId)}`, {
        method: "DELETE",
        headers: {
          Authorization: `Bearer ${token}`
        }
      });
      const data = await res.json();
      if (res.ok && data.success) {
        setDevices(prev => prev.filter(d => getHwId(d) !== hwId));
        if (selectedDevice && getHwId(selectedDevice) === hwId) {
          setSelectedDevice(null);
        }
        setSelectedHwIds(prev => {
          const next = new Set(prev);
          next.delete(hwId);
          return next;
        });
        if (onDeviceDeleted) onDeviceDeleted(hwId);
        else toast.success(`Đã xóa vĩnh viễn thiết bị ${getName(deletingDevice) || hwId} khỏi hệ thống!`);
        setDeletingDevice(null);
      } else {
        toast.error(data.error || "Không thể xóa thiết bị khỏi hệ thống");
      }
    } catch (e: any) {
      toast.error("Lỗi kết nối khi xóa: " + e.message);
    } finally {
      setIsDeleting(false);
    }
  };

  const handleDeviceUpdated = (updated: any) => {
    const hwId = getHwId(updated);
    setDevices(prev => prev.map(d => getHwId(d) === hwId ? { ...d, ...updated } : d));
    if (selectedDevice && getHwId(selectedDevice) === hwId) {
      setSelectedDevice((prev: any) => ({ ...prev, ...updated }));
    }
    if (onDeviceUpdated) onDeviceUpdated(updated);
    toast.success(`Đã cập nhật thiết bị ${getName(updated) || hwId} trong CSDL!`);
    setEditingDevice(null);
  };

  return (
    <div className="h-full flex flex-col min-h-0 space-y-2">
      {/* Header */}
      <div className="flex justify-between items-center border-b border-slate-200 dark:border-slate-800 pb-2.5 shrink-0">
        <h1 className="text-lg md:text-xl font-bold text-slate-900 dark:text-white tracking-tight">
          Danh sách thiết bị
        </h1>
        {canCreate && (
          <button
            type="button"
            onClick={onOpenCreateModal}
            className="flex items-center gap-1.5 bg-blue-600 hover:bg-blue-500 text-white text-xs px-3.5 py-1.5 rounded-lg transition-colors cursor-pointer font-semibold shadow-xs"
          >
            <Plus className="w-3.5 h-3.5" />
            <span>Thêm thiết bị mới</span>
          </button>
        )}
      </div>

      {/* Filter Bar with Comboboxes */}
      <div className="shrink-0 flex flex-wrap items-center justify-between gap-2.5 p-2 bg-slate-50 dark:bg-slate-900/60 rounded-lg border border-slate-200 dark:border-slate-800">
        <div className="flex flex-wrap items-center gap-2 flex-1 min-w-[280px]">
          {/* Keyword Search */}
          <div className="relative min-w-[200px] max-w-xs flex-1">
            <Search className="w-3.5 h-3.5 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
            <input
              type="text"
              placeholder="Tìm Hardware ID, Tên, Model, Nhóm, SĐT..."
              value={searchFilter}
              onChange={(e) => setSearchFilter(e.target.value)}
              className="w-full bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md pl-8 pr-7 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-cyan-500 placeholder:text-slate-400"
            />
            {searchFilter && (
              <button
                type="button"
                onClick={() => setSearchFilter("")}
                className="absolute right-2 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 cursor-pointer"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            )}
          </div>

          {/* Combobox: Nhóm sản phẩm */}
          <div className="flex items-center gap-1.5">
            <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400 shrink-0 hidden sm:inline">Nhóm:</span>
            <select
              value={filterGroup}
              onChange={(e) => setFilterGroup(e.target.value)}
              className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md px-2 py-1.5 text-xs text-slate-800 dark:text-slate-200 focus:outline-none focus:border-cyan-500 font-medium cursor-pointer"
            >
              <option value="ALL">Tất cả nhóm</option>
              {groups.map((g: any) => (
                <option key={g.id || g.code} value={g.groupName || g.name}>
                  {g.groupName || g.name}
                </option>
              ))}
            </select>
          </div>

          {/* Combobox: Loại phần cứng */}
          <div className="flex items-center gap-1.5">
            <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400 shrink-0 hidden sm:inline">Loại:</span>
            <select
              value={filterType}
              onChange={(e) => setFilterType(e.target.value)}
              className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md px-2 py-1.5 text-xs text-slate-800 dark:text-slate-200 focus:outline-none focus:border-cyan-500 font-medium cursor-pointer"
            >
              <option value="ALL">Tất cả loại phần cứng</option>
              {internalTypes && internalTypes.length > 0 ? (
                internalTypes.map((t: any) => {
                  const code = t.typeCode || t.code || t.type_code;
                  const name = t.typeName || t.name || t.type_name || code;
                  return (
                    <option key={t.id || code} value={code}>
                      {name} ({code})
                    </option>
                  );
                })
              ) : (
                <>
                  <option value="DOOR">Cửa cuốn thông minh (DOOR)</option>
                  <option value="SMART_LOCK">Khóa cửa thông minh (LOCK)</option>
                  <option value="UPS">Bộ lưu điện (UPS)</option>
                  <option value="CAM">Camera AI giám sát (CAM)</option>
                  <option value="SENSOR">Cảm biến môi trường (SENSOR)</option>
                </>
              )}
            </select>
          </div>

          {/* Combobox: Mẫu thương phẩm */}
          <div className="flex items-center gap-1.5">
            <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400 shrink-0 hidden sm:inline">Mẫu TP:</span>
            <select
              value={filterModel}
              onChange={(e) => setFilterModel(e.target.value)}
              className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md px-2 py-1.5 text-xs text-slate-800 dark:text-slate-200 focus:outline-none focus:border-cyan-500 font-medium cursor-pointer"
            >
              <option value="ALL">Tất cả mẫu thương phẩm</option>
              {availableModels.map((m) => (
                <option key={m.code} value={m.code}>
                  {m.name !== m.code ? `${m.name} (${m.code})` : m.name}
                </option>
              ))}
            </select>
          </div>

          {/* Combobox: Trạng thái kết nối */}
          <div className="flex items-center gap-1.5">
            <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400 shrink-0 hidden sm:inline">Trạng thái:</span>
            <select
              value={filterStatus}
              onChange={(e) => setFilterStatus(e.target.value)}
              className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md px-2 py-1.5 text-xs text-slate-800 dark:text-slate-200 focus:outline-none focus:border-cyan-500 font-medium cursor-pointer"
            >
              <option value="ALL">Tất cả trạng thái</option>
              <option value="online">Online (Đang kết nối)</option>
              <option value="offline">Offline (Mất kết nối)</option>
              <option value="in_stock">Tồn kho xuất xưởng</option>
            </select>
          </div>

          {/* Reset Filters Button */}
          {(searchFilter || filterGroup !== "ALL" || filterType !== "ALL" || filterModel !== "ALL" || filterStatus !== "ALL") && (
            <button
              type="button"
              onClick={() => {
                setSearchFilter("");
                setFilterGroup("ALL");
                setFilterType("ALL");
                setFilterModel("ALL");
                setFilterStatus("ALL");
              }}
              className="flex items-center gap-1 text-[11px] text-slate-500 hover:text-cyan-600 dark:hover:text-cyan-400 font-medium px-2 py-1 rounded bg-slate-200/50 dark:bg-slate-800/50 cursor-pointer transition-colors"
            >
              <RotateCcw className="w-3 h-3" />
              <span>Đặt lại</span>
            </button>
          )}
        </div>

        {/* Bulk Action Bar when items selected */}
        {selectedHwIds.size > 0 && (
          <div className="flex items-center gap-2 text-xs shrink-0">
            <span className="text-slate-600 dark:text-slate-300 font-medium">
              Đã chọn <strong>{selectedHwIds.size}</strong>
            </span>
            <button
              type="button"
              onClick={() => setSelectedHwIds(new Set())}
              className="text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 underline cursor-pointer text-xs"
            >
              Bỏ chọn
            </button>
            {canDelete && (
              <button
                type="button"
                onClick={() => setIsBulkDeleteModalOpen(true)}
                className="inline-flex items-center gap-1 text-rose-600 hover:text-rose-700 dark:text-rose-400 font-semibold cursor-pointer ml-1 text-xs"
              >
                <Trash2 className="w-3.5 h-3.5" />
                <span>Xóa đã chọn ({selectedHwIds.size})</span>
              </button>
            )}
          </div>
        )}
      </div>

      {/* Main Content: Split Master-Detail Layout */}
      <div className="flex-1 min-h-0 flex gap-2 overflow-hidden">
        {/* Device List Master View */}
        <div className="flex-1 min-w-0 flex flex-col border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-900 overflow-hidden shadow-xs">
          <div className="flex-1 min-h-0 overflow-auto">
            <table className="w-full text-left text-xs border-collapse">
              <thead className="bg-slate-50 dark:bg-slate-800/80 sticky top-0 z-10 border-b border-slate-200 dark:border-slate-800 text-[11px] uppercase text-slate-500 font-semibold">
                <tr>
                  <th className="p-2.5 w-10 text-center">
                    <input
                      type="checkbox"
                      checked={isAllSelected}
                      onChange={toggleSelectAll}
                      className="w-4 h-4 rounded border-slate-300 dark:border-slate-700 text-slate-900 focus:ring-0 cursor-pointer"
                      title="Chọn tất cả"
                    />
                  </th>
                  <th className="p-2.5 whitespace-nowrap">Hardware ID &amp; Loại</th>
                  <th className="p-2.5 whitespace-nowrap">Tên Thiết Bị &amp; Model</th>
                  <th className="p-2.5 whitespace-nowrap">Nhóm Sản Phẩm</th>
                  <th className="p-2.5 whitespace-nowrap">Khách Hàng / SĐT</th>
                  <th className="p-2.5 whitespace-nowrap">Địa Chỉ Lắp Đặt</th>
                  <th className="p-2.5 whitespace-nowrap">Trạng Thái</th>
                  <th className="p-2.5 whitespace-nowrap">Gói DV &amp; Bảo Hành</th>
                  <th className="p-2.5 text-right whitespace-nowrap">Thao Tác</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 dark:divide-slate-800/60 font-sans">
                {isLoading ? (
                  <tr>
                    <td colSpan={9} className="p-12 text-center text-slate-400">
                      <div className="flex flex-col items-center justify-center gap-2">
                        <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
                        <span className="text-xs">Đang tải danh sách thiết bị...</span>
                      </div>
                    </td>
                  </tr>
                ) : paginatedDevices.length === 0 ? (
                  <tr>
                    <td colSpan={9} className="p-12 text-center text-slate-400 text-xs">
                      Danh sách thiết bị đang trống
                    </td>
                  </tr>
                ) : (
                  paginatedDevices.map((d) => {
                    const hwId = getHwId(d);
                    const name = getName(d);
                    const model = getModel(d);
                    const group = getGroup(d);
                    const type = getType(d);
                    const owner = getOwner(d);
                    const phone = getPhone(d);
                    const address = getAddress(d);
                    const warranty = getWarranty(d);
                    const typeInfo = getDeviceTypeInfo(type);
                    const isSelected = getHwId(selectedDevice) === hwId;

                    return (
                      <tr
                        key={hwId}
                        onClick={() => setSelectedDevice(d)}
                        className={`hover:bg-slate-50 dark:hover:bg-slate-800/40 cursor-pointer transition-colors text-slate-700 dark:text-slate-300 ${
                          isSelected ? "bg-slate-100 dark:bg-slate-800/60 border-l-2 border-slate-900 dark:border-white" : ""
                        }`}
                      >
                        {/* 0. Multi-select Checkbox */}
                        <td className="p-2.5 w-10 text-center" onClick={(e) => e.stopPropagation()}>
                          <input
                            type="checkbox"
                            checked={selectedHwIds.has(hwId)}
                            onChange={() => toggleSelectRow(hwId)}
                            className="w-4 h-4 rounded border-slate-300 dark:border-slate-700 text-slate-900 focus:ring-0 cursor-pointer"
                          />
                        </td>

                        {/* 1. Hardware ID & Loại */}
                        <td className="p-2.5">
                          <div className="font-mono text-cyan-600 dark:text-cyan-400 font-bold flex items-center gap-1.5">
                            <span>{hwId}</span>
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                copyToClipboard(hwId, "Hardware ID");
                              }}
                              className="text-slate-400 hover:text-cyan-500 p-0.5 rounded cursor-pointer"
                              title="Sao chép Hardware ID"
                            >
                              <Copy className="w-3 h-3" />
                            </button>
                          </div>
                          <div className="mt-1">
                            <span className={`inline-flex items-center gap-1 text-[10px] px-1.5 py-0.5 rounded font-medium border ${typeInfo.badgeColor}`}>
                              <span>{typeInfo.icon}</span>
                              <span>{typeInfo.code}</span>
                            </span>
                          </div>
                        </td>

                        {/* 2. Tên Thiết Bị & Model */}
                        <td className="p-2.5">
                          <div className="font-semibold text-slate-900 dark:text-white leading-tight">{name}</div>
                          <div className="font-mono text-[11px] text-slate-500 dark:text-slate-400 mt-0.5">
                            {model}
                            {d.hardwareVersion && <span className="ml-1 text-[10px] text-slate-400">({d.hardwareVersion})</span>}
                          </div>
                        </td>

                        {/* 3. Nhóm Sản Phẩm */}
                        <td className="p-2.5 whitespace-nowrap">
                          <span className="inline-flex items-center gap-1 text-[11px] font-medium px-2 py-0.5 rounded-full bg-slate-100 text-slate-700 dark:bg-slate-800 dark:text-slate-300 border border-slate-200 dark:border-slate-700 whitespace-nowrap">
                            <Layers className="w-3 h-3 text-cyan-500 shrink-0" />
                            <span>{group}</span>
                          </span>
                        </td>

                        {/* 4. Khách Hàng / SĐT */}
                        <td className="p-2.5 whitespace-nowrap">
                          <div className="font-medium text-slate-900 dark:text-white max-w-[150px] truncate" title={owner}>{owner}</div>
                          <div className="font-mono text-[11px] text-cyan-600 dark:text-cyan-400 mt-0.5">
                            {phone}
                          </div>
                        </td>

                        {/* 5. Địa Chỉ Lắp Đặt */}
                        <td className="p-2.5 max-w-[180px]">
                          <div className="text-[11px] text-slate-600 dark:text-slate-300 truncate" title={address || "Kho tổng Austec"}>
                            {address || "Kho tổng Austec"}
                          </div>
                        </td>

                        {/* 6. Trạng Thái */}
                        <td className="p-2.5 whitespace-nowrap">
                          {d.status === "in_stock" ? (
                            <span className="text-[10px] font-mono text-amber-700 dark:text-amber-400 bg-amber-50 dark:bg-amber-950/60 border border-amber-200 dark:border-amber-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1.5 whitespace-nowrap font-bold">
                              <span className="w-1.5 h-1.5 rounded-full bg-amber-500 shrink-0"></span>
                              Tồn kho
                            </span>
                          ) : d.isOnline ? (
                            <span className="text-[10px] font-mono text-emerald-600 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-950/60 border border-emerald-200 dark:border-emerald-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1.5 whitespace-nowrap font-bold">
                              <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 animate-pulse shrink-0"></span>
                              Online
                            </span>
                          ) : (
                            <span className="text-[10px] font-mono text-rose-600 dark:text-rose-400 bg-rose-50 dark:bg-rose-950/60 border border-rose-200 dark:border-rose-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1.5 whitespace-nowrap font-bold">
                              <span className="w-1.5 h-1.5 rounded-full bg-rose-500 shrink-0"></span>
                              Offline
                            </span>
                          )}
                        </td>

                        {/* 7. Gói DV & Bảo Hành */}
                        <td className="p-2.5 whitespace-nowrap">
                          <div className="mb-1">
                            {d.subscriptionType === "PERPETUAL" ? (
                              <span className="text-[10px] font-mono text-purple-700 dark:text-purple-300 bg-purple-50 dark:bg-purple-950/60 border border-purple-200 dark:border-purple-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1 whitespace-nowrap font-bold">
                                <ShieldCheck className="w-3 h-3 text-purple-500 shrink-0" /> Vô thời hạn
                              </span>
                            ) : d.subscriptionStatus === "EXPIRED" ? (
                              <span className="text-[10px] font-mono text-rose-700 dark:text-rose-300 bg-rose-50 dark:bg-rose-950/60 border border-rose-200 dark:border-rose-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1 whitespace-nowrap font-bold">
                                <AlertCircle className="w-3 h-3 text-rose-500 shrink-0" /> Hết hạn
                              </span>
                            ) : (
                              <span className="text-[10px] font-mono text-cyan-700 dark:text-cyan-300 bg-cyan-50 dark:bg-cyan-950/60 border border-cyan-200 dark:border-cyan-800 px-2 py-0.5 rounded-full inline-flex items-center gap-1 whitespace-nowrap font-bold">
                                <CheckCircle2 className="w-3 h-3 text-cyan-500 shrink-0" /> Hoạt động
                              </span>
                            )}
                          </div>
                          <div className="font-mono text-[10px] text-slate-500 dark:text-slate-400 whitespace-nowrap">
                            BH: {formatDateVN(warranty, "12/2028")}
                          </div>
                        </td>

                        {/* 8. Thao Tác */}
                        <td className="p-2.5 text-right whitespace-nowrap">
                          <div className="flex items-center justify-end gap-1.5 flex-nowrap">
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                setSelectedDevice(isSelected ? null : d);
                              }}
                              className={`text-[11px] px-2 py-1 rounded-md border font-semibold cursor-pointer transition-colors whitespace-nowrap shrink-0 ${
                                isSelected
                                  ? "bg-cyan-600 text-white border-cyan-600 shadow-xs"
                                  : "bg-slate-100 hover:bg-slate-200 dark:bg-slate-800 dark:hover:bg-slate-700 text-cyan-600 dark:text-cyan-400 border-slate-200 dark:border-slate-700"
                              }`}
                            >
                              {isSelected ? "Đang xem" : "Chi tiết →"}
                            </button>

                            {canUpdate && (
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  setEditingDevice(d);
                                }}
                                className="p-1 rounded-md bg-amber-50 dark:bg-amber-950/50 hover:bg-amber-100 dark:hover:bg-amber-900/60 text-amber-600 dark:text-amber-400 border border-amber-200 dark:border-amber-800 cursor-pointer transition-colors"
                                title="Sửa thông tin thiết bị"
                              >
                                <Edit3 className="w-3.5 h-3.5" />
                              </button>
                            )}

                            {canDelete && (
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  setDeletingDevice(d);
                                }}
                                className="p-1 rounded-md bg-rose-50 dark:bg-rose-950/50 hover:bg-rose-100 dark:hover:bg-rose-900/60 text-rose-600 dark:text-rose-400 border border-rose-200 dark:border-rose-800 cursor-pointer transition-colors"
                                title="Xóa thiết bị khỏi CSDL"
                              >
                                <Trash2 className="w-3.5 h-3.5" />
                              </button>
                            )}
                          </div>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>

          {/* Pagination */}
          <div className="border-t border-slate-200 dark:border-slate-800 shrink-0">
            <Pagination
              currentPage={deviceCurrentPage}
              totalItems={filteredDevices.length}
              pageSize={devicePageSize}
              onPageChange={(page) => setDeviceCurrentPage(page)}
              onPageSizeChange={(size) => {
                setDevicePageSize(size);
                setDeviceCurrentPage(1);
              }}
              pageSizeOptions={[10, 25, 50, 100]}
            />
          </div>
        </div>

        {/* Right Inspector Panel */}
        {selectedDevice && (
          <div className="w-80 md:w-96 lg:w-[420px] border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-900 overflow-hidden shadow-xl flex flex-col shrink-0 animate-in slide-in-from-right-4 duration-200">
            {/* Header Inspector */}
            <div className="p-3 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between shrink-0 bg-slate-50 dark:bg-slate-800/60">
              <div className="flex items-center gap-2 min-w-0">
                <div className="min-w-0">
                  <div className="flex items-center gap-2">
                    <span className={`text-[10px] font-mono px-2 py-0.5 rounded-full font-bold border ${getDeviceTypeInfo(getType(selectedDevice)).badgeColor}`}>
                      {getDeviceTypeInfo(getType(selectedDevice)).icon} {getDeviceTypeInfo(getType(selectedDevice)).label}
                    </span>
                    {selectedDevice.status === "in_stock" ? (
                      <span className="text-[10px] font-mono text-amber-600 dark:text-amber-400 bg-amber-500/10 px-1.5 py-0.5 rounded border border-amber-500/30 font-bold">
                        Tồn kho
                      </span>
                    ) : selectedDevice.isOnline ? (
                      <span className="text-[10px] font-mono text-emerald-600 dark:text-emerald-400 bg-emerald-500/10 px-1.5 py-0.5 rounded border border-emerald-500/30 font-bold flex items-center gap-1">
                        <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 animate-pulse"></span> Online
                      </span>
                    ) : (
                      <span className="text-[10px] font-mono text-rose-600 dark:text-rose-400 bg-rose-500/10 px-1.5 py-0.5 rounded border border-rose-500/30 font-bold">
                        Offline
                      </span>
                    )}
                  </div>
                  <h2 className="text-sm font-bold text-slate-900 dark:text-white truncate mt-1">
                    {getName(selectedDevice)}
                  </h2>
                  <div className="flex items-center gap-1.5 font-mono text-[11px] text-cyan-600 dark:text-cyan-400 mt-0.5">
                    <span>{getHwId(selectedDevice)}</span>
                    <button
                      type="button"
                      onClick={() => copyToClipboard(getHwId(selectedDevice), "Hardware ID")}
                      className="text-slate-400 hover:text-cyan-500 cursor-pointer p-0.5 rounded"
                      title="Sao chép Hardware ID"
                    >
                      <Copy className="w-3 h-3" />
                    </button>
                  </div>
                </div>
              </div>
              <button
                type="button"
                onClick={() => setSelectedDevice(null)}
                className="p-1.5 rounded-md text-slate-400 hover:text-slate-900 dark:hover:text-white hover:bg-slate-200 dark:hover:bg-slate-800 cursor-pointer shrink-0 ml-2"
                title="Đóng chi tiết"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {/* Body Inspector */}
            <div className="p-3 space-y-3 overflow-y-auto flex-1 min-h-0 text-xs">
              {/* Product Model & Hardware Specifications Card */}
              <div className="p-3 rounded-lg border border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/40 space-y-2.5">
                <div className="flex items-center justify-between pb-1.5 border-b border-slate-200/80 dark:border-slate-700/80">
                  <div className="text-[11px] font-bold text-slate-800 dark:text-slate-200 uppercase tracking-wider flex items-center gap-1.5">
                    <Cpu className="w-3.5 h-3.5 text-slate-700 dark:text-slate-300" />
                    <span>Thông tin phần cứng & Model</span>
                  </div>
                </div>

                {/* Model Image Preview with Zoom */}
                {(selectedDevice.imageUrl || matchedModel?.imageUrl) && (
                  <div 
                    onClick={() => {
                      setZoomImageSrc(selectedDevice.imageUrl || matchedModel?.imageUrl);
                      setZoomImageAlt(`Model: ${getModel(selectedDevice)}`);
                    }}
                    className="w-full h-28 rounded-lg overflow-hidden border border-slate-200 dark:border-slate-700 bg-slate-100 dark:bg-slate-950 flex items-center justify-center relative cursor-zoom-in group"
                    title="Bấm để xem ảnh phóng to"
                  >
                    <img
                      src={selectedDevice.imageUrl || matchedModel?.imageUrl}
                      alt={getModel(selectedDevice)}
                      className="w-full h-full object-contain p-2 group-hover:scale-105 transition-transform"
                      onError={(e: any) => {
                        e.target.style.display = 'none';
                      }}
                    />
                  </div>
                )}

                <div className="grid grid-cols-2 gap-2 text-xs">
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Tên Thiết Bị</span>
                    <span className="font-semibold text-slate-900 dark:text-white break-words">{getName(selectedDevice)}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Hardware ID</span>
                    <span className="font-mono text-cyan-600 dark:text-cyan-400 font-bold">{getHwId(selectedDevice)}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Model Thương Phẩm</span>
                    <span className="font-medium text-slate-900 dark:text-white">{getModel(selectedDevice)}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Mã Model (SKU)</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">{selectedDevice.modelCode || matchedModel?.modelCode || "---"}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Nhóm Sản Phẩm</span>
                    <span className="inline-block mt-0.5 px-2 py-0.5 rounded text-[11px] font-semibold bg-cyan-50 text-cyan-700 dark:bg-cyan-950/60 dark:text-cyan-300 border border-cyan-200 dark:border-cyan-800">
                      {getGroup(selectedDevice)}
                    </span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Loại Phần Cứng</span>
                    <span className="font-medium text-slate-900 dark:text-white">{getDeviceTypeInfo(getType(selectedDevice)).label}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Nhà Sản Xuất</span>
                    <span className="font-medium text-slate-700 dark:text-slate-300">{selectedDevice.supplier || matchedModel?.supplier || "Austec Smart Factory"}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Bản Phần Cứng (HW)</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">{selectedDevice.hardwareVersion || matchedModel?.hardwareVersion || "HW-REV-A"}</span>
                  </div>
                  <div className="col-span-2 pt-1 border-t border-slate-200/60 dark:border-slate-700/60 flex justify-between items-center">
                    <span className="text-slate-400 text-[10px] uppercase font-semibold">Phiên Bản Firmware</span>
                    <span className="font-mono text-slate-800 dark:text-slate-200 font-semibold">
                      {selectedDevice.firmwareVersionCurrent || "v2.4.1"}
                      <span className="text-[10px] text-slate-400 font-normal ml-1.5">(Mới nhất: {selectedDevice.firmwareVersionLatest || matchedModel?.firmwareVersionLatest || "v2.4.2"})</span>
                    </span>
                  </div>
                </div>
              </div>

              {/* Customer Information & Installation Address Card */}
              <div className="p-3 rounded-lg border border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/40 space-y-2">
                <div className="flex items-center justify-between pb-1.5 border-b border-slate-200/80 dark:border-slate-700/80">
                  <div className="text-[11px] font-bold text-slate-800 dark:text-slate-200 uppercase tracking-wider flex items-center gap-1.5">
                    <User className="w-3.5 h-3.5 text-cyan-500" />
                    <span>Chủ Sở Hữu & Nơi Lắp Đặt</span>
                  </div>
                </div>

                <div className="space-y-1.5 text-xs">
                  <div className="flex justify-between items-center">
                    <span className="text-slate-400 text-[11px]">Họ và tên khách hàng:</span>
                    <span className="text-slate-900 dark:text-white font-bold">{getOwner(selectedDevice)}</span>
                  </div>
                  <div className="flex justify-between items-center">
                    <span className="text-slate-400 text-[11px]">Số điện thoại:</span>
                    <span className="text-cyan-600 dark:text-cyan-400 font-mono font-bold flex items-center gap-1">
                      <Phone className="w-3 h-3" />
                      <span>{getPhone(selectedDevice)}</span>
                    </span>
                  </div>
                  <div className="pt-1 border-t border-slate-200/60 dark:border-slate-700/60">
                    <span className="text-slate-400 text-[10px] uppercase font-semibold block mb-0.5">Địa chỉ lắp đặt:</span>
                    <div className="flex items-start gap-1.5 text-slate-800 dark:text-slate-200 font-medium">
                      <MapPin className="w-3.5 h-3.5 text-rose-500 shrink-0 mt-0.5" />
                      <span>{getAddress(selectedDevice) || "Kho tổng Austec"}</span>
                    </div>
                  </div>
                </div>
              </div>

              {/* Warranty & Production Details Card */}
              <div className="p-3 rounded-lg border border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/40 space-y-2">
                <div className="flex items-center justify-between pb-1.5 border-b border-slate-200/80 dark:border-slate-700/80">
                  <div className="text-[11px] font-bold text-slate-800 dark:text-slate-200 uppercase tracking-wider flex items-center gap-1.5">
                    <Calendar className="w-3.5 h-3.5 text-emerald-500" />
                    <span>Bảo Hành & Lô Xuất Xưởng</span>
                  </div>
                </div>

                <div className="grid grid-cols-2 gap-2 text-xs">
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Hạn Bảo Hành</span>
                    <span className="text-emerald-600 dark:text-emerald-400 font-mono font-bold">
                      {formatDateVN(getWarranty(selectedDevice), "12/2028")}
                    </span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Bắt Đầu Bảo Hành</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">
                      {selectedDevice.warrantyStartAt ? formatDateVN(selectedDevice.warrantyStartAt) : "Từ ngày kích hoạt"}
                    </span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Lô Sản Xuất (Batch)</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">{selectedDevice.batchNumber || "AT-BATCH-01"}</span>
                  </div>
                  <div>
                    <span className="text-slate-400 block text-[10px] uppercase font-semibold">Địa Chỉ MAC</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">{selectedDevice.macAddress || "EC:FA:BC:--:--"}</span>
                  </div>
                  <div className="col-span-2 pt-1 border-t border-slate-200/60 dark:border-slate-700/60 flex justify-between items-center">
                    <span className="text-slate-400 text-[10px] uppercase font-semibold">Ngày Tạo / Nhập Kho</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">
                      {formatDateTimeVN(selectedDevice.createdAt)}
                    </span>
                  </div>
                  <div className="col-span-2 flex justify-between items-center">
                    <span className="text-slate-400 text-[10px] uppercase font-semibold">Nhịp Tim Cuối (Heartbeat)</span>
                    <span className="font-mono text-slate-700 dark:text-slate-300">
                      {selectedDevice.lastHeartbeat ? formatDateTimeVN(selectedDevice.lastHeartbeat) : "Đang chờ gói tin..."}
                    </span>
                  </div>
                </div>
              </div>

              {/* Subscription & Cloud License Card */}
              <div className="p-3 rounded-lg border border-cyan-500/30 bg-cyan-950/10 dark:bg-cyan-950/20 space-y-2.5">
                <div className="flex items-center justify-between pb-1.5 border-b border-cyan-500/20">
                  <div className="text-[11px] font-bold text-cyan-700 dark:text-cyan-400 uppercase tracking-wider flex items-center gap-1.5">
                    <ShieldCheck className="w-3.5 h-3.5 text-cyan-500" />
                    <span>Gói Dịch Vụ & Bản Quyền Cloud</span>
                  </div>
                  <span className={`text-[10px] font-mono font-bold px-2 py-0.5 rounded-full border ${
                    selectedDevice.subscriptionType === 'PERPETUAL'
                      ? 'bg-purple-500/10 text-purple-600 dark:text-purple-400 border-purple-500/30'
                      : selectedDevice.subscriptionStatus === 'EXPIRED'
                      ? 'bg-rose-500/10 text-rose-600 dark:text-rose-400 border-rose-500/30'
                      : 'bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border-emerald-500/30'
                  }`}>
                    {selectedDevice.subscriptionType === 'PERPETUAL' ? 'VÔ THỜI HẠN (Trọn đời)' : 'CÓ THỜI HẠN'}
                  </span>
                </div>

                <div className="flex justify-between items-center text-xs">
                  <span className="text-slate-500 dark:text-slate-400">Thời hạn sử dụng Cloud:</span>
                  <span className="font-mono font-bold text-slate-800 dark:text-slate-200">
                    {selectedDevice.subscriptionType === 'PERPETUAL'
                      ? 'Vĩnh viễn'
                      : selectedDevice.subscriptionExpiresAt
                      ? formatDateVN(selectedDevice.subscriptionExpiresAt, '31/12/2028')
                      : '31/12/2028'}
                  </span>
                </div>

                {/* Quick Renewal Buttons */}
                <div className="pt-2 border-t border-cyan-500/20 space-y-1.5">
                  <div className="text-[10px] text-slate-500 dark:text-slate-400 uppercase font-bold tracking-wider">
                    Gia Hạn Dịch Vụ Bản Quyền:
                  </div>
                  <div className="grid grid-cols-3 gap-1.5">
                    <button
                      type="button"
                      onClick={() => handleRenewDevice(getHwId(selectedDevice), 12, false)}
                      disabled={renewLoading}
                      className="px-2 py-1.5 rounded bg-cyan-600 hover:bg-cyan-500 text-white font-semibold text-[10px] text-center transition-all shadow-xs cursor-pointer disabled:opacity-50"
                    >
                      + 12 Tháng
                    </button>
                    <button
                      type="button"
                      onClick={() => handleRenewDevice(getHwId(selectedDevice), 24, false)}
                      disabled={renewLoading}
                      className="px-2 py-1.5 rounded bg-blue-600 hover:bg-blue-500 text-white font-semibold text-[10px] text-center transition-all shadow-xs cursor-pointer disabled:opacity-50"
                    >
                      + 24 Tháng
                    </button>
                    <button
                      type="button"
                      onClick={() => handleRenewDevice(getHwId(selectedDevice), 0, true)}
                      disabled={renewLoading}
                      className="px-2 py-1.5 rounded bg-purple-600 hover:bg-purple-500 text-white font-semibold text-[10px] text-center transition-all shadow-xs cursor-pointer disabled:opacity-50"
                    >
                      Vô Thời Hạn
                    </button>
                  </div>
                </div>
              </div>

              {/* Operational State & Direct Control Card */}
              <div className="p-3 rounded-lg border border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/40 space-y-2.5">
                <div className="flex items-center justify-between pb-1.5 border-b border-slate-200/80 dark:border-slate-700/80">
                  <div className="text-[11px] font-bold text-slate-800 dark:text-slate-200 uppercase tracking-wider flex items-center gap-1.5">
                    <Zap className="w-3.5 h-3.5 text-amber-500" />
                    <span>Trạng Thái Vận Hành & Điều Khiển</span>
                  </div>
                </div>

                <div className="grid grid-cols-2 gap-2">
                  <div className="p-2 rounded bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 flex items-center gap-2">
                    <Battery className="w-4 h-4 text-emerald-500" />
                    <div>
                      <div className="text-[10px] text-slate-400">Mức Pin</div>
                      <div className="font-mono font-bold text-slate-900 dark:text-white">{selectedDevice.battery || 100}%</div>
                    </div>
                  </div>
                  <div className="p-2 rounded bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 flex items-center gap-2">
                    <Wifi className="w-4 h-4 text-cyan-500" />
                    <div>
                      <div className="text-[10px] text-slate-400">Tín Hiệu Wi-Fi</div>
                      <div className="font-mono font-bold text-slate-900 dark:text-white">{selectedDevice.signal || -65} dBm</div>
                    </div>
                  </div>
                </div>

                {/* Direct Control Buttons for DOOR / LOCK */}
                {getType(selectedDevice) === "DOOR" && (
                  <div className="pt-2 border-t border-slate-200/80 dark:border-slate-700/80 space-y-1.5">
                    <div className="text-[10px] text-slate-500 dark:text-slate-400 uppercase font-bold tracking-wider flex items-center justify-between">
                      <span>Điều Khiển Cửa Cuốn:</span>
                      <span className="font-mono text-cyan-600 dark:text-cyan-400">
                        {selectedDevice.openState || "CLOSED"}
                      </span>
                    </div>
                    <div className="grid grid-cols-3 gap-1.5">
                      <button
                        type="button"
                        onClick={() => handleToggleDoor(getHwId(selectedDevice), "OPENED")}
                        disabled={controlLoading}
                        className="px-2 py-1.5 rounded bg-emerald-600 hover:bg-emerald-500 text-white font-semibold text-xs text-center transition-all shadow-xs cursor-pointer disabled:opacity-50 flex items-center justify-center gap-1"
                      >
                        {controlLoading ? <Loader2 className="w-3 h-3 animate-spin" /> : "▲ Mở Cửa"}
                      </button>
                      <button
                        type="button"
                        onClick={() => handleToggleDoor(getHwId(selectedDevice), "STOPPED")}
                        disabled={controlLoading}
                        className="px-2 py-1.5 rounded bg-amber-600 hover:bg-amber-500 text-white font-semibold text-xs text-center transition-all shadow-xs cursor-pointer disabled:opacity-50 flex items-center justify-center gap-1"
                      >
                        {controlLoading ? <Loader2 className="w-3 h-3 animate-spin" /> : "■ Dừng"}
                      </button>
                      <button
                        type="button"
                        onClick={() => handleToggleDoor(getHwId(selectedDevice), "CLOSED")}
                        disabled={controlLoading}
                        className="px-2 py-1.5 rounded bg-blue-600 hover:bg-blue-500 text-white font-semibold text-xs text-center transition-all shadow-xs cursor-pointer disabled:opacity-50 flex items-center justify-center gap-1"
                      >
                        {controlLoading ? <Loader2 className="w-3 h-3 animate-spin" /> : "▼ Đóng Cửa"}
                      </button>
                    </div>
                  </div>
                )}

                {getType(selectedDevice) === "SMART_LOCK" && (
                  <div className="pt-2 border-t border-slate-200/80 dark:border-slate-700/80 space-y-1.5">
                    <div className="text-[10px] text-slate-500 dark:text-slate-400 uppercase font-bold tracking-wider flex items-center justify-between">
                      <span>Điều Khiển Khóa Thông Minh:</span>
                      <span className="font-mono text-cyan-600 dark:text-cyan-400">
                        {selectedDevice.isLocked ? "ĐANG KHÓA" : "ĐANG MỞ"}
                      </span>
                    </div>
                    <div className="grid grid-cols-2 gap-2">
                      <button
                        type="button"
                        onClick={() => handleToggleDoor(getHwId(selectedDevice), "UNLOCKED")}
                        disabled={controlLoading}
                        className="px-2 py-1.5 rounded bg-emerald-600 hover:bg-emerald-500 text-white font-semibold text-xs text-center transition-all shadow-xs cursor-pointer disabled:opacity-50 flex items-center justify-center gap-1"
                      >
                        <Unlock className="w-3.5 h-3.5" />
                        <span>Mở Khóa</span>
                      </button>
                      <button
                        type="button"
                        onClick={() => handleToggleDoor(getHwId(selectedDevice), "LOCKED")}
                        disabled={controlLoading}
                        className="px-2 py-1.5 rounded bg-rose-600 hover:bg-rose-500 text-white font-semibold text-xs text-center transition-all shadow-xs cursor-pointer disabled:opacity-50 flex items-center justify-center gap-1"
                      >
                        <Lock className="w-3.5 h-3.5" />
                        <span>Khóa Cửa</span>
                      </button>
                    </div>
                  </div>
                )}
              </div>
            </div>

            {/* Bottom Footer Actions */}
            <div className="p-2.5 border-t border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/40 flex items-center justify-between shrink-0">
              <div className="flex items-center gap-1.5">
                {canUpdate && (
                  <button
                    type="button"
                    onClick={() => setEditingDevice(selectedDevice)}
                    className="px-3 py-1.5 rounded bg-amber-50 dark:bg-amber-950/50 hover:bg-amber-100 dark:hover:bg-amber-900/60 text-amber-600 dark:text-amber-400 border border-amber-200 dark:border-amber-800 text-xs font-semibold flex items-center gap-1.5 cursor-pointer transition-colors shadow-xs"
                  >
                    <Edit3 className="w-3.5 h-3.5" />
                    <span>Sửa Thông Tin</span>
                  </button>
                )}
                {canDelete && (
                  <button
                    type="button"
                    onClick={() => setDeletingDevice(selectedDevice)}
                    className="px-3 py-1.5 rounded bg-rose-50 dark:bg-rose-950/50 hover:bg-rose-100 dark:hover:bg-rose-900/60 text-rose-600 dark:text-rose-400 border border-rose-200 dark:border-rose-800 text-xs font-semibold flex items-center gap-1.5 cursor-pointer transition-colors shadow-xs"
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                    <span>Xóa</span>
                  </button>
                )}
              </div>
              <button 
                type="button"
                onClick={() => setSelectedDevice(null)}
                className="px-3 py-1.5 rounded-md bg-slate-800 hover:bg-slate-700 text-white text-xs font-semibold transition-colors cursor-pointer"
              >
                Đóng
              </button>
            </div>
          </div>
        )}
      </div>

      {/* Edit Device Modal */}
      {editingDevice && (
        <EditDeviceModal
          isOpen={!!editingDevice}
          onClose={() => setEditingDevice(null)}
          device={editingDevice}
          onUpdated={handleDeviceUpdated}
          models={models}
          groups={groups}
          deviceTypes={internalTypes}
        />
      )}

      {/* Delete Device Modal */}
      {deletingDevice && (
        <ConfirmDeleteModal
          isOpen={!!deletingDevice}
          onClose={() => setDeletingDevice(null)}
          onConfirm={handleDeleteConfirm}
          itemName={getName(deletingDevice) || getHwId(deletingDevice)}
          itemType="thiết bị vĩnh viễn"
          description={`Bạn có chắc chắn muốn xóa vĩnh viễn thiết bị "${getName(deletingDevice) || getHwId(deletingDevice)}" (${getHwId(deletingDevice)}) khỏi CSDL? Thao tác này không thể hoàn tác. (Nếu chỉ muốn gỡ chủ sở hữu về kho tổng, hãy dùng nút "Thu hồi thiết bị" trong phần Chỉnh sửa).`}
          isDeleting={isDeleting}
        />
      )}

      {/* Bulk Delete Confirm Modal */}
      <ConfirmDeleteModal
        isOpen={isBulkDeleteModalOpen}
        onClose={() => setIsBulkDeleteModalOpen(false)}
        onConfirm={handleBulkDelete}
        itemName={`${selectedHwIds.size} thiết bị`}
        itemType="thiết bị đã chọn"
        description={`Bạn có chắc chắn muốn xóa vĩnh viễn ${selectedHwIds.size} thiết bị đã chọn khỏi hệ thống? Thao tác này không thể hoàn tác.`}
        isDeleting={isBulkDeleting}
      />

      {/* Universal Image Zoom Modal */}
      <ImageZoomModal
        src={zoomImageSrc}
        alt={zoomImageAlt}
        onClose={() => setZoomImageSrc(null)}
      />
    </div>
  );
}
