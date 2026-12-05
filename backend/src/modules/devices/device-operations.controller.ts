import crypto from 'crypto';
import { Request, Response } from 'express';
import { WebSocket } from 'ws';
import { Controller, Get, Post, Put, Patch, Delete } from '../../core/decorators/index.js';
import {
  authenticate,
  requireRole,
  AuthenticatedRequest,
  assertStepUpFromRequest,
} from '../../core/middlewares/auth.middleware.js';
import { AuthService } from '../../services/auth.service.js';
import { PostgresClient, postgresClient } from '../../core/database/postgres.client.js';
import { computeHardwareExpiry } from '../../core/utils/hardware-expiry.js';
import type { ProtocolRegistryService } from '../protocols/protocol-registry.service.js';

function escapeXml(str: string): string {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function buildPublicMediaUrls(cleanId: string, pathPrefix: 'live' | 'playback') {
  const mediaHost = (process.env.MEDIAMTX_HOST || process.env.STREAM_SERVER_HOST || '').trim();
  const rtspPort = (process.env.STREAM_SERVER_PORT_RTSP || '8554').trim();
  const webrtcPort = (process.env.STREAM_SERVER_PORT_WEBRTC || '8889').trim();
  const hlsPort = (process.env.STREAM_SERVER_PORT_HLS || '8888').trim();

  const publicWebrtcBase = (process.env.MEDIAMTX_PUBLIC_WEBRTC_BASE_URL || '').trim().replace(/\/+$/, '');
  const publicHlsBase = (process.env.MEDIAMTX_PUBLIC_HLS_BASE_URL || '').trim().replace(/\/+$/, '');

  const webrtcUrl = publicWebrtcBase
    ? `${publicWebrtcBase}/${pathPrefix}/${cleanId}`
    : `http://${mediaHost}:${webrtcPort}/${pathPrefix}/${cleanId}`;
  const hlsUrl = publicHlsBase
    ? `${publicHlsBase}/${pathPrefix}/${cleanId}/index.m3u8`
    : `http://${mediaHost}:${hlsPort}/${pathPrefix}/${cleanId}/index.m3u8`;
  const rtspUrl = `rtsp://${mediaHost}:${rtspPort}/${pathPrefix}/${cleanId}`;

  return { mediaHost, rtspPort, webrtcUrl, hlsUrl, rtspUrl };
}

export interface DeviceOperationsDependencies {
  client?: PostgresClient;
  postgresService?: any;
  provisioningService?: any;
  commandService?: any;
  mqttGateway?: any;
  protocolRegistry?: ProtocolRegistryService;
  wss?: any;
  persistAll?: (force?: boolean) => void;
}

function formatSafeDate(val: any, fallback: string = '2028-10-23'): string {
  if (!val) return fallback;
  if (typeof val === 'string') {
    const trimmed = val.trim();
    if (!trimmed) return fallback;
    const isoMatch = trimmed.match(/^\d{4}-\d{2}-\d{2}/);
    if (isoMatch) return isoMatch[0];
    const mmYyyy = trimmed.match(/^(\d{1,2})\/(\d{4})$/);
    if (mmYyyy) {
      const month = mmYyyy[1].padStart(2, '0');
      const year = mmYyyy[2];
      return `${year}-${month}-28`;
    }
  }
  try {
    const d = new Date(val);
    if (!isNaN(d.getTime())) {
      return d.toISOString().slice(0, 10);
    }
  } catch (_) {}
  return fallback;
}

@Controller('/devices')
export class DeviceOperationsController {
  private client: PostgresClient;
  private postgresService?: any;
  private provisioningService?: any;
  private commandService?: any;
  private mqttGateway?: any;
  private protocolRegistry?: ProtocolRegistryService;
  private wss?: any;
  private persistAll?: (force?: boolean) => void;

  constructor(deps: DeviceOperationsDependencies = {}) {
    this.client = deps.client || postgresClient;
    this.postgresService = deps.postgresService;
    this.provisioningService = deps.provisioningService;
    this.commandService = deps.commandService;
    this.mqttGateway = deps.mqttGateway;
    this.protocolRegistry = deps.protocolRegistry;
    this.wss = deps.wss;
    this.persistAll = deps.persistAll;
  }

  /**
   * Phát sự kiện WebSocket theo đúng phạm vi quyền sở hữu thiết bị (không rò rỉ sang client chưa đăng nhập hoặc khác chủ)
   * và đồng bộ nóng tập `allowedHardwareIds` trên các socket đang mở.
   */
  private broadcastDeviceEvent(
    hardwareId: string | string[],
    payload: Record<string, any>,
    opts?: {
      addUserIds?: string[];
      removeUserIds?: string[];
      revokeAllExceptUserId?: string;
    }
  ): void {
    const hwIdStr = Array.isArray(hardwareId) ? hardwareId[0] : hardwareId;
    const hwLower = String(hwIdStr || '').trim().toLowerCase();
    if (!hwLower || !this.wss?.clients) return;

    const addSet = new Set((opts?.addUserIds || []).filter(Boolean));
    const removeSet = new Set((opts?.removeUserIds || []).filter(Boolean));
    const msgStr = JSON.stringify(payload);

    this.wss.clients.forEach((c: any) => {
      if (c.readyState !== WebSocket.OPEN || !c.userData) return;
      const uid = String(c.userData.id || '');
      const isAdminStaff =
        (c.userData.role === 'ADMIN' || c.userData.role === 'CSKH') &&
        c.userData.aud === 'admin';
      const hadAccess = Boolean(c.allowedHardwareIds?.has(hwLower));

      if (addSet.has(uid)) {
        if (!c.allowedHardwareIds) c.allowedHardwareIds = new Set<string>();
        c.allowedHardwareIds.add(hwLower);
      }

      const shouldNotify =
        isAdminStaff || hadAccess || addSet.has(uid) || removeSet.has(uid);
      if (shouldNotify) {
        try {
          c.send(msgStr);
        } catch (_) {}
      }

      if (removeSet.has(uid)) {
        c.allowedHardwareIds?.delete(hwLower);
      } else if (opts?.revokeAllExceptUserId && uid !== opts.revokeAllExceptUserId && !isAdminStaff) {
        c.allowedHardwareIds?.delete(hwLower);
      }
    });
  }

  /**
   * Kiểm tra quyền sở hữu / truy cập thiết bị dùng chung (chống IDOR trên toàn bộ endpoint thiết bị)
   */
  private async assertDeviceAccess(
    req: AuthenticatedRequest,
    res: Response,
    hardwareId: string | string[],
    opts?: { requireOwner?: boolean; requireHistory?: boolean }
  ): Promise<{ allowed: boolean; isOwner: boolean }> {
    const hwIdStr = Array.isArray(hardwareId) ? hardwareId[0] : hardwareId;
    const user = req.user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized: Vui lòng đăng nhập.' });
      return { allowed: false, isOwner: false };
    }
    if (user.role === 'ADMIN' && (!user.aud || user.aud === 'admin')) {
      return { allowed: true, isOwner: true };
    }
    if (!this.client.getConnected()) {
      res.status(503).json({ success: false, error: 'Cơ sở dữ liệu chưa sẵn sàng để kiểm tra quyền thiết bị.' });
      return { allowed: false, isOwner: false };
    }

    let rawPhone = (user.phoneNumber || '').trim();
    if (!rawPhone && user.id) {
      try {
        const uRow = await this.client.query('SELECT phone_number FROM users WHERE id = $1 LIMIT 1', [user.id]);
        if (uRow.rows[0]?.phone_number) rawPhone = String(uRow.rows[0].phone_number).trim();
      } catch (_) {}
    }
    const cleanPhone = rawPhone.replace(/[\s.-]/g, '');

    const permRes = await this.client.query(
      `SELECT role, can_control, can_view_history, can_config
       FROM device_permissions
       WHERE LOWER(hardware_id) = LOWER($1) AND (
         user_id = $2 OR
         (phone_number = $3 AND $3 != '') OR
         (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $4 AND $4 != '')
       )
       LIMIT 1`,
      [hwIdStr, user.id, rawPhone, cleanPhone]
    );

    if (permRes.rows.length > 0) {
      const perm = permRes.rows[0];
      const isOwner = perm.role === 'OWNER';
      if (opts?.requireOwner && !isOwner) {
        res.status(403).json({ success: false, error: 'Chỉ chủ sở hữu thiết bị mới được thực hiện thao tác này.' });
        return { allowed: false, isOwner: false };
      }
      if (opts?.requireHistory && !isOwner && perm.can_view_history === false) {
        res.status(403).json({ success: false, error: 'Bạn không có quyền xem lịch sử thiết bị này.' });
        return { allowed: false, isOwner: false };
      }
      return { allowed: true, isOwner };
    }

    const instRes = await this.client.query(
      `SELECT owner_id FROM device_instances
       WHERE LOWER(hardware_id) = LOWER($1) AND (
         owner_id = $2 OR
         (owner_phone = $3 AND $3 != '') OR
         (REPLACE(REPLACE(owner_phone, ' ', ''), '.', '') = $4 AND $4 != '')
       )
       LIMIT 1`,
      [hwIdStr, user.id, rawPhone, cleanPhone]
    );
    if (instRes.rows.length > 0) {
      return { allowed: true, isOwner: true };
    }

    res.status(403).json({ success: false, error: 'Bạn không có quyền truy cập thiết bị này.' });
    return { allowed: false, isOwner: false };
  }

  /**
   * GET /api/devices/my
   * Lấy danh sách thiết bị thuộc sở hữu của người dùng hiện tại kèm Dynamic Properties
   */
  @Get('/my', authenticate)
  public async getMyDevices(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const targetUser = req.user!;
      if (this.client.getConnected()) {
        // Auto-heal device_type and status in database for sockets and cameras
        await this.client.query(`
          UPDATE device_instances 
          SET device_type = 'Ổ cắm' 
          WHERE (LOWER(hardware_id) LIKE 'ocam%' OR LOWER(hardware_id) LIKE '%socket%') AND (device_type != 'Ổ cắm' OR device_type IS NULL)
        `).catch(() => {});
        await this.client.query(`
          UPDATE device_instances 
          SET device_type = 'Camera' 
          WHERE (LOWER(hardware_id) LIKE 'cam%' OR LOWER(hardware_id) LIKE '%esp32-cam%') AND (device_type != 'Camera' OR device_type IS NULL)
        `).catch(() => {});
        await this.client.query(`
          UPDATE device_inventory 
          SET device_type = 'Ổ cắm' 
          WHERE (LOWER(hardware_id) LIKE 'ocam%' OR LOWER(hardware_id) LIKE '%socket%') AND (device_type != 'Ổ cắm' OR device_type IS NULL)
        `).catch(() => {});
        await this.client.query(`
          UPDATE device_inventory 
          SET device_type = 'Camera' 
          WHERE (LOWER(hardware_id) LIKE 'cam%' OR LOWER(hardware_id) LIKE '%esp32-cam%') AND (device_type != 'Camera' OR device_type IS NULL)
        `).catch(() => {});

        // 1. Đồng bộ số điện thoại / email của targetUser nếu chưa có trong token
        let userPhone = (targetUser.phoneNumber || '').trim();
        let cleanPhone = userPhone.replace(/[\s.-]/g, '');
        if ((!userPhone || !cleanPhone) && targetUser.id) {
          try {
            const uRow = await this.client.query('SELECT phone_number, email FROM users WHERE id = $1', [targetUser.id]);
            if (uRow.rows.length > 0) {
              userPhone = (uRow.rows[0].phone_number || '').trim();
              cleanPhone = userPhone.replace(/[\s.-]/g, '');
              targetUser.phoneNumber = userPhone;
              targetUser.email = uRow.rows[0].email || targetUser.email;
            }
          } catch (_) {}
        }

        // 2. Tự động liên kết các bản ghi phân quyền trước đó (khi chủ nhà cấp bằng SĐT trước khi thành viên đăng ký tài khoản)
        if (cleanPhone) {
          await this.client.query(
            `UPDATE device_permissions 
             SET user_id = $1, updated_at = NOW()::text 
             WHERE user_id LIKE 'USR-%' AND (
               phone_number = $2 OR 
               REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $3
             )`,
            [targetUser.id, userPhone, cleanPhone]
          ).catch(() => {});
        }

        const userEmail = (targetUser.email || '').trim().toLowerCase();

        const query = `
          SELECT * FROM (
            SELECT DISTINCT ON (LOWER(di.hardware_id))
                   di.*,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN 'OWNER' ELSE COALESCE(dp.role, 'MEMBER') END) as user_role,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN true ELSE COALESCE(dp.can_control, true) END) as can_control,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN true ELSE COALESCE(dp.can_view_history, true) END) as can_view_history,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN true ELSE COALESCE(dp.can_child_lock, false) END) as can_child_lock,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN true ELSE COALESCE(dp.can_config, false) END) as can_config,
                   (CASE WHEN di.owner_id = $1 OR (di.owner_id = $4 AND $4 != '') OR (di.owner_phone = $2 AND $2 != '') OR (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '') THEN false ELSE COALESCE(dp.schedule_limit_active, false) END) as schedule_limit_active,
                   dp.access_start_time, dp.access_end_time, dp.access_days,
                   m.id as model_id, m.model_name, m.model_code, m.properties_config, m.image_url
            FROM device_instances di
            LEFT JOIN device_permissions dp ON LOWER(dp.hardware_id) = LOWER(di.hardware_id) AND (
              dp.user_id = $1 OR 
              (dp.user_id = $4 AND $4 != '') OR
              (dp.phone_number = $2 AND $2 != '') OR 
              (REPLACE(REPLACE(dp.phone_number, ' ', ''), '.', '') = $3 AND $3 != '')
            )
            LEFT JOIN device_inventory inv ON LOWER(inv.hardware_id) = LOWER(di.hardware_id)
            LEFT JOIN device_models m ON (m.id = inv.model_id OR LOWER(m.model_name) = LOWER(inv.model_name) OR LOWER(m.model_name) = LOWER(di.custom_name))
            WHERE dp.user_id = $1 OR 
                  (dp.user_id = $4 AND $4 != '') OR
                  (dp.phone_number = $2 AND $2 != '') OR 
                  (REPLACE(REPLACE(dp.phone_number, ' ', ''), '.', '') = $3 AND $3 != '') OR 
                  di.owner_id = $1 OR 
                  (di.owner_id = $4 AND $4 != '') OR
                  (di.owner_phone = $2 AND $2 != '') OR
                  (REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', '') = $3 AND $3 != '')
            ORDER BY LOWER(di.hardware_id), di.created_at DESC
          ) deduped
          ORDER BY created_at DESC
        `;
        const result = await this.client.query(query, [targetUser.id, userPhone, cleanPhone, userEmail]);

        // Load từ điển thuộc tính động
        const propRes = await this.client.query(`SELECT * FROM device_properties ORDER BY id ASC`);
        const allProperties = propRes.rows.map(p => ({
          id: p.id,
          propertyKey: p.property_key,
          displayName: p.display_name,
          dataType: p.data_type,
          unit: p.unit || '',
          uiWidgetType: p.ui_widget_type || 'status_badge',
          isControllable: Boolean(p.is_controllable),
          minVal: p.min_val != null ? parseFloat(p.min_val) : null,
          maxVal: p.max_val != null ? parseFloat(p.max_val) : null,
          description: p.description || '',
        }));

        const limit = req.query.limit ? parseInt(req.query.limit as string) : undefined;
        const offset = req.query.offset ? parseInt(req.query.offset as string) : 0;
        const forceProbeParam = String(req.query.forceProbe ?? req.query.probe ?? '1').toLowerCase();
        const shouldForceLiveProbe = forceProbeParam !== '0' && forceProbeParam !== 'false';

        if (result.rows.length > 0) {
          const devices = await Promise.all(result.rows.map(async r => {
            let assignedProps: any[] = [];
            const rawConfig = r.properties_config;
            let configList: any[] = [];
            if (Array.isArray(rawConfig)) {
              configList = rawConfig;
            } else if (typeof rawConfig === 'string') {
              try { configList = JSON.parse(rawConfig); } catch (_) {}
            }

            if (configList.length > 0) {
              assignedProps = allProperties.filter(p =>
                configList.includes(p.id) ||
                configList.includes(p.id.toString()) ||
                configList.includes(p.propertyKey)
              );
            }
            if (assignedProps.length === 0 && allProperties.length > 0) {
              assignedProps = allProperties.slice(0, 7);
            }

            let isOnline = r.is_online === true;
            const regInfo = this.protocolRegistry
              ? this.protocolRegistry.getDeviceClassification(r.hardware_id || '')
              : null;
            const onlineMode = regInfo?.device.pairing.onlineVerifyMode;
            const isMeterOrBms = onlineMode === 'TELEMETRY_WINDOW';
            const skipLiveProbe = onlineMode === 'STATUS_ONCE' || onlineMode === 'BLE_ONLY_BYPASS';

            if (this.mqttGateway && !skipLiveProbe) {
              try {
                if (isMeterOrBms) {
                  // Công tơ & BMS: luôn kiểm tra 2 chiều theo telemetry trong cửa sổ offlineTimeoutSec
                  const realOnline = Boolean(await this.mqttGateway.isHardwareOnline(r.hardware_id, r.owner_id || targetUser.id));
                  if (realOnline !== isOnline) {
                    isOnline = realOnline;
                    this.client.query('UPDATE device_instances SET is_online = $1 WHERE hardware_id = $2', [isOnline, r.hardware_id]).catch(() => {});
                  }
                } else {
                  // Chỉ chủ động ping khi user mới mở App / kéo Refresh (shouldForceLiveProbe = true).
                  // Khi đồng bộ nền (forceProbe = 0), KHÔNG spam ping MQTT xuống mạch để tránh nghẽn & nhảy trạng thái.
                  if (shouldForceLiveProbe) {
                    const realOnline = Boolean(
                      await this.mqttGateway.isHardwareOnline(
                        r.hardware_id,
                        r.owner_id || targetUser.id,
                        true
                      )
                    );
                    if (realOnline !== isOnline || realOnline) {
                      isOnline = realOnline;
                      this.client.query(
                        `UPDATE device_instances SET is_online = $1${isOnline ? ', last_heartbeat = NOW()::text' : ''} WHERE hardware_id = $2`,
                        [isOnline, r.hardware_id]
                      ).catch(() => {});
                    }
                  }
                }
              } catch (_) {}
            }

            const warrantyUntil = formatSafeDate(r.warranty_end_at, '2028-10-22');
            const warrantyCode = `EW-${(r.hardware_id || '').replace(/-/g, '').toUpperCase()}-24M`;

            let resolvedDevType: string;
            let resolvedModelCode: string;
            let resolvedModelName: string;
            let finalDevName: string;
            let resolvedCategory: string;

            if (regInfo) {
              resolvedDevType = regInfo.matched ? regInfo.deviceType : (r.device_type || regInfo.deviceType);
              resolvedModelCode = regInfo.matched ? regInfo.modelCode : (r.model_code || regInfo.modelCode);
              resolvedModelName = regInfo.matched ? regInfo.modelName : (r.model_name || regInfo.modelName);
              finalDevName = r.custom_name || (r.model_name && !r.model_name.includes('A900') ? r.model_name : regInfo.defaultCustomName);
              resolvedCategory = regInfo.category;
            } else {
              const hwLower = (r.hardware_id || '').toLowerCase().trim();
              const isSocketDev = hwLower.includes('ocam') || hwLower.includes('smartsw') || hwLower.startsWith('sw');
              const isCamDev = !isSocketDev && hwLower.includes('cam');
              const isMeterDev = hwLower.includes('smartmetter') || hwLower.includes('smartmeter');
              const isBmsDev = hwLower.includes('bms');
              const isUpsDev = hwLower.includes('ups');
              const isDoorDev = hwLower.includes('cuacuon') || hwLower.includes('amtuong') || hwLower.includes('wifirf') || hwLower.includes('wifrf') || hwLower.includes('glsdoor') || hwLower.includes('rolldoor');
              resolvedDevType = isSocketDev ? 'Ổ cắm' : isCamDev ? 'Camera' : isMeterDev ? 'Công tơ điện tử' : isBmsDev ? 'Hệ thống Pin BMS' : isDoorDev ? 'Cửa cuốn chính' : (r.device_type || 'Thiết bị khác');
              resolvedModelCode = r.model_code || 'OTHER_CONTROL_DEVICE';
              resolvedModelName = r.model_name || 'Austec Smart Device';
              finalDevName = r.custom_name || resolvedModelName;
              resolvedCategory = isCamDev ? 'camera' : isSocketDev ? 'lightSwitch' : (isMeterDev || isBmsDev || isUpsDev) ? 'energyManage' : isDoorDev ? 'rollerDoor' : 'othersControl';
            }

            const isOwner = r.user_role === 'OWNER';
            const expiry = computeHardwareExpiry({
              subscriptionType: r.subscription_type,
              subscriptionExpiresAt: r.subscription_expires_at,
              subscriptionStatus: r.subscription_status,
              warrantyEndAt: r.warranty_end_at,
            });
            return {
              id: r.id,
              hardwareId: r.hardware_id,
              customName: r.custom_name,
              deviceName: finalDevName,
              name: finalDevName,
              modelName: resolvedModelName,
              modelCode: resolvedModelCode,
              deviceType: resolvedDevType,
              category: resolvedCategory,
              deviceCategory: resolvedCategory,
              imageUrl: r.image_url,
              isOnline: isOnline,
              roleInHome: r.user_role || 'OWNER',
              userRole: r.user_role || 'OWNER',
              canControl: isOwner ? true : (r.can_control !== false),
              canViewHistory: isOwner ? true : (r.can_view_history !== false),
              canChildLock: isOwner ? true : Boolean(r.can_child_lock),
              canConfig: isOwner ? true : Boolean(r.can_config),
              scheduleLimitActive: isOwner ? false : Boolean(r.schedule_limit_active),
              accessStartTime: r.access_start_time || '00:00',
              accessEndTime: r.access_end_time || '23:59',
              accessDays: r.access_days,
              warrantyUntil,
              warrantyCode,
              subscriptionType: expiry.subscriptionType,
              subscriptionExpiresAt: expiry.subscriptionExpiresAt,
              subscriptionStatus: expiry.subscriptionStatus,
              expiryState: expiry.expiryState,
              isExpired: expiry.isExpired,
              isExpiringSoon: expiry.isExpiringSoon,
              daysRemaining: expiry.daysRemaining,
              currentProperties: r.current_properties || {},
              assignedProperties: assignedProps,
              addressDisplay: r.address_display || 'Nhà riêng',
              ownerId: r.owner_id,
              ownerName: r.owner_name,
              locationLat: r.location_lat != null ? parseFloat(r.location_lat) : 21.028511,
              locationLng: r.location_lng != null ? parseFloat(r.location_lng) : 105.854167,
              lat: r.location_lat != null ? parseFloat(r.location_lat) : 21.028511,
              lng: r.location_lng != null ? parseFloat(r.location_lng) : 105.854167,
            };
          }));

          // Lọc theo 6 nhóm cố định động từ Protocol Registry nếu client truyền query ?category=
          const category = (req.query.category as string || '').toLowerCase().trim();
          let filtered = devices;
          if (category) {
            const normalizedFilter =
              category === 'socket' ? 'lightswitch'
              : category === 'door' ? 'rollerdoor'
              : category === 'energy' || category === 'meter' || category === 'bms' ? 'energymanage'
              : category;
            filtered = devices.filter((d) => (d.category || '').toLowerCase() === normalizedFilter);
          }

          const total = filtered.length;
          const pagedDevices = limit !== undefined ? filtered.slice(offset, offset + limit) : filtered;

          res.json({
            success: true,
            devices: pagedDevices,
            total,
            offset,
            limit: limit || total,
            hasMore: limit !== undefined ? (offset + pagedDevices.length < total) : false,
          });
          return;
        } else {
          res.json({
            success: true,
            devices: [],
            total: 0,
            offset: 0,
            limit: limit || 0,
            hasMore: false,
          });
          return;
        }
      }

      const rawDevices = this.provisioningService ? this.provisioningService.getDevicesByOwner(targetUser.id) : [];
      let devices = rawDevices.map((d: any) => ({
        id: d.id,
        hardwareId: d.hardwareId,
        customName: d.customName,
        name: d.customName || 'Thiết bị Austec',
        deviceName: d.customName || 'Thiết bị Austec',
        modelName: d.modelName || 'Austec Smart Device',
        deviceType: d.deviceType || 'Cửa cuốn',
        isOnline: d.isOnline ?? true,
        roleInHome: 'OWNER',
        warrantyUntil: formatSafeDate(d.warrantyEndAt, '2028-10-22'),
        warrantyCode: `EW-${(d.hardwareId || '').replace(/-/g, '').toUpperCase()}-24M`,
        currentProperties: d.currentProperties || {},
        assignedProperties: [],
      }));

      const category = (req.query.category as string || '').toLowerCase().trim();
      if (category === 'camera') {
        devices = devices.filter((d: any) =>
          (d.deviceType || '').toLowerCase().includes('cam') ||
          (d.hardwareId || '').toLowerCase().includes('cam') ||
          (d.name || '').toLowerCase().includes('cam')
        );
      } else if (category === 'lightswitch' || category === 'socket') {
        devices = devices.filter((d: any) =>
          (d.deviceType || '').toLowerCase().includes('công tắc') ||
          (d.deviceType || '').toLowerCase().includes('ổ cắm') ||
          (d.hardwareId || '').toLowerCase().includes('ocam') ||
          (d.name || '').toLowerCase().includes('ổ cắm')
        );
      }

      const total = devices.length;
      const limit = req.query.limit ? parseInt(req.query.limit as string) : undefined;
      const offset = req.query.offset ? parseInt(req.query.offset as string) : 0;
      const pagedDevices = limit !== undefined ? devices.slice(offset, offset + limit) : devices;

      res.json({
        success: true,
        devices: pagedDevices,
        total,
        offset,
        limit: limit || total,
        hasMore: limit !== undefined ? (offset + pagedDevices.length < total) : false,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/pair
   * Ghép nối thiết bị phần cứng & kích hoạt bảo hành điện tử
   */
  @Post('/pair', authenticate)
  public async pairDevice(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const { hardwareId, qrHash, deviceName, location, customName, lat, lng, latitude, longitude, address } = req.body;
      const targetUser = req.user!;
      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu thông tin Hardware ID' });
        return;
      }
      const pairReg = this.protocolRegistry
        ? this.protocolRegistry.getDeviceClassification(hardwareId)
        : null;
      const isKnownHardwareType = pairReg ? pairReg.matched : false;
      const defaultDeviceType = pairReg ? pairReg.deviceType : 'Thiết bị khác';
      const resolvedModelCode = pairReg ? pairReg.modelCode : 'OTHER_CONTROL_DEVICE';
      const resolvedModelName = pairReg ? pairReg.modelName : 'Austec Smart Device';
      const category = pairReg ? pairReg.category : 'othersControl';
      const finalName = customName || deviceName || (pairReg ? pairReg.defaultCustomName : `Thiết bị ${hardwareId}`);
      const finalLocation = location || address || '';
      const finalLat = (lat != null && !isNaN(Number(lat))) ? Number(lat) : ((latitude != null && !isNaN(Number(latitude))) ? Number(latitude) : 21.028511);
      const finalLng = (lng != null && !isNaN(Number(lng))) ? Number(lng) : ((longitude != null && !isNaN(Number(longitude))) ? Number(longitude) : 105.854167);

      if (this.client.getConnected()) {
        const invRes = await this.client.query(
          `SELECT hardware_id, model_name, device_type, qr_code_hash FROM device_inventory WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`,
          [hardwareId]
        );
        const resolvedHwId = invRes.rows.length > 0 ? invRes.rows[0].hardware_id : hardwareId;
        const resolvedDeviceType = isKnownHardwareType
          ? defaultDeviceType
          : (invRes.rows.length > 0 && invRes.rows[0].device_type ? invRes.rows[0].device_type : defaultDeviceType);

        // Nếu có qrHash được gửi lên và trong kho có lưu qr_code_hash -> xác minh khớp
        const invQrHash = invRes.rows[0]?.qr_code_hash ? String(invRes.rows[0].qr_code_hash).trim() : '';
        const qrMatched = Boolean(qrHash && invQrHash && String(qrHash).trim() === invQrHash);
        if (qrHash && invQrHash && !qrMatched) {
          res.status(403).json({ success: false, error: 'Mã QR xác thực thiết bị không khớp với hồ sơ kho.' });
          return;
        }

        // Chống chiếm quyền thiết bị từ xa (không phá luồng reset cứng BLE thật):
        // Nếu thiết bị ĐANG thuộc chủ khác VÀ đang Online dưới quyền chủ cũ (chưa gửi /onboard dưới tài khoản mới, không phải BLE_ONLY_BYPASS) -> chặn
        const existingInst = await this.client.query(
          `SELECT owner_id, is_online, current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
          [resolvedHwId]
        );
        if (existingInst.rows.length > 0) {
          const curOwnerId = existingInst.rows[0].owner_id ? String(existingInst.rows[0].owner_id).trim() : '';
          const isOwnedByOther = Boolean(curOwnerId && curOwnerId !== targetUser.id);
          if (isOwnedByOther && targetUser.role !== 'ADMIN' && !qrMatched) {
            const matchedProto = this.protocolRegistry?.matchDevice(resolvedHwId);
            const isBleBypass = matchedProto?.device?.pairing?.onlineVerifyMode === 'BLE_ONLY_BYPASS';
            const hotState = this.mqttGateway?.getDeviceState?.(resolvedHwId);
            const onboardedForCaller =
              hotState &&
              (String(hotState.ownerId || '') === targetUser.id ||
                (targetUser.id.length > 32 && String(hotState.ownerId || '') === targetUser.id.slice(0, 32)));
            const isActivelyOnlineForOldOwner =
              Boolean(existingInst.rows[0].is_online) && (!hotState || hotState.isOnline !== false);

            if (!isBleBypass && !onboardedForCaller && isActivelyOnlineForOldOwner) {
              res.status(403).json({
                success: false,
                error:
                  'Thiết bị này đang thuộc quyền quản lý của một tài khoản khác và đang trực tuyến. Vui lòng yêu cầu chủ cũ chuyển quyền (OTP) hoặc reset cứng thiết bị tại chỗ rồi ghép nối lại qua Bluetooth.',
              });
              return;
            }
          }
        }

        await this.client.query(
          `UPDATE device_inventory SET status = 'ACTIVE', device_type = $2, model_name = $3 WHERE hardware_id = $1`,
          [resolvedHwId, resolvedDeviceType, resolvedModelName]
        );

        const uRes = await this.client.query(`SELECT id, full_name, phone_number, email FROM users WHERE id = $1`, [targetUser.id]);
        const dbUser = uRes.rows[0];
        const ownerFullName = dbUser?.full_name || targetUser.fullName || targetUser.email || 'Chủ sở hữu';
        const ownerPhone = dbUser?.phone_number || '---';

        const instRes = await this.client.query(
          `INSERT INTO device_instances (id, hardware_id, owner_id, owner_name, owner_phone, custom_name, address_display, device_type, model_name, is_online, last_heartbeat, location_lat, location_lng, subscription_type, subscription_expires_at, subscription_status, warranty_start_at, warranty_end_at, created_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, true, NOW()::text, $10, $11, 'LIMITED', (NOW() + INTERVAL '1 year')::text, 'ACTIVE', NOW()::text, (NOW() + INTERVAL '2 years')::text, NOW()::text)
           ON CONFLICT (hardware_id) DO UPDATE SET
             owner_id = EXCLUDED.owner_id,
             owner_name = EXCLUDED.owner_name,
             owner_phone = EXCLUDED.owner_phone,
             custom_name = EXCLUDED.custom_name,
             device_type = EXCLUDED.device_type,
             model_name = EXCLUDED.model_name,
             is_online = true,
             last_heartbeat = NOW()::text,
             address_display = EXCLUDED.address_display,
             location_lat = EXCLUDED.location_lat,
             location_lng = EXCLUDED.location_lng,
             subscription_type = CASE WHEN device_instances.subscription_type IN ('LIMITED', 'PERPETUAL') THEN device_instances.subscription_type ELSE 'LIMITED' END,
             subscription_expires_at = COALESCE(device_instances.subscription_expires_at, EXCLUDED.subscription_expires_at),
             warranty_end_at = COALESCE(device_instances.warranty_end_at, EXCLUDED.warranty_end_at)
           RETURNING *`,
          [resolvedHwId, resolvedHwId, targetUser.id, ownerFullName, ownerPhone, finalName, finalLocation, resolvedDeviceType, resolvedModelName, finalLat, finalLng]
        );
        // Nếu thiết bị từng thuộc tài khoản khác (reset cứng mạch ghép lại sang chủ mới) -> thu hồi toàn bộ quyền cũ để không bị trùng chủ/xem lậu
        await this.client.query(
          `DELETE FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) AND user_id <> $2`,
          [resolvedHwId, targetUser.id]
        );
        const permId = `PERM-${resolvedHwId}-${targetUser.id.slice(0, 8)}`;
        await this.client.query(
          `INSERT INTO device_permissions (id, hardware_id, user_id, member_name, phone_number, role, can_control, can_view_history, can_child_lock, can_config, created_at)
           VALUES ($1, $2, $3, $4, $5, 'OWNER', true, true, true, true, NOW()::text)
           ON CONFLICT (id) DO UPDATE SET can_control = true, can_child_lock = true, can_config = true, role = 'OWNER', member_name = EXCLUDED.member_name, phone_number = EXCLUDED.phone_number`,
          [permId, resolvedHwId, targetUser.id, ownerFullName, ownerPhone]
        );
        // Thông báo realtime để App của chủ cũ (nếu đang mở) tự gỡ thiết bị & cấp nóng quyền WS cho chủ mới
        this.broadcastDeviceEvent(
          resolvedHwId,
          {
            type: 'MEMBER_REVOKED',
            hardwareId: resolvedHwId,
            newOwnerId: targetUser.id,
            timestamp: new Date().toISOString(),
          },
          {
            addUserIds: [targetUser.id],
            revokeAllExceptUserId: targetUser.id,
          }
        );
        const inst = instRes.rows[0];
        const warrantyUntil = formatSafeDate(inst?.warranty_end_at, '2028-10-23');
        const warrantyCode = `EW-${resolvedHwId.replace(/-/g, '').toUpperCase()}-24M`;

        if (this.mqttGateway) {
          try {
            await this.mqttGateway.hotCache?.setDeviceState(resolvedHwId, {
              isOnline: true,
              lastHeartbeat: new Date().toISOString(),
            });
          } catch (_) {}
        }

        res.json({
          success: true,
          message: 'Ghép nối thiết bị và kích hoạt bảo hành điện tử thành công!',
          hardwareId: resolvedHwId,
          instance: {
            ...inst,
            isOnline: true,
            is_online: true,
            device_type: resolvedDeviceType,
            category,
            deviceCategory: category,
            modelName: resolvedModelName,
            modelCode: resolvedModelCode,
          },
          device: {
            ...inst,
            isOnline: true,
            is_online: true,
            hardwareId: resolvedHwId,
            customName: finalName,
            deviceName: finalName,
            deviceType: resolvedDeviceType,
            category,
            deviceCategory: category,
            modelName: resolvedModelName,
            modelCode: resolvedModelCode,
            addressDisplay: finalLocation,
            lat: finalLat,
            lng: finalLng,
            locationLat: finalLat,
            locationLng: finalLng,
            warrantyUntil,
            warrantyCode,
          },
        });
        return;
      }

      if (this.provisioningService) {
        const pairResult = this.provisioningService.pairDevice({
          hardwareId,
          qrCodeHash: qrHash || '',
          userId: targetUser.id,
          customName: finalName,
          addressDisplay: location,
        });
        this.persistAll?.(true);
        const warrantyUntil = formatSafeDate(new Date(Date.now() + 24 * 30 * 24 * 3600 * 1000), '2028-10-23');
        const warrantyCode = `EW-${hardwareId.replace(/-/g, '').toUpperCase()}-24M`;

        if (!pairResult.success && !pairResult.device) {
          res.status(400).json({
            success: false,
            error: pairResult.message || 'Không thể ghép nối thiết bị',
          });
          return;
        }

        res.json({
          success: true,
          message: 'Ghép nối thiết bị thành công!',
          instance: {
            ...pairResult.device,
            hardwareId,
            customName: finalName,
            deviceName: finalName,
            category,
            deviceCategory: category,
            isOnline: true,
            is_online: true,
          },
          device: {
            ...pairResult.device,
            hardwareId,
            customName: finalName,
            deviceName: finalName,
            category,
            deviceCategory: category,
            isOnline: true,
            is_online: true,
            warrantyUntil,
            warrantyCode,
          },
        });
        return;
      }

      res.status(500).json({ success: false, error: 'Dịch vụ provisioning không khả dụng' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * PATCH /api/devices/:hardwareId
   * Đổi tên thiết bị hiển thị & cập nhật vị trí
   */
  @Patch('/:hardwareId', authenticate)
  public async updateDeviceName(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = req.params.hardwareId;
      const { customName, deviceName, name, addressDisplay, location } = req.body;
      const newName = customName || deviceName || name;
      const targetUser = req.user!;

      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }

      if (this.client.getConnected()) {
        const permRes = await this.client.query(
          `SELECT * FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) AND user_id = $2`,
          [hardwareId, targetUser.id]
        );
        if (permRes.rows.length === 0 && targetUser.role !== 'ADMIN') {
          res.status(403).json({ success: false, error: 'Bạn không có quyền quản lý thiết bị này' });
          return;
        }

        const updateRes = await this.client.query(
          `UPDATE device_instances
           SET custom_name = COALESCE($1, custom_name),
               address_display = COALESCE($2, address_display)
           WHERE LOWER(hardware_id) = LOWER($3)
           RETURNING *`,
          [newName, addressDisplay || location, hardwareId]
        );

        if (updateRes.rows.length > 0) {
          const row = updateRes.rows[0];
          this.broadcastDeviceEvent(hardwareId, {
            type: 'DEVICE_UPDATED',
            hardwareId,
            name: row.custom_name,
            customName: row.custom_name,
          });

          res.json({
            success: true,
            message: 'Cập nhật tên thiết bị thành công!',
            device: {
              id: row.id,
              hardwareId: row.hardware_id,
              customName: row.custom_name,
              deviceName: row.custom_name,
              name: row.custom_name,
            },
          });
          return;
        }
      }

      const dev = this.provisioningService?.getInstance(hardwareId);
      if (dev) {
        if (newName) dev.customName = newName;
        this.persistAll?.(true);
        res.json({ success: true, message: 'Cập nhật thiết bị thành công', device: dev });
        return;
      }

      res.status(404).json({ success: false, error: 'Không tìm thấy thiết bị' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * DELETE /api/devices/:hardwareId
   * Hủy liên kết và xóa thiết bị khỏi tài khoản người dùng
   */
  @Delete('/:hardwareId', authenticate)
  public async unpairDevice(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = req.params.hardwareId;
      const targetUser = req.user!;

      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }

      if (this.client.getConnected()) {
        const devRes = await this.client.query(
          `SELECT di.id, di.hardware_id, di.owner_id, di.owner_phone, dp.role
           FROM device_instances di
           LEFT JOIN device_permissions dp ON LOWER(dp.hardware_id) = LOWER(di.hardware_id) AND (dp.user_id = $2 OR (dp.phone_number = $3 AND $3 != ''))
           WHERE LOWER(di.hardware_id) = LOWER($1)
           LIMIT 1`,
          [hardwareId, targetUser.id, targetUser.phoneNumber || '']
        );

        const devRow = devRes.rows[0];
        const isOwner = targetUser.role === 'ADMIN' ||
          devRow?.owner_id === targetUser.id ||
          (devRow?.owner_phone && devRow?.owner_phone === targetUser.phoneNumber) ||
          devRow?.role === 'OWNER';

        if (devRes.rows.length === 0 && targetUser.role !== 'ADMIN') {
          // Check if at least in permissions
          const permCheck = await this.client.query(
            `SELECT * FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) AND (user_id = $2 OR (phone_number = $3 AND $3 != ''))`,
            [hardwareId, targetUser.id, targetUser.phoneNumber || '']
          );
          if (permCheck.rows.length === 0) {
            res.status(403).json({ success: false, error: 'Bạn không có quyền gỡ bỏ thiết bị này' });
            return;
          }
        }

        // Chức năng #7: Khi Chủ sở hữu (OWNER) hủy ghép nối & Factory Reset thiết bị -> bắt buộc Step-up OTP (Gmail/Zalo)
        if (isOwner) {
          if (!assertStepUpFromRequest(req, res, 'UNPAIR_DEVICE')) {
            return;
          }
        }

        // Xóa quyền của user hiện tại
        await this.client.query(
          `DELETE FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) AND (user_id = $2 OR (phone_number = $3 AND $3 != ''))`,
          [hardwareId, targetUser.id, targetUser.phoneNumber || '']
        );

        if (isOwner) {
          // Xóa toàn bộ quyền sở hữu của người dùng đối với thiết bị này
          await this.client.query(`DELETE FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1)`, [hardwareId]);
          // Cập nhật thiết bị trong CSDL: Xóa chủ sở hữu, xóa thông tin khách hàng, đưa về kho
          await this.client.query(
            `UPDATE device_instances
             SET owner_id = NULL,
                 owner_name = 'Chưa gán',
                 owner_phone = '---',
                 address_display = 'Kho tổng Austec',
                 custom_name = COALESCE((SELECT model_name FROM device_inventory WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1), 'Thiết bị Austec'),
                 is_online = false,
                 current_properties = '{}'::jsonb
             WHERE LOWER(hardware_id) = LOWER($1)`,
            [hardwareId]
          );
          await this.client.query(`UPDATE device_inventory SET status = 'IN_WAREHOUSE' WHERE LOWER(hardware_id) = LOWER($1)`, [hardwareId]);

          // Chỉ gửi lệnh Factory Reset qua MQTT cho Camera gốc (chỉ firmware Camera hỗ trợ RESET_FACTORY;
          // KHÔNG gửi "RESET" xuống austec/{hwId}/command vì trên SmartMetter gốc lệnh đó sẽ đóng lại rơ-le điện!)
          const hwUpperUnpair = String(hardwareId).toUpperCase().trim();
          const isCamUnpair = !hwUpperUnpair.startsWith('OCAM') && !hwUpperUnpair.startsWith('SMARTSW') &&
            (hwUpperUnpair.startsWith('CAM') || hwUpperUnpair.includes('CAMERA') || hwUpperUnpair.includes('OV2640'));
          if (isCamUnpair) {
            try {
              await this.mqttGateway?.publishMessage(`devices/${hardwareId}/camera/cmd`, 'RESET_FACTORY');
            } catch (_) {}
          }
        }

        this.broadcastDeviceEvent(
          hardwareId,
          {
            type: 'DEVICE_DELETED',
            hardwareId,
            userId: targetUser.id,
          },
          isOwner
            ? { revokeAllExceptUserId: '__NONE__' }
            : { removeUserIds: [targetUser.id] }
        );

        res.json({
          success: true,
          message: `Đã hủy liên kết và xóa thiết bị [${hardwareId}] khỏi tài khoản thành công!`,
        });
        return;
      }

      this.persistAll?.(true);
      res.json({ success: true, message: `Đã hủy liên kết thiết bị [${hardwareId}] thành công!` });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * PATCH /api/devices/:hardwareId/properties
   * Cập nhật thông số thuộc tính cài đặt / Dynamic Schema
   */
  @Patch('/:hardwareId/properties', authenticate)
  public async updateDeviceProperties(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = req.params.hardwareId;
      const { properties } = req.body;
      const targetUser = req.user!;

      if (!hardwareId || !properties || typeof properties !== 'object') {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc object properties' });
        return;
      }

      if (this.client.getConnected()) {
        const permRes = await this.client.query(
          `SELECT * FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) AND user_id = $2`,
          [hardwareId, targetUser.id]
        );
        if (permRes.rows.length === 0 && targetUser.role !== 'ADMIN') {
          res.status(403).json({ success: false, error: 'Bạn không có quyền cài đặt cấu hình thiết bị này' });
          return;
        }

        const updateRes = await this.client.query(
          `UPDATE device_instances
           SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
               last_heartbeat = NOW()
           WHERE LOWER(hardware_id) = LOWER($2)
           RETURNING *`,
          [JSON.stringify(properties), hardwareId]
        );

        if (updateRes.rows.length > 0) {
          const row = updateRes.rows[0];

          this.broadcastDeviceEvent(hardwareId, {
            type: 'DEVICE_PROPERTIES_UPDATE',
            hardwareId,
            properties: row.current_properties,
            timestamp: new Date().toISOString(),
          });

          try {
            await this.mqttGateway?.publishMessage(`austec/${hardwareId}/config`, JSON.stringify(properties));
          } catch (_) {}

          res.json({
            success: true,
            message: 'Đã lưu cấu hình thông số thiết bị thành công!',
            currentProperties: row.current_properties,
          });
          return;
        }
      }

      const dev = this.provisioningService?.getInstance(hardwareId);
      if (dev) {
        dev.currentProperties = { ...dev.currentProperties, ...properties };
        this.persistAll?.(true);
        res.json({
          success: true,
          message: 'Đã lưu cấu hình thông số thiết bị thành công!',
          currentProperties: dev.currentProperties,
        });
        return;
      }

      res.status(404).json({ success: false, error: 'Không tìm thấy thiết bị' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/control
   * Gửi lệnh điều khiển phần cứng qua Command Service & MQTT
   */
  @Post('/control', authenticate)
  public async controlDevice(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = req.body.hardwareId;
      const command = req.body.command || req.body.action;
      const params = req.body.params || req.body.parameters;
      const targetUser = req.user!;
      if (!hardwareId || !command) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc command' });
        return;
      }

      // 1. Kiểm tra quyền hạn của người dùng (RBAC & Permissions Enforcement — Fail-Closed, không còn cửa hậu demo)
      const isGlobalAdmin = targetUser.role === 'ADMIN' && (!targetUser.aud || targetUser.aud === 'admin');
      let isCallerOwner = isGlobalAdmin;
      if (!isGlobalAdmin) {
        if (!this.client.getConnected()) {
          res.status(503).json({
            success: false,
            error: 'Hệ thống cơ sở dữ liệu tạm gián đoạn, không thể xác minh quyền điều khiển thiết bị.',
          });
          return;
        }
        // Bổ sung số điện thoại của tài khoản người dùng nếu chưa có trong token
        if (!targetUser.phoneNumber && targetUser.id) {
          try {
            const uRow = await this.client.query('SELECT phone_number FROM users WHERE id = $1', [targetUser.id]);
            if (uRow.rows.length > 0 && uRow.rows[0].phone_number) {
              targetUser.phoneNumber = uRow.rows[0].phone_number;
            }
          } catch (_) {}
        }

        const rawPhone = (targetUser.phoneNumber || '').trim();
        const cleanPhone = rawPhone.replace(/[\s.-]/g, '');

        const permRes = await this.client.query(
          `SELECT * FROM device_permissions 
           WHERE LOWER(hardware_id) = LOWER($1) AND (
             user_id = $2 OR 
             (phone_number = $3 AND $3 != '') OR 
             (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $4 AND $4 != '')
           )`,
          [hardwareId, targetUser.id, rawPhone, cleanPhone]
        );

        if (permRes.rows.length === 0) {
          // Chỉ cho phép nếu là chủ sở hữu trực tiếp của thiết bị trong device_instances
          const instRes = await this.client.query(
            `SELECT * FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) AND (
              owner_id = $2 OR 
              (owner_phone = $3 AND $3 != '') OR 
              (REPLACE(REPLACE(owner_phone, ' ', ''), '.', '') = $4 AND $4 != '')
            )`,
            [hardwareId, targetUser.id, rawPhone, cleanPhone]
          );
          if (instRes.rows.length === 0) {
            res.status(403).json({
              success: false,
              error: 'Bạn không có quyền truy cập hoặc điều khiển thiết bị này',
            });
            return;
          }
          isCallerOwner = true;
        } else {
            const perm = permRes.rows[0];
            isCallerOwner = perm.role === 'OWNER';
            const isStreamAction = command === 'STREAM_START' || command === 'STREAM_STOP' || command === '13' || command === '14' || command === 'TAKE_SNAPSHOT';
            if (perm.role !== 'OWNER') {
              if (perm.can_control === false && (!isStreamAction || perm.can_view_history === false)) {
                res.status(403).json({
                  success: false,
                  error: isStreamAction
                    ? 'Quyền xem camera của bạn đã bị chủ nhà tạm khóa'
                    : 'Quyền điều khiển thiết bị của bạn đã bị chủ nhà tạm khóa',
                });
                return;
              }

              if (command === 'TOGGLE_CHILD_LOCK') {
                res.status(403).json({
                  success: false,
                  error: 'Chỉ chủ sở hữu thiết bị mới có quyền khóa hoặc mở khóa thiết bị',
                });
                return;
              }

              if (perm.schedule_limit_active) {
                const nowVN = new Date(Date.now() + 7 * 3600 * 1000);
                const currentHours = nowVN.getUTCHours();
                const currentMinutes = nowVN.getUTCMinutes();
                const currentDayIdx = (nowVN.getUTCDay() + 6) % 7; // 0: Thứ 2 -> 6: Chủ Nhật

                let days = [true, true, true, true, true, true, true];
                if (Array.isArray(perm.access_days)) {
                  days = perm.access_days;
                } else if (typeof perm.access_days === 'string') {
                  try { days = JSON.parse(perm.access_days); } catch (_) {}
                }

                if (days[currentDayIdx] === false) {
                  res.status(403).json({
                    success: false,
                    error: isStreamAction
                      ? 'Hôm nay bạn không được phép xem camera theo lịch phân quyền của chủ nhà'
                      : 'Hôm nay bạn không được phép điều khiển thiết bị theo lịch phân quyền của chủ nhà',
                  });
                  return;
                }

                const startTime = perm.access_start_time || '00:00';
                const endTime = perm.access_end_time || '23:59';
                const curTimeStr = `${String(currentHours).padStart(2, '0')}:${String(currentMinutes).padStart(2, '0')}`;

                if (curTimeStr < startTime || curTimeStr > endTime) {
                  res.status(403).json({
                    success: false,
                    error: isStreamAction
                      ? `Ngoài khung giờ được phép xem camera (${startTime} - ${endTime}) theo phân quyền của chủ nhà`
                      : `Ngoài khung giờ điều khiển cho phép (${startTime} - ${endTime})`,
                  });
                  return;
                }
              }
            }
          }
      }

      // 1.5. KHÓA THIẾT BỊ REALTIME (CHỈ LƯU & XỬ LÝ TẠI SERVER/APP — KHÔNG GỬI XUỐNG MẠCH ESP32)
      if (command === 'TOGGLE_CHILD_LOCK') {
        if (!isCallerOwner) {
          res.status(403).json({
            success: false,
            error: 'Chỉ chủ sở hữu thiết bị mới có quyền khóa hoặc mở khóa thiết bị',
          });
          return;
        }
        let nextLocked = false;
        if (this.client.getConnected()) {
          const updRes = await this.client.query(
            `UPDATE device_instances 
             SET current_properties = jsonb_set(
                   COALESCE(current_properties, '{}'::jsonb),
                   '{is_child_lock}',
                   to_jsonb(NOT COALESCE((current_properties->>'is_child_lock')::boolean, false))
                 ),
                 updated_at = NOW()::text
             WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1
             RETURNING current_properties`,
            [hardwareId]
          );
          nextLocked = updRes.rows[0]?.current_properties?.is_child_lock === true;

          const actorName = targetUser.fullName || targetUser.email || 'Chủ nhà';
          await this.client.query(
            `INSERT INTO blackbox_logs (hardware_id, actor_id, actor_role, actor_name, actor_ip, action_type, payload_sent, ack_status, latency_ms, crypto_signature, created_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, 'ACK_OK', 12, $8, NOW()::text)`,
            [
              hardwareId,
              targetUser.id,
              targetUser.role || 'CUSTOMER',
              actorName,
              req.ip || '127.0.0.1',
              nextLocked ? 'LOCK_DEVICE' : 'UNLOCK_DEVICE',
              JSON.stringify({ command: 'TOGGLE_CHILD_LOCK', is_child_lock: nextLocked, scope: 'SERVER_APP_ONLY' }),
              `SIG-LOCK-${hardwareId.replace(/-/g, '').slice(-4)}-${Date.now().toString().slice(-6)}`,
            ]
          ).catch(() => {});
        } else {
          const dev = this.provisioningService?.getInstance(hardwareId);
          if (dev) {
            dev.currentProperties = dev.currentProperties || {};
            nextLocked = !(dev.currentProperties.is_child_lock === true);
            dev.currentProperties.is_child_lock = nextLocked;
            this.persistAll?.(true);
          }
        }

        // Bắn Realtime WebSocket theo đúng phạm vi chủ sở hữu & thành viên được cấp quyền của thiết bị
        this.broadcastDeviceEvent(hardwareId, {
          type: 'DEVICE_STATE_CHANGE',
          hardwareId,
          state: {
            is_child_lock: nextLocked,
            timestamp: new Date().toISOString(),
          },
        });

        res.json({
          success: true,
          is_child_lock: nextLocked,
          latencyMs: 12,
          message: nextLocked
            ? 'Đã KHÓA thiết bị! Mọi thao tác điều khiển đã bị tạm khóa.'
            : 'Đã MỞ KHÓA thiết bị! Hệ thống sẵn sàng vận hành.',
          result: {
            success: true,
            ackStatus: 'SUCCESS',
            latencyMs: 12,
            is_child_lock: nextLocked,
            message: nextLocked ? 'Đã khóa thiết bị' : 'Đã mở khóa thiết bị',
          },
        });
        return;
      }

      // Bắt buộc xác thực Step-Up OTP khi thực hiện lệnh Reset Công tơ điện tử (cmd: 3)
      const preRegCmd = this.protocolRegistry
        ? this.protocolRegistry.resolveCommandSpec(hardwareId, command, params)
        : null;
      const hwLowCtrl = (hardwareId || '').toLowerCase();
      const isMeterPreCheck =
        Boolean(preRegCmd?.isMeter) ||
        hwLowCtrl.startsWith('smartmetter') ||
        hwLowCtrl.startsWith('smartmeter') ||
        hwLowCtrl.includes('congto');
      const cmdPreUpper = (preRegCmd?.canonicalAction || command || '').toUpperCase();
      if (isMeterPreCheck && (cmdPreUpper === 'RESET' || cmdPreUpper === 'METER_RESET' || cmdPreUpper === '3')) {
        if (!assertStepUpFromRequest(req, res, 'RESET_SMART_METER')) {
          return;
        }
      }

      // Nạp current_properties từ PostgreSQL trước khi dispatch (kiểm tra khóa an toàn & lấy lịch bật đèn Flash Camera)
      const isStreamOnly =
        command === 'STREAM_START' ||
        command === 'STREAM_STOP' ||
        command === 'TAKE_SNAPSHOT' ||
        cmdPreUpper === 'PLAYBACK_START' ||
        cmdPreUpper === 'PLAYBACK_STOP' ||
        cmdPreUpper === 'START_TELEMETRY' ||
        cmdPreUpper === 'STOP_TELEMETRY';
      let dbCurrentProps: Record<string, any> | undefined;
      if (this.client.getConnected()) {
        const lockCheckRes = await this.client.query(
          `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`,
          [hardwareId]
        );
        dbCurrentProps = lockCheckRes.rows[0]?.current_properties || undefined;
        if (!isStreamOnly && dbCurrentProps?.is_child_lock === true) {
          res.status(403).json({
            success: false,
            error: 'Thiết bị đang bị KHÓA. Chủ sở hữu cần mở khóa trước khi điều khiển.',
          });
          return;
        }
      }

      const dispatchParams = dbCurrentProps
        ? { ...(params || {}), deviceProperties: dbCurrentProps }
        : params;

      const result = await this.commandService.dispatchCommand({
        hardwareId,
        command,
        params: dispatchParams,
        actorId: targetUser.id,
        actorRole: targetUser.role as any,
        actorIp: req.ip || '127.0.0.1',
      });

      // STRICT 2-WAY ACK: Nếu phần cứng không phản hồi đúng mã -> TUYỆT ĐỐI KHÔNG cập nhật DB, KHÔNG bắn WS thành công ảo
      if (!result || !result.success) {
        if (this.client.getConnected()) {
          const actorName = targetUser.fullName || targetUser.email || 'Chủ nhà';
          const actorRole = targetUser.role || 'CUSTOMER';
          await this.client.query(
            `INSERT INTO blackbox_logs (hardware_id, actor_id, actor_role, actor_name, actor_ip, action_type, payload_sent, ack_status, latency_ms, crypto_signature, created_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, NOW()::text)`,
            [
              hardwareId,
              targetUser.id,
              actorRole,
              actorName,
              req.ip || '127.0.0.1',
              command,
              JSON.stringify({ command, parameters: params || {}, error: result?.message || 'TIMEOUT' }),
              result?.ackStatus || 'TIMEOUT',
              result?.latencyMs || 3500,
              `SIG-FAIL-${hardwareId.replace(/-/g, '').slice(-4)}-${Date.now().toString().slice(-6)}`
            ]
          ).catch(() => {});
        }
        res.status(504).json({
          success: false,
          error: result?.message || 'Không thể điều khiển thiết bị. Vui lòng kiểm tra kết nối.',
          message: result?.message || 'Không thể điều khiển thiết bị. Vui lòng kiểm tra kết nối.',
          ackStatus: result?.ackStatus || 'TIMEOUT',
          deviceStillOnline: result?.deviceStillOnline === true,
          latencyMs: result?.latencyMs || 3500,
          result,
        });
        return;
      }

      if (this.client.getConnected()) {
        const regCmd = this.protocolRegistry
          ? this.protocolRegistry.resolveCommandSpec(hardwareId, command, params)
          : null;
        const resolvedCategory = result.resolvedCategory || regCmd?.category || 'othersControl';
        const resolvedModelCode = result.resolvedModelCode || regCmd?.device.modelCode || '';
        const canonicalCmd = (result.resolvedCanonicalAction || regCmd?.canonicalAction || command || '').toUpperCase();
        const isCam = resolvedCategory === 'camera';
        const isSocket = resolvedCategory === 'lightSwitch';
        const isMeter = resolvedModelCode === 'SMART_METER_PRO' || Boolean(regCmd?.isMeter);
        const isBms = resolvedModelCode === 'SMART_BMS_PRO' || Boolean(regCmd?.isBms);

        if (isMeter) {
          if (canonicalCmd === 'TURN_ON' || command === '1' || command === 'ON' || command === 'METER_POWER_ON') {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || '{"is_meter_on":true,"relay_status":"ON"}'::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId]
            );
          } else if (canonicalCmd === 'TURN_OFF' || command === '2' || command === 'OFF' || command === 'METER_POWER_OFF') {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || '{"is_meter_on":false,"relay_status":"OFF"}'::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId]
            );
          } else if (canonicalCmd === 'RESET' || command === '3' || command === 'METER_RESET') {
            const curRes = await this.client.query(
              `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`,
              [hardwareId]
            );
            const curProps = curRes.rows[0]?.current_properties || {};
            const resetPatch = {
              max_voltage: Number(curProps.default_max_voltage ?? curProps.max_voltage ?? 250),
              min_voltage: Number(curProps.default_min_voltage ?? curProps.min_voltage ?? 180),
              max_current: Number(curProps.default_max_current ?? curProps.max_current ?? 30),
              max_power: Number(curProps.default_max_power ?? curProps.max_power ?? 5000),
              alarm: null,
              active_fault: null,
              err_voltage: -1,
              err_current: -1,
              err_power: -1,
              leak_current: 0,
            };
            await this.client.query(
              `UPDATE device_instances
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
              [JSON.stringify(resetPatch), hardwareId]
            );
            result.deviceState = { ...(result.deviceState || {}), ...resetPatch };
          } else if (canonicalCmd === 'ACK_FAULT' || command === '6') {
            const clearFault = { alarm: null, active_fault: null, err_voltage: -1, err_current: -1, err_power: -1, leak_current: 0 };
            await this.client.query(
              `UPDATE device_instances
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
              [JSON.stringify(clearFault), hardwareId]
            );
          } else if (canonicalCmd === 'CONFIG_METER_LIMITS' || canonicalCmd === 'CONFIG_POWER_LIMIT' || command === '9') {
            const cfgPatch: Record<string, any> = {};
            if (params?.max_voltage !== undefined) cfgPatch.max_voltage = Number(params.max_voltage);
            if (params?.min_voltage !== undefined) cfgPatch.min_voltage = Number(params.min_voltage);
            if (params?.max_current !== undefined) cfgPatch.max_current = Number(params.max_current);
            if (params?.max_power !== undefined) cfgPatch.max_power = Number(params.max_power);
            else if (params?.power_limit !== undefined) cfgPatch.max_power = Number(params.power_limit);
            if (Object.keys(cfgPatch).length > 0) {
              await this.client.query(
                `UPDATE device_instances
                 SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                     last_heartbeat = NOW()
                 WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
                [JSON.stringify(cfgPatch), hardwareId]
              );
            }
          } else {
            await this.client.query(
              `UPDATE device_instances SET last_heartbeat = NOW() WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId]
            );
          }
        } else if (isSocket) {
          let isRelayOn = canonicalCmd === 'TURN_ON' || command === 'ON' || command === 'TURN_ON' || command === '13';
          if (command === 'TOGGLE_RELAY') {
            const curRes = await this.client.query(`SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`, [hardwareId]);
            const curProps = curRes.rows[0]?.current_properties || {};
            isRelayOn = !(curProps.is_relay_on === true || curProps.relay_state === 'ON');
          }
          if (canonicalCmd === 'TURN_ON' || canonicalCmd === 'TURN_OFF' || command === 'TOGGLE_RELAY') {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = jsonb_set(
                     jsonb_set(COALESCE(current_properties, '{}'::jsonb), '{is_relay_on}', $1::jsonb),
                     '{relay_state}', $2::jsonb
                   ),
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($3) OR hardware_id = $3`,
              [JSON.stringify(isRelayOn), JSON.stringify(isRelayOn ? 'ON' : 'OFF'), hardwareId]
            );
          } else {
            await this.client.query(
              `UPDATE device_instances SET last_heartbeat = NOW() WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId]
            );
          }
        } else if (isCam) {
          if (canonicalCmd === 'PLAYBACK_START' || command === '15') {
            const pbPatch: Record<string, any> = {
              is_playback: true,
              ...(result.playbackData?.date !== undefined ? { playback_date: String(result.playbackData.date) } : {}),
              ...(result.playbackData?.anchor !== undefined ? { playback_anchor: String(result.playbackData.anchor) } : {}),
              ...(Array.isArray(result.playbackData?.files) ? { playback_files: result.playbackData.files } : {}),
            };
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
              [JSON.stringify(pbPatch), hardwareId]
            );
          } else if (canonicalCmd === 'PLAYBACK_STOP' || command === '16') {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || '{"is_playback":false}'::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId]
            );
          } else if (!result.skippedHardwareDispatch) {
            const isStreaming = canonicalCmd === 'STREAM_START' || command === '13' || command === 'STREAM_START';
            let resolvedFlashLed: number | undefined;
            if (isStreaming && result.resolvedActionCode && result.resolvedActionCode.startsWith('{')) {
              try {
                const parsedCode = JSON.parse(result.resolvedActionCode);
                if (parsedCode.flash_led === 0 || parsedCode.flash_led === 1) {
                  resolvedFlashLed = parsedCode.flash_led;
                }
              } catch (_) {}
            } else if (!isStreaming) {
              resolvedFlashLed = 0;
            }
            const camPatch = {
              is_streaming: isStreaming,
              ...(resolvedFlashLed !== undefined ? { flash_led: resolvedFlashLed } : {}),
            };
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
              [JSON.stringify(camPatch), hardwareId]
            );
          }
        } else if (isBms) {
          await this.client.query(
            `UPDATE device_instances SET last_heartbeat = NOW() WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
            [hardwareId]
          );
        } else if (command === 'TOGGLE_CHILD_LOCK') {
          await this.client.query(
            `UPDATE device_instances 
             SET current_properties = jsonb_set(
                   COALESCE(current_properties, '{}'::jsonb),
                   '{is_child_lock}',
                   to_jsonb(NOT COALESCE((current_properties->>'is_child_lock')::boolean, false))
                 ),
                 last_heartbeat = NOW()
             WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
            [hardwareId]
          );
        } else if (canonicalCmd === 'REVERSE_DIRECTION' || command === 'REVERSE_DIRECTION' || command === 'REVERSE_DOOR' || command === '6') {
          await this.client.query(
            `UPDATE device_instances 
             SET current_properties = jsonb_set(
                   COALESCE(current_properties, '{}'::jsonb),
                   '{is_reverse_direction}',
                   to_jsonb(NOT COALESCE((current_properties->>'is_reverse_direction')::boolean, false))
                 ),
                 last_heartbeat = NOW()
             WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
            [hardwareId]
          );
        } else if (
          canonicalCmd === 'RF_SETUP' ||
          canonicalCmd === 'RF_CLEAR' ||
          command === 'RF_SETUP' ||
          command === 'RF_PAIR_NEW' ||
          command === 'RF_CLEAR' ||
          command === 'RF_CLEAR_ALL' ||
          command === 'RF_DELETE_ONE' ||
          command === '11' ||
          command === '12'
        ) {
          // Lấy danh sách rf_remotes mới nhất đã được MqttGateway cập nhật khi nhận pub/action {"cmd":11,"rfId":"..."} hoặc {"cmd":12,"rfId":...}
          const rfRowRes = await this.client.query(
            `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`,
            [hardwareId]
          );
          const curProps = rfRowRes.rows[0]?.current_properties || {};
          let remotes: Array<{ rfId: string; name: string; createdAt?: string }> = Array.isArray(curProps.rf_remotes)
            ? curProps.rf_remotes
            : [];

          // Phòng trường hợp MqttGateway resolvePendingAck chạy trước khi UPDATE DB xong, đảm bảo đồng bộ lại tại đây
          if ((canonicalCmd === 'RF_SETUP' || command === 'RF_SETUP' || command === 'RF_PAIR_NEW' || command === '11') && result.learnedRfId) {
            const newRfId = String(result.learnedRfId).trim();
            if (newRfId && !remotes.some((r: any) => String(r?.rfId).trim() === newRfId)) {
              let nextNum = remotes.length + 1;
              const usedNames = new Set(remotes.map((r: any) => String(r?.name || '').toLowerCase()));
              while (usedNames.has(`tay cầm ${nextNum}`)) {
                nextNum++;
              }
              remotes = [
                ...remotes,
                { rfId: newRfId, name: `Tay cầm ${nextNum}`, createdAt: new Date().toISOString() },
              ];
              await this.client.query(
                `UPDATE device_instances
                 SET current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('rf_remotes', $2::jsonb, 'rf_remote_count', $3::int),
                     last_heartbeat = NOW()
                 WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
                [hardwareId, JSON.stringify(remotes), remotes.length]
              );
            }
          } else if (canonicalCmd === 'RF_CLEAR' || command === 'RF_CLEAR' || command === 'RF_CLEAR_ALL' || command === 'RF_DELETE_ONE' || command === '12') {
            const targetDel = result.deletedRfId ?? params?.rfId ?? 12;
            const targetDelStr = String(targetDel).trim();
            if (targetDel === 12 || targetDelStr === '12' || command === 'RF_CLEAR_ALL') {
              remotes = [];
            } else {
              remotes = remotes.filter((r: any) => String(r?.rfId).trim() !== targetDelStr);
            }
            await this.client.query(
              `UPDATE device_instances
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('rf_remotes', $2::jsonb, 'rf_remote_count', $3::int),
                   last_heartbeat = NOW()
               WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
              [hardwareId, JSON.stringify(remotes), remotes.length]
            );
          }
          result.rfRemotes = remotes;
        } else if (resolvedCategory === 'rollerDoor') {
          const rawCmdUpper = (canonicalCmd || command || '').toUpperCase();
          const normalizedDoorState =
            rawCmdUpper === 'CLOSE' || rawCmdUpper === 'CLOSE_DOOR' || rawCmdUpper === '2'
              ? 'CLOSING'
              : rawCmdUpper === 'OPEN' || rawCmdUpper === 'OPEN_DOOR' || rawCmdUpper === '1'
              ? 'OPENING'
              : rawCmdUpper === 'STOP' || rawCmdUpper === 'STOP_DOOR' || rawCmdUpper === '3'
              ? 'STOPPED'
              : rawCmdUpper;
          const explicitPos =
            typeof params?.position_percent === 'number'
              ? Math.max(0, Math.min(100, Math.round(params.position_percent)))
              : typeof params?.position === 'number'
              ? Math.max(0, Math.min(100, Math.round(params.position)))
              : null;

          if (explicitPos !== null) {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('door_state', $1::text, 'position_percent', $2::int),
                   last_heartbeat = NOW()::text
               WHERE LOWER(hardware_id) = LOWER($3) OR hardware_id = $3`,
              [normalizedDoorState, explicitPos, hardwareId]
            );
          } else {
            await this.client.query(
              `UPDATE device_instances 
               SET current_properties = jsonb_set(COALESCE(current_properties, '{}'::jsonb), '{door_state}', to_jsonb($1::text)),
                   last_heartbeat = NOW()::text
               WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
              [normalizedDoorState, hardwareId]
            );
          }
        } else {
          await this.client.query(
            `UPDATE device_instances
             SET current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('last_command', $1::text),
                 last_heartbeat = NOW()::text
             WHERE LOWER(hardware_id) = LOWER($2) OR hardware_id = $2`,
            [String(canonicalCmd || command), hardwareId]
          );
        }

        // Ghi nhật ký vận hành thực tế đầy đủ gói tin động vào blackbox_logs
        const actorName = targetUser.fullName || targetUser.email || 'Chủ nhà';
        const actorRole = targetUser.role || 'CUSTOMER';

        const actionCode = result.resolvedActionCode || regCmd?.actionCode || command;
        const downlinkTpl = result.resolvedDownlinkTopic || regCmd?.downlinkTopic || '{user}/{hwId}/sub/action';
        const userPrefix = targetUser.id || 'USR-330967';
        const userPrefix32 = userPrefix.length > 32 ? userPrefix.slice(0, 32) : userPrefix;
        const mqttTopic = downlinkTpl
          .replace(/\{user_32chars\}/g, userPrefix32)
          .replace(/\{userId\}/g, userPrefix)
          .replace(/\{user\}/g, userPrefix)
          .replace(/\{hwId\}/g, hardwareId);

        const richPayload = {
          command: command,
          canonicalAction: canonicalCmd,
          actionCode: String(actionCode),
          category: resolvedCategory,
          modelCode: resolvedModelCode,
          mqttTopic: mqttTopic,
          transmissionChannel: 'MQTT_GATEWAY',
          parameters: params || {},
          executedAt: new Date().toISOString(),
          actor: {
            id: targetUser.id,
            name: actorName,
            role: actorRole,
            ip: req.ip || '127.0.0.1',
          },
        };

        await this.client.query(
          `INSERT INTO blackbox_logs (hardware_id, actor_id, actor_role, actor_name, actor_ip, action_type, payload_sent, ack_status, latency_ms, crypto_signature, created_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, 'ACK_OK', 38.5, $8, NOW()::text)`,
          [
            hardwareId,
            targetUser.id,
            actorRole,
            actorName,
            req.ip || '127.0.0.1',
            command,
            JSON.stringify(richPayload),
            `SIG-HW-${hardwareId.replace(/-/g, '').slice(-4)}-${Date.now().toString().slice(-6)}`
          ]
        );
      }

      // Nếu lệnh STOP_TELEMETRY / STREAM_STOP bị bỏ qua do vẫn còn người khác đang xem -> không broadcast ngắt trạng thái xuống các App khác
      if (!result.skippedHardwareDispatch) {
        const wsClass = this.protocolRegistry?.getDeviceClassification(hardwareId);
        const wsCategory = wsClass?.category || 'othersControl';
        const wsStatePayload: Record<string, any> = {
          lastCommand: command,
          timestamp: new Date().toISOString(),
        };
        if (wsCategory === 'rollerDoor') {
          const wsCmdUpper = (command || '').toUpperCase();
          const wsDoorState =
            wsCmdUpper === 'OPEN' || wsCmdUpper === 'OPEN_DOOR' || wsCmdUpper === '1'
              ? 'OPENING'
              : wsCmdUpper === 'CLOSE' || wsCmdUpper === 'CLOSE_DOOR' || wsCmdUpper === '2'
              ? 'CLOSING'
              : wsCmdUpper === 'STOP' || wsCmdUpper === 'STOP_DOOR' || wsCmdUpper === '3'
              ? 'STOPPED'
              : command;
          wsStatePayload.door_state = wsDoorState;
          wsStatePayload.open_state = wsDoorState;
        }
        this.broadcastDeviceState(hardwareId, wsStatePayload);
      }

      res.json({
        success: true,
        result,
        ...(result.activeViewerCount !== undefined ? { activeViewerCount: result.activeViewerCount } : {}),
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  private broadcastDeviceState(hardwareId: string, state: Record<string, any>): void {
    const hwLower = String(hardwareId || '').trim().toLowerCase();
    const msg = JSON.stringify({ type: 'DEVICE_STATE_CHANGE', hardwareId, state });
    this.wss?.clients?.forEach((c: any) => {
      if (c.readyState !== WebSocket.OPEN || !c.userData) return;
      const isStaff = (c.userData.role === 'ADMIN' || c.userData.role === 'CSKH') && c.userData.aud === 'admin';
      const allowedSet: Set<string> | undefined = c.allowedHardwareIds;
      if (isStaff || (allowedSet && allowedSet.has(hwLower))) {
        c.send(msg);
      }
    });
  }

  /**
   * GET /api/devices/:hardwareId/camera/snapshot
   * Lấy khung hình JPEG mới nhất từ Camera AI (yêu cầu Bearer token hoặc stream ?token=)
   */
  @Get('/:hardwareId/camera/snapshot')
  public async getCameraSnapshot(req: AuthenticatedRequest, res: Response): Promise<void> {
    const hwId = String(req.params.hardwareId || '').trim();
    const authHeader = req.headers.authorization;
    const queryToken = typeof req.query.token === 'string' ? req.query.token.trim() : '';

    let authorized = false;
    if (queryToken) {
      const streamPayload = AuthService.verifyStreamToken(queryToken, hwId);
      if (streamPayload) {
        authorized = true;
      } else {
        const jwtUser = AuthService.verifyToken(queryToken);
        if (jwtUser) {
          req.user = jwtUser;
          const access = await this.assertDeviceAccess(req, res, hwId);
          if (!access.allowed) return;
          authorized = true;
        }
      }
    } else if (authHeader && authHeader.startsWith('Bearer ')) {
      const jwtUser = AuthService.verifyToken(authHeader.slice(7).trim());
      if (jwtUser) {
        req.user = jwtUser;
        const access = await this.assertDeviceAccess(req, res, hwId);
        if (!access.allowed) return;
        authorized = true;
      }
    }

    if (!authorized) {
      res.status(401).json({ success: false, error: 'Unauthorized: Cần xác thực để xem ảnh camera.' });
      return;
    }

    const snapshot = this.mqttGateway?.getCameraSnapshot(hwId);
    if (snapshot && snapshot.buffer) {
      res.setHeader('Content-Type', 'image/jpeg');
      res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
      res.send(snapshot.buffer);
      return;
    }
    // Placeholder SVG đã escape chống XSS
    const safeHwId = escapeXml(hwId);
    res.setHeader('Content-Type', 'image/svg+xml');
    res.setHeader('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'");
    res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
    res.send(`<svg xmlns="http://www.w3.org/2000/svg" width="640" height="480" viewBox="0 0 640 480">
      <rect width="640" height="480" fill="#0b0f19"/>
      <circle cx="320" cy="210" r="45" fill="none" stroke="#00f2fe" stroke-width="3"/>
      <circle cx="320" cy="210" r="16" fill="#00f2fe"/>
      <text x="320" y="300" text-anchor="middle" fill="#00f2fe" font-family="sans-serif" font-size="16" font-weight="bold">CAMERA AI STANDBY</text>
      <text x="320" y="330" text-anchor="middle" fill="#8892b0" font-family="sans-serif" font-size="13">Đang chờ khung hình từ thiết bị [${safeHwId}]...</text>
    </svg>`);
  }

  /**
   * GET /api/devices/:hardwareId/camera/stream
   * Lấy thông tin URL phát luồng Video thời gian thực (WebRTC / RTSP / HLS) — yêu cầu xác thực quyền sở hữu
   */
  @Get('/:hardwareId/camera/stream', authenticate)
  public async getCameraStream(req: AuthenticatedRequest, res: Response): Promise<void> {
    const rawHwId = req.params.hardwareId;
    const cleanId = (Array.isArray(rawHwId) ? rawHwId[0] : rawHwId || '').trim();
    const access = await this.assertDeviceAccess(req, res, cleanId);
    if (!access.allowed) return;

    const { mediaHost, webrtcUrl, hlsUrl, rtspUrl } = buildPublicMediaUrls(cleanId, 'live');
    if (!mediaHost && !process.env.MEDIAMTX_PUBLIC_WEBRTC_BASE_URL) {
      res.status(500).json({
        success: false,
        message: 'Chưa cấu hình MEDIAMTX_HOST hoặc MEDIAMTX_PUBLIC_WEBRTC_BASE_URL trong file .env.',
      });
      return;
    }
    const isOnline = (await this.mqttGateway?.isHardwareOnline(cleanId)) ?? true;
    const streamToken = AuthService.signStreamToken(req.user!, cleanId, 900);
    const appendToken = (url: string) =>
      process.env.MEDIAMTX_AUTH_REQUIRED === 'true' ? `${url}?token=${encodeURIComponent(streamToken)}` : url;

    const finalWebrtc = appendToken(webrtcUrl);
    const finalHls = appendToken(hlsUrl);

    res.json({
      success: true,
      hardwareId: cleanId,
      streamType: 'webrtc',
      mediaHost,
      isOnline,
      streamToken,
      endpoints: {
        webrtc: finalWebrtc,
        rtsp: rtspUrl,
        hls: finalHls,
        snapshot: `/api/devices/${encodeURIComponent(cleanId)}/camera/snapshot?token=${encodeURIComponent(streamToken)}`
      },
      playback: {
        preferred: 'webrtc',
        url: finalWebrtc,
        fpsTarget: 20,
        latencyMs: 250
      }
    });
  }

  /**
   * GET /api/devices/:hardwareId/camera/playback-stream
   * Lấy thông tin URL phát luồng Xem lại lịch sử từ thẻ SD
   */
  @Get('/:hardwareId/camera/playback-stream', authenticate)
  public async getCameraPlaybackStream(req: AuthenticatedRequest, res: Response): Promise<void> {
    const rawHwId = req.params.hardwareId;
    const cleanId = (Array.isArray(rawHwId) ? rawHwId[0] : rawHwId || '').trim();
    const access = await this.assertDeviceAccess(req, res, cleanId, { requireHistory: true });
    if (!access.allowed) return;

    const { mediaHost, rtspPort, webrtcUrl, hlsUrl, rtspUrl } = buildPublicMediaUrls(cleanId, 'playback');
    if (!mediaHost && !process.env.MEDIAMTX_PUBLIC_WEBRTC_BASE_URL) {
      res.status(500).json({
        success: false,
        message: 'Chưa cấu hình MEDIAMTX_HOST trong file .env.',
      });
      return;
    }
    const isOnline = (await this.mqttGateway?.isHardwareOnline(cleanId)) ?? true;
    const streamToken = AuthService.signStreamToken(req.user!, cleanId, 900);
    const appendToken = (url: string) =>
      process.env.MEDIAMTX_AUTH_REQUIRED === 'true' ? `${url}?token=${encodeURIComponent(streamToken)}` : url;
    const rawRtspPushUrl = `rtsp://${mediaHost}:${rtspPort}/raw_playback/${cleanId}`;
    const finalWebrtc = appendToken(webrtcUrl);
    const finalHls = appendToken(hlsUrl);

    res.json({
      success: true,
      hardwareId: cleanId,
      streamType: 'webrtc',
      mediaHost,
      isOnline,
      streamToken,
      endpoints: {
        webrtc: finalWebrtc,
        rtsp: rtspUrl,
        rawRtspPush: rawRtspPushUrl,
        hls: finalHls,
      },
      playback: {
        preferred: 'webrtc',
        url: finalWebrtc,
        fpsTarget: 15,
        latencyMs: 350,
      },
    });
  }

  /**
   * POST /api/devices/:hardwareId/camera/sync-rtsp
   * Gửi lệnh MQTT `rtsp:<host>:<port>` từ xa xuống ESP32-CAM để đổi VPS/Domain MediaMTX không cần nạp lại firmware
   */
  @Post('/:hardwareId/camera/sync-rtsp', authenticate, requireRole(['ADMIN']))
  public async syncCameraRtspHost(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hwId = String(req.params.hardwareId || '').trim();
      const targetHost = String(req.body?.host || process.env.MEDIAMTX_HOST || '').trim();
      const targetPort = Number(req.body?.port || process.env.STREAM_SERVER_PORT_RTSP || 8554);
      if (!hwId || !targetHost) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc host MediaMTX mới.' });
        return;
      }
      const payload = `rtsp:${targetHost}:${targetPort}`;
      const ok = await this.mqttGateway?.publishMessage(`devices/${hwId}/camera/cmd`, payload);
      res.json({
        success: Boolean(ok),
        hardwareId: hwId,
        topic: `devices/${hwId}/camera/cmd`,
        payload,
        message: `Đã gửi lệnh cập nhật máy chủ MediaMTX (${payload}) tới Camera ${hwId}.`,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/camera/media/auth
   * Webhook xác thực người dùng / camera từ MediaMTX
   */
  @Post('/camera/media/auth')
  public async authenticateMediaStream(req: Request, res: Response): Promise<void> {
    try {
      const { action, path: rawPath, query, ip } = req.body || {};
      const pathStr = String(rawPath || '').trim();
      const clientIp = String(ip || '').trim();
      const isLoopback = clientIp === '127.0.0.1' || clientIp === '::1' || clientIp === '::ffff:127.0.0.1';

      // FFmpeg nội bộ MediaMTX (raw -> live / raw_playback -> playback) luôn được phép qua loopback
      if (isLoopback) {
        res.status(200).send('OK');
        return;
      }

      const hwId = pathStr.replace(/^(raw|live|raw_playback|playback)\//, '').trim();
      if (!hwId || !/^[a-zA-Z0-9_-]{3,80}$/.test(hwId)) {
        res.status(403).send('Invalid stream path');
        return;
      }

      // Khi bật MEDIAMTX_AUTH_REQUIRED=true trên Production:
      // - Luồng read (WebRTC/HLS): bắt buộc có ?token=<streamToken> hợp lệ khớp đúng hardwareId
      // - Luồng publish từ ESP32-CAM hiện tại (raw/*): kiểm tra thiết bị tồn tại trong device_instances
      if (process.env.MEDIAMTX_AUTH_REQUIRED === 'true') {
        if (action === 'read') {
          const params = new URLSearchParams(String(query || ''));
          const token = params.get('token') || '';
          const verified = token ? AuthService.verifyStreamToken(token, hwId) : null;
          if (!verified) {
            res.status(401).send('Unauthorized stream token');
            return;
          }
        } else if (action === 'publish' && (pathStr.startsWith('raw/') || pathStr.startsWith('raw_playback/'))) {
          if (this.client.getConnected()) {
            const exists = await this.client.query(
              'SELECT 1 FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1',
              [hwId]
            );
            if (exists.rows.length === 0) {
              res.status(403).send('Unknown camera device');
              return;
            }
          }
        }
      }

      res.status(200).send('OK');
    } catch (_) {
      res.status(500).send('Auth error');
    }
  }

  /**
   * POST /api/devices/camera/media/hook/publish
   * Hook khi Camera bắt đầu đẩy luồng RTSP vào MediaMTX -> Đánh dấu Online tức thời
   */
  @Post('/camera/media/hook/publish')
  public async onCameraPublish(req: Request, res: Response): Promise<void> {
    try {
      const hookSecret = (process.env.MEDIAMTX_HOOK_SECRET || '').trim();
      if (hookSecret) {
        const provided = String(req.headers['x-mediamtx-secret'] || req.query.secret || '').trim();
        if (provided !== hookSecret) {
          res.status(401).json({ success: false, error: 'Unauthorized MediaMTX hook' });
          return;
        }
      }
      const pathStr = String(req.body?.path || req.query?.path || '').trim();
      const isPlaybackPath = pathStr.startsWith('playback/');
      const hwId = pathStr.replace(/^(live|playback)\//, '').trim();
      if (hwId) {
        console.log(`[MediaMTX Hook] 🎥 Camera [${hwId}] BẮT ĐẦU phát luồng RTSP (${isPlaybackPath ? 'playback' : 'live'})!`);
        if (!isPlaybackPath) {
          this.commandService?.markCameraStreamPublished?.(hwId, true);
        }
        if (this.client.getConnected()) {
          await this.client.query(
            `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
            [hwId]
          );
        }
        this.broadcastDeviceState(
          hwId,
          isPlaybackPath
            ? { isOnline: true, is_playback: true, lastHeartbeat: new Date().toISOString() }
            : { isOnline: true, isStreaming: true, lastHeartbeat: new Date().toISOString() }
        );
      }
      res.status(200).json({ success: true });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/camera/media/hook/unpublish
   * Hook khi Camera ngắt luồng RTSP khỏi MediaMTX -> Cập nhật trạng thái dừng stream/playback
   */
  @Post('/camera/media/hook/unpublish')
  public async onCameraUnpublish(req: Request, res: Response): Promise<void> {
    try {
      const hookSecret = (process.env.MEDIAMTX_HOOK_SECRET || '').trim();
      if (hookSecret) {
        const provided = String(req.headers['x-mediamtx-secret'] || req.query.secret || '').trim();
        if (provided !== hookSecret) {
          res.status(401).json({ success: false, error: 'Unauthorized MediaMTX hook' });
          return;
        }
      }
      const pathStr = String(req.body?.path || req.query?.path || '').trim();
      const isPlaybackPath = pathStr.startsWith('playback/');
      const hwId = pathStr.replace(/^(live|playback)\//, '').trim();
      if (hwId) {
        console.log(`[MediaMTX Hook] ⚠️ Camera [${hwId}] ĐÃ NGẮT luồng RTSP (${isPlaybackPath ? 'playback' : 'live'})!`);
        if (!isPlaybackPath) {
          this.commandService?.markCameraStreamPublished?.(hwId, false);
        }
        if (this.client.getConnected()) {
          await this.client.query(
            `UPDATE device_instances
             SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                 last_heartbeat = NOW()::text
             WHERE LOWER(hardware_id) = LOWER($2)`,
            [JSON.stringify(isPlaybackPath ? { is_playback: false } : { is_streaming: false }), hwId]
          ).catch(() => {});
        }
        this.broadcastDeviceState(
          hwId,
          isPlaybackPath
            ? { is_playback: false, lastHeartbeat: new Date().toISOString() }
            : { isStreaming: false, lastHeartbeat: new Date().toISOString() }
        );
      }
      res.status(200).json({ success: true });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/devices/:hardwareId/energy-stats
   * Lấy thống kê tiêu thụ điện thực tế (Ngày / Tháng / Năm) từ bảng smart_meter_daily_logs + daily_kwh hôm nay
   */
  @Get('/:hardwareId/energy-stats', authenticate)
  public async getSmartMeterEnergyStats(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }
      const access = await this.assertDeviceAccess(req, res, hardwareId);
      if (!access.allowed) return;

      const nowVn = new Date(Date.now() + 7 * 60 * 60 * 1000);
      const todayKey = nowVn.toISOString().slice(0, 10);
      const curYear = nowVn.getUTCFullYear();
      const byDate = new Map<string, number>();

      if (this.client.getConnected()) {
        const logRes = await this.client.query(
          `SELECT log_date, daily_kwh FROM smart_meter_daily_logs WHERE LOWER(hardware_id) = LOWER($1) ORDER BY log_date ASC`,
          [hardwareId]
        );
        for (const r of logRes.rows) {
          byDate.set(String(r.log_date), parseFloat(r.daily_kwh) || 0);
        }

        const devRes = await this.client.query(
          `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
          [hardwareId]
        );
        const props = devRes.rows[0]?.current_properties || {};
        const liveDaily = Number(props.daily_kwh);
        if (Number.isFinite(liveDaily) && liveDaily >= 0) {
          byDate.set(todayKey, Math.max(byDate.get(todayKey) || 0, Number(liveDaily.toFixed(3))));
        }
      }

      const dayNames = ['CN', 'T2', 'T3', 'T4', 'T5', 'T6', 'T7'];
      const daily: Array<{ label: string; date: string; kwh: number }> = [];
      for (let offset = 6; offset >= 0; offset--) {
        const d = new Date(nowVn.getTime() - offset * 86400000);
        const dk = d.toISOString().slice(0, 10);
        daily.push({
          label: offset === 0 ? 'H.nay' : dayNames[d.getUTCDay()],
          date: dk,
          kwh: Number((byDate.get(dk) || 0).toFixed(2)),
        });
      }

      const monthly: Array<{ label: string; month: string; kwh: number }> = [];
      let thisYearKwh = 0;
      for (let m = 1; m <= 12; m++) {
        const prefix = `${curYear}-${String(m).padStart(2, '0')}`;
        let sum = 0;
        for (const [dk, val] of byDate.entries()) {
          if (dk.startsWith(prefix)) sum += val;
        }
        thisYearKwh += sum;
        monthly.push({ label: `T${m}`, month: prefix, kwh: Number(sum.toFixed(2)) });
      }

      const yearly: Array<{ label: string; year: string; kwh: number }> = [];
      let threeYearKwh = 0;
      for (let y = curYear - 2; y <= curYear; y++) {
        const prefix = `${y}-`;
        let sum = 0;
        for (const [dk, val] of byDate.entries()) {
          if (dk.startsWith(prefix)) sum += val;
        }
        threeYearKwh += sum;
        yearly.push({ label: String(y), year: String(y), kwh: Number(sum.toFixed(2)) });
      }

      res.json({
        success: true,
        hardwareId,
        todayKwh: Number((byDate.get(todayKey) || 0).toFixed(2)),
        thisYearKwh: Number(thisYearKwh.toFixed(2)),
        threeYearKwh: Number(threeYearKwh.toFixed(2)),
        daily,
        monthly,
        yearly,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/devices/:hardwareId/history
   * Lấy nhật ký điều khiển & vận hành của thiết bị (Audit Log / Blackbox)
   */
  @Get('/:hardwareId/history', authenticate)
  public async getDeviceHistory(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      const limit = Math.min(parseInt(req.query.limit as string) || 120, 300);
      const fromDate = typeof req.query.from === 'string' ? req.query.from.trim() : '';
      const toDate = typeof req.query.to === 'string' ? req.query.to.trim() : '';

      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }
      const access = await this.assertDeviceAccess(req, res, hardwareId, { requireHistory: true });
      if (!access.allowed) return;

      if (this.client.getConnected()) {
        const params: any[] = [hardwareId];
        const whereParts: string[] = ['LOWER(hardware_id) = LOWER($1)'];
        // created_at lưu dạng VARCHAR ('2026-12-02 08:43:58+00' có dấu cách thay vì 'T'), nên so sánh theo timestamptz giờ VN (+07:00)
        const safeTsExpr = `(CASE WHEN created_at ~ '^\\d{4}-\\d{2}-\\d{2}' THEN created_at::timestamptz ELSE NULL END)`;
        if (/^\d{4}-\d{2}-\d{2}$/.test(fromDate)) {
          params.push(`${fromDate}T00:00:00+07:00`);
          whereParts.push(`${safeTsExpr} >= $${params.length}::timestamptz`);
        }
        if (/^\d{4}-\d{2}-\d{2}$/.test(toDate)) {
          params.push(`${toDate}T23:59:59.999+07:00`);
          whereParts.push(`${safeTsExpr} <= $${params.length}::timestamptz`);
        }
        params.push(limit);
        const query = `
          SELECT id, hardware_id, actor_id, actor_role, actor_name, action_type, payload_sent, ack_status, latency_ms, crypto_signature, created_at
          FROM blackbox_logs
          WHERE ${whereParts.join(' AND ')}
          ORDER BY id DESC
          LIMIT $${params.length}
        `;
        const result = await this.client.query(query, params);
        const logs = result.rows.map(r => {
          let parsedPayload: any = r.payload_sent;
          if (typeof parsedPayload === 'string') {
            try { parsedPayload = JSON.parse(parsedPayload); } catch (_) {}
          }
          return {
            id: String(r.id),
            hardwareId: r.hardware_id,
            actorId: r.actor_id || '',
            actionType: r.action_type || 'OPEN',
            commandType: r.action_type || 'OPEN',
            actorName: r.actor_name || (r.actor_role === 'ADMIN' ? 'Quản trị viên' : 'Chủ nhà'),
            actorRole: r.actor_role || 'CUSTOMER',
            payloadSent: parsedPayload || {},
            timestamp: r.created_at || new Date().toISOString(),
            createdAt: r.created_at || new Date().toISOString(),
            ackStatus: r.ack_status || 'ACK_OK',
            latencyMs: r.latency_ms || 45,
            cryptoSignature: r.crypto_signature,
          };
        });
        res.json({ success: true, logs, total: logs.length });
        return;
      }

      res.json({ success: true, logs: [], total: 0 });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/devices/matrix/all
   * GET /api/devices/matrix
   * Lấy dữ liệu ma trận phân quyền toàn hệ thống (Chủ nhà -> Thiết bị -> Thành viên phụ)
   */
  @Get('/matrix/all', authenticate)
  @Get('/matrix', authenticate)
  public async getDeviceMatrix(_req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      if (!this.client.getConnected()) {
        res.json({ success: true, matrix: [], totalOwners: 0 });
        return;
      }

      // 1. Lấy tất cả khách hàng
      const userRes = await this.client.query(
        `SELECT id, full_name, email, phone_number, address, province, devices 
         FROM users 
         WHERE role = 'CUSTOMER' 
         ORDER BY registered_at DESC`
      );

      // 2. Lấy tất cả thiết bị
      const instRes = await this.client.query(
        `SELECT di.*, inv.model_name as inv_model_name, m.model_name as def_model_name
         FROM device_instances di
         LEFT JOIN device_inventory inv ON LOWER(inv.hardware_id) = LOWER(di.hardware_id)
         LEFT JOIN device_models m ON (m.id = inv.model_id OR LOWER(m.model_name) = LOWER(inv.model_name))
         ORDER BY di.created_at DESC`
      );

      // 3. Lấy tất cả quyền
      const permRes = await this.client.query(
        `SELECT dp.*, u.full_name as user_full_name, u.phone_number as user_phone, u.email as user_email
         FROM device_permissions dp
         LEFT JOIN users u ON u.id = dp.user_id
         ORDER BY dp.created_at ASC`
      );

      const allPermissions = permRes.rows;
      const allInstances = instRes.rows;
      const matrixOwners: any[] = [];

      for (const u of userRes.rows) {
        let userDevicesJson: any[] = [];
        if (Array.isArray(u.devices)) {
          userDevicesJson = u.devices;
        } else if (typeof u.devices === 'string') {
          try { userDevicesJson = JSON.parse(u.devices); } catch (_) {}
        }

        const matchedInstances = allInstances.filter(inst => 
          (inst.owner_id && inst.owner_id === u.id) ||
          (inst.owner_phone && u.phone_number && inst.owner_phone === u.phone_number) ||
          userDevicesJson.some(ud => (ud.hardwareId || '').toLowerCase() === (inst.hardware_id || '').toLowerCase())
        );

        const ownerPermHwIds = allPermissions
          .filter(p => (p.user_id === u.id || (p.phone_number && p.phone_number === u.phone_number)) && p.role === 'OWNER')
          .map(p => (p.hardware_id || '').toLowerCase());

        const ownerDevicesMap = new Map<string, any>();

        for (const inst of matchedInstances) {
          const hw = (inst.hardware_id || '').toUpperCase();
          ownerDevicesMap.set(hw, {
            hardwareId: hw,
            deviceName: inst.custom_name || inst.model_name || 'Cửa Cuốn Austec',
            modelName: inst.inv_model_name || inst.def_model_name || inst.model_name || 'Austec Titadoor A900 Super',
            deviceType: inst.device_type || 'Cửa cuốn',
            isOnline: inst.is_online ?? true,
            subscriptionType: inst.subscription_type || 'LIMITED',
          });
        }

        for (const ud of userDevicesJson) {
          const hw = (ud.hardwareId || '').toUpperCase();
          if (hw && !ownerDevicesMap.has(hw)) {
            ownerDevicesMap.set(hw, {
              hardwareId: hw,
              deviceName: ud.modelName || 'Cửa Cuốn Austec',
              modelName: ud.modelName || 'Austec Titadoor A900 Super',
              deviceType: ud.deviceType || 'Cửa cuốn',
              isOnline: ud.isOnline ?? true,
              subscriptionType: 'LIMITED',
            });
          }
        }

        for (const hwLower of ownerPermHwIds) {
          const hwUpper = hwLower.toUpperCase();
          if (!ownerDevicesMap.has(hwUpper)) {
            const inst = allInstances.find(i => (i.hardware_id || '').toLowerCase() === hwLower);
            ownerDevicesMap.set(hwUpper, {
              hardwareId: hwUpper,
              deviceName: inst?.custom_name || 'Cửa Cuốn Austec',
              modelName: inst?.model_name || 'Austec Titadoor A900 Super',
              deviceType: inst?.device_type || 'Cửa cuốn',
              isOnline: inst?.is_online ?? true,
              subscriptionType: inst?.subscription_type || 'LIMITED',
            });
          }
        }

        const ownerDevicesList: any[] = [];
        for (const dev of ownerDevicesMap.values()) {
          const hwLower = dev.hardwareId.toLowerCase();
          const devMembers = allPermissions
            .filter(p => (p.hardware_id || '').toLowerCase() === hwLower && p.role !== 'OWNER')
            .map(p => {
              let days = [true, true, true, true, true, true, false];
              if (Array.isArray(p.access_days)) {
                days = p.access_days;
              } else if (typeof p.access_days === 'string') {
                try { days = JSON.parse(p.access_days); } catch (_) {}
              }
              return {
                id: p.id,
                userId: p.user_id,
                memberName: p.member_name || p.user_full_name || 'Thành viên',
                phoneNumber: p.phone_number || p.user_phone || '',
                role: p.role || 'MEMBER',
                canControl: p.can_control !== false,
                canViewHistory: p.can_view_history !== false,
                canChildLock: Boolean(p.can_child_lock),
                canConfig: Boolean(p.can_config),
                scheduleLimitActive: Boolean(p.schedule_limit_active),
                accessStartTime: p.access_start_time || '08:00',
                accessEndTime: p.access_end_time || '18:00',
                accessDays: days,
              };
            });

          ownerDevicesList.push({
            ...dev,
            members: devMembers,
          });
        }

        matrixOwners.push({
          ownerId: u.id,
          ownerName: u.full_name,
          phoneNumber: u.phone_number || '---',
          email: u.email || '',
          address: u.address || u.province || 'Hà Nội',
          devices: ownerDevicesList,
        });
      }

      res.json({
        success: true,
        matrix: matrixOwners,
        totalOwners: matrixOwners.length,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/devices/:hardwareId/members
   * Lấy danh sách thành viên được phân quyền trên thiết bị
   */
  @Get('/:hardwareId/members', authenticate)
  public async getDeviceMembers(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      const targetUser = req.user!;

      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }
      const access = await this.assertDeviceAccess(req, res, hardwareId);
      if (!access.allowed) return;

      if (this.client.getConnected()) {
        const query = `
          SELECT dp.*, u.full_name as user_full_name, u.phone_number as user_phone, u.email as user_email
          FROM device_permissions dp
          LEFT JOIN users u ON u.id = dp.user_id
          WHERE LOWER(dp.hardware_id) = LOWER($1)
          ORDER BY (CASE WHEN dp.role = 'OWNER' THEN 0 ELSE 1 END), dp.created_at ASC
        `;
        let result = await this.client.query(query, [hardwareId]);

        // Chỉ tự tạo bản ghi OWNER nếu caller thực sự là owner_id của device_instances
        if (result.rows.length === 0) {
          const instRes = await this.client.query(
            `SELECT * FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) AND owner_id = $2 LIMIT 1`,
            [hardwareId, targetUser.id]
          );
          if (instRes.rows.length > 0) {
            const inst = instRes.rows[0];
            const hwStr = String(hardwareId);
            const permId = `PERM-${hwStr.replace(/-/g, '').slice(-6)}-${targetUser.id.slice(-6)}`;
            const ownerName = inst.owner_name || targetUser.fullName || targetUser.email || 'Chủ hộ';
            const ownerPhone = inst.owner_phone || targetUser.phoneNumber || '';
            await this.client.query(
              `INSERT INTO device_permissions (id, hardware_id, user_id, member_name, phone_number, role, can_control, can_view_history, can_child_lock, can_config, created_at)
               VALUES ($1, $2, $3, $4, $5, 'OWNER', true, true, true, true, NOW()::text)
               ON CONFLICT (id) DO NOTHING`,
              [permId, inst.hardware_id, targetUser.id, ownerName, ownerPhone]
            );
            result = await this.client.query(query, [hardwareId]);
          }
        }

        const members = result.rows.map(r => {
          let days = [true, true, true, true, true, true, false];
          if (Array.isArray(r.access_days)) {
            days = r.access_days;
          } else if (typeof r.access_days === 'string') {
            try { days = JSON.parse(r.access_days); } catch (_) {}
          }
          return {
            id: r.id,
            hardwareId: r.hardware_id,
            userId: r.user_id,
            memberName: r.member_name || r.user_full_name || 'Thành viên',
            phoneNumber: r.phone_number || r.user_phone || '',
            role: r.role || 'FAMILY',
            canControl: r.can_control !== false,
            canViewHistory: r.can_view_history !== false,
            canChildLock: Boolean(r.can_child_lock),
            canConfig: Boolean(r.can_config),
            scheduleLimitActive: Boolean(r.schedule_limit_active),
            accessStartTime: r.access_start_time || '08:00',
            accessEndTime: r.access_end_time || '18:00',
            accessDays: days,
            createdAt: r.created_at || new Date().toISOString(),
          };
        });

        res.json({ success: true, members, total: members.length });
        return;
      }

      res.json({ success: true, members: [], total: 0 });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/devices/:hardwareId/member-suggestions
   * Lấy danh sách gợi ý tài khoản có sẵn trong hệ thống để thêm quyền nhanh
   */
  @Get('/:hardwareId/member-suggestions', authenticate)
  public async getMemberSuggestions(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }
      const access = await this.assertDeviceAccess(req, res, hardwareId, { requireOwner: true });
      if (!access.allowed) return;

      if (this.client.getConnected()) {
        const currentUserId = req.user?.id || '';
        const query = `
          SELECT DISTINCT u.id, u.full_name, u.phone_number, u.email, u.role_title
          FROM users u
          JOIN device_permissions dp ON dp.user_id = u.id
          JOIN device_instances di ON LOWER(di.hardware_id) = LOWER(dp.hardware_id)
          WHERE di.owner_id = $1
            AND u.id != $1
            AND u.id NOT IN (
              SELECT user_id FROM device_permissions WHERE LOWER(hardware_id) = LOWER($2)
            )
          ORDER BY u.full_name ASC
          LIMIT 20
        `;
        const result = await this.client.query(query, [currentUserId, hardwareId]);
        const suggestions = result.rows.map(r => ({
          userId: r.id,
          memberName: r.full_name || r.email || 'Người thân',
          phoneNumber: r.phone_number || '',
          role: 'MEMBER',
          canControl: true,
          canViewHistory: true,
          canChildLock: false,
          canConfig: false,
          scheduleLimitActive: false,
          accessStartTime: '08:00',
          accessEndTime: '18:00',
          sourceDeviceNames: ['Hệ thống Austec Cloud'],
        }));
        res.json({ success: true, suggestions, total: suggestions.length });
        return;
      }

      res.json({ success: true, suggestions: [], total: 0 });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/:hardwareId/members
   * Thêm thành viên mới và phân quyền sử dụng thiết bị
   */
  @Post('/:hardwareId/members', authenticate)
  public async addDeviceMember(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = req.params.hardwareId;
      const {
        userId,
        memberName,
        phoneNumber,
        role,
        canControl,
        canViewHistory,
        canChildLock,
        canConfig,
        scheduleLimitActive,
        accessStartTime,
        accessEndTime,
        accessDays,
      } = req.body;

      if (!hardwareId || !memberName) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc tên thành viên' });
        return;
      }

      const access = await this.assertDeviceAccess(req, res, hardwareId, { requireOwner: true });
      if (!access.allowed) return;

      const requestedRole = String(role || 'MEMBER').toUpperCase();
      const safeMemberRole =
        requestedRole === 'OWNER' && req.user?.role !== 'ADMIN'
          ? 'MEMBER'
          : ['MEMBER', 'GUEST', 'ADMIN', 'OWNER'].includes(requestedRole)
            ? requestedRole
            : 'MEMBER';

      if (this.client.getConnected()) {
        const cleanPhone = (phoneNumber || '').replace(/[\s.-]/g, '');
        let targetUserId = userId;
        // Nếu userId rỗng hoặc là client ID tạm (USER-...), hoặc có số điện thoại:
        // Luôn ưu tiên tra cứu ID người dùng thật trong bảng users!
        if (!targetUserId || targetUserId.startsWith('USER-') || targetUserId.startsWith('USR-MB-')) {
          const uRes = await this.client.query(
            `SELECT id, full_name, phone_number, email FROM users 
             WHERE (phone_number = $1 AND $1 != '') 
                OR (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $2 AND $2 != '') 
                OR (LOWER(email) = LOWER($1) AND $1 != '')
             LIMIT 1`,
            [phoneNumber || '', cleanPhone]
          );
          if (uRes.rows.length > 0) {
            targetUserId = uRes.rows[0].id;
          } else {
            targetUserId = `USR-MB-${cleanPhone.slice(-6) || Date.now().toString().slice(-6)}`;
          }
        }

        const hwStr = String(hardwareId);
        // Kiểm tra xem đã có bản ghi phân quyền trước đó cho thiết bị này chưa
        const checkExisting = await this.client.query(
          `SELECT id FROM device_permissions 
           WHERE LOWER(hardware_id) = LOWER($1) AND (
             user_id = $2 OR 
             (phone_number = $3 AND $3 != '') OR 
             (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $4 AND $4 != '')
           ) LIMIT 1`,
          [hardwareId, targetUserId, phoneNumber || '', cleanPhone]
        );
        const permId = checkExisting.rows.length > 0
          ? checkExisting.rows[0].id
          : `PERM-${hwStr.replace(/-/g, '').slice(-6)}-${targetUserId.slice(-6)}`;

        const now = new Date().toISOString();
        const daysJson = JSON.stringify(accessDays || [true, true, true, true, true, true, false]);

        const insertQuery = `
          INSERT INTO device_permissions (
            id, hardware_id, user_id, member_name, phone_number, role,
            can_control, can_view_history, can_child_lock, can_config,
            schedule_limit_active, access_start_time, access_end_time, access_days,
            created_at, updated_at
          ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $15)
          ON CONFLICT (id) DO UPDATE SET
            member_name = EXCLUDED.member_name,
            phone_number = EXCLUDED.phone_number,
            role = EXCLUDED.role,
            can_control = EXCLUDED.can_control,
            can_view_history = EXCLUDED.can_view_history,
            can_child_lock = EXCLUDED.can_child_lock,
            can_config = EXCLUDED.can_config,
            schedule_limit_active = EXCLUDED.schedule_limit_active,
            access_start_time = EXCLUDED.access_start_time,
            access_end_time = EXCLUDED.access_end_time,
            access_days = EXCLUDED.access_days,
            updated_at = NOW()::text
          RETURNING *
        `;

        const permRes = await this.client.query(insertQuery, [
          permId,
          hardwareId,
          targetUserId,
          memberName,
          phoneNumber || '',
          safeMemberRole,
          canControl ?? true,
          canViewHistory ?? true,
          canChildLock ?? false,
          canConfig ?? false,
          scheduleLimitActive ?? false,
          accessStartTime || '08:00',
          accessEndTime || '18:00',
          daysJson,
          now,
        ]);

        this.broadcastDeviceEvent(
          hardwareId,
          {
            type: 'MEMBER_ADDED',
            hardwareId,
            memberId: permId,
            memberName,
          },
          { addUserIds: [targetUserId] }
        );

        res.json({
          success: true,
          message: `Đã cấp quyền cho thành viên [${memberName}] thành công!`,
          member: permRes.rows[0],
        });
        return;
      }

      res.status(500).json({ success: false, error: 'Database chưa kết nối' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * PUT /api/devices/:hardwareId/members/:memberId
   * Cập nhật quyền hạn thành viên
   */
  @Put('/:hardwareId/members/:memberId', authenticate)
  public async updateDeviceMember(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const { hardwareId, memberId } = req.params;
      const {
        memberName,
        phoneNumber,
        role,
        canControl,
        canViewHistory,
        canChildLock,
        canConfig,
        scheduleLimitActive,
        accessStartTime,
        accessEndTime,
        accessDays,
      } = req.body;

      if (!hardwareId || !memberId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc memberId' });
        return;
      }

      const access = await this.assertDeviceAccess(req, res, hardwareId, { requireOwner: true });
      if (!access.allowed) return;

      const safeUpdateRole =
        role !== undefined
          ? String(role).toUpperCase() === 'OWNER' && req.user?.role !== 'ADMIN'
            ? undefined
            : role
          : undefined;

      if (this.client.getConnected()) {
        const daysJson = accessDays ? JSON.stringify(accessDays) : null;
        const updateQuery = `
          UPDATE device_permissions
          SET member_name = COALESCE($1, member_name),
              phone_number = COALESCE($2, phone_number),
              role = COALESCE($3, role),
              can_control = COALESCE($4, can_control),
              can_view_history = COALESCE($5, can_view_history),
              can_child_lock = COALESCE($6, can_child_lock),
              can_config = COALESCE($7, can_config),
              schedule_limit_active = COALESCE($8, schedule_limit_active),
              access_start_time = COALESCE($9, access_start_time),
              access_end_time = COALESCE($10, access_end_time),
              access_days = COALESCE($11::jsonb, access_days),
              updated_at = NOW()::text
          WHERE (id = $12 OR user_id = $12) AND LOWER(hardware_id) = LOWER($13)
          RETURNING *
        `;

        const updateRes = await this.client.query(updateQuery, [
          memberName,
          phoneNumber,
          safeUpdateRole,
          canControl,
          canViewHistory,
          canChildLock,
          canConfig,
          scheduleLimitActive,
          accessStartTime,
          accessEndTime,
          daysJson,
          memberId,
          hardwareId,
        ]);

        if (updateRes.rows.length === 0) {
          res.status(404).json({ success: false, error: 'Không tìm thấy thông tin thành viên' });
          return;
        }

        res.json({
          success: true,
          message: 'Đã cập nhật quyền thành viên thành công!',
          member: updateRes.rows[0],
        });
        return;
      }

      res.status(500).json({ success: false, error: 'Database chưa kết nối' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * DELETE /api/devices/:hardwareId/members/:memberId
   * Thu hồi quyền và xóa thành viên khỏi thiết bị
   */
  @Delete('/:hardwareId/members/:memberId', authenticate)
  public async deleteDeviceMember(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const { hardwareId, memberId } = req.params;
      const targetUser = req.user!;

      if (!hardwareId || !memberId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId hoặc memberId' });
        return;
      }

      const access = await this.assertDeviceAccess(req, res, hardwareId, { requireOwner: true });
      if (!access.allowed) return;

      if (this.client.getConnected()) {
        const checkRes = await this.client.query(
          `SELECT role, user_id FROM device_permissions WHERE (id = $1 OR user_id = $1) AND LOWER(hardware_id) = LOWER($2)`,
          [memberId, hardwareId]
        );
        if (checkRes.rows.length > 0 && checkRes.rows[0].role === 'OWNER' && targetUser.role !== 'ADMIN') {
          res.status(403).json({ success: false, error: 'Không thể xóa chủ sở hữu chính của thiết bị!' });
          return;
        }

        const revokedUserIds = checkRes.rows.map((r: any) => String(r.user_id || '')).filter(Boolean);

        await this.client.query(
          `DELETE FROM device_permissions WHERE (id = $1 OR user_id = $1) AND LOWER(hardware_id) = LOWER($2)`,
          [memberId, hardwareId]
        );

        this.broadcastDeviceEvent(
          hardwareId,
          {
            type: 'MEMBER_REVOKED',
            hardwareId,
            memberId,
          },
          { removeUserIds: revokedUserIds }
        );

        res.json({ success: true, message: 'Đã thu hồi quyền thành viên thành công!' });
        return;
      }

      res.status(500).json({ success: false, error: 'Database chưa kết nối' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/:hardwareId/transfer/create
   * Chức năng #6: Tạo mã chuyển giao quyền sở hữu thiết bị (bắt buộc OWNER + Step-up OTP Gmail/Zalo)
   */
  @Post('/:hardwareId/transfer/create', authenticate)
  public async createOwnershipTransfer(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      const targetUser = req.user!;
      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu mã thiết bị (hardwareId).' });
        return;
      }

      if (!assertStepUpFromRequest(req, res, 'TRANSFER_DEVICE')) {
        return;
      }

      if (!this.client.getConnected()) {
        res.status(500).json({ success: false, error: 'Cơ sở dữ liệu chưa kết nối.' });
        return;
      }

      const cleanPhone = (targetUser.phoneNumber || '').replace(/[\s.-]/g, '');
      const devRes = await this.client.query(
        `SELECT di.hardware_id, di.custom_name, di.owner_id, di.owner_phone, dp.role
         FROM device_instances di
         LEFT JOIN device_permissions dp
           ON LOWER(dp.hardware_id) = LOWER(di.hardware_id)
          AND (dp.user_id = $2 OR (REPLACE(REPLACE(dp.phone_number, ' ', ''), '.', '') = $3 AND $3 != ''))
         WHERE LOWER(di.hardware_id) = LOWER($1)
         LIMIT 1`,
        [hardwareId, targetUser.id, cleanPhone]
      );

      if (devRes.rows.length === 0) {
        res.status(404).json({ success: false, error: 'Không tìm thấy thiết bị.' });
        return;
      }

      const dev = devRes.rows[0];
      const isOwner =
        dev.owner_id === targetUser.id ||
        (cleanPhone && dev.owner_phone && dev.owner_phone.replace(/[\s.-]/g, '') === cleanPhone) ||
        dev.role === 'OWNER';

      if (!isOwner && targetUser.role !== 'ADMIN') {
        res.status(403).json({
          success: false,
          error: 'Chỉ Chủ sở hữu (OWNER) mới được phép tạo mã chuyển giao quyền sở hữu thiết bị.',
        });
        return;
      }

      const otpCode = String(crypto.randomInt(100000, 1000000));
      const transferId = `TRF-${Date.now()}-${crypto.randomBytes(3).toString('hex')}`;
      const expiresAt = new Date(Date.now() + 15 * 60 * 1000);

      await this.client.query(
        `UPDATE device_ownership_transfers
         SET status = 'CANCELLED'
         WHERE LOWER(hardware_id) = LOWER($1) AND status = 'PENDING'`,
        [dev.hardware_id]
      );

      await this.client.query(
        `INSERT INTO device_ownership_transfers (id, hardware_id, from_user_id, otp_code, status, expires_at, created_at)
         VALUES ($1, $2, $3, $4, 'PENDING', $5, NOW())`,
        [transferId, dev.hardware_id, targetUser.id, otpCode, expiresAt]
      );

      res.json({
        success: true,
        transferId,
        hardwareId: dev.hardware_id,
        deviceName: dev.custom_name || dev.hardware_id,
        otpCode,
        expiresAt: expiresAt.toISOString(),
        message: 'Đã tạo mã chuyển giao quyền sở hữu (hiệu lực 15 phút).',
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/:hardwareId/transfer/cancel
   * Hủy mã chuyển giao quyền sở hữu đang chờ
   */
  @Post('/:hardwareId/transfer/cancel', authenticate)
  public async cancelOwnershipTransfer(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hardwareId = String(req.params.hardwareId || '').trim();
      const targetUser = req.user!;
      if (!this.client.getConnected()) {
        res.status(500).json({ success: false, error: 'Cơ sở dữ liệu chưa kết nối.' });
        return;
      }

      await this.client.query(
        `UPDATE device_ownership_transfers
         SET status = 'CANCELLED'
         WHERE LOWER(hardware_id) = LOWER($1) AND from_user_id = $2 AND status = 'PENDING'`,
        [hardwareId, targetUser.id]
      );

      res.json({ success: true, message: 'Đã hủy mã chuyển giao quyền sở hữu.' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/devices/transfer/claim
   * Tiếp nhận quyền sở hữu thiết bị bằng mã chuyển nhượng 6 chữ số
   */
  @Post('/transfer/claim', authenticate)
  public async claimOwnershipTransfer(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const otpCode = String(req.body?.otpCode || '').trim();
      const targetUser = req.user!;

      if (!/^\d{6}$/.test(otpCode)) {
        res.status(400).json({ success: false, error: 'Mã chuyển nhượng phải gồm 6 chữ số.' });
        return;
      }

      if (!this.client.getConnected()) {
        res.status(500).json({ success: false, error: 'Cơ sở dữ liệu chưa kết nối.' });
        return;
      }

      const trfRes = await this.client.query(
        `SELECT * FROM device_ownership_transfers
         WHERE otp_code = $1 AND status = 'PENDING'
         ORDER BY created_at DESC LIMIT 1`,
        [otpCode]
      );

      if (trfRes.rows.length === 0) {
        res.status(400).json({ success: false, error: 'Mã chuyển nhượng không hợp lệ hoặc đã được sử dụng.' });
        return;
      }

      const trf = trfRes.rows[0];
      if (new Date(trf.expires_at).getTime() < Date.now()) {
        await this.client.query(
          `UPDATE device_ownership_transfers SET status = 'EXPIRED' WHERE id = $1`,
          [trf.id]
        );
        res.status(400).json({ success: false, error: 'Mã chuyển nhượng đã hết hạn (quá 15 phút).' });
        return;
      }

      if (trf.from_user_id === targetUser.id) {
        res.status(400).json({ success: false, error: 'Bạn đang là chủ sở hữu hiện tại của thiết bị này.' });
        return;
      }

      const uRes = await this.client.query(
        'SELECT id, full_name, phone_number, email FROM users WHERE id = $1 LIMIT 1',
        [targetUser.id]
      );
      const newOwner = uRes.rows[0];
      const newOwnerName = newOwner?.full_name || targetUser.fullName || targetUser.email;
      const newOwnerPhone = newOwner?.phone_number || targetUser.phoneNumber || '';

      await this.client.transaction(async client => {
        // Cập nhật chủ sở hữu mới trên device_instances
        await client.query(
          `UPDATE device_instances
           SET owner_id = $1, owner_name = $2, owner_phone = $3
           WHERE LOWER(hardware_id) = LOWER($4)`,
          [targetUser.id, newOwnerName, newOwnerPhone, trf.hardware_id]
        );

        // Gỡ quyền OWNER cũ và xóa bản ghi quyền trùng của người nhận (nếu từng là MEMBER)
        await client.query(
          `DELETE FROM device_permissions
           WHERE LOWER(hardware_id) = LOWER($1) AND (user_id = $2 OR user_id = $3 OR role = 'OWNER')`,
          [trf.hardware_id, trf.from_user_id, targetUser.id]
        );

        const newPermId = `PERM-${String(trf.hardware_id).replace(/-/g, '').slice(-6)}-${targetUser.id.slice(-6)}`;
        await client.query(
          `INSERT INTO device_permissions (
             id, hardware_id, user_id, member_name, phone_number, role,
             can_control, can_view_history, can_child_lock, can_config, created_at
           )
           VALUES ($1, $2, $3, $4, $5, 'OWNER', true, true, true, true, NOW()::text)
           ON CONFLICT (id) DO UPDATE SET
             role = 'OWNER', can_control = true, can_view_history = true, can_child_lock = true, can_config = true`,
          [newPermId, trf.hardware_id, targetUser.id, newOwnerName, newOwnerPhone]
        );

        await client.query(
          `UPDATE device_ownership_transfers
           SET status = 'CLAIMED', claimed_by_user_id = $1, claimed_at = NOW()
           WHERE id = $2`,
          [targetUser.id, trf.id]
        );
      });

      res.json({
        success: true,
        hardwareId: trf.hardware_id,
        message: `Chúc mừng! Bạn đã tiếp nhận quyền Chủ sở hữu thiết bị [${trf.hardware_id}] thành công!`,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/:hardwareId/renew', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async renewDeviceSubscription(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hwId = String(req.params.hardwareId || '').trim();
      const months = Math.max(1, Number(req.body?.months) || 12);
      const isPerpetual = Boolean(req.body?.isPerpetual);
      const now = new Date();
      let expiresAt: string | null = null;
      if (!isPerpetual) {
        const curRes = await this.client.query(
          'SELECT subscription_expires_at FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1',
          [hwId]
        );
        const curRaw = curRes.rows?.[0]?.subscription_expires_at;
        let baseDate = curRaw ? new Date(curRaw) : new Date(now);
        if (isNaN(baseDate.getTime()) || baseDate < now) baseDate = new Date(now);
        baseDate.setMonth(baseDate.getMonth() + months);
        expiresAt = baseDate.toISOString();
      }
      await this.client.query(
        `UPDATE device_instances
         SET subscription_type = $2,
             subscription_expires_at = $3,
             subscription_status = $4
         WHERE LOWER(hardware_id) = LOWER($1)`,
        [hwId, isPerpetual ? 'PERPETUAL' : 'LIMITED', expiresAt, isPerpetual ? 'LIFETIME' : 'ACTIVE']
      );
      res.json({
        success: true,
        hardwareId: hwId,
        subscriptionType: isPerpetual ? 'PERPETUAL' : 'LIMITED',
        subscriptionExpiresAt: expiresAt,
        subscriptionStatus: isPerpetual ? 'LIFETIME' : 'ACTIVE',
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Post('/:hardwareId/reboot', authenticate)
  public async rebootDevice(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const hwId = String(req.params.hardwareId || '').trim();
      const access = await this.assertDeviceAccess(req, res, hwId, { requireOwner: true });
      if (!access.allowed) return;
      if (this.mqttGateway && typeof this.mqttGateway.publishMessage === 'function') {
        await this.mqttGateway.publishMessage(`austec/${hwId}/command`, 'REBOOT').catch(() => {});
        await this.mqttGateway.publishMessage(`devices/${hwId}/cmd`, 'REBOOT').catch(() => {});
      }
      res.json({ success: true, message: `Đã gửi lệnh khởi động lại tới thiết bị ${hwId}!` });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }
}

@Controller('/pairing')
export class DevicePairingController {
  private client: PostgresClient;
  private postgresService?: any;
  private provisioningService?: any;
  private persistAll?: (force?: boolean) => void;

  constructor(deps: DeviceOperationsDependencies = {}) {
    this.client = deps.client || postgresClient;
    this.postgresService = deps.postgresService;
    this.provisioningService = deps.provisioningService;
    this.persistAll = deps.persistAll;
  }

  @Post('/simulate-onboard', authenticate, requireRole(['ADMIN']))
  public async simulateOnboard(req: AuthenticatedRequest, res: Response): Promise<void> {
    if (process.env.NODE_ENV === 'production') {
      res.status(404).json({ success: false, error: 'Endpoint simulate-onboard bị vô hiệu hóa ở môi trường Production.' });
      return;
    }
    try {
      const { hardwareId, userId, modelCode, customerName, ownerName } = req.body;
      if (!hardwareId) {
        res.status(400).json({ success: false, error: 'Thiếu hardwareId' });
        return;
      }
      const targetUser = userId || req.user!.id;
      const isCam = hardwareId.toUpperCase().startsWith('CAM');
      const isSocket = hardwareId.toUpperCase().startsWith('OCAM');
      const targetModel = modelCode || (isCam ? 'AI_CAMERA_360' : isSocket ? 'SMART_SOCKET_ECO' : 'DOOR_GERMAN_ALU');
      const finalCustomerName = customerName || (isCam ? `Camera ${hardwareId}` : isSocket ? `Ổ cắm ${hardwareId}` : `Cửa cuốn ${hardwareId}`);
      const finalOwnerName = ownerName || customerName || 'Chủ sở hữu';

      if (this.postgresService && this.client.getConnected()) {
        const result = await this.postgresService.registerPairingDevice(
          hardwareId,
          targetModel,
          targetUser,
          finalCustomerName,
          finalOwnerName
        );
        res.json({
          success: true,
          message: `Kích hoạt onboard thiết bị [${hardwareId}] thành công!`,
          ...result,
        });
        return;
      }

      if (this.provisioningService) {
        const pairResult = this.provisioningService.pairDevice({
          hardwareId,
          qrCodeHash: '',
          userId: targetUser,
          customName: finalCustomerName,
        });
        this.persistAll?.(true);
        res.json({
          success: true,
          message: `Kích hoạt onboard thiết bị [${hardwareId}] thành công!`,
          hardwareId,
          ownerName: finalOwnerName,
          status: 'INSTALLED',
          warrantyUntil: new Date(Date.now() + 24 * 30 * 24 * 3600 * 1000).toISOString().slice(0, 10),
        });
        return;
      }

      res.status(500).json({ success: false, error: 'Dịch vụ provisioning không khả dụng' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }
}

