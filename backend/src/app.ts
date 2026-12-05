import http from 'http';
import { WebSocketServer, WebSocket } from 'ws';
import express from 'express';
import cors from 'cors';
import path from 'path';
import fs from 'fs';
import {
  DynamicSchemaEngine,
  HotCacheClient,
} from '@austec/database';

// Core
import { postgresClient } from './core/database/postgres.client.js';
import {
  securityHeaders,
  globalErrorHandler,
} from './core/middlewares/security.middleware.js';
import { AuthService, AuthUser, TokenAudience } from './services/auth.service.js';
import { BlackboxService } from './services/blackbox.service.js';
import { ProvisioningService } from './services/provisioning.service.js';
import { CommandService } from './services/command.service.js';
import { SupportService } from './services/support.service.js';
import { PersistenceService } from './services/persistence.service.js';
import { PostgresService } from './services/postgres.service.js';
import { MqttGateway } from './services/mqtt.gateway.js';
import { AutomationSchedulerService } from './services/automation-scheduler.service.js';
import { seedDatabase } from './scripts/seed.js';

// Feature Module Routers
import { dashboardRouter } from './modules/dashboard/dashboard.routes.js';
import { uploadRouter } from './modules/upload/upload.routes.js';
import { createSettingsRouter } from './modules/settings/settings.routes.js';
import { createStoreRouter } from './modules/store/store.routes.js';
import { createUsersRouter } from './modules/users/users.routes.js';
import { createDevicesRouter } from './modules/devices/devices.routes.js';
import { createBlackboxRouter } from './modules/blackbox/blackbox.routes.js';
import { createCskhRouter } from './modules/cskh/cskh.routes.js';
import { createMqttRouter } from './modules/mqtt/mqtt.routes.js';
import { createProtocolsRouter } from './modules/protocols/protocol-registry.routes.js';
import { ProtocolRegistryService } from './modules/protocols/protocol-registry.service.js';
import { createChatRouter } from './modules/chat/chat.routes.js';
import { createModerationRouter } from './modules/moderation/moderation.routes.js';
import { ModerationRepository } from './modules/moderation/moderation.repository.js';
import { createNotificationsRouter } from './modules/notifications/notifications.routes.js';
import { ChatRepository } from './modules/chat/chat.repository.js';
import { CskhRepository } from './modules/cskh/cskh.repository.js';

export interface UnifiedUser {
  id: string;
  fullName: string;
  email: string;
  phoneNumber?: string;
  role: 'ADMIN' | 'CSKH' | 'CUSTOMER';
  empID?: string;
  roleTitle?: string;
  department?: string;
  company?: string;
  address?: string;
  province?: string;
  password?: string;
  googleId?: string;
  appleId?: string;
  authProvider?: string;
  hasPassword?: boolean;
  emailVerified?: boolean;
  phoneVerified?: boolean;
  approvalStatus?: 'APPROVED' | 'PENDING' | 'REJECTED';
  adminPortalStatus?: 'NONE' | 'PENDING' | 'APPROVED' | 'REJECTED';
  avatarUrl?: string;
  isActive: boolean;
  tokenVersion?: number;
  registeredAt: string;
  updatedAt?: string;
  updatedBy?: string;
  devices?: any[];
}

interface ExtendedWebSocket extends WebSocket {
  isAlive?: boolean;
  allowedHardwareIds?: Set<string>;
  userData?: {
    role: 'ADMIN' | 'CSKH' | 'CUSTOMER';
    aud: TokenAudience;
    customerId: string;
    userId: string;
    customerName: string;
    customerPhone: string;
    currentConversationId?: string;
  };
}

function buildCorsOptions(): cors.CorsOptions {
  const rawOrigins = (process.env.CORS_ORIGIN || '').trim();
  if (!rawOrigins) {
    return {
      origin: true,
      credentials: true,
    };
  }
  const allowedList = rawOrigins
    .split(',')
    .map((o) => o.trim().replace(/\/+$/, ''))
    .filter(Boolean);

  return {
    origin(origin, callback) {
      // Cho phép mobile apps / server-to-server (không có Origin header) hoặc origin nằm trong allowlist
      if (!origin) {
        callback(null, true);
        return;
      }
      const clean = origin.replace(/\/+$/, '');
      if (allowedList.includes('*') || allowedList.includes(clean)) {
        callback(null, true);
      } else {
        callback(new Error(`CORS blocked for origin: ${origin}`));
      }
    },
    credentials: true,
  };
}

export function createApp() {
  const app = express();
  app.set('trust proxy', 1);
  app.use(securityHeaders);
  app.use(cors(buildCorsOptions()));
  app.use(express.json({ limit: '2mb' }));
  app.use(express.urlencoded({ extended: true, limit: '2mb' }));

  // Static files & Media upload (chặn thực thi script / inline XSS trên file local; cho phép hiển thị ảnh inline)
  app.use(
    '/uploads',
    (req, res, next) => {
      res.setHeader('X-Content-Type-Options', 'nosniff');
      if (!/\.(png|jpe?g|gif|webp|bmp)$/i.test(req.path || '')) {
        res.setHeader('Content-Disposition', 'attachment');
      }
      next();
    },
    express.static(path.resolve(process.cwd(), 'public/uploads'))
  );

  // Phục vụ tải file APK cho môi trường test nội bộ
  const publicDownloads = path.resolve(process.cwd(), 'public/downloads');
  if (!fs.existsSync(publicDownloads)) {
    try {
      fs.mkdirSync(publicDownloads, { recursive: true });
    } catch (_) {}
  }
  app.use('/downloads', express.static(publicDownloads));

  const rootDistApk = path.resolve(process.cwd(), '../dist-apk');
  if (fs.existsSync(rootDistApk)) {
    app.use('/downloads', express.static(rootDistApk));
  }

  const server = http.createServer(app);
  const wss = new WebSocketServer({ server, path: '/ws/chat' });

  // Database Client Init & Seed (PostgreSQL là nguồn dữ liệu duy nhất)
  const persistenceService = new PersistenceService();
  const postgresService = persistenceService.getPostgresService() || new PostgresService();
  const protocolRegistry = new ProtocolRegistryService(postgresClient);

  const schemaEngine = new DynamicSchemaEngine();
  const hotCache = new HotCacheClient();
  const blackboxService = new BlackboxService();

  // Không nạp dữ liệu mock hay file JSON — chỉ giữ mảng rỗng làm cache đồng bộ từ PostgreSQL
  const usersStore: UnifiedUser[] = [];
  const productsStore: any[] = [];
  const permissionsStore: any[] = [];
  const provisioningService = new ProvisioningService([], []);
  const commandService = new CommandService(blackboxService, hotCache, undefined, protocolRegistry);
  const supportService = new SupportService(hotCache);
  const persistAll = (_force = false) => {
    // No-op: PostgreSQL là Single Source of Truth
  };

  async function loadAllowedHardwareIdsForUser(user: AuthUser): Promise<Set<string>> {
    const allowed = new Set<string>();
    if (!postgresClient.getConnected()) return allowed;
    try {
      let rawPhone = (user.phoneNumber || '').trim();
      if (!rawPhone) {
        const uRes = await postgresClient.query(
          'SELECT phone_number FROM public.users WHERE id = $1 LIMIT 1',
          [user.id]
        );
        if (uRes.rows[0]?.phone_number) rawPhone = String(uRes.rows[0].phone_number).trim();
      }
      const cleanPhone = rawPhone.replace(/[\s.-]/g, '');

      const [permRes, instRes] = await Promise.all([
        postgresClient.query(
          `SELECT DISTINCT LOWER(hardware_id) AS hw FROM device_permissions
           WHERE user_id = $1
              OR (phone_number = $2 AND $2 != '')
              OR (REPLACE(REPLACE(phone_number, ' ', ''), '.', '') = $3 AND $3 != '')`,
          [user.id, rawPhone, cleanPhone]
        ),
        postgresClient.query(
          `SELECT DISTINCT LOWER(hardware_id) AS hw FROM device_instances
           WHERE owner_id = $1
              OR (owner_phone = $2 AND $2 != '')
              OR (REPLACE(REPLACE(owner_phone, ' ', ''), '.', '') = $3 AND $3 != '')`,
          [user.id, rawPhone, cleanPhone]
        ),
      ]);
      for (const r of permRes.rows) if (r.hw) allowed.add(String(r.hw));
      for (const r of instRes.rows) if (r.hw) allowed.add(String(r.hw));
    } catch (_) {}
    return allowed;
  }

  function isVerifiedAdminStaffSocket(client: ExtendedWebSocket): boolean {
    return Boolean(
      client.userData &&
        (client.userData.role === 'ADMIN' || client.userData.role === 'CSKH') &&
        client.userData.aud === 'admin'
    );
  }

  function broadcastDeviceStateScoped(hardwareId: string, state: any): void {
    const hwLower = String(hardwareId || '').trim().toLowerCase();
    const payloadStr = JSON.stringify({ type: 'DEVICE_STATE_CHANGE', hardwareId, state });
    wss.clients.forEach((rawClient) => {
      const client = rawClient as ExtendedWebSocket;
      if (client.readyState !== WebSocket.OPEN || !client.userData) return;
      if (isVerifiedAdminStaffSocket(client) || client.allowedHardwareIds?.has(hwLower)) {
        client.send(payloadStr);
      }
    });
  }

  const mqttGateway = new MqttGateway(
    postgresService,
    blackboxService,
    hotCache,
    (hwId, state) => {
      broadcastDeviceStateScoped(hwId, state);
    },
    protocolRegistry
  );
  protocolRegistry.onUpdate(() => {
    mqttGateway.syncDynamicSubscriptions();
  });

  if (process.env.NODE_ENV !== 'test') {
    const mqttPort = Number(process.env.MQTT_BROKER_PORT || 1883);
    mqttGateway.start(mqttPort).catch((e) => console.warn('[Server] MQTT Gateway warning:', e.message));
  }
  commandService.setMqttGateway(mqttGateway);

  const automationScheduler = new AutomationSchedulerService(postgresService, commandService);
  if (process.env.NODE_ENV !== 'test') {
    automationScheduler.start(60000);
  }

  postgresClient.connect().then((ok) => {
    if (ok) {
      protocolRegistry.init().catch((err) => {
        console.warn('[Server] Lỗi init ProtocolRegistry:', err.message);
      });
      if (postgresService) {
        postgresService
          .initTables()
          .then(async () => {
            await postgresService.seedInitialMetadata();
            await seedDatabase();
            try {
              const uRes = await postgresClient.query('SELECT * FROM public.users');
              if (uRes.rows.length > 0) {
                usersStore.length = 0;
                for (const r of uRes.rows) {
                  usersStore.push({
                    id: r.id,
                    empID: r.emp_id || undefined,
                    fullName: r.full_name,
                    email: r.email,
                    phoneNumber: r.phone_number || undefined,
                    company: r.company || undefined,
                    department: r.department || undefined,
                    role: r.role,
                    roleTitle: r.role_title || undefined,
                    password: r.password || undefined,
                    googleId: r.google_id || undefined,
                    authProvider: r.auth_provider || 'local',
                    hasPassword: r.has_password !== undefined ? Boolean(r.has_password) : Boolean(r.password),
                    emailVerified: Boolean(r.email_verified),
                    phoneVerified: Boolean(r.phone_verified),
                    approvalStatus: r.approval_status || 'APPROVED',
                    adminPortalStatus:
                      r.admin_portal_status ||
                      (r.role === 'ADMIN' || r.role === 'CSKH'
                        ? r.approval_status || 'APPROVED'
                        : 'NONE'),
                    address: r.address || undefined,
                    province: r.province || undefined,
                    avatarUrl: r.avatar_url || undefined,
                    isActive: r.is_active ?? true,
                    tokenVersion: Number(r.token_version || 0),
                    registeredAt: r.registered_at || new Date().toISOString(),
                    updatedAt: r.updated_at || undefined,
                    updatedBy: r.updated_by || undefined,
                    devices: typeof r.devices === 'string' ? JSON.parse(r.devices) : r.devices || [],
                  });
                }
                console.log(`[Server] Đã tải ${uRes.rows.length} tài khoản người dùng từ PostgreSQL.`);
              }
            } catch (e: any) {
              console.warn('[Server] Không thể đọc users từ PostgreSQL:', e.message);
            }
          })
          .catch((err) => {
            console.warn('[Server] Lỗi init/seed Postgres:', err.message);
          });
      }
    }
  });

  // Health & Readiness check (phản ánh đúng trạng thái DB & MQTT)
  app.get('/api/health', (_req, res) => {
    const dbConnected = postgresClient.getConnected();
    const mqttStatus = mqttGateway.getStatus();
    const healthy = process.env.STRICT_HEALTH_CHECK === 'true' ? dbConnected : true;
    res.status(healthy ? 200 : 503).json({
      status: healthy ? 'ok' : 'degraded',
      dbConnected,
      mqttConnected: Boolean(mqttStatus?.isRunning),
      uptime: process.uptime(),
      timestamp: new Date().toISOString(),
    });
  });

  // ==========================================
  // MOUNT FEATURE MODULE ROUTERS
  // ==========================================
  app.use('/api', uploadRouter);
  app.use('/api', dashboardRouter);
  app.use('/api', createSettingsRouter(postgresClient));
  app.use('/api', createStoreRouter(postgresClient, productsStore, persistAll));
  app.use('/api', createUsersRouter(usersStore, permissionsStore, persistAll, postgresClient));
  app.use(
    '/api',
    createDevicesRouter({
      postgresClient,
      postgresService,
      provisioningService,
      commandService,
      mqttGateway,
      protocolRegistry,
      wss,
      persistAll,
    })
  );
  app.use('/api', createBlackboxRouter(postgresClient));
  const chatRepository = new ChatRepository(postgresClient);
  const moderationRepository = new ModerationRepository(postgresClient);
  const wsClients = new Set<ExtendedWebSocket>();

  const broadcastConversationEvent = async (conversationId: string, event: Record<string, any>) => {
    try {
      const convIdStr = String(conversationId);
      const isCskhConv = convIdStr.startsWith('cskh-');
      const participantIds = await chatRepository.getParticipantUserIds(convIdStr);
      const payloadStr = JSON.stringify({ ...event, conversationId: convIdStr, ticketId: convIdStr });
      const msgSenderId =
        event?.type === 'NEW_CONVERSATION_MESSAGE' && event?.message?.messageType !== 'SYSTEM'
          ? String(event?.message?.senderId || '')
          : '';
      let blockerIdsForSender: Set<string> | null = null;
      if (msgSenderId && !isCskhConv && postgresClient.getConnected()) {
        try {
          await moderationRepository.ensureTables();
          const bRes = await postgresClient.query(
            `SELECT blocker_id FROM user_blocks WHERE blocked_id = $1`,
            [msgSenderId]
          );
          blockerIdsForSender = new Set(bRes.rows.map((r: any) => String(r.blocker_id)));
        } catch (_) {}
      }

      for (const client of wsClients) {
        if (client.readyState === WebSocket.OPEN && client.userData) {
          if (blockerIdsForSender && blockerIdsForSender.has(client.userData.userId)) {
            continue;
          }
          const inRoom = client.userData.currentConversationId === convIdStr;
          const isPart = participantIds.includes(client.userData.userId);
          const isCustomerForTicket = isCskhConv && convIdStr.endsWith(`-${client.userData.userId}`);
          const isStaffForCskh = isVerifiedAdminStaffSocket(client) && isCskhConv;
          if (inRoom || isPart || isCustomerForTicket || isStaffForCskh) {
            client.send(payloadStr);
          }
        }
      }
    } catch (err: any) {
      console.warn('[WebSocket] broadcastConversationEvent warning:', err.message);
    }
  };

  app.use('/api', createCskhRouter(postgresClient));
  app.use('/api', createChatRouter(postgresClient, broadcastConversationEvent));
  app.use('/api', createModerationRouter(postgresClient, broadcastConversationEvent));
  app.use('/api', createNotificationsRouter(postgresClient));
  app.use('/api', createMqttRouter(mqttGateway, protocolRegistry));
  app.use('/api', createProtocolsRouter(protocolRegistry));

  // ==========================================
  // MEDIAMTX ROOT ALIASES (ĐỒNG BỘ LOGIC AN TOÀN VỚI DeviceOperationsController)
  // ==========================================
  app.post('/api/media/auth', async (req, res) => {
    try {
      const { action, path: rawPath, query, ip } = req.body || {};
      const pathStr = String(rawPath || '').trim();
      const clientIp = String(ip || '').trim();
      const isLoopback = clientIp === '127.0.0.1' || clientIp === '::1' || clientIp === '::ffff:127.0.0.1';
      if (isLoopback) {
        res.status(200).send('OK');
        return;
      }
      const hwId = pathStr.replace(/^(raw|live|raw_playback|playback)\//, '').trim();
      if (!hwId || !/^[a-zA-Z0-9_-]{3,80}$/.test(hwId)) {
        res.status(403).send('Invalid stream path');
        return;
      }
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
          if (postgresClient.getConnected()) {
            const exists = await postgresClient.query(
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
  });

  app.post('/api/media/hook/publish', async (req, res) => {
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
        if (!isPlaybackPath) {
          commandService.markCameraStreamPublished(hwId, true);
        }
        if (postgresClient.getConnected()) {
          await postgresClient.query(
            `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
            [hwId]
          );
        }
        broadcastDeviceStateScoped(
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
  });

  app.post('/api/media/hook/unpublish', async (req, res) => {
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
        if (!isPlaybackPath) {
          commandService.markCameraStreamPublished(hwId, false);
        }
        if (postgresClient.getConnected()) {
          await postgresClient.query(
            `UPDATE device_instances
             SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                 last_heartbeat = NOW()::text
             WHERE LOWER(hardware_id) = LOWER($2)`,
            [JSON.stringify(isPlaybackPath ? { is_playback: false } : { is_streaming: false }), hwId]
          );
        }
        broadcastDeviceStateScoped(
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
  });

  function formatLiveMessage(m: any) {
    const d = new Date(m.createdAt);
    const timeStr = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
    const isCSKH = m.senderRole === 'CSKH' || m.senderRole === 'ADMIN';
    const attachments = m.attachmentUrls || m.images || [];
    return {
      id: m.id,
      ticketId: m.ticketId,
      sender: isCSKH ? 'CSKH' : 'user',
      senderRole: m.senderRole,
      text: m.message,
      message: m.message,
      time: timeStr,
      createdAt: m.createdAt,
      attachmentUrls: attachments,
      images: attachments,
      selectedDevice: m.selectedDevice,
      hasSnapshot: !!(m.deviceSnapshot && Object.keys(m.deviceSnapshot).length > 0),
      deviceSnapshot: m.deviceSnapshot,
    };
  }

  function enrichTicket(t: any, formattedMessages: any[]) {
    const customer = usersStore.find((u) => u.id === t.customerId);
    const lastMsg = formattedMessages.length > 0 ? formattedMessages[formattedMessages.length - 1] : undefined;
    const device = t.selectedDevice || null;
    return {
      id: t.id,
      customerId: t.customerId,
      customerName: customer?.fullName || t.subject?.replace('Kênh hỗ trợ 1-1 cho khách hàng ', '') || 'Khách hàng Austec',
      customerPhone: customer?.phoneNumber || '---',
      customerEmail: customer?.email || '',
      hardwareId: t.hardwareId || device?.hardwareId || '',
      deviceName: device?.deviceName || device?.modelName || '',
      subject: t.subject,
      status: t.status,
      priority: t.priority,
      selectedDevice: device,
      createdAt: t.createdAt,
      updatedAt: t.updatedAt,
      messages: formattedMessages,
      lastMessage: lastMsg
        ? {
            text: lastMsg.text,
            sender: lastMsg.senderRole === 'CSKH' || lastMsg.senderRole === 'ADMIN' ? 'CSKH' : 'CUSTOMER',
            time: lastMsg.time,
          }
        : undefined,
    };
  }

  const broadcastToCustomer = (customerId: string, data: any) => {
    const jsonStr = JSON.stringify(data);
    for (const c of wsClients) {
      if (c.readyState === WebSocket.OPEN && c.userData?.userId === customerId) {
        c.send(jsonStr);
      }
    }
  };

  const broadcastToStaff = (data: any) => {
    const jsonStr = JSON.stringify(data);
    for (const c of wsClients) {
      if (c.readyState === WebSocket.OPEN && isVerifiedAdminStaffSocket(c)) {
        c.send(jsonStr);
      }
    }
  };

  async function authenticateWsSocket(ws: ExtendedWebSocket, tokenStr: string): Promise<boolean> {
    const verified = tokenStr ? AuthService.verifyToken(tokenStr) : null;
    if (!verified) return false;

    // Xác minh tài khoản còn hoạt động & đúng token_version trong DB
    let resolvedRole = verified.role;
    let resolvedName = verified.fullName || verified.email || 'Người dùng Austec';
    let resolvedPhone = verified.phoneNumber || '';
    if (postgresClient.getConnected()) {
      try {
        const res = await postgresClient.query(
          `SELECT role, full_name, phone_number, is_active, approval_status, admin_portal_status, COALESCE(token_version, 0) AS token_version
           FROM public.users WHERE id = $1 LIMIT 1`,
          [verified.id]
        );
        if (res.rows.length === 0) return false;
        const row = res.rows[0];
        if (row.is_active === false || row.approval_status === 'PENDING' || row.approval_status === 'REJECTED') {
          return false;
        }
        const tokenTv = typeof verified.tv === 'number' ? verified.tv : 0;
        if (tokenTv !== Number(row.token_version || 0)) {
          return false;
        }
        resolvedRole = row.role;
        resolvedName = row.full_name || resolvedName;
        resolvedPhone = row.phone_number || resolvedPhone;
      } catch (_) {}
    }

    const aud: TokenAudience = verified.aud === 'admin' && (resolvedRole === 'ADMIN' || resolvedRole === 'CSKH')
      ? 'admin'
      : 'customer';

    ws.userData = {
      role: resolvedRole,
      aud,
      userId: verified.id,
      customerId: verified.id,
      customerName: resolvedName,
      customerPhone: resolvedPhone,
    };
    ws.allowedHardwareIds = await loadAllowedHardwareIdsForUser({
      ...verified,
      role: resolvedRole,
      phoneNumber: resolvedPhone,
    });
    return true;
  }

  // Heartbeat dọn socket chết mỗi 30 giây
  const wsPingInterval = setInterval(() => {
    wss.clients.forEach((raw) => {
      const ws = raw as ExtendedWebSocket;
      if (ws.isAlive === false) {
        wsClients.delete(ws);
        ws.terminate();
        return;
      }
      ws.isAlive = false;
      ws.ping();
    });
  }, 30_000);
  if (typeof wsPingInterval.unref === 'function') {
    wsPingInterval.unref();
  }

  wss.on('connection', (ws: ExtendedWebSocket, req) => {
    ws.isAlive = true;
    ws.on('pong', () => {
      ws.isAlive = true;
    });
    wsClients.add(ws);

    // Khởi chạy xác thực token ban đầu (?token=... hoặc header Authorization) dưới dạng Promise
    // để đăng ký ws.on('message') ĐỒNG BỘ ngay lập tức (tránh bỏ sót gói JOIN gửi ngay lúc onopen!)
    const initialAuthPromise: Promise<boolean> = (async () => {
      try {
        const urlObj = new URL(req.url || '/ws/chat', 'http://localhost');
        const queryToken = (urlObj.searchParams.get('token') || '').trim();
        const authHdr = String(req.headers.authorization || '');
        const headerToken = authHdr.startsWith('Bearer ') ? authHdr.slice(7).trim() : '';
        const initialToken = queryToken || headerToken;
        if (initialToken) {
          const ok = await authenticateWsSocket(ws, initialToken);
          if (!ok) {
            if (ws.readyState === WebSocket.OPEN) {
              ws.send(JSON.stringify({ type: 'ERROR', error: 'Unauthorized: Phiên WebSocket không hợp lệ hoặc đã hết hạn.' }));
            }
            ws.close(4401, 'Unauthorized');
            return false;
          }
        }
      } catch (_) {}
      return true;
    })();

    ws.on('message', async (raw) => {
      try {
        const initialOk = await initialAuthPromise;
        if (!initialOk || ws.readyState !== WebSocket.OPEN) return;

        const payload = JSON.parse(raw.toString());
        const { type } = payload;

        if (type === 'PING') {
          ws.send(JSON.stringify({ type: 'PONG' }));
          return;
        }

        if (type === 'JOIN') {
          const joinToken = String(payload.token || '').trim();
          if (joinToken) {
            const ok = await authenticateWsSocket(ws, joinToken);
            if (!ok) {
              ws.send(JSON.stringify({ type: 'ERROR', error: 'Unauthorized: JWT không hợp lệ.' }));
              ws.close(4401, 'Unauthorized');
              return;
            }
          }
          if (!ws.userData) {
            ws.send(JSON.stringify({ type: 'ERROR', error: 'Unauthorized: Vui lòng cung cấp JWT hợp lệ khi kết nối WebSocket.' }));
            ws.close(4401, 'Unauthorized');
            return;
          }

          ws.send(
            JSON.stringify({
              type: 'JOINED',
              success: true,
              role: ws.userData.role,
              customerId: ws.userData.customerId,
            })
          );

          if (isVerifiedAdminStaffSocket(ws)) {
            try {
              const cskhRepo = new CskhRepository(postgresClient);
              const dbTickets = await cskhRepo.getTickets();
              const rawTickets = supportService.getAllOpenTickets();
              const memTickets = rawTickets
                .filter((t) => supportService.hasActiveMessages(t.id))
                .map((t) => {
                  const rawMsgs = supportService.getMessagesByTicket(t.id);
                  return enrichTicket(t, rawMsgs.map((m) => formatLiveMessage(m)));
                });

              const merged = [...dbTickets];
              for (const mt of memTickets) {
                if (!merged.some((dt) => dt.id === mt.id)) {
                  merged.push(mt as any);
                }
              }
              ws.send(JSON.stringify({ type: 'TICKETS_UPDATED', tickets: merged }));
            } catch (e: any) {
              console.warn('[WebSocket] Error loading tickets on JOIN:', e.message);
            }
          } else {
            const myTicket = supportService.findActiveCustomerTicket(ws.userData.customerId);
            if (myTicket) {
              const rawMsgs = supportService.getMessagesByTicket(myTicket.id);
              const enriched = enrichTicket(myTicket, rawMsgs.map((m) => formatLiveMessage(m)));
              ws.send(
                JSON.stringify({
                  type: 'JOINED',
                  success: true,
                  ticket: enriched,
                  messages: rawMsgs.map((m) => formatLiveMessage(m)),
                })
              );
            }
          }
          return;
        }

        // Mọi sự kiện còn lại BẮT BUỘC socket đã xác thực JWT
        if (!ws.userData) {
          ws.send(JSON.stringify({ type: 'ERROR', error: 'Unauthorized: Socket chưa xác thực JWT.' }));
          return;
        }

        const isStaff = isVerifiedAdminStaffSocket(ws);

        switch (type) {
          case 'START_CONVERSATION': {
            const { hardwareId, message, images, attachmentUrls, selectedDevice } = payload;
            const targetCustomerId = ws.userData.userId;
            const actualName = ws.userData.customerName;
            const actualMsg = (message || '').toString().trim() || 'Xin chào CSKH Austec! Tôi cần hỗ trợ kỹ thuật.';
            const actualHwId = hardwareId || selectedDevice?.hardwareId || '';
            const actualAttachments = images || attachmentUrls || [];

            const result = await supportService.startConversation({
              customerId: targetCustomerId,
              customerName: actualName,
              hardwareId: actualHwId,
              message: actualMsg,
              attachmentUrls: actualAttachments,
              selectedDevice,
            });

            const formattedMessages = result.messages.map((m) => formatLiveMessage(m));
            const enrichedTicket = enrichTicket(result.ticket, formattedMessages);

            ws.send(
              JSON.stringify({
                type: 'CONVERSATION_STARTED',
                success: true,
                ticket: enrichedTicket,
                messages: formattedMessages,
              })
            );

            broadcastToStaff({
              type: 'NEW_TICKET',
              ticket: enrichedTicket,
              messages: formattedMessages,
            });
            break;
          }

          case 'SEND_MESSAGE': {
            const { ticketId, customerId, text, message, images, attachmentUrls, selectedDevice, clientTempId } = payload;
            const actualText = (text || message || '').toString().trim();
            const actualAttachments = images || attachmentUrls || [];
            if (!actualText && actualAttachments.length === 0) return;

            const role: 'CSKH' | 'CUSTOMER' = isStaff ? 'CSKH' : 'CUSTOMER';
            const senderId = ws.userData.userId;
            const senderName = isStaff ? ws.userData.customerName || 'Kỹ thuật viên Austec' : ws.userData.customerName;

            if (ticketId && String(ticketId).startsWith('cskh-')) {
              // Customer chỉ được nhắn vào phòng cskh của chính mình
              if (!isStaff && !String(ticketId).endsWith(`-${senderId}`)) {
                ws.send(JSON.stringify({ type: 'ERROR', error: 'Forbidden: Không có quyền nhắn vào hội thoại này.' }));
                break;
              }
              const targetCustId = isStaff ? (customerId || String(ticketId).replace(/^cskh-conv-/, '')) : senderId;
              await chatRepository.ensureCskhConversation(targetCustId, senderName);

              const savedMsg = await chatRepository.saveMessage({
                conversationId: ticketId,
                senderId,
                senderRole: role,
                senderName,
                messageType: actualAttachments.length > 0 ? 'IMAGE' : 'TEXT',
                content: actualText,
                attachments: actualAttachments.map((url: string) => ({ url, mediaType: 'image' })),
                clientTempId,
                metadata: selectedDevice ? { selectedDevice } : {},
              });

              ws.send(
                JSON.stringify({
                  type: 'MESSAGE_ACK',
                  ticketId,
                  clientTempId,
                  conversationId: ticketId,
                  message: savedMsg,
                })
              );

              const convBroadcast = JSON.stringify({
                type: 'NEW_CONVERSATION_MESSAGE',
                conversationId: ticketId,
                message: savedMsg,
              });

              for (const c of wsClients) {
                if (c !== ws && c.readyState === WebSocket.OPEN && c.userData) {
                  const inRoom = c.userData.currentConversationId === ticketId;
                  const isCustomerForTicket = c.userData.userId === targetCustId;
                  if (inRoom || isCustomerForTicket || isVerifiedAdminStaffSocket(c)) {
                    c.send(convBroadcast);
                  }
                }
              }

              const d = new Date(savedMsg.createdAt || Date.now());
              const timeStr = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
              const attUrls = (savedMsg.attachments || []).map((a: any) => (typeof a === 'string' ? a : a.url || ''));
              const cskhFormatted = {
                id: savedMsg.id,
                ticketId,
                sender: role === 'CSKH' ? 'CSKH' : 'user',
                senderRole: role,
                text: savedMsg.content,
                message: savedMsg.content,
                time: timeStr,
                createdAt: savedMsg.createdAt,
                attachmentUrls: attUrls,
                images: attUrls,
                selectedDevice: savedMsg.metadata?.selectedDevice,
                clientTempId: savedMsg.clientTempId,
              };

              const cskhStaffPayload = JSON.stringify({
                type: 'NEW_MESSAGE',
                ticketId,
                customerId: targetCustId,
                message: cskhFormatted,
              });

              for (const c of wsClients) {
                if (c !== ws && c.readyState === WebSocket.OPEN && isVerifiedAdminStaffSocket(c)) {
                  c.send(cskhStaffPayload);
                }
              }
              break;
            }

            let ticket: any;
            if (ticketId) {
              ticket = supportService.getTicketById(ticketId);
              if (ticket && !isStaff && ticket.customerId !== ws.userData.userId) {
                ws.send(JSON.stringify({ type: 'ERROR', error: 'Forbidden: Không có quyền gửi tin vào ticket này.' }));
                break;
              }
            }
            const targetCustomerId = isStaff ? customerId || ticket?.customerId : ws.userData.userId;
            if (!ticket && targetCustomerId) {
              ticket = supportService.findActiveCustomerTicket(targetCustomerId);
            }
            if (!ticket && targetCustomerId) {
              ticket = supportService.getOrCreateCustomerTicket(targetCustomerId);
            }
            if (!ticket) break;

            const newMsg = await supportService.sendMessage({
              ticketId: ticket.id,
              senderId,
              senderRole: role,
              message: actualText || (actualAttachments.length > 0 ? '[Hình ảnh đính kèm]' : ''),
              attachmentUrls: actualAttachments,
              selectedDevice,
            });

            const formatted: any = formatLiveMessage(newMsg);
            if (clientTempId) {
              formatted.clientTempId = clientTempId;
            }
            const enriched = enrichTicket(
              ticket,
              supportService.getMessagesByTicket(ticket.id).map((m) => formatLiveMessage(m))
            );

            ws.send(
              JSON.stringify({
                type: 'MESSAGE_ACK',
                ticketId: ticket.id,
                clientTempId,
                message: formatted,
              })
            );

            for (const c of wsClients) {
              if (c !== ws && c.readyState === WebSocket.OPEN && c.userData?.userId === ticket.customerId) {
                c.send(
                  JSON.stringify({
                    type: 'NEW_MESSAGE',
                    ticketId: ticket.id,
                    message: formatted,
                  })
                );
              }
            }

            for (const c of wsClients) {
              if (c !== ws && c.readyState === WebSocket.OPEN && isVerifiedAdminStaffSocket(c)) {
                c.send(
                  JSON.stringify({
                    type: 'NEW_MESSAGE',
                    ticketId: ticket.id,
                    customerId: ticket.customerId,
                    message: formatted,
                    ticket: enriched,
                  })
                );
              }
            }
            break;
          }

          case 'JOIN_CONVERSATION': {
            const conversationId = String(payload.conversationId || '').trim();
            if (!conversationId) break;
            const isCskhOwn = conversationId.startsWith('cskh-') && (isStaff || conversationId.endsWith(`-${ws.userData.userId}`));
            if (!isCskhOwn) {
              const partRole = await chatRepository.getParticipantRole(conversationId, ws.userData.userId);
              if (!partRole) {
                ws.send(JSON.stringify({ type: 'ERROR', error: 'Forbidden: Bạn không thuộc cuộc trò chuyện này.' }));
                break;
              }
            }
            ws.userData.currentConversationId = conversationId;
            ws.send(
              JSON.stringify({
                type: 'CONVERSATION_JOINED',
                success: true,
                conversationId,
              })
            );
            break;
          }

          case 'LEAVE_CONVERSATION': {
            delete ws.userData.currentConversationId;
            ws.send(JSON.stringify({ type: 'CONVERSATION_LEFT', success: true }));
            break;
          }

          case 'SEND_CONVERSATION_MESSAGE': {
            const {
              conversationId,
              text,
              content,
              messageType,
              attachments,
              clientTempId,
              metadata,
              senderAvatar,
              replyToId,
              forwardedFrom,
            } = payload;

            const actualSenderId = ws.userData.userId;
            const actualSenderRole = isStaff ? ws.userData.role : 'CUSTOMER';
            const actualSenderName = ws.userData.customerName;
            const actualContent = (content || text || '').toString().trim();
            const actualAttachments = Array.isArray(attachments) ? attachments : [];

            if (!conversationId) {
              ws.send(JSON.stringify({ type: 'ERROR', error: 'Thiếu conversationId' }));
              break;
            }

            const convIdStr = String(conversationId);
            const isCskhConv = convIdStr.startsWith('cskh-');
            if (isCskhConv) {
              if (!isStaff && !convIdStr.endsWith(`-${actualSenderId}`)) {
                ws.send(JSON.stringify({ type: 'ERROR', error: 'Forbidden: Không có quyền nhắn vào hội thoại CSKH này.' }));
                break;
              }
              const cskhOwnerId = isStaff ? convIdStr.replace(/^cskh-conv-/, '') : actualSenderId;
              await chatRepository.ensureCskhConversation(cskhOwnerId, actualSenderName);
            } else {
              const partRole = await chatRepository.getParticipantRole(convIdStr, actualSenderId);
              if (!partRole) {
                ws.send(JSON.stringify({ type: 'ERROR', error: 'Forbidden: Bạn không phải thành viên hội thoại này.' }));
                break;
              }
            }

            let savedMsg;
            try {
              savedMsg = await chatRepository.saveMessage({
                conversationId: convIdStr,
                senderId: actualSenderId,
                senderRole: actualSenderRole,
                senderName: actualSenderName,
                senderAvatar,
                messageType:
                  messageType ||
                  (actualAttachments.length > 0
                    ? actualAttachments[0].mediaType === 'video'
                      ? 'VIDEO'
                      : actualAttachments[0].mediaType === 'file'
                      ? 'FILE'
                      : 'IMAGE'
                    : 'TEXT'),
                content: actualContent,
                attachments: actualAttachments,
                clientTempId,
                metadata,
                replyToId: replyToId ? Number(replyToId) : null,
                forwardedFrom: forwardedFrom || null,
              });
            } catch (saveErr: any) {
              const errMsg = String(saveErr?.message || 'Không thể gửi tin nhắn').replace('[BLOCKED]', '').trim();
              ws.send(JSON.stringify({ type: 'ERROR', clientTempId, error: errMsg }));
              break;
            }

            ws.send(
              JSON.stringify({
                type: 'MESSAGE_ACK',
                clientTempId,
                conversationId: convIdStr,
                message: savedMsg,
              })
            );

            const participantIds = await chatRepository.getParticipantUserIds(convIdStr);
            const broadcastPayload = JSON.stringify({
              type: 'NEW_CONVERSATION_MESSAGE',
              conversationId: convIdStr,
              message: savedMsg,
            });
            let blockerIdsForSender = new Set<string>();
            if (!isCskhConv && postgresClient.getConnected()) {
              try {
                await moderationRepository.ensureTables();
                const bRes = await postgresClient.query(
                  `SELECT blocker_id FROM user_blocks WHERE blocked_id = $1`,
                  [actualSenderId]
                );
                blockerIdsForSender = new Set(bRes.rows.map((r: any) => String(r.blocker_id)));
              } catch (_) {}
            }

            for (const client of wsClients) {
              if (client !== ws && client.readyState === WebSocket.OPEN && client.userData) {
                if (blockerIdsForSender.has(client.userData.userId)) continue;
                const inRoom = client.userData.currentConversationId === convIdStr;
                const isPart = participantIds.includes(client.userData.userId);
                const isCustomerForTicket = isCskhConv && convIdStr.endsWith(`-${client.userData.userId}`);
                const isStaffForCskh = isVerifiedAdminStaffSocket(client) && isCskhConv;
                if (inRoom || isPart || isCustomerForTicket || isStaffForCskh) {
                  client.send(broadcastPayload);
                }
              }
            }

            if (isCskhConv) {
              const d = new Date(savedMsg.createdAt || Date.now());
              const timeStr = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
              const attUrls = (savedMsg.attachments || []).map((a: any) => (typeof a === 'string' ? a : a.url || ''));
              const cskhFormatted = {
                id: savedMsg.id,
                ticketId: convIdStr,
                conversationId: convIdStr,
                senderId: savedMsg.senderId,
                senderName: savedMsg.senderName,
                senderAvatar: savedMsg.senderAvatar,
                sender: actualSenderRole === 'CSKH' || actualSenderRole === 'ADMIN' ? 'CSKH' : 'user',
                senderRole: actualSenderRole,
                messageType: savedMsg.messageType,
                text: savedMsg.content,
                message: savedMsg.content,
                content: savedMsg.content,
                time: timeStr,
                createdAt: savedMsg.createdAt,
                attachmentUrls: attUrls,
                images: attUrls,
                attachments: savedMsg.attachments,
                metadata: savedMsg.metadata,
                replyToId: savedMsg.replyToId,
                replySnapshot: savedMsg.replySnapshot,
                reactions: savedMsg.reactions,
                isPinned: savedMsg.isPinned,
                isRecalled: savedMsg.isRecalled,
                forwardedFrom: savedMsg.forwardedFrom,
                selectedDevice: savedMsg.metadata?.selectedDevice,
                clientTempId: savedMsg.clientTempId,
              };

              const cskhTicketPayload = JSON.stringify({
                type: 'NEW_MESSAGE',
                ticketId: convIdStr,
                customerId: actualSenderId,
                message: cskhFormatted,
                ticket: {
                  id: convIdStr,
                  customerId: actualSenderId,
                  customerName: actualSenderName,
                  customerPhone: ws.userData.customerPhone || '---',
                  subject: 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC',
                  status: 'PROCESSING',
                  priority: 'NORMAL',
                  createdAt: savedMsg.createdAt,
                  updatedAt: savedMsg.createdAt,
                  messages: [cskhFormatted],
                  selectedDevice: savedMsg.metadata?.selectedDevice,
                },
              });

              for (const client of wsClients) {
                if (client !== ws && client.readyState === WebSocket.OPEN && isVerifiedAdminStaffSocket(client)) {
                  client.send(cskhTicketPayload);
                }
              }
            }
            break;
          }

          case 'TYPING': {
            const { ticketId, customerId, isTyping } = payload;
            if (!isStaff) {
              broadcastToStaff({ type: 'TYPING', ticketId, customerId: ws.userData.userId, isTyping });
            } else if (customerId) {
              broadcastToCustomer(customerId, { type: 'TYPING', ticketId, isTyping });
            }
            break;
          }
        }
      } catch (err) {
        console.error('[WebSocket] Message handling error:', err);
      }
    });

    ws.on('close', () => {
      wsClients.delete(ws);
    });
  });

  // Global error handler cuối cùng (ẩn stack trace trong Production)
  app.use(globalErrorHandler);

  return {
    app,
    server,
    wss,
    broadcastToCustomer,
    broadcastToStaff,
    services: {
      authService: AuthService,
      schemaEngine,
      hotCache,
      blackboxService,
      provisioningService,
      commandService,
      supportService,
      persistenceService,
      mqttGateway,
      postgresService,
    },
    persistAll,
  };
}
