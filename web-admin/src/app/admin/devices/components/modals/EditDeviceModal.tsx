"use client";

import React, { useState, useEffect } from "react";
import { Edit3, X, Loader2, RotateCcw } from "lucide-react";
import { toast } from "sonner";
import { getApiBaseUrl } from "@/context/apiConfig";
import { formatDateVN } from "@/utils/date-format";

interface EditDeviceModalProps {
  isOpen: boolean;
  onClose: () => void;
  device: any | null;
  onUpdated: (updatedDevice: any) => void;
  models: any[];
  groups: any[];
  deviceTypes?: any[];
}

export function EditDeviceModal({
  isOpen,
  onClose,
  device,
  onUpdated,
  models,
  groups,
  deviceTypes = []
}: EditDeviceModalProps) {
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
        .catch(err => console.warn("Lỗi nạp device types trong modal sửa thiết bị:", err));
    }
  }, [deviceTypes]);

  const [form, setForm] = useState({
    customName: "",
    modelName: "",
    group: "",
    deviceType: "",
    owner: "",
    phone: "",
    addressDisplay: "",
    warrantyEndAt: "",
    subscriptionType: "LIMITED",
    subscriptionStatus: "ACTIVE"
  });

  const [isSubmitting, setIsSubmitting] = useState(false);
  const [isRevoking, setIsRevoking] = useState(false);
  const [confirmRevoke, setConfirmRevoke] = useState(false);

  useEffect(() => {
    if (device) {
      setConfirmRevoke(false);
      setForm({
        customName: device.customName || device.name || "",
        modelName: device.modelName || device.model || "",
        group: device.groupName || device.group || "",
        deviceType: device.deviceType || device.type || "",
        owner: device.ownerName || device.owner || "",
        phone: device.ownerPhone || device.phone || "",
        addressDisplay: device.addressDisplay || device.address || "",
        warrantyEndAt: formatDateVN(device.warrantyEndAt || device.warranty, ""),
        subscriptionType: device.subscriptionType || "LIMITED",
        subscriptionStatus: device.subscriptionStatus || "ACTIVE"
      });
    }
  }, [device]);

  const handleRevokeOwnership = async () => {
    if (!device) return;
    const hwId = device.hardwareId || device.hwId;
    setIsRevoking(true);
    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const res = await fetch(`${getApiBaseUrl()}/api/admin/devices/${encodeURIComponent(hwId)}/revoke`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`
        }
      });
      const data = await res.json();
      if (res.ok && data.success && data.device) {
        setForm(prev => ({
          ...prev,
          owner: "Chưa gán",
          phone: "---",
          addressDisplay: "Kho tổng Austec"
        }));
        onUpdated(data.device);
        toast.success(data.message || `Đã thu hồi thiết bị ${hwId} về kho tổng!`);
        onClose();
      } else {
        toast.error(data.error || "Không thể thu hồi thiết bị.");
      }
    } catch (err: any) {
      toast.error("Lỗi kết nối khi thu hồi thiết bị: " + err.message);
    } finally {
      setIsRevoking(false);
      setConfirmRevoke(false);
    }
  };

  if (!isOpen || !device) return null;

  const hardwareId = device.hardwareId || device.hwId;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!form.customName.trim()) {
      toast.error("Vui lòng nhập tên thiết bị!");
      return;
    }

    setIsSubmitting(true);

    const payload = {
      hardwareId,
      hwId: hardwareId,
      customName: form.customName.trim(),
      name: form.customName.trim(),
      modelName: form.modelName,
      model: form.modelName,
      group: form.group,
      groupName: form.group,
      deviceType: form.deviceType,
      type: form.deviceType,
      owner: form.owner.trim(),
      ownerName: form.owner.trim(),
      phone: form.phone.trim(),
      ownerPhone: form.phone.trim(),
      addressDisplay: form.addressDisplay.trim(),
      address: form.addressDisplay.trim(),
      warrantyEndAt: form.warrantyEndAt.trim(),
      warranty: form.warrantyEndAt.trim(),
      subscriptionType: form.subscriptionType,
      subscriptionStatus: form.subscriptionStatus
    };

    try {
      const token = typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
      const res = await fetch(`${getApiBaseUrl()}/api/admin/devices/${hardwareId}`, {
        method: "PUT",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`
        },
        body: JSON.stringify(payload)
      });

      const data = await res.json();
      if (data.success && data.device) {
        onUpdated(data.device);
        onClose();
      } else {
        toast.error(data.error || "Không thể cập nhật thiết bị trong CSDL");
      }
    } catch (err: any) {
      toast.error("Lỗi kết nối máy chủ: " + err.message);
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-xs animate-in fade-in">
      <div className="w-full max-w-lg bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-xl shadow-2xl overflow-hidden animate-in zoom-in-95">
        <div className="px-5 py-3.5 border-b border-slate-100 dark:border-slate-800 flex items-center justify-between">
          <div className="flex items-center gap-2">
            <div className="w-7 h-7 rounded-lg bg-amber-50 dark:bg-amber-950/60 border border-amber-200 dark:border-amber-800 text-amber-600 dark:text-amber-400 flex items-center justify-center">
              <Edit3 className="w-4 h-4" />
            </div>
            <div>
              <h3 className="text-xs font-bold text-slate-900 dark:text-white uppercase tracking-wider">
                Chỉnh Sửa Thiết Bị ({hardwareId})
              </h3>
              <p className="text-[11px] text-slate-500 dark:text-slate-400">
                Cập nhật thông số kỹ thuật và thông tin thiết bị
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="p-1 rounded text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 cursor-pointer"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="p-5 space-y-3 max-h-[80vh] overflow-y-auto">
          <div>
            <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
              Hardware ID (Bất biến)
            </label>
            <input
              type="text"
              disabled
              value={hardwareId}
              className="w-full bg-slate-100 dark:bg-slate-800/60 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-500 font-mono cursor-not-allowed"
            />
          </div>

          <div>
            <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
              Tên Thiết Bị (*)
            </label>
            <input
              type="text"
              required
              placeholder="Nhập tên hiển thị của thiết bị..."
              value={form.customName}
              onChange={(e) => setForm({ ...form, customName: e.target.value })}
              className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
            />
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Nhóm Sản Phẩm
              </label>
              <select
                value={form.group}
                onChange={(e) => setForm({ ...form, group: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              >
                <option value="">-- Chưa gán Nhóm --</option>
                {groups.map(g => (
                  <option key={g.id || g.code} value={g.groupName}>
                    {g.groupName}
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Model Thương Phẩm
              </label>
              <select
                value={form.modelName}
                onChange={(e) => {
                  const val = e.target.value;
                  const found = models.find(m => (m.modelCode || m.id) === val);
                  setForm(prev => ({
                    ...prev,
                    modelName: val,
                    group: (!prev.group && found?.groupName) ? found.groupName : prev.group,
                    deviceType: (!prev.deviceType && (found?.typeName || found?.deviceType)) ? (found.typeName || found.deviceType) : prev.deviceType
                  }));
                }}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              >
                <option value="">-- Chưa gán Model --</option>
                {models.map(m => (
                  <option key={m.id || m.modelCode} value={m.modelCode}>
                    {m.modelName} ({m.modelCode})
                  </option>
                ))}
              </select>
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Loại Phần Cứng
              </label>
              <select
                value={form.deviceType}
                onChange={(e) => setForm({ ...form, deviceType: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              >
                <option value="">-- Chưa gán Loại --</option>
                {internalTypes && internalTypes.length > 0 && (
                  internalTypes.map((t: any) => {
                    const code = t.typeCode || t.code || t.type_code;
                    const name = t.typeName || t.name || t.type_name || code;
                    return (
                      <option key={t.id || code} value={code}>
                        {name} ({code})
                      </option>
                    );
                  })
                )}
                {form.deviceType && internalTypes && !internalTypes.some((t: any) => (t.typeCode || t.code || t.type_code) === form.deviceType) && (
                  <option value={form.deviceType}>{form.deviceType}</option>
                )}
              </select>
            </div>

            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Hạn Bảo Hành
              </label>
              <input
                type="text"
                placeholder="Nhập thời hạn bảo hành (VD: 2028-12-31)..."
                value={form.warrantyEndAt}
                onChange={(e) => setForm({ ...form, warrantyEndAt: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              />
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Gói Thuê Bao
              </label>
              <select
                value={form.subscriptionType}
                onChange={(e) => setForm({ ...form, subscriptionType: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              >
                <option value="LIMITED">Có thời hạn (LIMITED)</option>
                <option value="PERPETUAL">Vĩnh viễn (PERPETUAL)</option>
              </select>
            </div>

            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Trạng Thái Thuê Bao
              </label>
              <select
                value={form.subscriptionStatus}
                onChange={(e) => setForm({ ...form, subscriptionStatus: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              >
                <option value="ACTIVE">Hoạt động (ACTIVE)</option>
                <option value="EXPIRED">Hết hạn (EXPIRED)</option>
                <option value="SUSPENDED">Tạm ngưng (SUSPENDED)</option>
              </select>
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Chủ Sở Hữu / Khách Hàng
              </label>
              <input
                type="text"
                placeholder="Nhập tên chủ sở hữu..."
                value={form.owner}
                onChange={(e) => setForm({ ...form, owner: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              />
            </div>

            <div>
              <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
                Số Điện Thoại
              </label>
              <input
                type="text"
                placeholder="Nhập số điện thoại chủ sở hữu..."
                value={form.phone}
                onChange={(e) => setForm({ ...form, phone: e.target.value })}
                className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
              />
            </div>
          </div>

          <div>
            <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block mb-1">
              Địa Chỉ Lắp Đặt
            </label>
            <input
              type="text"
              placeholder="Nhập địa chỉ lắp đặt thiết bị..."
              value={form.addressDisplay}
              onChange={(e) => setForm({ ...form, addressDisplay: e.target.value })}
              className="w-full bg-slate-50 dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-lg px-2.5 py-1.5 text-xs text-slate-900 dark:text-white focus:outline-none focus:border-amber-500"
            />
          </div>

          {/* Khối Thu hồi quyền sở hữu (đưa thiết bị về kho tổng) */}
          <div className="p-3 rounded-lg border border-rose-200 dark:border-rose-900/60 bg-rose-50/50 dark:bg-rose-950/20 space-y-2">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="min-w-0">
                <div className="text-xs font-bold text-rose-700 dark:text-rose-400">
                  Thu hồi thiết bị về kho tổng
                </div>
                <p className="text-[11px] text-slate-500 dark:text-slate-400">
                  Xóa toàn bộ thông tin chủ sở hữu, SĐT, địa chỉ và quyền gia đình khỏi thiết bị này.
                </p>
              </div>
              {!confirmRevoke ? (
                <button
                  type="button"
                  disabled={isRevoking}
                  onClick={() => setConfirmRevoke(true)}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-rose-300 dark:border-rose-800 bg-white dark:bg-slate-900 text-rose-600 dark:text-rose-400 hover:bg-rose-50 dark:hover:bg-rose-950/50 text-xs font-semibold whitespace-nowrap cursor-pointer shrink-0"
                >
                  <RotateCcw className="w-3.5 h-3.5" />
                  <span>Thu hồi thiết bị</span>
                </button>
              ) : (
                <div className="flex items-center gap-1.5 shrink-0">
                  <button
                    type="button"
                    disabled={isRevoking}
                    onClick={() => setConfirmRevoke(false)}
                    className="px-2.5 py-1.5 rounded-lg border border-slate-200 dark:border-slate-700 text-xs text-slate-600 dark:text-slate-300 cursor-pointer"
                  >
                    Hủy
                  </button>
                  <button
                    type="button"
                    disabled={isRevoking}
                    onClick={handleRevokeOwnership}
                    className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-rose-600 hover:bg-rose-500 text-white text-xs font-bold whitespace-nowrap cursor-pointer disabled:opacity-50"
                  >
                    {isRevoking && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                    <span>Xác nhận thu hồi</span>
                  </button>
                </div>
              )}
            </div>
          </div>

          <div className="flex items-center justify-end gap-2 pt-3 border-t border-slate-100 dark:border-slate-800">
            <button
              type="button"
              onClick={onClose}
              className="px-3.5 py-1.5 text-xs font-medium text-slate-600 dark:text-slate-400 hover:text-slate-800 dark:hover:text-slate-200 cursor-pointer"
            >
              Hủy
            </button>
            <button
              type="submit"
              disabled={isSubmitting || !form.customName.trim()}
              className="flex items-center gap-1.5 bg-amber-600 hover:bg-amber-500 text-white text-xs px-4 py-1.5 rounded-lg transition-colors cursor-pointer font-semibold disabled:opacity-50"
            >
              {isSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              <span>Lưu Cập Nhật Vào CSDL</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
