"use client";

import React, { useCallback, useEffect, useRef, useState } from "react";
import Link from "next/link";
import { 
  MapPin, 
  Search, 
  Wifi, 
  Battery, 
  Layers, 
  Radio, 
  ExternalLink,
  ChevronRight,
  Filter,
  CheckCircle2,
  AlertTriangle,
  Box,
  Navigation,
  Maximize2,
  Minimize2,
  X,
  Loader2
} from "lucide-react";
import { getApiBaseUrl, getWsChatUrl } from "@/context/apiConfig";
import { formatDateTimeVN } from "@/utils/date-format";

export interface DeviceGeoLocation {
  hardwareId: string;
  serialNumber: string;
  deviceName: string;
  deviceType: "Cửa cuốn" | "Khóa thông minh" | "Bộ lưu điện";
  modelName: string;
  status: "ONLINE" | "OFFLINE" | "IN_STOCK";
  ownerName: string;
  phoneNumber: string;
  lat: number;
  lng: number;
  streetAddress: string;
  ward: string;
  district: string;
  province: string;
  formattedAddress: string;
  lastTelemetryAt: string;
  batteryLevel: number;
  signalDbm: number;
}

export const SAMPLE_GEO_DEVICES: DeviceGeoLocation[] = [];

// Approximate center coordinates for standard provinces
const PROVINCE_COORDS: Record<string, { lat: number; lng: number }> = {
  "Hà Nội": { lat: 21.0285, lng: 105.8542 },
  "TP. Hồ Chí Minh": { lat: 10.8231, lng: 106.6297 },
  "Đà Nẵng": { lat: 16.0544, lng: 108.2022 },
  "Hải Phòng": { lat: 20.8449, lng: 106.6881 },
  "Cần Thơ": { lat: 10.0452, lng: 105.7469 },
};

interface DeviceGeoMapProps {
  refreshTrigger?: number;
  onDeviceStateChange?: () => void;
  externalStatusFilter?: string;
  onStatusFilterChange?: (status: string) => void;
  fillHeight?: boolean;
}

export function DeviceGeoMap({
  refreshTrigger = 0,
  onDeviceStateChange,
  externalStatusFilter,
  onStatusFilterChange,
  fillHeight = false,
}: DeviceGeoMapProps = {}) {
  const mapContainerRef = useRef<HTMLDivElement>(null);
  const mapInstanceRef = useRef<any>(null);
  const markersLayerRef = useRef<any>(null);
  const tileLayerRef = useRef<any>(null);
  const leafletLibRef = useRef<any>(null);
  const onDeviceStateChangeRef = useRef(onDeviceStateChange);
  onDeviceStateChangeRef.current = onDeviceStateChange;

  const [mapStyle, setMapStyle] = useState<"google" | "satellite" | "osm">("google");
  const [deviceList, setDeviceList] = useState<DeviceGeoLocation[]>([]);
  const [isLoadingDevices, setIsLoadingDevices] = useState(true);
  const [selectedProvince, setSelectedProvince] = useState<string>("ALL");
  const [selectedStatus, setSelectedStatus] = useState<string>(externalStatusFilter || "ALL");

  useEffect(() => {
    if (externalStatusFilter !== undefined) {
      setSelectedStatus(externalStatusFilter);
    }
  }, [externalStatusFilter]);

  const handleStatusChange = (next: string) => {
    setSelectedStatus(next);
    onStatusFilterChange?.(next);
  };
  const [searchFilter, setSearchFilter] = useState<string>("");
  const [selectedDevice, setSelectedDevice] = useState<DeviceGeoLocation | null>(null);
  const [isMapLoaded, setIsMapLoaded] = useState(false);
  const [isFullscreen, setIsFullscreen] = useState(false);
  const [mobileMapTab, setMobileMapTab] = useState<"map" | "inspector">("map");

  // Fetch live PostgreSQL devices - 100% BE data
  const fetchLiveDevices = useCallback(async (silent = false) => {
    if (!silent) setIsLoadingDevices(true);
    try {
      const token = localStorage.getItem("austec_auth_token") || "";
      const res = await fetch(`${getApiBaseUrl()}/api/admin/devices?limit=500`, {
        headers: { Authorization: `Bearer ${token}` }
      });
      const data = await res.json();
      if (data.success && Array.isArray(data.devices)) {
        const geoMapped: DeviceGeoLocation[] = data.devices.map((d: any) => {
          const provinceName = d.province || "Hà Nội";
          const defCoords = PROVINCE_COORDS[provinceName] || { lat: 21.0285, lng: 105.8542 };
          const rawStatus = String(d.status || '').toUpperCase();
          const hasOwner = Boolean(
            d.ownerId || (d.ownerName && String(d.ownerName).trim() !== '' && String(d.ownerName).trim() !== 'Chưa gán')
          );
          const normalizedStatus: "ONLINE" | "OFFLINE" | "IN_STOCK" =
            !hasOwner || rawStatus === 'IN_STOCK' || rawStatus === 'MANUFACTURED' || rawStatus === 'IN_WAREHOUSE'
              ? 'IN_STOCK'
              : (d.isOnline === true || rawStatus === 'ONLINE' || rawStatus === 'TRUE')
              ? 'ONLINE'
              : 'OFFLINE';

          return {
            hardwareId: d.hardwareId || d.hwId || '',
            serialNumber: d.serialNumber || `SN-${d.hardwareId || d.hwId || ''}`,
            deviceName: d.name || d.customName || 'Thiết bị Austec',
            deviceType: (d.typeName?.includes('Khóa') ? 'Khóa thông minh' : d.typeName?.includes('Lưu điện') ? 'Bộ lưu điện' : 'Cửa cuốn') as any,
            modelName: d.modelName || 'Austec Smart Series',
            status: normalizedStatus,
            ownerName: d.ownerName || 'Chưa gán',
            phoneNumber: d.ownerPhone || '---',
            lat: typeof d.lat === 'number' ? d.lat : defCoords.lat,
            lng: typeof d.lng === 'number' ? d.lng : defCoords.lng,
            streetAddress: d.address || '',
            ward: d.ward || '',
            district: d.district || '',
            province: provinceName,
            formattedAddress: d.address || [d.district, d.province].filter(Boolean).join(', ') || 'Chưa cập nhật địa chỉ',
            lastTelemetryAt: d.lastHeartbeat ? formatDateTimeVN(d.lastHeartbeat) : 'Chưa có viễn thám',
            batteryLevel: typeof d.batteryLevel === 'number' ? d.batteryLevel : 100,
            signalDbm: typeof d.rssiSignal === 'number' ? d.rssiSignal : -70,
          };
        });

        setDeviceList(geoMapped);
        setSelectedDevice(prev => {
          if (geoMapped.length === 0) return null;
          if (!prev) return geoMapped[0];
          const updatedMatch = geoMapped.find(item => item.hardwareId.toLowerCase() === prev.hardwareId.toLowerCase());
          return updatedMatch || geoMapped[0];
        });
      } else if (!silent) {
        setDeviceList([]);
        setSelectedDevice(null);
      }
    } catch (e) {
      console.warn("Lỗi tải danh sách thiết bị trên bản đồ:", e);
      if (!silent) {
        setDeviceList([]);
        setSelectedDevice(null);
      }
    } finally {
      if (!silent) {
        setIsLoadingDevices(false);
      }
    }
  }, []);

  // Initial load + periodic background sync (15s)
  useEffect(() => {
    fetchLiveDevices(false);
    const interval = setInterval(() => {
      fetchLiveDevices(true);
    }, 15000);
    return () => clearInterval(interval);
  }, [fetchLiveDevices]);

  // Manual refresh from Dashboard header button
  useEffect(() => {
    if (refreshTrigger > 0) {
      fetchLiveDevices(true);
    }
  }, [refreshTrigger, fetchLiveDevices]);

  // Realtime WebSocket sync for instant Online/Offline updates
  useEffect(() => {
    if (typeof window === "undefined") return;
    let ws: WebSocket | null = null;
    let reconnectTimer: ReturnType<typeof setTimeout> | null = null;
    let isDisposed = false;

    const connectWs = () => {
      if (isDisposed) return;
      try {
        const adminToken = localStorage.getItem("austec_auth_token") || "";
        if (!adminToken) return;
        ws = new WebSocket(getWsChatUrl(adminToken));
        ws.onopen = () => {
          ws?.send(JSON.stringify({ type: "JOIN", token: adminToken }));
        };
        ws.onmessage = (event) => {
          try {
            const msg = JSON.parse(event.data);
            if (msg?.type === "DEVICE_STATE_CHANGE" && msg.hardwareId && msg.state && typeof msg.state.isOnline === "boolean") {
              const targetHw = String(msg.hardwareId).toLowerCase();
              const nextOnline: boolean = msg.state.isOnline;
              const nextStatus: "ONLINE" | "OFFLINE" = nextOnline ? "ONLINE" : "OFFLINE";
              const nextTime = msg.state.lastHeartbeat
                ? new Date(msg.state.lastHeartbeat).toLocaleTimeString()
                : (nextOnline ? new Date().toLocaleTimeString() : undefined);

              setDeviceList(prev => {
                let changed = false;
                const next = prev.map(item => {
                  if (item.hardwareId.toLowerCase() === targetHw) {
                    if (item.status !== nextStatus || (nextTime && item.lastTelemetryAt !== nextTime)) {
                      changed = true;
                      return {
                        ...item,
                        status: nextStatus,
                        lastTelemetryAt: nextTime || item.lastTelemetryAt,
                      };
                    }
                  }
                  return item;
                });
                return changed ? next : prev;
              });

              setSelectedDevice(prev => {
                if (prev && prev.hardwareId.toLowerCase() === targetHw) {
                  return {
                    ...prev,
                    status: nextStatus,
                    lastTelemetryAt: nextTime || prev.lastTelemetryAt,
                  };
                }
                return prev;
              });

              onDeviceStateChangeRef.current?.();
            }
          } catch (_) {
            // ignore non-JSON frames
          }
        };
        ws.onclose = () => {
          if (!isDisposed) {
            reconnectTimer = setTimeout(connectWs, 5000);
          }
        };
        ws.onerror = () => {
          ws?.close();
        };
      } catch (_) {
        if (!isDisposed) {
          reconnectTimer = setTimeout(connectWs, 5000);
        }
      }
    };

    connectWs();
    return () => {
      isDisposed = true;
      if (reconnectTimer) clearTimeout(reconnectTimer);
      if (ws) ws.close();
    };
  }, []);

  // Re-fit Leaflet map bounds when toggling fullscreen dialog mode
  useEffect(() => {
    if (mapInstanceRef.current) {
      setTimeout(() => {
        mapInstanceRef.current.invalidateSize();
      }, 150);
    }
  }, [isFullscreen]);

  // Close fullscreen on ESC key
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && isFullscreen) {
        setIsFullscreen(false);
      }
    };
    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [isFullscreen]);

  // Switch Tile Layer function (Real maps with 0 watermark)
  const applyTileLayer = (style: "google" | "satellite" | "osm") => {
    if (!mapInstanceRef.current || !leafletLibRef.current) return;
    const map = mapInstanceRef.current;
    const L = leafletLibRef.current;

    if (tileLayerRef.current) {
      map.removeLayer(tileLayerRef.current);
      tileLayerRef.current = null;
    }

    let layer: any;
    if (style === "google") {
      // Real Google Maps Streets (Official high-res tiles, completely free, no watermark)
      layer = L.tileLayer("https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}", {
        maxZoom: 20,
        subdomains: ["0", "1", "2", "3"],
        attribution: "Google Maps"
      });
    } else if (style === "satellite") {
      // Real Google Maps Hybrid (Satellite Imagery + Street Labels)
      layer = L.tileLayer("https://mt{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}", {
        maxZoom: 20,
        subdomains: ["0", "1", "2", "3"],
        attribution: "Google Maps Satellite"
      });
    } else {
      // OpenStreetMap Standard
      layer = L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
        maxZoom: 19,
        attribution: "OpenStreetMap"
      });
    }

    layer.addTo(map);
    tileLayerRef.current = layer;
    setMapStyle(style);
  };

  // Filtered devices
  const filteredDevices = deviceList.filter((d) => {
    const matchProvince = selectedProvince === "ALL" || d.province === selectedProvince;
    const matchStatus = selectedStatus === "ALL" || d.status === selectedStatus;
    const q = searchFilter.toLowerCase().trim();
    const matchSearch = !q || 
      d.hardwareId.toLowerCase().includes(q) ||
      (d.serialNumber && d.serialNumber.toLowerCase().includes(q)) ||
      d.deviceName.toLowerCase().includes(q) ||
      d.ownerName.toLowerCase().includes(q) ||
      (d.phoneNumber && d.phoneNumber.toLowerCase().includes(q)) ||
      d.formattedAddress.toLowerCase().includes(q);
    return matchProvince && matchStatus && matchSearch;
  });

  // Initialize Leaflet Map
  useEffect(() => {
    if (typeof window === "undefined" || !mapContainerRef.current) return;

    let isMounted = true;

    async function initLeaflet() {
      const L = (await import("leaflet")).default;

      if (!isMounted || !mapContainerRef.current) return;

      // Clean up previous instance if exists
      if (mapInstanceRef.current) {
        mapInstanceRef.current.remove();
        mapInstanceRef.current = null;
      }

      // Create map centered on Vietnam
      const map = L.map(mapContainerRef.current, {
        center: [16.0544, 107.5],
        zoom: 6,
        zoomControl: false,
        attributionControl: false
      });

      // Add Zoom control on top right
      L.control.zoom({ position: "topright" }).addTo(map);

      // Add default tile layer: Real Google Maps Streets (Clean, crisp, no API Key / Watermark error)
      const baseLayer = L.tileLayer("https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}", {
        maxZoom: 20,
        subdomains: ["0", "1", "2", "3"],
        attribution: "Google Maps"
      }).addTo(map);

      tileLayerRef.current = baseLayer;
      leafletLibRef.current = L;

      const markersGroup = L.layerGroup().addTo(map);
      markersLayerRef.current = markersGroup;
      mapInstanceRef.current = map;
      setIsMapLoaded(true);
    }

    initLeaflet();

    return () => {
      isMounted = false;
      if (mapInstanceRef.current) {
        mapInstanceRef.current.remove();
        mapInstanceRef.current = null;
      }
    };
  }, []);

  // Update Markers whenever filtered devices or selection changes
  useEffect(() => {
    if (!mapInstanceRef.current || !markersLayerRef.current || typeof window === "undefined") return;

    async function updateMarkers() {
      const L = (await import("leaflet")).default;
      const markersGroup = markersLayerRef.current;
      markersGroup.clearLayers();

      filteredDevices.forEach((device) => {
        const isSelected = selectedDevice?.hardwareId === device.hardwareId;
        const isOnline = device.status === "ONLINE";
        const isOffline = device.status === "OFFLINE";

        const markerBgColor = isOnline ? "#10b981" : isOffline ? "#ef4444" : "#0284c7";
        const pulseHtml = isOnline
          ? `<span style="position: absolute; width: 100%; height: 100%; border-radius: 9999px; background-color: #10b981; opacity: 0.75;" class="animate-ping"></span>`
          : (isOffline ? `<span style="position: absolute; width: 100%; height: 100%; border-radius: 9999px; background-color: #ef4444; opacity: 0.4;" class="animate-pulse"></span>` : "");

        const markerHtml = `
          <div style="position: relative; width: 24px; height: 24px; display: flex; align-items: center; justify-content: center; cursor: pointer;">
            ${pulseHtml}
            <div style="width: 14px; height: 14px; border-radius: 9999px; border: 2px solid white; box-shadow: 0 2px 4px rgba(0,0,0,0.35); background-color: ${markerBgColor}; ${isSelected ? "transform: scale(1.4); outline: 2.5px solid #06b6d4;" : ""}"></div>
          </div>
        `;

        const icon = L.divIcon({
          html: markerHtml,
          className: "custom-device-marker",
          iconSize: [24, 24],
          iconAnchor: [12, 12]
        });

        const marker = L.marker([device.lat, device.lng], { icon });

        marker.on("click", () => {
          setSelectedDevice(device);
        });

        marker.bindPopup(`
          <div style="font-family: inherit; font-size: 11px; padding: 4px; min-width: 190px;">
            <div style="font-weight: bold; color: #0f172a; margin-bottom: 2px; font-size: 12px;">${device.deviceName}</div>
            <div style="font-family: monospace; color: #0284c7; font-weight: 600; font-size: 10px; margin-bottom: 4px;">${device.hardwareId} • ${device.modelName}</div>
            <div style="color: #475569; margin-bottom: 6px; line-height: 1.35;">📍 ${device.formattedAddress}</div>
            <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 8px;">
              <span style="font-weight: bold; color: ${isOnline ? "#059669" : isOffline ? "#dc2626" : "#0284c7"}">
                ● ${isOnline ? "Trực tuyến" : isOffline ? "Ngoại tuyến" : "Tồn kho"}
              </span>
              <span style="font-size: 9px; color: #64748b; font-family: monospace;">${device.lat.toFixed(4)}, ${device.lng.toFixed(4)}</span>
            </div>
            <div style="border-top: 1px solid #e2e8f0; padding-top: 6px;">
              <a href="https://www.google.com/maps/search/?api=1&query=${device.lat},${device.lng}" 
                 target="_blank" 
                 rel="noopener noreferrer" 
                 style="display: flex; align-items: center; justify-content: center; gap: 4px; padding: 5px 8px; background-color: #059669; color: white; border-radius: 6px; font-weight: 600; font-size: 10px; text-decoration: none; box-shadow: 0 1px 2px rgba(0,0,0,0.1);">
                🧭 Mở Chỉ Đường Google Maps ↗
              </a>
            </div>
          </div>
        `);

        marker.addTo(markersGroup);
      });
    }

    updateMarkers();
  }, [filteredDevices, selectedDevice]);

  // Jump to Province
  const handleFlyToProvince = (prov: string) => {
    setSelectedProvince(prov);
    if (!mapInstanceRef.current) return;

    if (prov === "ALL") {
      mapInstanceRef.current.flyTo([16.0544, 107.5], 6);
    } else {
      const match = deviceList.find(d => d.province === prov);
      if (match) {
        mapInstanceRef.current.flyTo([match.lat, match.lng], 12);
        setSelectedDevice(match);
      }
    }
  };

  // Fly to specific device
  const handleSelectDevice = (dev: DeviceGeoLocation) => {
    setSelectedDevice(dev);
    if (mapInstanceRef.current) {
      mapInstanceRef.current.flyTo([dev.lat, dev.lng], 14);
    }
  };

  return (
    <>
      {isFullscreen && (
        <div 
          className="fixed inset-0 z-40 bg-slate-950/80 backdrop-blur-sm transition-opacity animate-in fade-in duration-150" 
          onClick={() => setIsFullscreen(false)} 
        />
      )}
      <div className={`${
        isFullscreen 
          ? "fixed inset-3 md:inset-6 z-50 rounded-xl shadow-2xl border border-slate-300 dark:border-slate-700 bg-white dark:bg-slate-900 flex flex-col overflow-hidden animate-in zoom-in-95 duration-150"
          : fillHeight
            ? "flex-1 min-h-0 h-full rounded-lg border border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 shadow-xs flex flex-col overflow-hidden"
            : "rounded-lg border border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 shadow-sm flex flex-col overflow-hidden"
      }`}>
        {/* Top Map Header & Filter Controls */}
        <div className="p-2.5 border-b border-slate-200 dark:border-slate-800 bg-slate-50/80 dark:bg-slate-800/40 flex flex-col md:flex-row md:items-center justify-between gap-2 shrink-0">
          <div className="flex items-center gap-2">
            <div className="p-1 rounded-md bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-300">
              <MapPin className="w-4 h-4" />
            </div>
            <div className="flex items-center gap-2">
              <h2 className="text-xs font-bold text-slate-900 dark:text-white uppercase tracking-wider">
                Bản Đồ Phân Bố Cụm Thiết Bị Toàn Quốc
              </h2>
              <span className="text-[10px] font-mono font-semibold bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-300 px-1.5 py-0.5 rounded border border-slate-200 dark:border-slate-700">
                Leaflet Engine
              </span>
            </div>
          </div>

          {/* Quick Filter Inputs */}
          <div className="flex flex-wrap items-center gap-1.5">
            {/* Search Device by Serial / Owner / Address */}
            <div className="relative">
              <Search className="w-3 h-3 absolute left-2 top-1/2 -translate-y-1/2 text-slate-400" />
              <input
                type="text"
                placeholder="Tìm theo Serial, chủ sở hữu, địa chỉ..."
                value={searchFilter}
                onChange={(e) => setSearchFilter(e.target.value)}
                className="text-[11px] pl-6 pr-2 py-1 rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-950 text-slate-900 dark:text-white w-56 md:w-64 focus:outline-none focus:border-slate-400"
              />
            </div>

            {/* Filter Status Combobox */}
            <div className="flex items-center gap-1 bg-white dark:bg-slate-950 px-2 py-0.5 rounded-md border border-slate-200 dark:border-slate-700">
              <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400 shrink-0">Trạng thái:</span>
              <select
                value={selectedStatus}
                onChange={(e) => handleStatusChange(e.target.value)}
                className="text-[11px] py-0.5 bg-transparent text-slate-900 dark:text-white focus:outline-none cursor-pointer font-medium"
              >
                <option value="ALL">Tất cả ({deviceList.length})</option>
                <option value="ONLINE">🟢 Trực tuyến ({deviceList.filter(d => d.status === 'ONLINE').length})</option>
                <option value="OFFLINE">🔴 Ngoại tuyến ({deviceList.filter(d => d.status === 'OFFLINE').length})</option>
                <option value="IN_STOCK">🔵 Tồn kho ({deviceList.filter(d => d.status === 'IN_STOCK').length})</option>
              </select>
            </div>

            {/* Quick Jump Province Buttons */}
            <div className="flex items-center gap-1 bg-slate-200/60 dark:bg-slate-800/80 p-0.5 rounded-md overflow-x-auto max-w-full">
              {[
                { id: "ALL", label: "Toàn quốc" },
                { id: "Hà Nội", label: "Hà Nội" },
                { id: "TP. Hồ Chí Minh", label: "TP.HCM" },
                { id: "Đà Nẵng", label: "Đà Nẵng" },
                { id: "Hải Phòng", label: "Hải Phòng" },
                { id: "Cần Thơ", label: "Cần Thơ" },
              ].map(p => (
                <button
                  key={p.id}
                  type="button"
                  onClick={() => handleFlyToProvince(p.id)}
                  className={`text-[10px] font-medium px-2 py-0.5 rounded transition-colors cursor-pointer shrink-0 ${
                    selectedProvince === p.id
                      ? "bg-white dark:bg-slate-900 text-slate-900 dark:text-white shadow-xs font-bold"
                      : "text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white"
                  }`}
                >
                  {p.label}
                </button>
              ))}
            </div>

            {/* Fullscreen Expand / Shrink Dialog Button */}
            <button
              type="button"
              onClick={() => setIsFullscreen(!isFullscreen)}
              className="flex items-center gap-1 px-2.5 py-1 rounded-md text-[11px] font-bold bg-white dark:bg-slate-800 text-slate-700 dark:text-slate-200 border border-slate-200 dark:border-slate-700 hover:bg-slate-100 dark:hover:bg-slate-700 transition-colors shadow-xs cursor-pointer ml-0.5 shrink-0"
              title={isFullscreen ? "Thu nhỏ (Esc)" : "Phóng to bản đồ (Fullscreen Dialog)"}
            >
              {isFullscreen ? (
                <>
                  <Minimize2 className="w-3.5 h-3.5 text-rose-500" />
                  <span className="hidden sm:inline">Thu nhỏ</span>
                </>
              ) : (
                <>
                  <Maximize2 className="w-3.5 h-3.5 text-cyan-600 dark:text-cyan-400" />
                  <span className="hidden sm:inline">Phóng to</span>
                </>
              )}
            </button>
          </div>
        </div>

        {/* Mobile View Switcher Tab Bar (< lg) */}
        <div className="flex lg:hidden items-center p-1 bg-slate-100 dark:bg-slate-800/80 border-b border-slate-200 dark:border-slate-700 shrink-0">
          <button
            type="button"
            onClick={() => {
              setMobileMapTab("map");
              setTimeout(() => mapInstanceRef.current?.invalidateSize(), 150);
            }}
            className={`flex-1 py-1 px-3 rounded-md text-xs font-bold flex items-center justify-center gap-1.5 transition-colors cursor-pointer ${
              mobileMapTab === "map"
                ? "bg-white dark:bg-slate-900 text-cyan-600 dark:text-cyan-400 shadow-xs"
                : "text-slate-500 hover:text-slate-900 dark:hover:text-white"
            }`}
          >
            <MapPin className="w-3.5 h-3.5" />
            <span>1. Bản Đồ Trực Quan</span>
          </button>
          <button
            type="button"
            onClick={() => setMobileMapTab("inspector")}
            className={`flex-1 py-1 px-3 rounded-md text-xs font-bold flex items-center justify-center gap-1.5 transition-colors cursor-pointer ${
              mobileMapTab === "inspector"
                ? "bg-white dark:bg-slate-900 text-indigo-600 dark:text-indigo-400 shadow-xs"
                : "text-slate-500 hover:text-slate-900 dark:hover:text-white"
            }`}
          >
            <Radio className="w-3.5 h-3.5" />
            <span>2. Điểm Lắp Đặt ({filteredDevices.length})</span>
          </button>
        </div>

        {/* Main Map Body + Side Inspector Split Pane */}
        <div className={`grid grid-cols-1 lg:grid-cols-12 relative overflow-hidden ${isFullscreen || fillHeight ? "flex-1 min-h-0" : "h-[420px]"}`}>
        {/* Leaflet Map Canvas (8.5 cols) */}
        <div className={`${mobileMapTab === "map" ? "block" : "hidden lg:block"} lg:col-span-8 relative h-full w-full bg-slate-100 dark:bg-slate-950`}>
          <div ref={mapContainerRef} className="h-full w-full z-0" />

          {/* Floating Map Style Switcher (Top Left) */}
          <div className="absolute top-2.5 left-2.5 z-10 bg-white/95 dark:bg-slate-900/95 backdrop-blur-md border border-slate-200/80 dark:border-slate-800/80 rounded-lg p-1 shadow-md flex items-center gap-1 text-[11px]">
            <button
              type="button"
              onClick={() => applyTileLayer("google")}
              className={`px-2 py-0.5 rounded-md font-semibold transition-all cursor-pointer ${
                mapStyle === "google" 
                  ? "bg-emerald-600 text-white shadow-xs font-bold" 
                  : "text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white"
              }`}
              title="Bản đồ đường bộ Google Maps (Độ nét cao, không watermark)"
            >
              🗺️ Google Maps
            </button>
            <button
              type="button"
              onClick={() => applyTileLayer("satellite")}
              className={`px-2 py-0.5 rounded-md font-semibold transition-all cursor-pointer ${
                mapStyle === "satellite" 
                  ? "bg-emerald-600 text-white shadow-xs font-bold" 
                  : "text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white"
              }`}
              title="Ảnh vệ tinh độ phân giải cao kết hợp đường bộ"
            >
              🛰️ Vệ Tinh Google
            </button>
            <button
              type="button"
              onClick={() => applyTileLayer("osm")}
              className={`px-2 py-0.5 rounded-md font-semibold transition-all cursor-pointer ${
                mapStyle === "osm" 
                  ? "bg-emerald-600 text-white shadow-xs font-bold" 
                  : "text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white"
              }`}
              title="Bản đồ mã nguồn mở OpenStreetMap"
            >
              🌍 OpenStreetMap
            </button>
          </div>

          {/* Map legend overlay (Bottom Left) */}
          <div className="absolute bottom-2 left-2 z-10 bg-white/95 dark:bg-slate-900/95 backdrop-blur-md border border-slate-200/80 dark:border-slate-800/80 rounded-md p-1.5 shadow-sm text-[10px] space-y-1 font-mono">
            <div className="flex items-center gap-1.5">
              <span className="w-2.5 h-2.5 rounded-full bg-emerald-500"></span>
              <span className="text-slate-700 dark:text-slate-300">Trực tuyến</span>
            </div>
            <div className="flex items-center gap-1.5">
              <span className="w-2.5 h-2.5 rounded-full bg-red-500"></span>
              <span className="text-red-600 dark:text-red-400 font-semibold">Ngoại tuyến</span>
            </div>
            <div className="flex items-center gap-1.5">
              <span className="w-2.5 h-2.5 rounded-full bg-sky-500"></span>
              <span className="text-slate-700 dark:text-slate-300">Tồn kho</span>
            </div>
          </div>

          {/* Mobile floating button to view selected point */}
          <div className="lg:hidden absolute bottom-2 right-2 z-10">
            <button
              type="button"
              onClick={() => setMobileMapTab("inspector")}
              className="flex items-center gap-1 px-2.5 py-1.5 rounded-md bg-slate-900 dark:bg-slate-800 text-white text-[10px] font-bold shadow-md border border-slate-700 cursor-pointer"
            >
              <span>Xem chi tiết điểm ➔</span>
            </button>
          </div>
        </div>

        {/* Selected Device / Location Detail Inspector (3.5 cols) */}
        <div className={`${mobileMapTab === "inspector" ? "flex" : "hidden lg:flex"} lg:col-span-4 border-t lg:border-t-0 lg:border-l border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 flex-col justify-between overflow-hidden h-full`}>
          {/* Header of Inspector */}
          <div className="p-2 border-b border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/50 flex items-center justify-between shrink-0">
            <span className="text-[11px] font-bold text-slate-900 dark:text-white uppercase tracking-wider">
              Chi Tiết Tọa Độ & Điểm Lắp Đặt
            </span>
            <span className="text-[10px] font-mono text-cyan-600 dark:text-cyan-400">
              {filteredDevices.length} điểm khớp lọc
            </span>
          </div>

          {/* Scrollable details */}
          <div className="flex-1 min-h-0 p-2.5 overflow-y-auto space-y-2 text-xs">
            {isLoadingDevices ? (
              <div className="h-full flex flex-col items-center justify-center p-8 text-center text-slate-400">
                <Loader2 className="w-6 h-6 animate-spin text-slate-900 dark:text-white mb-2" />
                <span className="text-xs text-slate-600 dark:text-slate-400">Đang đồng bộ thiết bị thực tế...</span>
              </div>
            ) : filteredDevices.length === 0 ? (
              <div className="h-full flex flex-col items-center justify-center p-8 text-center text-slate-400">
                <Radio className="w-7 h-7 text-slate-300 dark:text-slate-700 mb-2" />
                <div className="font-semibold text-xs text-slate-700 dark:text-slate-300">Chưa có thiết bị nào</div>
                <p className="text-[11px] text-slate-400 mt-0.5">Không tìm thấy thiết bị nào khớp bộ lọc.</p>
              </div>
            ) : selectedDevice ? (
              <>
                <div className={`p-2 rounded-lg border space-y-1.5 ${
                  selectedDevice.status === "OFFLINE"
                    ? "bg-red-50/60 dark:bg-red-950/25 border-red-200 dark:border-red-900/60"
                    : "bg-slate-50 dark:bg-slate-800/40 border-slate-200 dark:border-slate-800"
                }`}>
                  <div className="flex items-start justify-between gap-1">
                    <div>
                      <div className={`font-bold text-xs leading-tight ${
                        selectedDevice.status === "OFFLINE"
                          ? "text-red-700 dark:text-red-400"
                          : "text-slate-900 dark:text-white"
                      }`}>
                        {selectedDevice.deviceName}
                      </div>
                      <div className={`text-[10px] font-mono font-semibold mt-0.5 ${
                        selectedDevice.status === "OFFLINE"
                          ? "text-red-600/80 dark:text-red-400/80"
                          : "text-slate-600 dark:text-slate-400"
                      }`}>
                        {selectedDevice.hardwareId} • {selectedDevice.modelName}
                      </div>
                    </div>
                    <span className={`px-1.5 py-0.5 rounded text-[9px] font-bold shrink-0 ${
                      selectedDevice.status === "ONLINE"
                        ? "bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border border-emerald-500/20"
                        : selectedDevice.status === "OFFLINE"
                        ? "bg-red-500/15 text-red-600 dark:text-red-400 border border-red-500/30"
                        : "bg-sky-500/10 text-sky-600 dark:text-sky-400 border border-sky-500/20"
                    }`}>
                      {selectedDevice.status === "ONLINE" ? "Trực tuyến" : selectedDevice.status === "OFFLINE" ? "Ngoại tuyến" : "Tồn kho"}
                    </span>
                  </div>

                  {/* Clickable Address Link to Google Maps */}
                  <a
                    href={`https://www.google.com/maps/search/?api=1&query=${selectedDevice.lat},${selectedDevice.lng}`}
                    target="_blank"
                    rel="noopener noreferrer"
                    title="Nhấp để mở vị trí chính xác trên Google Maps"
                    className="group/addr text-[11px] text-slate-700 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white pt-1.5 border-t border-slate-200/60 dark:border-slate-700/60 flex items-start justify-between gap-1 transition-colors cursor-pointer"
                  >
                    <div className="flex items-start gap-1.5 min-w-0">
                      <MapPin className="w-3.5 h-3.5 text-slate-500 shrink-0 mt-0.5 group-hover/addr:scale-125 transition-transform" />
                      <span className="group-hover/addr:underline underline-offset-2 leading-relaxed">{selectedDevice.formattedAddress}</span>
                    </div>
                    <ExternalLink className="w-3 h-3 text-slate-400 group-hover/addr:text-slate-900 dark:group-hover/addr:text-white shrink-0 mt-0.5" />
                  </a>
                </div>

                <div className="grid grid-cols-2 gap-1.5 text-[10px] font-mono">
                  {/* Clickable Coordinates Link to Google Maps */}
                  <a
                    href={`https://www.google.com/maps/search/?api=1&query=${selectedDevice.lat},${selectedDevice.lng}`}
                    target="_blank"
                    rel="noopener noreferrer"
                    title="Xem tọa độ trên Google Maps"
                    className="p-1.5 rounded-md bg-slate-50 dark:bg-slate-800/40 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200 dark:border-slate-800 hover:border-slate-300 dark:hover:border-slate-700 transition-colors group/coord cursor-pointer block"
                  >
                    <div className="text-slate-400 text-[9px] flex items-center justify-between">
                      <span>Tọa độ Vĩ/Kinh:</span>
                      <ExternalLink className="w-2.5 h-2.5 text-slate-400 group-hover/coord:text-slate-900 dark:group-hover/coord:text-white" />
                    </div>
                    <span className="text-slate-800 dark:text-slate-200 font-bold group-hover/coord:underline">
                      {selectedDevice.lat.toFixed(4)}, {selectedDevice.lng.toFixed(4)}
                    </span>
                  </a>

                  <div className="p-1.5 rounded-md bg-slate-50 dark:bg-slate-800/40 border border-slate-200 dark:border-slate-800">
                    <span className="text-slate-400 block text-[9px]">Chủ sở hữu:</span>
                    <span className="text-slate-900 dark:text-white font-semibold truncate block">{selectedDevice.ownerName}</span>
                  </div>
                </div>

                {/* Google Maps Direct Navigation Button */}
                <a
                  href={`https://www.google.com/maps/search/?api=1&query=${selectedDevice.lat},${selectedDevice.lng}`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="w-full py-2 px-2.5 rounded-lg bg-zinc-950 dark:bg-zinc-100 hover:bg-zinc-800 dark:hover:bg-white text-white dark:text-zinc-950 font-bold text-xs flex items-center justify-center gap-2 shadow-xs transition-all cursor-pointer group"
                >
                  <Navigation className="w-3.5 h-3.5 group-hover:rotate-45 transition-transform" />
                  <span>Chuyển Hướng Google Maps (Dẫn Đường) ↗</span>
                </a>

                <div className="flex items-center justify-between p-1.5 rounded-md bg-slate-50 dark:bg-slate-800/40 border border-slate-200 dark:border-slate-800 text-[10px] font-mono">
                  <span className="text-slate-500">Viễn thám gần nhất:</span>
                  <span className="text-slate-800 dark:text-slate-200 font-medium">{selectedDevice.lastTelemetryAt}</span>
                </div>

                {/* Other devices nearby */}
                <div className="pt-1">
                  <span className="text-[10px] font-bold text-slate-500 dark:text-slate-400 uppercase tracking-wider block mb-1">
                    Danh sách thiết bị trong khu vực ({filteredDevices.length})
                  </span>
                  <div className="space-y-1 max-h-36 overflow-y-auto pr-0.5">
                    {filteredDevices.map(d => {
                      const isRowOffline = d.status === "OFFLINE";
                      const isRowOnline = d.status === "ONLINE";
                      const isRowSelected = selectedDevice.hardwareId === d.hardwareId;
                      return (
                        <button
                          key={d.hardwareId}
                          type="button"
                          onClick={() => handleSelectDevice(d)}
                          className={`w-full text-left px-1.5 py-1 rounded flex items-center justify-between gap-1.5 text-[10px] transition-colors cursor-pointer border ${
                            isRowOffline
                              ? isRowSelected
                                ? "bg-red-100 dark:bg-red-950/70 border-red-400 dark:border-red-600 text-red-700 dark:text-red-300 font-bold"
                                : "bg-red-50/70 dark:bg-red-950/30 border-red-200/80 dark:border-red-900/50 hover:bg-red-100/80 dark:hover:bg-red-950/50 text-red-600 dark:text-red-400 font-semibold"
                              : isRowSelected
                              ? "bg-zinc-200 dark:bg-zinc-800 border-slate-300 dark:border-slate-700 text-slate-900 dark:text-white font-bold"
                              : "border-transparent hover:bg-slate-100 dark:hover:bg-slate-800 text-slate-700 dark:text-slate-300"
                          }`}
                        >
                          <div className="flex items-center gap-1.5 min-w-0">
                            <span className={`w-2 h-2 rounded-full shrink-0 ${isRowOnline ? "bg-emerald-500" : isRowOffline ? "bg-red-500" : "bg-sky-500"}`} />
                            <span className="font-mono truncate">{d.hardwareId}</span>
                          </div>
                          <div className="flex items-center gap-1.5 shrink-0">
                            {isRowOffline && (
                              <span className="text-[9px] font-bold px-1 py-0.2 rounded bg-red-500/15 text-red-600 dark:text-red-400 border border-red-500/25">
                                Ngoại tuyến
                              </span>
                            )}
                            <span className={`truncate max-w-[85px] ${isRowOffline ? "text-red-500/80 dark:text-red-400/80" : "text-slate-400"}`}>
                              {d.province}
                            </span>
                          </div>
                        </button>
                      );
                    })}
                  </div>
                </div>
              </>
            ) : (
              <div className="p-4 text-center text-slate-400 text-xs">
                Chọn một điểm đánh dấu trên bản đồ để xem chi tiết địa chỉ và thông số viễn thám.
              </div>
            )}
          </div>

          {/* Action Link Footer */}
          {selectedDevice && (
            <div className="p-2 border-t border-slate-200 dark:border-slate-800 bg-slate-50 dark:bg-slate-800/50 flex items-center justify-between shrink-0">
              <span className="text-[10px] text-slate-400 font-mono">SLA &lt; 250ms</span>
              <Link
                href={`/admin/devices?tab=list&search=${selectedDevice.hardwareId}`}
                className="flex items-center gap-1 text-[11px] font-bold text-cyan-600 dark:text-cyan-400 hover:text-cyan-500"
              >
                <span>Xem trong danh mục</span>
                <ExternalLink className="w-3 h-3" />
              </Link>
            </div>
          )}
        </div>
      </div>
    </div>
    </>
  );
}
