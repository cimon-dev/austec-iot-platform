import mqtt, { MqttClient } from 'mqtt';
import { PostgresService } from './postgres.service.js';
import { BlackboxService } from './blackbox.service.js';
import { HotCacheClient } from '@austec/database';
import {
  ProtocolRegistryService,
  splitExpectedAckCodes,
} from '../modules/protocols/protocol-registry.service.js';

export interface MqttMessageEvent {
  topic: string;
  payload: string;
  timestamp: string;
  timestampMs?: number;
  direction: 'INCOMING' | 'OUTGOING';
}

export class MqttGateway {
  private client: MqttClient | null = null;
  private messageHistory: MqttMessageEvent[] = [];
  private isRunning: boolean = false;
  private brokerUrl: string = 'mqtt://127.0.0.1:1883';
  private cameraSnapshots: Map<string, { buffer: Buffer; timestamp: number }> = new Map();
  private pendingAcks: Map<string, Array<{
    expectedActions?: string[];
    resolve: (value: { success: boolean; payload?: string }) => void;
    timer: NodeJS.Timeout;
  }>> = new Map();
  private heartbeatTimer: NodeJS.Timeout | null = null;
  private isScanningHeartbeat: boolean = false;
  private subscribedTopics: Set<string> = new Set();
  private recentOwnPublishes: Map<string, number> = new Map();
  private emqxSysActive: boolean = false;
  private emqxSysModeLogged: boolean = false;
  private consecutiveHeartbeatMisses: Map<string, number> = new Map();
  private meterPrevDaysKwhCache: Map<string, { dateKey: string; prevSum: number }> = new Map();
  private meterLastDbSaveMs: Map<string, number> = new Map();
  private meterDailyClosingTimer: NodeJS.Timeout | null = null;
  private lastDailyClosingDateKey: string = '';

  /**
   * Tự động nhận diện chế độ EMQX riêng ($SYS connected/disconnected hoạt động):
   * - Khi dùng EMQX riêng (không phải broker.emqx.io công cộng, hoặc đặt MQTT_USE_EMQX_SYS=true, hoặc đã nhận sự kiện $SYS):
   *   tắt hẳn vòng lặp spam ping sub/isonline định kỳ, chỉ dùng $SYS + LWT + hỏi chủ động khi user truy cập.
   * - Khi đang tạm dùng broker.emqx.io công cộng (chặn $SYS): nới nhịp quét dự phòng 60s + chống giật 2 nhịp liên tiếp.
   */
  public isPrivateEmqxSysMode(): boolean {
    const envFlag = (process.env.MQTT_USE_EMQX_SYS || '').trim().toLowerCase();
    if (envFlag === 'true' || envFlag === '1') return true;
    if (envFlag === 'false' || envFlag === '0') return false;
    if (this.emqxSysActive) return true;
    const urlLower = (this.brokerUrl || '').toLowerCase();
    return urlLower.length > 0 && !urlLower.includes('broker.emqx.io');
  }

  constructor(
    private postgresService: PostgresService,
    private blackboxService: BlackboxService,
    private hotCache: HotCacheClient,
    private onStateChangeCallback?: (hwId: string, state: any) => void,
    private protocolRegistry?: ProtocolRegistryService
  ) { }

  public setProtocolRegistry(registry: ProtocolRegistryService) {
    this.protocolRegistry = registry;
    this.syncDynamicSubscriptions();
  }

  /**
   * Tự động đăng ký thêm các topic mới trên EMQX mỗi khi Dev phát hành phiên bản Protocol Registry mới
   */
  public syncDynamicSubscriptions() {
    if (!this.client || !this.client.connected || !this.protocolRegistry) return;
    const desired = this.protocolRegistry.getSubscribeTopics();
    const toAdd = desired.filter((t) => !this.subscribedTopics.has(t));
    if (toAdd.length === 0) return;
    this.client.subscribe(toAdd, (err) => {
      if (!err) {
        toAdd.forEach((t) => this.subscribedTopics.add(t));
        console.log(`[MQTT Gateway] 📡 Hot-reload subscribe thêm ${toAdd.length} topic từ Protocol Registry:`, toAdd);
      }
    });
  }

  /**
   * Chờ xác nhận 2 chiều từ phần cứng thực tế (Loại bỏ thành công ảo)
   */
  public waitForActionAck(hardwareId: string, expectedActions?: string[], timeoutMs: number = 3500): Promise<{ success: boolean; payload?: string }> {
    return new Promise((resolve) => {
      const key = hardwareId.toLowerCase().trim();
      const timer = setTimeout(() => {
        const list = this.pendingAcks.get(key) || [];
        const filtered = list.filter(item => item.timer !== timer);
        if (filtered.length > 0) {
          this.pendingAcks.set(key, filtered);
        } else {
          this.pendingAcks.delete(key);
        }
        resolve({ success: false, payload: 'TIMEOUT' });
      }, timeoutMs);

      const item = { expectedActions, resolve, timer };
      const list = this.pendingAcks.get(key) || [];
      list.push(item);
      this.pendingAcks.set(key, list);
    });
  }

  /**
   * Giải phóng chờ ACK CHỈ KHI gói tin thực tế từ phần cứng khớp chính xác mã lệnh kỳ vọng (Strict 2-Way ACK)
   */
  public resolvePendingAck(hardwareId: string, payload: string) {
    const key = hardwareId.toLowerCase().trim();
    const list = this.pendingAcks.get(key);
    if (!list || list.length === 0) return;

    const cleanPayload = (payload || '').trim();
    const cleanLower = cleanPayload.toLowerCase();

    // Parse JSON một lần nếu payload là JSON để hỗ trợ firmware gốc WIFIRF_TT ({"cmd":1}, {"action":1}...)
    let parsedJson: Record<string, any> | null = null;
    if (cleanPayload.startsWith('{') && cleanPayload.endsWith('}')) {
      try {
        parsedJson = JSON.parse(cleanPayload);
      } catch (_) {
        parsedJson = null;
      }
    }

    const stripOkSuffix = (val: string): string => {
      let s = val.trim().toLowerCase();
      if (s.endsWith('/ok')) s = s.slice(0, -3).trim();
      else if (s.endsWith('_ok')) s = s.slice(0, -3).trim();
      if (s.includes('/action/')) {
        const afterAction = s.split('/action/').pop() || s;
        return afterAction.trim();
      }
      if (s.includes('/')) {
        const lastSeg = s.split('/').filter(Boolean).pop() || s;
        return lastSeg.trim();
      }
      return s;
    };

    const normalizedPayloadCode = stripOkSuffix(cleanLower);

    const matchesExpected = (expectedActions?: string[]): boolean => {
      if (!expectedActions || expectedActions.length === 0) return true;
      for (const rawExp of expectedActions) {
        const exp = (rawExp || '').trim();
        if (!exp) continue;
        const expLower = exp.toLowerCase();
        const normalizedExpCode = stripOkSuffix(expLower);

        // 1. Khớp tuyệt đối hoặc khớp chuẩn hậu tố /OK (ví dụ: "1", "1/OK", "usr/hw/action/1/OK", "6/OK", "13/OK")
        if (
          cleanLower === expLower ||
          cleanLower === `${expLower}/ok` ||
          (normalizedPayloadCode && normalizedPayloadCode === normalizedExpCode) ||
          cleanLower.endsWith(`/action/${normalizedExpCode}/ok`)
        ) {
          return true;
        }

        // 2. Hỗ trợ phản hồi JSON của firmware gốc (ví dụ WIFIRF_TT: {"cmd":1} / {"cmd":11,"rfId":"..."} / {"cmd":12,"rfId":12})
        if (parsedJson) {
          let expJsonCmd: string | null = null;
          if (exp.startsWith('{') && exp.endsWith('}')) {
            try {
              const ep = JSON.parse(exp);
              if (ep.cmd !== undefined) expJsonCmd = stripOkSuffix(String(ep.cmd));
            } catch (_) {}
          }
          const candidates = [parsedJson.ack, parsedJson.code, parsedJson.action, parsedJson.cmd, parsedJson.cdm, parsedJson.status]
            .filter((v) => v !== undefined && v !== null)
            .map((v) => stripOkSuffix(String(v)));
          if (
            candidates.includes(normalizedExpCode) ||
            candidates.includes(expLower) ||
            (expJsonCmd && candidates.includes(expJsonCmd))
          ) {
            return true;
          }
        }
      }
      return false;
    };

    const remaining: typeof list = [];
    for (const item of list) {
      if (matchesExpected(item.expectedActions)) {
        clearTimeout(item.timer);
        item.resolve({ success: true, payload: cleanPayload });
      } else {
        remaining.push(item);
      }
    }

    if (remaining.length > 0) {
      this.pendingAcks.set(key, remaining);
    } else {
      this.pendingAcks.delete(key);
    }
  }

  /**
   * Khởi động cơ chế giám sát trạng thái thiết bị định kỳ (60 giây / lần, chạy lượt đầu sau 8s):
   * - Nếu dùng EMQX riêng ($SYS active): KHÔNG spam sub/isonline định kỳ (chỉ kiểm tra nhóm TELEMETRY_WINDOW).
   * - Nếu đang dùng broker công cộng (broker.emqx.io): quét dự phòng nhẹ 60s/lần kèm chống giật 2 nhịp liên tiếp.
   */
  public startHeartbeatScanner(intervalMs: number = 60000) {
    if (this.heartbeatTimer) clearInterval(this.heartbeatTimer);
    console.log(`[MQTT Gateway] ⏱️ Đã kích hoạt bộ giám sát trạng thái (${intervalMs / 1000}s/lần · Chế độ ${this.isPrivateEmqxSysMode() ? 'EMQX $SYS Realtime (không spam ping)' : 'Public Broker dự phòng 2 nhịp'})`);
    setTimeout(() => {
      this.runHeartbeatScan().catch(() => { });
    }, 8000);
    this.heartbeatTimer = setInterval(async () => {
      await this.runHeartbeatScan();
    }, intervalMs);
  }

  /**
   * Lịch tự động chốt công suất cuối ngày (cmd: 4) lúc 23:59 GMT+7 cho toàn bộ Công tơ điện tử
   */
  private startMeterDailyClosingScheduler() {
    if (this.meterDailyClosingTimer) clearInterval(this.meterDailyClosingTimer);
    this.meterDailyClosingTimer = setInterval(async () => {
      try {
        const vnNow = new Date(Date.now() + 7 * 60 * 60 * 1000);
        const hh = vnNow.getUTCHours();
        const mm = vnNow.getUTCMinutes();
        const dateKey = vnNow.toISOString().slice(0, 10);
        if (hh === 23 && mm === 59 && this.lastDailyClosingDateKey !== dateKey) {
          this.lastDailyClosingDateKey = dateKey;
          await this.runDailyClosingForAllMeters(dateKey);
        }
      } catch (_) {}
    }, 30000);
  }

  private async runDailyClosingForAllMeters(dateKey: string) {
    if (!this.postgresService || typeof this.postgresService.query !== 'function') return;
    try {
      const res = await this.postgresService.query(
        `SELECT hardware_id, owner_id, current_properties FROM device_instances
         WHERE LOWER(hardware_id) LIKE 'smartmetter%' OR LOWER(hardware_id) LIKE 'smartmeter%' OR LOWER(device_type) LIKE '%công tơ%'`
      );
      for (const row of res.rows || []) {
        const hwId: string = row.hardware_id;
        const ownerId: string = row.owner_id || 'USR-330967';
        const props = row.current_properties || {};
        try {
          const ackP = this.waitForActionAck(hwId, ['4', '{"cmd":4}'], 4000);
          await this.publishAction(ownerId, hwId, '4', '{user}/{hwId}/sub/action');
          const ack = await ackP;
          if (!ack.success) {
            const fallbackDaily = Number(props.daily_kwh ?? 0);
            const fallbackTotal = Number(props.total_kwh ?? 0);
            await this.postgresService.upsertSmartMeterDailyLog(hwId, dateKey, fallbackDaily, fallbackTotal, 'AUTO_FALLBACK_OFFLINE');
            this.meterPrevDaysKwhCache.delete(hwId.toLowerCase());
          }
        } catch (_) {}
      }
      console.log(`[MQTT Gateway] 📊 Đã hoàn tất lịch chốt công suất cuối ngày (${dateKey}) cho ${res.rows?.length || 0} công tơ.`);
    } catch (e: any) {
      console.warn('[MQTT Gateway] Lỗi lịch chốt công suất cuối ngày:', e.message);
    }
  }

  private async getCachedPrevDaysKwh(hwId: string, todayKey: string): Promise<number> {
    const k = hwId.trim().toLowerCase();
    const cached = this.meterPrevDaysKwhCache.get(k);
    if (cached && cached.dateKey === todayKey) {
      return cached.prevSum;
    }
    const prevSum = await this.postgresService.getSmartMeterPreviousDaysTotalKwh(hwId, todayKey);
    this.meterPrevDaysKwhCache.set(k, { dateKey: todayKey, prevSum });
    return prevSum;
  }

  /**
   * Đánh dấu thiết bị ONLINE ngay lập tức (nhận từ EMQX $SYS connected hoặc gói uplink/LWT)
   */
  public async markDeviceOnline(hwId: string, source: string = 'SYS'): Promise<void> {
    try {
      const cleanKey = hwId.trim().toLowerCase();
      if (!cleanKey) return;
      this.consecutiveHeartbeatMisses.delete(cleanKey);
      const nowIso = new Date().toISOString();

      let wasOnline = false;
      try {
        const prevState = await this.hotCache.getDeviceState(hwId) || await this.hotCache.getDeviceState(cleanKey);
        wasOnline = Boolean(prevState?.isOnline);
      } catch (_) { }

      const nextState = { isOnline: true, lastHeartbeat: nowIso };
      await this.hotCache.setDeviceState(hwId, nextState);
      await this.hotCache.setDeviceState(cleanKey, nextState);
      await this.hotCache.setDeviceState(hwId.trim().toUpperCase(), nextState);

      if (this.postgresService && typeof this.postgresService.query === 'function') {
        const res = await this.postgresService.query(
          `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, updated_at = NOW()::text WHERE LOWER(hardware_id) = LOWER($1) RETURNING hardware_id`,
          [hwId]
        );
        if (res && res.rows && res.rows.length > 0 && !wasOnline) {
          console.log(`[MQTT Gateway] 🟢 [${hwId}] Chuyển ONLINE (${source})`);
        }
      }
      if (this.onStateChangeCallback) {
        this.onStateChangeCallback(hwId, { isOnline: true, lastHeartbeat: nowIso });
      }
    } catch (e: any) {
      console.warn(`[MQTT Gateway] Lỗi đánh dấu online [${hwId}]:`, e.message);
    }
  }

  /**
   * Đánh dấu thiết bị OFFLINE ngay lập tức (khi EMQX báo disconnected, nhận LWT "0", hoặc xác minh 2 chiều thất bại)
   */
  public async markDeviceOffline(hwId: string): Promise<void> {
    try {
      const cleanKey = hwId.trim().toLowerCase();
      if (cleanKey) {
        this.consecutiveHeartbeatMisses.delete(cleanKey);
      }
      if (this.postgresService && typeof this.postgresService.query === 'function') {
        await this.postgresService.query(
          `UPDATE device_instances SET is_online = false, updated_at = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
          [hwId]
        );
      }
      await this.hotCache.setDeviceState(hwId, { isOnline: false });
      await this.hotCache.setDeviceState(hwId.toLowerCase(), { isOnline: false });
      await this.hotCache.setDeviceState(hwId.toUpperCase(), { isOnline: false });
      if (this.onStateChangeCallback) {
        this.onStateChangeCallback(hwId, { isOnline: false });
      }
    } catch (e: any) {
      console.warn(`[MQTT Gateway] Lỗi đánh dấu offline [${hwId}]:`, e.message);
    }
  }

  /**
   * Thêm prefix kèm biến thể 32 ký tự đầu để tương thích EEPROM 32-byte của firmware OCAM gốc (OCAM/save.h)
   */
  private addPrefixVariants(set: Set<string>, rawPrefix?: string | null) {
    const clean = (rawPrefix || '').trim();
    if (!clean) return;
    set.add(clean);
    if (clean.length > 32) {
      set.add(clean.slice(0, 32));
    }
  }

  /**
   * Thực thi quét song song và kiểm tra trạng thái Online/Offline theo đúng cơ chế của firmware gốc:
   * - SmartMetter & BMS: dựa trên gói telemetry định kỳ 1s (quá 25s không có telemetry -> OFFLINE)
   * - Cửa cuốn (CodeCuaCuonBLE) & Ổ cắm (CodeOCAM): gửi sub/isonline = "1", firmware gốc trả "1" lên pub/isonline
   * - Camera & WIFIRF gốc: không có sub/isonline định kỳ -> giữ trạng thái theo kết nối/stream & sự kiện broker disconnected
   */
  public async runHeartbeatScan() {
    if (this.isScanningHeartbeat) return;
    this.isScanningHeartbeat = true;
    try {
      if (!this.postgresService || typeof this.postgresService.query !== 'function') return;
      const res = await this.postgresService.query(`SELECT hardware_id, owner_id, last_heartbeat, is_online FROM device_instances`);
      if (!res || !res.rows) return;

      const nowMs = Date.now();
      await Promise.allSettled(res.rows.map(async (row: any) => {
        const hwId: string = row.hardware_id;
        if (!hwId) return;

        const regMatch = this.protocolRegistry?.matchDevice(hwId);
        const regDev = regMatch?.device;
        const onlineMode = regDev?.pairing.onlineVerifyMode;

        const skipPingScan = onlineMode
          ? (onlineMode === 'STATUS_ONCE' || onlineMode === 'BLE_ONLY_BYPASS')
          : false;
        if (skipPingScan) return;

        let isActuallyOnline = false;
        const cacheState = await this.hotCache.getDeviceState(hwId);

        const useTelemetryWindow = onlineMode === 'TELEMETRY_WINDOW';
        const windowMs = (regDev?.pairing.offlineTimeoutSec && regDev.pairing.offlineTimeoutSec > 0)
          ? regDev.pairing.offlineTimeoutSec * 1000
          : 25000;

        // Chế độ EMQX riêng ($SYS connected/disconnected hoạt động): KHÔNG spam sub/isonline định kỳ nữa!
        // Trạng thái Online/Offline được Broker đẩy realtime qua $SYS + LWT + hỏi chủ động khi user mở app.
        if (!useTelemetryWindow && this.isPrivateEmqxSysMode()) {
          if (!this.emqxSysModeLogged) {
            this.emqxSysModeLogged = true;
            console.log('[MQTT Gateway] ⚡ Chế độ EMQX $SYS Realtime đang bật — tạm dừng spam ping sub/isonline định kỳ.');
          }
          return;
        }

        const hwKey = hwId.trim().toLowerCase();
        const wasOnline = row.is_online === true;

        if (useTelemetryWindow) {
          const lastHbRaw = cacheState?.lastHeartbeat || row.last_heartbeat;
          if (lastHbRaw) {
            const hbTime = new Date(lastHbRaw).getTime();
            if (!isNaN(hbTime) && (nowMs - hbTime) <= windowMs) {
              isActuallyOnline = true;
            }
          }
        } else {
          const prefixes = new Set<string>([
            'USR-330967',
            'amtuong',
            'austec',
          ]);
          this.addPrefixVariants(prefixes, '00000000-0000-0000-0000-000000000001');
          if (row.owner_id) this.addPrefixVariants(prefixes, String(row.owner_id));
          const cachedOwner = (cacheState?.currentProperties as any)?.ownerId;
          if (cachedOwner) this.addPrefixVariants(prefixes, String(cachedOwner));

          const hbSendTpl = regDev?.pairing.heartbeatSendTopic || '{user}/{hwId}/sub/isonline';
          const hbSendCode = (regDev?.pairing.heartbeatSendCode && regDev.pairing.heartbeatSendCode !== '-')
            ? regDev.pairing.heartbeatSendCode
            : '295';
          const hbReplyCode = (regDev?.pairing.heartbeatReplyCode && regDev.pairing.heartbeatReplyCode !== '-')
            ? regDev.pairing.heartbeatReplyCode
            : '295';

          const pingTopics = this.protocolRegistry
            ? this.protocolRegistry.renderTopicsForDevice(hbSendTpl, hwId, prefixes)
            : Array.from(prefixes).map((p) => `${p}/${hwId}/sub/isonline`);
          const expectedHbAcks = splitExpectedAckCodes(hbReplyCode, '295');

          const ackPromise = this.waitForActionAck(hwId, expectedHbAcks, 2500);
          for (const tp of pingTopics) {
            this.publishMessage(tp, hbSendCode).catch(() => { });
          }
          const ack = await ackPromise;
          if (ack.success) {
            this.consecutiveHeartbeatMisses.delete(hwKey);
            isActuallyOnline = true;
          } else if (wasOnline) {
            // Chống nhảy Online <-> Offline chập chờn (Hysteresis): yêu cầu trượt 2 nhịp liên tiếp mới hạ OFFLINE
            const misses = (this.consecutiveHeartbeatMisses.get(hwKey) || 0) + 1;
            this.consecutiveHeartbeatMisses.set(hwKey, misses);
            if (misses < 2) {
              console.log(`[MQTT Gateway] ⚠️ [${hwId}] Rớt nhịp ping đầu tiên (${misses}/2) — tạm giữ ONLINE tránh nhảy trạng thái giả`);
              return;
            }
            isActuallyOnline = false;
          } else {
            isActuallyOnline = false;
          }
        }

        if (wasOnline !== isActuallyOnline) {
          console.log(`[MQTT Gateway] 🔄 Cập nhật trạng thái định kỳ [${hwId}]: ${isActuallyOnline ? 'ONLINE' : 'OFFLINE'}`);
          await this.postgresService.query(
            `UPDATE device_instances SET is_online = $1, ${isActuallyOnline ? 'last_heartbeat = NOW()::text,' : ''} updated_at = NOW()::text WHERE LOWER(hardware_id) = LOWER($2)`,
            [isActuallyOnline, hwId]
          );
          const nextState = { isOnline: isActuallyOnline, ...(isActuallyOnline ? { lastHeartbeat: new Date().toISOString() } : {}) };
          await this.hotCache.setDeviceState(hwId, nextState);
          await this.hotCache.setDeviceState(hwId.toLowerCase(), nextState);
          await this.hotCache.setDeviceState(hwId.toUpperCase(), nextState);
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { isOnline: isActuallyOnline });
          }
        }
      }));
    } catch (e: any) {
      console.warn(`[MQTT Gateway] Lỗi khi quét trạng thái thiết bị định kỳ:`, e.message);
    } finally {
      this.isScanningHeartbeat = false;
    }
  }

  public start(port: number = 1883): Promise<boolean> {
    const isCloudEnv = !!(process.env.RENDER || process.env.NODE_ENV === 'production');
    this.brokerUrl = (process.env.MQTT_BROKER_URL || '').trim() || (isCloudEnv ? 'mqtt://broker.emqx.io:1883' : `mqtt://127.0.0.1:${port}`);
    const mqttUsername = (process.env.MQTT_USERNAME || '').trim() || undefined;
    const mqttPassword = (process.env.MQTT_PASSWORD || '').trim() || undefined;
    const isTls = this.brokerUrl.toLowerCase().startsWith('mqtts://') || this.brokerUrl.toLowerCase().startsWith('wss://');

    return new Promise((resolve) => {
      console.log(`[MQTT Gateway] 🔌 Đang kết nối tới MQTT Broker tại ${this.brokerUrl}${mqttUsername ? ' (có xác thực user/pass)' : ''}...`);

      this.client = mqtt.connect(this.brokerUrl, {
        clientId: `austec_backend_${Date.now()}`,
        reconnectPeriod: 3000,
        connectTimeout: 5000,
        ...(mqttUsername ? { username: mqttUsername } : {}),
        ...(mqttPassword ? { password: mqttPassword } : {}),
        ...(isTls
          ? { rejectUnauthorized: process.env.MQTT_TLS_REJECT_UNAUTHORIZED !== 'false' }
          : {}),
      });

      this.client.on('connect', () => {
        this.isRunning = true;
        console.log(`[MQTT Gateway] 🚀 Đã kết nối thành công tới EMQX MQTT Broker (Port 1883)!`);

        // Đăng ký nhận tự động toàn bộ topic từ Protocol Registry + các kênh chuẩn Austec
        const initialTopics = this.protocolRegistry
          ? this.protocolRegistry.getSubscribeTopics()
          : [
              'USR-330967/#',
              'amtuong/#',
              'austec/#',
              '+/+/pub/#',
              '+/+/onboard',
              'devices/+/camera/#',
              'devices/+/status',
              'esp32/+/status',
              'esp32/+/photo',
              '$SYS/brokers/+/clients/+/connected',
              '$SYS/brokers/+/clients/+/disconnected',
            ];
        this.subscribedTopics.clear();
        this.client?.subscribe(initialTopics, (err) => {
          if (!err) {
            initialTopics.forEach((t) => this.subscribedTopics.add(t));
            console.log(`[MQTT Gateway] 📡 Đã kích hoạt lắng nghe ${initialTopics.length} Topic Austec trên EMQX!`);
          }
        });
        this.startHeartbeatScanner(60000);
        this.startMeterDailyClosingScheduler();
        resolve(true);
      });

      this.client.on('message', async (topic: string, message: Buffer) => {
        await this.handleIncomingMessage(topic, message);
      });

      let lastErrorLogTime = 0;
      this.client.on('error', (err) => {
        const now = Date.now();
        if (now - lastErrorLogTime > 10000) {
          console.warn(`[MQTT Gateway] ⚠️ Cảnh báo kết nối EMQX: ${err.message}`);
          lastErrorLogTime = now;
        }
      });
    });
  }

  private async handleIncomingMessage(topic: string, message: Buffer) {
    // Chặn vòng lặp echo: nếu gói đến trên topic /sub/ trùng khớp gói Backend vừa publish trong 4s gần nhất thì bỏ qua
    if (topic.includes('/sub/')) {
      const rawStr = message.toString();
      const ownTs = this.recentOwnPublishes.get(`${topic}\0${rawStr}`);
      if (ownTs && Date.now() - ownTs < 4000) {
        return;
      }
    }

    // Bắt sự kiện Broker báo thiết bị kết nối / ngắt kết nối TCP/Keep-Alive ($SYS/brokers/+/clients/{clientId}/connected|disconnected)
    if (topic.startsWith('$SYS')) {
      this.emqxSysActive = true;
      if (topic.includes('/clients/') && topic.endsWith('/connected')) {
        const parts = topic.split('/');
        const clientId = parts[parts.length - 2];
        if (clientId && !clientId.startsWith('austec_backend') && !clientId.startsWith('austec_admin')) {
          console.log(`[MQTT Gateway] 🟢 Broker báo thiết bị kết nối [${clientId}] -> Đánh dấu ONLINE`);
          await this.markDeviceOnline(clientId, 'EMQX_SYS_CONNECTED');
        }
      } else if (topic.includes('/clients/') && topic.endsWith('/disconnected')) {
        const parts = topic.split('/');
        const clientId = parts[parts.length - 2];
        if (clientId && !clientId.startsWith('austec_backend') && !clientId.startsWith('austec_admin')) {
          console.log(`[MQTT Gateway] 🔌 Broker báo thiết bị ngắt kết nối [${clientId}] -> Đánh dấu OFFLINE`);
          await this.markDeviceOffline(clientId);
        }
      }
      return;
    }

    // A. XỬ LÝ KHUNG HÌNH CAMERA (JPEG BINARY BUFFER từ espcam.pdf và platform)
    if (topic.includes('/camera/photo') || (topic.startsWith('esp32/') && topic.endsWith('/photo'))) {
      const parts = topic.split('/');
      // topic: devices/{hwId}/camera/photo HOẶC esp32/{device_name}/photo
      const hwId = parts.length >= 2 ? parts[1] : 'CAM_UNKNOWN';
      this.cameraSnapshots.set(hwId, { buffer: message, timestamp: Date.now() });
      this.cameraSnapshots.set(hwId.toLowerCase(), { buffer: message, timestamp: Date.now() });
      this.cameraSnapshots.set(hwId.toUpperCase(), { buffer: message, timestamp: Date.now() });
      this.recordMessage(topic, `[JPEG Photo: ${message.length} bytes]`, 'INCOMING');
      console.log(`[MQTT Gateway] 📸 [${hwId}] Nhận khung hình Camera JPEG: ${message.length} bytes`);

      const camPhotoState = {
        isOnline: true,
        currentProperties: { hasStream: true, lastPhotoAt: new Date().toISOString(), photoSize: message.length },
        lastHeartbeat: new Date().toISOString(),
      };
      await this.hotCache.setDeviceState(hwId, camPhotoState);
      await this.hotCache.setDeviceState(hwId.toLowerCase(), camPhotoState);
      await this.hotCache.setDeviceState(hwId.toUpperCase(), camPhotoState);

      try {
        await this.postgresService?.query(
          `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
          [hwId]
        );
      } catch (_) { }

      if (this.onStateChangeCallback) {
        this.onStateChangeCallback(hwId, { cameraFrame: true, size: message.length });
      }
      this.resolvePendingAck(hwId, 'CAMERA_FRAME');
      return;
    }

    // Bỏ qua các topic downlink (Backend -> Thiết bị) theo cả chuẩn Austec lẫn topic tùy chỉnh trong Protocol Registry
    // Tránh tự nhận lại gói lệnh của chính mình làm phản hồi ONLINE/ACK giả
    const isDownlinkTopic = this.protocolRegistry
      ? this.protocolRegistry.isDownlinkTopic(topic)
      : (
          topic.includes('/sub/') ||
          topic.endsWith('/command') ||
          topic.endsWith('/cmd') ||
          topic.endsWith('/set')
        );
    if (isDownlinkTopic) {
      return;
    }

    const payload = message.length > 2048 ? message.subarray(0, 2048).toString('utf-8') : message.toString('utf-8');
    const shortPayload = payload.length > 80 ? payload.slice(0, 80) + '...' : payload;
    this.recordMessage(topic, shortPayload, 'INCOMING');

    const cleanPayload = payload.trim();

    // B.1. XỬ LÝ GÓI TIN XÁC NHẬN LỆNH CHUẨN (2-WAY ACK): austec/{hwId}/ack, austec/{hwId}/status, devices/{hwId}/camera/ack
    if (
      (topic.startsWith('austec/') && (topic.endsWith('/ack') || topic.endsWith('/status'))) ||
      (topic.startsWith('devices/') && topic.endsWith('/camera/ack'))
    ) {
      const parts = topic.split('/');
      const hwId = parts[1];
      if (hwId) {
        console.log(`[MQTT Gateway] ✅ [${hwId}] Nhận ACK phần cứng trên [${topic}]: ${cleanPayload}`);
        const ackOnlineState = { isOnline: true, lastHeartbeat: new Date().toISOString() };
        await this.hotCache.setDeviceState(hwId, ackOnlineState);
        await this.hotCache.setDeviceState(hwId.toLowerCase(), ackOnlineState);
        await this.hotCache.setDeviceState(hwId.toUpperCase(), ackOnlineState);
        try {
          await this.postgresService?.query(
            `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
            [hwId]
          );
        } catch (_) { }
        this.resolvePendingAck(hwId, cleanPayload);
        return;
      }
    }

    // B. XỬ LÝ TRẠNG THÁI ONLINE CỦA CAMERA: devices/{hwId}/status HOẶC esp32/{hwId}/status (espcam.pdf)
    if ((topic.startsWith('devices/') && topic.endsWith('/status')) || (topic.startsWith('esp32/') && topic.endsWith('/status'))) {
      const parts = topic.split('/');
      const hwId = parts[1];
      if (!hwId || hwId === 'status') return;

      const camReg = this.protocolRegistry?.matchDevice(hwId);
      const isAustecCam =
        Boolean(camReg?.matched && camReg.device.category === 'camera') ||
        hwId.toUpperCase().startsWith('CAM');
      if (!isAustecCam) return;
      console.log(`[MQTT Gateway] 📷 Camera [${hwId}] thông báo ONLINE! Payload: ${shortPayload}`);

      const camOnlineState = {
        isOnline: true,
        currentProperties: { hasStream: true, streamResolution: 'VGA 640x480' },
        lastHeartbeat: new Date().toISOString(),
      };
      await this.hotCache.setDeviceState(hwId, camOnlineState);
      await this.hotCache.setDeviceState(hwId.toLowerCase(), camOnlineState);
      await this.hotCache.setDeviceState(hwId.toUpperCase(), camOnlineState);

      try {
        await this.postgresService?.query(
          `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
          [hwId]
        );
      } catch (_) { }

      if (this.onStateChangeCallback) {
        this.onStateChangeCallback(hwId, { isOnline: true });
      }
      this.resolvePendingAck(hwId, 'CAMERA_ONLINE');
      return;
    }

    // B.2. XỬ LÝ DỮ LIỆU CÔNG TƠ ĐIỆN TỬ & PIN LƯU TRỮ BMS: austec/{hwId}/telemetry, austec/{hwId}/alarm, austec/{hwId}/daily_report
    if (topic.startsWith('austec/') && (topic.endsWith('/telemetry') || topic.endsWith('/alarm') || topic.endsWith('/daily_report'))) {
      const parts = topic.split('/');
      const hwId = parts[1];
      const sub = parts[2];
      try {
        const json = JSON.parse(payload);
        if (sub === 'telemetry') {
          // B.2.1. Phân loại xử lý BMS theo Protocol Registry hoặc tiền tố BMS
          const telReg = this.protocolRegistry?.matchDevice(hwId);
          const isBmsTel =
            telReg?.device.modelCode === 'SMART_BMS_PRO' ||
            hwId.toUpperCase().includes('BMS');
          if (isBmsTel) {
            console.log(`[MQTT Gateway] 🔋 [${hwId}] Nhận Telemetry BMS: V=${json.v_pack}V, I=${json.i_pack}A, SOC=${json.soc}%, Status=${json.status}`);
            const bmsState = {
              isOnline: true,
              currentProperties: {
                batteryVoltage: json.v_pack ?? 0,
                packVoltage: json.v_pack ?? 0,
                packCurrent: json.i_pack ?? 0,
                currentPowerKw: json.p_kw ?? 0,
                batteryPercent: json.soc ?? 0,
                socPercent: json.soc ?? 0,
                bmsStatus: json.status ?? 'BMS Wakeup',
                isDischarging: (json.i_pack ?? 0) < -0.3,
                isCharging: (json.i_pack ?? 0) > 0.3,
                mosTemp: json.t_mos ?? 0,
                ntcTemps: json.t_ntc ?? [],
                cellVoltages: json.cells ?? [],
                cfg: json.cfg ?? {},
              },
              lastHeartbeat: new Date().toISOString(),
            };
            await this.hotCache.setDeviceState(hwId, bmsState);
            await this.hotCache.setDeviceState(hwId.toLowerCase(), bmsState);
            await this.hotCache.setDeviceState(hwId.toUpperCase(), bmsState);
            try {
              await this.postgresService?.query(
                `UPDATE device_instances 
                 SET is_online = true, 
                     current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                     last_heartbeat = NOW()::text 
                 WHERE LOWER(hardware_id) = LOWER($2)`,
                [JSON.stringify(bmsState.currentProperties), hwId]
              );
            } catch (_) { }
            if (this.onStateChangeCallback) {
              this.onStateChangeCallback(hwId, { ...bmsState.currentProperties, isOnline: true, lastHeartbeat: bmsState.lastHeartbeat });
            }
            return;
          }

          console.log(`[MQTT Gateway] ⚡ [${hwId}] Nhận dữ liệu Telemetry Công tơ: U=${json.voltage}V, I=${json.current}A, P=${json.power}W, Total=${json.total_kwh}kWh, Relay=${json.relay_status}`);
          const isRelayOn = json.relay_status === 'ON';
          const meterState = {
            isOnline: true,
            currentProperties: {
              voltage: json.voltage,
              current: json.current,
              power: json.power,
              total_kwh: json.total_kwh,
              daily_kwh: json.daily_kwh,
              relay_status: json.relay_status || 'ON',
              is_meter_on: isRelayOn,
              p_warn_cfg: json.p_warn_cfg,
              i_warn_cfg: json.i_warn_cfg,
              cf_pulses: json.cf_pulses,
            },
            lastHeartbeat: new Date().toISOString(),
          };
          await this.hotCache.setDeviceState(hwId, meterState);
          await this.hotCache.setDeviceState(hwId.toLowerCase(), meterState);
          await this.hotCache.setDeviceState(hwId.toUpperCase(), meterState);
          try {
            await this.postgresService?.query(
              `UPDATE device_instances 
               SET is_online = true, 
                   current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()::text 
               WHERE LOWER(hardware_id) = LOWER($2)`,
              [JSON.stringify(meterState.currentProperties), hwId]
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { ...meterState.currentProperties, isOnline: true, lastHeartbeat: meterState.lastHeartbeat });
          }
          return;
        } else if (sub === 'daily_report') {
          console.log(`[MQTT Gateway] 📊 [${hwId}] Nhận báo cáo chốt số cuối ngày (Mã 20): daily=${json.daily_kwh}kWh, total=${json.total_kwh}kWh`);
          const reportProps = {
            daily_kwh: json.daily_kwh,
            total_kwh: json.total_kwh,
            last_daily_closing_at: new Date().toISOString(),
          };
          await this.hotCache.setDeviceState(hwId, {
            isOnline: true,
            currentProperties: reportProps,
            lastHeartbeat: new Date().toISOString(),
          });
          try {
            await this.postgresService?.query(
              `UPDATE device_instances
               SET is_online = true,
                   current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()::text
               WHERE LOWER(hardware_id) = LOWER($2)`,
              [JSON.stringify(reportProps), hwId]
            );
          } catch (_) { }
          this.resolvePendingAck(hwId, '20');
          return;
        } else if (sub === 'alarm') {
          console.warn(`[MQTT Gateway] 🚨 [${hwId}] CẢNH BÁO CÔNG TƠ ĐIỆN TỬ: ${json.message}`);
          const alarmState = {
            currentProperties: {
              alarm: json.message,
              relay_status: 'OFF',
              is_meter_on: false,
              alarmAt: new Date().toISOString(),
            },
            lastHeartbeat: new Date().toISOString(),
          };
          await this.hotCache.setDeviceState(hwId, alarmState);
          try {
            await this.postgresService?.query(
              `UPDATE device_instances 
               SET current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                   last_heartbeat = NOW()::text 
               WHERE LOWER(hardware_id) = LOWER($2)`,
              [JSON.stringify(alarmState.currentProperties), hwId]
            );
          } catch (_) { }

          // TH2: Phát thông báo cảnh báo nguy hiểm khẩn cấp tới chủ sở hữu thiết bị
          try {
            const devOwnerRes = await this.postgresService?.query(
              `SELECT owner_id, custom_name FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
              [hwId]
            );
            if (devOwnerRes?.rows?.length > 0 && devOwnerRes.rows[0].owner_id) {
              const ownerId = devOwnerRes.rows[0].owner_id;
              const devName = devOwnerRes.rows[0].custom_name || hwId;
              await this.postgresService?.query(
                `INSERT INTO notifications (title, message, category, channel, target, target_role, target_user_id, status, type, is_read, created_at)
                 VALUES ($1, $2, 'SECURITY_ALERT', 'APP_PUSH', $3, 'CUSTOMER', $4, 'SENT', 'ALERT_DANGER', false, NOW()::text)`,
                [
                  `🚨 CẢNH BÁO NGUY HIỂM: ${devName}`,
                  `Phát hiện sự cố an toàn: ${json.message || 'Cảnh báo rơ-le / sự cố quá tải'} trên thiết bị ${devName} (${hwId}).`,
                  `Thiết bị ${devName}`,
                  ownerId,
                ]
              );
            }
          } catch (notifErr: any) {
            console.warn('[MQTT Gateway] Lỗi lưu thông báo cảnh báo an toàn:', notifErr?.message || notifErr);
          }

          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { ...alarmState.currentProperties, isOnline: true, lastHeartbeat: alarmState.lastHeartbeat });
          }
          this.resolvePendingAck(hwId, payload);
          return;
        }
      } catch (err: any) {
        console.warn(`[MQTT Gateway] Lỗi phân tích gói tin công tơ [${topic}]: ${err.message}`);
      }
    }

    // C. XỬ LÝ TRẠNG THÁI CỦA Ổ CẮM / RƠ-LE: {deviceName}/status & {deviceName}/response
    const slashCount = (topic.match(/\//g) || []).length;
    if (slashCount === 1) {
      const [hwId, subAction] = topic.split('/');

      // Xử lý nếu khớp nhóm Ổ cắm/Công tắc trong Protocol Registry hoặc tiền tố OCAM
      const regSock = this.protocolRegistry?.matchDevice(hwId);
      const isSocketLegacy = regSock ? (regSock.matched && regSock.device.category === 'lightSwitch') : hwId.startsWith('OCAM');
      if (isSocketLegacy) {
        // 1. Ổ cắm báo Online: {deviceName}/status
        if (subAction === 'status') {
          console.log(`[MQTT Gateway] 🔌 Ổ cắm [${hwId}] thông báo ONLINE! Payload: ${payload}`);
          await this.hotCache.setDeviceState(hwId, {
            isOnline: true,
            currentProperties: { is_relay_on: false, relay_state: 'OFF' },
            lastHeartbeat: new Date().toISOString(),
          });
          try {
            await this.postgresService.query('UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { isOnline: true });
          }
          this.resolvePendingAck(hwId, payload);
          return;
        }

        // 2. Ổ cắm phản hồi kết quả rơ-le: {deviceName}/response
        if (subAction === 'response') {
          const canon = this.protocolRegistry?.resolveCanonicalActionFromUplink(hwId, cleanPayload);
          const isRelayOn = canon ? canon === 'TURN_ON' : (payload.trim() === '3' || payload.trim() === '13');
          console.log(`[MQTT Gateway] ⚡ [${hwId}] Ổ cắm phản hồi trạng thái Rơ-le: ${isRelayOn ? 'BẬT (3)' : 'TẮT (4)'}`);
          await this.hotCache.setDeviceState(hwId, {
            isOnline: true,
            currentProperties: { is_relay_on: isRelayOn, relay_state: isRelayOn ? 'ON' : 'OFF' },
            lastHeartbeat: new Date().toISOString(),
          });
          await this.postgresService.logBlackbox({
            hardwareId: hwId,
            actorId: '00000000-0000-0000-0000-000000000001',
            actorRole: 'CUSTOMER',
            actorName: 'Ổ cắm thông minh',
            actionType: isRelayOn ? 'RELAY_TURNED_ON' : 'RELAY_TURNED_OFF',
            payloadSent: { action: payload, isRelayOn },
            ackStatus: 'SUCCESS',
            latencyMs: 25,
          });
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { isOnline: true, is_relay_on: isRelayOn, relay_state: isRelayOn ? 'ON' : 'OFF', lastHeartbeat: new Date().toISOString() });
          }
          this.resolvePendingAck(hwId, payload);
          return;
        }
      }
    }

    // D. XỬ LÝ CỬA CUỐN AUSTEC (CodeCuaCuonBLE chuẩn)
    const parts = topic.split('/');
    if (parts.length >= 2) {
      const user = parts[0];
      const hwId = parts[1];
      const subType = parts[2];

      // 1. Gói tin ONBOARDING từ chip ESP32 (áp dụng chung cho MỌI loại thiết bị Austec):
      //    - Trường hợp 1 (chuẩn): {user}/{hwId}/onboard (payload "1" hoặc bất kỳ)
      //    - Trường hợp 2 (mạch đăng ký thẳng qua sub/action & không gửi "1"): {user}/{hwId}/sub/action (VD: USR-192473/WIFIRF_ECO.../sub/action)
      const upperUser = (user || '').toUpperCase();
      const isAustecUserPrefix =
        upperUser.startsWith('USR-') ||
        upperUser.startsWith('STAFF-') ||
        upperUser.startsWith('ADMIN-') ||
        upperUser === 'AMTUONG' ||
        upperUser === 'AUSTEC' ||
        /^[0-9A-F-]{32,36}$/i.test(user || '');
      const isKnownAustecDevice = Boolean(this.protocolRegistry?.matchDevice(hwId)?.matched);

      const isSubActionOnboard =
        subType === 'sub' &&
        parts[3] === 'action' &&
        cleanPayload !== '1' &&
        (isAustecUserPrefix || isKnownAustecDevice);

      if (subType === 'onboard' || topic.endsWith('/onboard') || isSubActionOnboard) {
        const learnedControlTopic = isSubActionOnboard ? topic : `${user}/${hwId}/sub/action`;
        console.log(
          `[MQTT Gateway] 🚀 Thiết bị [${hwId}] thông báo ONBOARD thành công (${isSubActionOnboard ? 'sub/action không gửi 1' : 'onboard'})! Chủ sở hữu: ${user}, controlTopic="${learnedControlTopic}", payload="${cleanPayload}"`
        );
        const onboardProps: Record<string, any> = {
          open_state: 'CLOSED',
          ownerId: user,
          learnedControlTopic,
        };

        // Nếu mạch Công tơ điện tử gửi kèm cấu hình mặc định lúc ghép nối lần đầu (cmd: 9):
        // lưu đồng thời 4 thông số đang dùng (max/min_voltage, max_current, max_power) VÀ 4 biến cố định mặc định (default_*) để Reset về sau!
        if (cleanPayload.startsWith('{') && cleanPayload.endsWith('}')) {
          try {
            const parsedOnboard = JSON.parse(cleanPayload);
            const hasMeterCfg =
              parsedOnboard &&
              (Number(parsedOnboard.cmd ?? parsedOnboard.cdm) === 9 ||
                parsedOnboard.max_voltage !== undefined ||
                parsedOnboard.min_voltage !== undefined ||
                parsedOnboard.max_current !== undefined ||
                parsedOnboard.max_power !== undefined);
            if (hasMeterCfg) {
              if (parsedOnboard.max_voltage !== undefined) {
                const vMax = Number(parsedOnboard.max_voltage);
                if (Number.isFinite(vMax)) {
                  onboardProps.max_voltage = vMax;
                  onboardProps.default_max_voltage = vMax;
                }
              }
              if (parsedOnboard.min_voltage !== undefined) {
                const vMin = Number(parsedOnboard.min_voltage);
                if (Number.isFinite(vMin)) {
                  onboardProps.min_voltage = vMin;
                  onboardProps.default_min_voltage = vMin;
                }
              }
              if (parsedOnboard.max_current !== undefined) {
                const cMax = Number(parsedOnboard.max_current);
                if (Number.isFinite(cMax)) {
                  onboardProps.max_current = cMax;
                  onboardProps.default_max_current = cMax;
                }
              }
              if (parsedOnboard.max_power !== undefined) {
                const pMax = Number(parsedOnboard.max_power);
                if (Number.isFinite(pMax)) {
                  onboardProps.max_power = pMax;
                  onboardProps.default_max_power = pMax;
                }
              }
              onboardProps.is_meter_on = true;
              onboardProps.relay_status = 'ON';
              console.log(
                `[MQTT Gateway] ⚡ [${hwId}] Đã lưu 4 ngưỡng mặc định onboard (cmd 9): V=${onboardProps.min_voltage}-${onboardProps.max_voltage}V, I=${onboardProps.max_current}A, P=${onboardProps.max_power}W`
              );
            }
          } catch (_) { }
        }

        const stateObj = {
          isOnline: true,
          currentProperties: onboardProps,
          lastHeartbeat: new Date().toISOString(),
        };
        await this.hotCache.setDeviceState(hwId, stateObj);
        await this.hotCache.setDeviceState(hwId.toLowerCase(), stateObj);
        await this.hotCache.setDeviceState(hwId.toUpperCase(), stateObj);
        try {
          await this.postgresService.query(
            `UPDATE device_instances
             SET is_online = true,
                 current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
                 last_heartbeat = NOW()::text
             WHERE LOWER(hardware_id) = LOWER($2)`,
            [JSON.stringify(onboardProps), hwId]
          );
        } catch (_) { }
        if (this.onStateChangeCallback) {
          this.onStateChangeCallback(hwId, { ...onboardProps, isOnline: true, paired: true, learnedControlTopic });
        }
        this.resolvePendingAck(hwId, cleanPayload || '1');
        return;
      }

      // 2. Gói tin Phản Hồi Trạng Thái Trực Tuyến (hoặc LWT "0" khi mất kết nối): {user}/{hwId}/pub/isonline
      if (subType === 'pub' && parts[3] === 'isonline') {
        const pLower = cleanPayload.toLowerCase();
        if (pLower === '0' || pLower === 'offline' || pLower === 'false') {
          console.log(`[MQTT Gateway] 🔌 [${hwId}] Nhận LWT / Báo OFFLINE trên pub/isonline: ${cleanPayload}`);
          await this.markDeviceOffline(hwId);
          return;
        }
        console.log(`[MQTT Gateway] 🚪 [${hwId}] Phản hồi IS_ONLINE: ${payload}`);
        this.consecutiveHeartbeatMisses.delete(hwId.trim().toLowerCase());
        const stateObj = {
          isOnline: true,
          currentProperties: { isOnline: true, ownerId: user },
          lastHeartbeat: new Date().toISOString(),
        };
        await this.hotCache.setDeviceState(hwId, stateObj);
        await this.hotCache.setDeviceState(hwId.toLowerCase(), stateObj);
        await this.hotCache.setDeviceState(hwId.toUpperCase(), stateObj);
        try {
          await this.postgresService.query('UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
        } catch (_) { }
        if (this.onStateChangeCallback) {
          this.onStateChangeCallback(hwId, { isOnline: true, paired: true });
        }
        this.resolvePendingAck(hwId, payload);
      }

      // 2.1. Gói tin Trạng thái phản hồi từ firmware gốc WIFIRF_TT: {user}/{hwId}/pub/status
      if (subType === 'pub' && parts[3] === 'status') {
        console.log(`[MQTT Gateway] 🚪 [${hwId}] Phản hồi STATUS: ${cleanPayload}`);
        const nowIso = new Date().toISOString();
        const statusState = {
          isOnline: true,
          currentProperties: { isOnline: true, ownerId: user },
          lastHeartbeat: nowIso,
        };
        await this.hotCache.setDeviceState(hwId, statusState);
        await this.hotCache.setDeviceState(hwId.toLowerCase(), statusState);
        await this.hotCache.setDeviceState(hwId.toUpperCase(), statusState);
        try {
          await this.postgresService.query(
            'UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)',
            [hwId]
          );
        } catch (_) { }
        if (this.onStateChangeCallback) {
          this.onStateChangeCallback(hwId, { isOnline: true, lastHeartbeat: nowIso });
        }
        this.resolvePendingAck(hwId, cleanPayload);
      }

      // 3. Gói tin Phản Hồi Điều Khiển / Cảm Biến Hành Trình: {user}/{hwId}/pub/action (Quy chuẩn chung cho MỌI thiết bị)
      if (subType === 'pub' && parts[3] === 'action') {
        const regAct = this.protocolRegistry?.matchDevice(hwId);
        const hwLowAct = hwId.toLowerCase();
        const isSocket = regAct
          ? regAct.device.category === 'lightSwitch'
          : (hwLowAct.startsWith('ocam') || hwLowAct.includes('socket') || hwLowAct.startsWith('smartsw'));
        const isCameraAct = regAct
          ? regAct.device.category === 'camera'
          : (!isSocket && (hwLowAct.startsWith('cam') || hwLowAct.includes('camera') || hwLowAct.includes('ov2640')));
        const isEnergyAct = regAct
          ? regAct.device.category === 'energyManage'
          : (hwLowAct.includes('smartmetter') || hwLowAct.includes('smartmeter') || hwLowAct.includes('bms') || hwLowAct.includes('ups'));
        const canonAction = this.protocolRegistry?.resolveCanonicalActionFromUplink(hwId, cleanPayload);

        // Hỗ trợ cả plain text ("1","13","14"...), hậu tố "/OK" và JSON ({"cmd": mã, ...})
        let actionVal = cleanPayload.trim();
        let parsedActionJson: Record<string, any> | null = null;
        if (cleanPayload.startsWith('{') && cleanPayload.endsWith('}')) {
          try {
            const parsed = JSON.parse(cleanPayload);
            parsedActionJson = parsed;
            if (parsed.cmd !== undefined && parsed.cmd !== null) {
              actionVal = String(parsed.cmd).trim();
            } else if (parsed.cdm !== undefined && parsed.cdm !== null) {
              actionVal = String(parsed.cdm).trim();
            } else if (parsed.action !== undefined && parsed.action !== null) {
              actionVal = String(parsed.action).trim();
            }
          } catch (_) { }
        }
        if (actionVal.toUpperCase().endsWith('/OK')) {
          actionVal = actionVal.slice(0, -3).trim();
        }
        if (actionVal.includes('/')) {
          actionVal = actionVal.split('/').filter(Boolean).pop() || actionVal;
        }

        if (isSocket) {
          const isRelayOn =
            canonAction === 'TURN_ON' ||
            (canonAction !== 'TURN_OFF' && canonAction !== 'STOP' && (actionVal === '13' || actionVal === '1'));
          console.log(`[MQTT Gateway] ⚡ [${hwId}] Ổ cắm phản hồi Rơ-le: Action = ${cleanPayload} (${canonAction || 'raw'}) -> ${isRelayOn ? 'BẬT (ON)' : 'TẮT (OFF)'}`);
          const socketState = {
            isOnline: true,
            currentProperties: { is_relay_on: isRelayOn, relay_state: isRelayOn ? 'ON' : 'OFF', lastAction: actionVal, ownerId: user },
            lastHeartbeat: new Date().toISOString(),
          };
          await this.hotCache.setDeviceState(hwId, socketState);
          await this.hotCache.setDeviceState(hwId.toLowerCase(), socketState);
          await this.hotCache.setDeviceState(hwId.toUpperCase(), socketState);
          try {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('is_relay_on', $2::boolean, 'relay_state', $3) WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId, isRelayOn, isRelayOn ? 'ON' : 'OFF']
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { isOnline: true, is_relay_on: isRelayOn, relay_state: isRelayOn ? 'ON' : 'OFF', lastHeartbeat: new Date().toISOString() });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        if (isCameraAct) {
          const isStreaming = canonAction === 'STREAM_START' || actionVal === '13';
          const isPlaybackStart = canonAction === 'PLAYBACK_START' || actionVal === '15';
          const isPlaybackStop = canonAction === 'PLAYBACK_STOP' || actionVal === '16';
          const ackFlashLed =
            parsedActionJson?.flash_led !== undefined
              ? (Number(parsedActionJson.flash_led) === 1 ? 1 : 0)
              : (actionVal === '14' || canonAction === 'STREAM_STOP' ? 0 : undefined);
          console.log(`[MQTT Gateway] 📷 [${hwId}] Camera phản hồi trên pub/action: ${cleanPayload}`);
          const existingCamCache = await this.hotCache.getDeviceState(hwId);
          const patchProps: Record<string, any> = {
            isOnline: true,
            ownerId: user,
            lastAction: actionVal,
            ...(canonAction === 'STREAM_START' || canonAction === 'STREAM_STOP' || actionVal === '13' || actionVal === '14'
              ? { is_streaming: isStreaming }
              : {}),
            ...(ackFlashLed !== undefined ? { flash_led: ackFlashLed } : {}),
            ...(isPlaybackStart
              ? {
                  is_playback: true,
                  ...(parsedActionJson?.date !== undefined ? { playback_date: String(parsedActionJson.date) } : {}),
                  ...(parsedActionJson?.anchor !== undefined ? { playback_anchor: String(parsedActionJson.anchor) } : {}),
                  ...(Array.isArray(parsedActionJson?.files) ? { playback_files: parsedActionJson.files } : {}),
                }
              : {}),
            ...(isPlaybackStop ? { is_playback: false } : {}),
          };
          const camProps: Record<string, any> = {
            ...(existingCamCache?.currentProperties || {}),
            ...patchProps,
          };
          const camStateObj = { isOnline: true, currentProperties: camProps, lastHeartbeat: new Date().toISOString() };
          await this.hotCache.setDeviceState(hwId, camStateObj);
          await this.hotCache.setDeviceState(hwId.toLowerCase(), camStateObj);
          await this.hotCache.setDeviceState(hwId.toUpperCase(), camStateObj);
          try {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, current_properties = COALESCE(current_properties, '{}'::jsonb) || $2::jsonb WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId, JSON.stringify(patchProps)]
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { ...patchProps, isOnline: true, lastHeartbeat: new Date().toISOString() });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        if (isEnergyAct) {
          const isBmsAct = regAct?.device.modelCode === 'SMART_BMS_PRO' || hwLowAct.includes('bms');
          if (!isBmsAct) {
            const cmdNum = Number(parsedActionJson?.cmd ?? parsedActionJson?.cdm ?? actionVal);
            const nowIso = new Date().toISOString();
            const existingCache = await this.hotCache.getDeviceState(hwId);
            let existingProps: Record<string, any> = { ...(existingCache?.currentProperties || {}) };

            // Nạp thông số từ DB khi cần (VD: Reset về 4 biến mặc định hoặc đối chiếu ngưỡng lỗi cmd 5)
            if ((cmdNum === 3 || cmdNum === 5 || cmdNum === 9) && this.postgresService) {
              try {
                const dbRes = await this.postgresService.query(
                  `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
                  [hwId]
                );
                if (dbRes?.rows?.[0]?.current_properties) {
                  existingProps = { ...dbRes.rows[0].current_properties, ...existingProps };
                }
              } catch (_) { }
            }

            const meterPatch: Record<string, any> = {
              lastAction: String(Number.isFinite(cmdNum) ? cmdNum : actionVal),
              ownerId: user,
            };
            let shouldPersistDbNow = true;

            if (cmdNum === 1 || canonAction === 'TURN_ON') {
              meterPatch.is_meter_on = true;
              meterPatch.relay_status = 'ON';
              console.log(`[MQTT Gateway] ⚡ [${hwId}] Công tơ xác nhận BẬT NGUỒN (cmd 1)`);
            } else if (cmdNum === 2 || canonAction === 'TURN_OFF') {
              meterPatch.is_meter_on = false;
              meterPatch.relay_status = 'OFF';
              console.log(`[MQTT Gateway] ⚡ [${hwId}] Công tơ xác nhận NGẮT NGUỒN (cmd 2)`);
            } else if (cmdNum === 3 || canonAction === 'RESET') {
              // Reset: khôi phục 4 ngưỡng đang sử dụng về đúng 4 giá trị mặc định lúc onboard (default_*)
              const defMaxV = existingProps.default_max_voltage ?? existingProps.max_voltage ?? 250;
              const defMinV = existingProps.default_min_voltage ?? existingProps.min_voltage ?? 180;
              const defMaxI = existingProps.default_max_current ?? existingProps.max_current ?? 30;
              const defMaxP = existingProps.default_max_power ?? existingProps.max_power ?? 5000;
              meterPatch.max_voltage = Number(defMaxV);
              meterPatch.min_voltage = Number(defMinV);
              meterPatch.max_current = Number(defMaxI);
              meterPatch.max_power = Number(defMaxP);
              meterPatch.alarm = null;
              meterPatch.active_fault = null;
              meterPatch.err_voltage = -1;
              meterPatch.err_current = -1;
              meterPatch.err_power = -1;
              meterPatch.leak_current = 0;
              console.log(`[MQTT Gateway] 🔄 [${hwId}] Công tơ xác nhận RESET (cmd 3) -> khôi phục ngưỡng mặc định V=${defMinV}-${defMaxV}V, I=${defMaxI}A, P=${defMaxP}W`);
            } else if (cmdNum === 4 || canonAction === 'DAILY_CLOSING') {
              const dailyKwh = Number(parsedActionJson?.daily_kwh ?? parsedActionJson?.total_daily_kwh ?? 0);
              const totalKwh = Number(parsedActionJson?.total_kwh ?? existingProps.total_kwh ?? 0);
              const todayKey = this.postgresService.getVietnamDateKey();
              await this.postgresService.upsertSmartMeterDailyLog(hwId, todayKey, dailyKwh, totalKwh, 'CMD_4_CLOSING');
              this.meterPrevDaysKwhCache.delete(hwId.trim().toLowerCase());
              meterPatch.daily_kwh = Number(dailyKwh.toFixed(3));
              if (Number.isFinite(totalKwh) && totalKwh > 0) meterPatch.total_kwh = Number(totalKwh.toFixed(3));
              meterPatch.last_daily_closing_at = nowIso;
              console.log(`[MQTT Gateway] 📊 [${hwId}] Công tơ chốt công suất cuối ngày (cmd 4): daily_kwh=${dailyKwh} kWh`);
            } else if (cmdNum === 5) {
              // Cảnh báo lỗi từ mạch (cmd 5): -1 = không lỗi, >= 0 = giá trị lỗi; leak_current: 0/1; tự động ngắt nguồn OFF
              const errV = Number(parsedActionJson?.err_voltage ?? -1);
              const errI = Number(parsedActionJson?.err_current ?? -1);
              const errP = Number(parsedActionJson?.err_power ?? -1);
              const leak = Number(parsedActionJson?.leak_current ?? 0);
              const faultDetails: string[] = [];
              const maxV = Number(existingProps.max_voltage ?? 250);
              const minV = Number(existingProps.min_voltage ?? 180);
              if (Number.isFinite(errV) && errV >= 0) {
                faultDetails.push(errV < minV ? `Thấp áp (${errV}V < ${minV}V)` : errV > maxV ? `Quá áp (${errV}V > ${maxV}V)` : `Lỗi điện áp (${errV}V)`);
              }
              if (Number.isFinite(errI) && errI >= 0) {
                faultDetails.push(`Quá dòng tải (${errI}A)`);
              }
              if (Number.isFinite(errP) && errP >= 0) {
                faultDetails.push(`Quá công suất (${errP}W)`);
              }
              if (leak === 1) {
                faultDetails.push('Phát hiện rò điện nguy hiểm');
              }
              const summary = faultDetails.length > 0 ? faultDetails.join(' • ') : 'Phát hiện sự cố an toàn điện';

              // Đồng bộ tự động ngắt nguồn điện (OFF) ngay khi nhận cmd 5
              meterPatch.is_meter_on = false;
              meterPatch.relay_status = 'OFF';
              meterPatch.err_voltage = errV;
              meterPatch.err_current = errI;
              meterPatch.err_power = errP;
              meterPatch.leak_current = leak;
              meterPatch.alarm = summary;
              meterPatch.active_fault = {
                cmd: 5,
                err_voltage: errV,
                err_current: errI,
                err_power: errP,
                leak_current: leak,
                summary,
                acknowledged: false,
                detected_at: nowIso,
              };
              console.log(`[MQTT Gateway] 🚨 [${hwId}] Công tơ báo LỖI (cmd 5) -> Tự ngắt OFF: ${summary}`);

              // Ghi log hộp đen & thông báo đẩy ALERT_DANGER
              try {
                await this.postgresService.logBlackbox({
                  hardwareId: hwId,
                  actorId: user,
                  actorRole: 'SYSTEM' as any,
                  actorName: 'Công tơ điện tử (Bảo vệ an toàn)',
                  actionType: 'METER_FAULT_CMD_5',
                  payloadSent: meterPatch.active_fault,
                  ackStatus: 'SUCCESS',
                  latencyMs: 0,
                });
                const devInfo = await this.postgresService.query(
                  `SELECT owner_id, custom_name FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
                  [hwId]
                );
                const ownerId = devInfo?.rows?.[0]?.owner_id || user;
                const devName = devInfo?.rows?.[0]?.custom_name || hwId;
                await this.postgresService.query(
                  `INSERT INTO notifications (title, message, category, channel, target, target_role, target_user_id, status, type, is_read, created_at)
                   VALUES ($1, $2, 'SECURITY_ALERT', 'APP_PUSH', $3, 'CUSTOMER', $4, 'SENT', 'ALERT_DANGER', false, NOW()::text)`,
                  [
                    `CẢNH BÁO AN TOÀN ĐIỆN: ${devName}`,
                    `${summary}. Hệ thống đã tự động ngắt nguồn an toàn — vui lòng kiểm tra và xác nhận.`,
                    `Thiết bị ${devName}`,
                    ownerId,
                  ]
                );
              } catch (notifErr: any) {
                console.warn('[MQTT Gateway] Lỗi lưu thông báo cmd 5:', notifErr?.message || notifErr);
              }
            } else if (cmdNum === 6 || canonAction === 'ACK_FAULT') {
              meterPatch.alarm = null;
              meterPatch.active_fault = null;
              meterPatch.err_voltage = -1;
              meterPatch.err_current = -1;
              meterPatch.err_power = -1;
              meterPatch.leak_current = 0;
              meterPatch.last_fault_ack_at = nowIso;
              console.log(`[MQTT Gateway] ✅ [${hwId}] Công tơ xác nhận ĐÃ XEM LỖI (cmd 6)`);
            } else if (cmdNum === 7 || canonAction === 'START_TELEMETRY') {
              const nowV = Number(parsedActionJson?.now_voltage ?? parsedActionJson?.voltage);
              const nowI = Number(parsedActionJson?.now_current ?? parsedActionJson?.current);
              const nowP = Number(parsedActionJson?.now_power ?? parsedActionJson?.power);
              const totalKwh = Number(parsedActionJson?.total_kwh);
              meterPatch.is_telemetry_streaming = true;
              if (Number.isFinite(nowV)) {
                meterPatch.now_voltage = nowV;
                meterPatch.voltage = nowV;
              }
              if (Number.isFinite(nowI)) {
                meterPatch.now_current = nowI;
                meterPatch.current = nowI;
              }
              if (Number.isFinite(nowP)) {
                meterPatch.now_power = nowP;
                meterPatch.power = nowP;
              }
              if (Number.isFinite(totalKwh)) {
                meterPatch.total_kwh = Number(totalKwh.toFixed(3));
                const todayKey = this.postgresService.getVietnamDateKey();
                const prevSum = await this.getCachedPrevDaysKwh(hwId, todayKey);
                const computedDaily = Math.max(0, Number((totalKwh - prevSum).toFixed(3)));
                meterPatch.daily_kwh = computedDaily;
              }
              // Throttle ghi DB cho telemetry liên tục cmd 7 (10s/lần), HotCache & WebSocket đẩy tức thì
              const lastDbMs = this.meterLastDbSaveMs.get(hwId.toLowerCase()) || 0;
              if (Date.now() - lastDbMs < 10000) {
                shouldPersistDbNow = false;
              } else {
                this.meterLastDbSaveMs.set(hwId.toLowerCase(), Date.now());
              }
            } else if (cmdNum === 8 || canonAction === 'STOP_TELEMETRY') {
              meterPatch.is_telemetry_streaming = false;
              shouldPersistDbNow = false;
              console.log(`[MQTT Gateway] ⏹️ [${hwId}] Công tơ dừng phát dữ liệu liên tục (cmd 8)`);
            } else if (cmdNum === 9 || canonAction === 'CONFIG_METER_LIMITS') {
              if (parsedActionJson?.max_voltage !== undefined) {
                const vMax = Number(parsedActionJson.max_voltage);
                if (Number.isFinite(vMax)) {
                  meterPatch.max_voltage = vMax;
                  if (existingProps.default_max_voltage === undefined) meterPatch.default_max_voltage = vMax;
                }
              }
              if (parsedActionJson?.min_voltage !== undefined) {
                const vMin = Number(parsedActionJson.min_voltage);
                if (Number.isFinite(vMin)) {
                  meterPatch.min_voltage = vMin;
                  if (existingProps.default_min_voltage === undefined) meterPatch.default_min_voltage = vMin;
                }
              }
              if (parsedActionJson?.max_current !== undefined) {
                const cMax = Number(parsedActionJson.max_current);
                if (Number.isFinite(cMax)) {
                  meterPatch.max_current = cMax;
                  if (existingProps.default_max_current === undefined) meterPatch.default_max_current = cMax;
                }
              }
              if (parsedActionJson?.max_power !== undefined) {
                const pMax = Number(parsedActionJson.max_power);
                if (Number.isFinite(pMax)) {
                  meterPatch.max_power = pMax;
                  if (existingProps.default_max_power === undefined) meterPatch.default_max_power = pMax;
                }
              }
              console.log(`[MQTT Gateway] ⚙️ [${hwId}] Công tơ xác nhận lưu ngưỡng cài đặt (cmd 9): V=${meterPatch.min_voltage}-${meterPatch.max_voltage}V, I=${meterPatch.max_current}A, P=${meterPatch.max_power}W`);
            }

            const mergedMeterProps = { ...existingProps, ...meterPatch };
            await this.hotCache.setDeviceState(hwId, { isOnline: true, currentProperties: mergedMeterProps, lastHeartbeat: nowIso });
            await this.hotCache.setDeviceState(hwId.toLowerCase(), { isOnline: true, currentProperties: mergedMeterProps, lastHeartbeat: nowIso });
            await this.hotCache.setDeviceState(hwId.toUpperCase(), { isOnline: true, currentProperties: mergedMeterProps, lastHeartbeat: nowIso });

            if (shouldPersistDbNow) {
              try {
                await this.postgresService.query(
                  `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, current_properties = COALESCE(current_properties, '{}'::jsonb) || $2::jsonb WHERE LOWER(hardware_id) = LOWER($1)`,
                  [hwId, JSON.stringify(meterPatch)]
                );
              } catch (_) { }
            }
            if (this.onStateChangeCallback) {
              this.onStateChangeCallback(hwId, { ...meterPatch, isOnline: true, lastHeartbeat: nowIso });
            }
            this.resolvePendingAck(hwId, cleanPayload);
            return;
          }

          console.log(`[MQTT Gateway] 🔋 [${hwId}] Thiết bị năng lượng phản hồi trên pub/action: ${cleanPayload}`);
          const energyProps: Record<string, any> = {
            ...(parsedActionJson && typeof parsedActionJson === 'object' ? parsedActionJson : {}),
            lastAction: actionVal,
            ownerId: user,
          };
          if (canonAction === 'TURN_ON' || actionVal === '13' || canonAction === 'RESET' || actionVal === '0') {
            energyProps.is_meter_on = true;
            energyProps.relay_status = 'ON';
          } else if (canonAction === 'TURN_OFF' || actionVal === '14') {
            energyProps.is_meter_on = false;
            energyProps.relay_status = 'OFF';
          }
          await this.hotCache.setDeviceState(hwId, { isOnline: true, currentProperties: energyProps, lastHeartbeat: new Date().toISOString() });
          try {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, current_properties = COALESCE(current_properties, '{}'::jsonb) || $2::jsonb WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId, JSON.stringify(energyProps)]
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { ...energyProps, isOnline: true, lastHeartbeat: new Date().toISOString() });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        // Nếu thiết bị đã được đăng ký trong ProtocolRegistry thuộc nhóm khác (vd: smartLock/sensor) thì KHÔNG ghi đè door_state của cửa cuốn
        if (regAct && regAct.device.category !== 'rollerDoor') {
          const nowIso = new Date().toISOString();
          const genericPatch: Record<string, any> = {
            lastAction: actionVal,
            ownerId: user,
          };
          if (parsedActionJson && typeof parsedActionJson === 'object') {
            for (const [k, v] of Object.entries(parsedActionJson)) {
              if (!['__proto__', 'constructor', 'prototype', 'ownerId', 'is_child_lock', 'schedules'].includes(k)) {
                genericPatch[k] = v;
              }
            }
          }
          await this.hotCache.setDeviceState(hwId, { isOnline: true, currentProperties: genericPatch, lastHeartbeat: nowIso });
          try {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text, current_properties = COALESCE(current_properties, '{}'::jsonb) || $2::jsonb WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId, JSON.stringify(genericPatch)]
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { ...genericPatch, isOnline: true, lastHeartbeat: nowIso });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        console.log(`[MQTT Gateway] 🚪 [${hwId}] Phản hồi rơ-le/cảm biến: Action = ${actionVal} (${canonAction || 'raw'})`);

        // Xử lý phản hồi Học tay RF (cmd: 11, rfId) & Xóa tay RF (cmd: 12, rfId || 12) từ Cửa cuốn trung tâm
        if (actionVal === '11' || actionVal === '12' || canonAction === 'RF_SETUP' || canonAction === 'RF_CLEAR') {
          const rawRfId = parsedActionJson?.rfId ?? parsedActionJson?.rf_id;
          let updatedRemotes: Array<{ rfId: string; name: string; createdAt?: string }> | null = null;
          try {
            const curRes = await this.postgresService.query(
              `SELECT current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) LIMIT 1`,
              [hwId]
            );
            const curProps = curRes?.rows?.[0]?.current_properties || {};
            const remotes: Array<{ rfId: string; name: string; createdAt?: string }> = Array.isArray(curProps.rf_remotes)
              ? curProps.rf_remotes.map((r: any, idx: number) => ({
                  rfId: String(r?.rfId ?? r?.id ?? `RF-${idx + 1}`).trim(),
                  name: String(r?.name ?? `Tay cầm ${idx + 1}`).trim(),
                  createdAt: r?.createdAt || new Date().toISOString(),
                }))
              : [];

            if ((actionVal === '11' || canonAction === 'RF_SETUP') && rawRfId !== undefined && rawRfId !== null && String(rawRfId).trim() !== '') {
              const newRfId = String(rawRfId).trim();
              const existingIdx = remotes.findIndex((r) => r.rfId === newRfId);
              if (existingIdx < 0) {
                // Tự động đặt tên lần lượt: Tay cầm 1, Tay cầm 2...
                let nextNum = remotes.length + 1;
                const usedNames = new Set(remotes.map((r) => r.name.toLowerCase()));
                while (usedNames.has(`tay cầm ${nextNum}`)) {
                  nextNum++;
                }
                remotes.push({
                  rfId: newRfId,
                  name: `Tay cầm ${nextNum}`,
                  createdAt: new Date().toISOString(),
                });
              }
              updatedRemotes = remotes;
            } else if (actionVal === '12' || canonAction === 'RF_CLEAR') {
              const rfIdStr = rawRfId !== undefined && rawRfId !== null ? String(rawRfId).trim() : '12';
              if (rfIdStr === '12' || rawRfId === 12) {
                // Xóa tất cả tay cầm
                updatedRemotes = [];
              } else {
                // Xóa 1 tay cầm theo đúng rfId
                updatedRemotes = remotes.filter((r) => r.rfId !== rfIdStr);
              }
            }

            if (updatedRemotes !== null) {
              await this.postgresService.query(
                `UPDATE device_instances
                 SET is_online = true,
                     last_heartbeat = NOW()::text,
                     current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('rf_remotes', $2::jsonb, 'rf_remote_count', $3::int)
                 WHERE LOWER(hardware_id) = LOWER($1)`,
                [hwId, JSON.stringify(updatedRemotes), updatedRemotes.length]
              );
              const cached = await this.hotCache.getDeviceState(hwId);
              const nextProps = {
                ...(cached?.currentProperties || {}),
                rf_remotes: updatedRemotes,
                rf_remote_count: updatedRemotes.length,
              };
              await this.hotCache.setDeviceState(hwId, { isOnline: true, currentProperties: nextProps, lastHeartbeat: new Date().toISOString() });
            } else {
              await this.postgresService.query(
                `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
                [hwId]
              );
            }
          } catch (_) { }

          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, {
              isOnline: true,
              action: actionVal,
              rfId: rawRfId !== undefined && rawRfId !== null ? String(rawRfId).trim() : undefined,
              ...(updatedRemotes !== null ? { rf_remotes: updatedRemotes, rf_remote_count: updatedRemotes.length } : {}),
              lastHeartbeat: new Date().toISOString(),
            });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        if (canonAction === 'REVERSE_DIRECTION' || actionVal === '6') {
          try {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId]
            );
          } catch (_) { }
          if (this.onStateChangeCallback) {
            this.onStateChangeCallback(hwId, { isOnline: true, action: '6', lastHeartbeat: new Date().toISOString() });
          }
          this.resolvePendingAck(hwId, cleanPayload);
          return;
        }

        let openState = 'MOVING';
        let limitPosPercent: number | undefined;
        if (actionVal === '4') {
          openState = 'OPEN';        // Chạm công tắc trên CB_UP (Mở hoàn toàn 100%)
          limitPosPercent = 100;
        }
        if (actionVal === '5') {
          openState = 'CLOSED';      // Chạm công tắc dưới CB_DOWN (Đóng hoàn toàn 0%)
          limitPosPercent = 0;
        }
        if (canonAction === 'OPEN' || actionVal === '1') openState = 'OPENING';     // Rơ-le mở đang kích hoạt
        if (canonAction === 'CLOSE' || actionVal === '2') openState = 'CLOSING';    // Rơ-le đóng đang kích hoạt
        if (canonAction === 'STOP' || actionVal === '3') openState = 'PAUSED';      // Đã dừng khẩn cấp

        const doorProps: Record<string, any> = { open_state: openState, lastAction: actionVal, ownerId: user };
        if (limitPosPercent !== undefined) {
          doorProps.door_state = openState;
          doorProps.position_percent = limitPosPercent;
        }

        const doorStateObj = {
          isOnline: true,
          currentProperties: doorProps,
          lastHeartbeat: new Date().toISOString(),
        };
        await this.hotCache.setDeviceState(hwId, doorStateObj);
        await this.hotCache.setDeviceState(hwId.toLowerCase(), doorStateObj);
        await this.hotCache.setDeviceState(hwId.toUpperCase(), doorStateObj);

        await this.postgresService.logBlackbox({
          hardwareId: hwId,
          actorId: user,
          actorRole: 'CUSTOMER',
          actorName: 'Cảm biến cơ hành trình',
          actionType: `SENSOR_ACTION_${actionVal}`,
          payloadSent: { action: actionVal, raw: cleanPayload, openState },
          ackStatus: 'SUCCESS',
          latencyMs: 35,
        });

        try {
          if (limitPosPercent !== undefined) {
            await this.postgresService.query(
              `UPDATE device_instances
               SET is_online = true,
                   last_heartbeat = NOW()::text,
                   current_properties = COALESCE(current_properties, '{}'::jsonb) || jsonb_build_object('door_state', $2::text, 'position_percent', $3::int)
               WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId, openState, limitPosPercent]
            );
          } else {
            await this.postgresService.query(
              `UPDATE device_instances SET is_online = true, last_heartbeat = NOW()::text WHERE LOWER(hardware_id) = LOWER($1)`,
              [hwId]
            );
          }
        } catch (_) { }

        if (this.onStateChangeCallback) {
          this.onStateChangeCallback(hwId, {
            isOnline: true,
            open_state: openState,
            ...(limitPosPercent !== undefined ? { door_state: openState, position_percent: limitPosPercent } : {}),
            action: actionVal,
            lastHeartbeat: new Date().toISOString(),
          });
        }
        this.resolvePendingAck(hwId, cleanPayload);
      }

      // 3. Tiến độ OTA nạp từ xa
      if (subType === 'pub' && parts[3] === 'ota_progress') {
        const pct = parseInt(payload) || 0;
        console.log(`[MQTT Gateway] 🔄 [${hwId}] Báo cáo tiến độ OTA: ${pct}%`);
        if (this.onStateChangeCallback) {
          this.onStateChangeCallback(hwId, { otaProgress: pct });
        }
        return;
      }
    }

    // E. XỬ LÝ TOPIC TÙY CHỈNH KHAI BÁO ĐỘNG TRONG PROTOCOL REGISTRY (/protocol)
    // Khi Dev sửa topic onboard / heartbeatReply / uplinkTopic / uplinkEvents sang cấu trúc mới không nằm trong nhánh A..D ở trên
    const customMatch = this.protocolRegistry?.findCustomUplinkMatch(topic);
    if (customMatch) {
      const { kind, device: matchedDev, hwId, user } = customMatch;
      const nowIso = new Date().toISOString();
      console.log(`[MQTT Gateway] 🧩 [${hwId}] Khớp topic động (${kind}): ${topic} => ${cleanPayload}`);

      const extraProps: Record<string, any> = {
        isOnline: true,
        lastAction: cleanPayload,
        ...(user ? { ownerId: user } : {}),
      };

      // Nếu payload là JSON (VD telemetry / cảm biến môi trường / sự kiện tùy chỉnh) thì gộp các trường an toàn vào currentProperties
      if (cleanPayload.startsWith('{') && cleanPayload.endsWith('}')) {
        try {
          const parsedObj = JSON.parse(cleanPayload);
          if (parsedObj && typeof parsedObj === 'object' && !Array.isArray(parsedObj)) {
            const BLOCKED_UPLINK_KEYS = new Set([
              '__proto__',
              'constructor',
              'prototype',
              'ownerId',
              'owner_id',
              'role',
              'is_child_lock',
              'is_locked',
              'schedules',
              'flash_schedules',
            ]);
            for (const [k, v] of Object.entries(parsedObj)) {
              if (!BLOCKED_UPLINK_KEYS.has(k) && k.length <= 64) {
                extraProps[k] = v;
              }
            }
          }
        } catch (_) {}
      }

      if (kind === 'CONTROL_UPLINK') {
        const canon = this.protocolRegistry?.resolveCanonicalActionFromUplink(hwId, cleanPayload);
        if (matchedDev.category === 'lightSwitch') {
          if (canon === 'TURN_ON') {
            extraProps.is_relay_on = true;
            extraProps.relay_state = 'ON';
          } else if (canon === 'TURN_OFF') {
            extraProps.is_relay_on = false;
            extraProps.relay_state = 'OFF';
          }
        } else if (matchedDev.category === 'rollerDoor') {
          if (canon === 'OPEN') extraProps.open_state = 'OPENING';
          else if (canon === 'CLOSE') extraProps.open_state = 'CLOSING';
          else if (canon === 'STOP') extraProps.open_state = 'PAUSED';
        }
      }

      const dynState = {
        isOnline: true,
        currentProperties: extraProps,
        lastHeartbeat: nowIso,
      };
      await this.hotCache.setDeviceState(hwId, dynState);
      await this.hotCache.setDeviceState(hwId.toLowerCase(), dynState);
      await this.hotCache.setDeviceState(hwId.toUpperCase(), dynState);
      try {
        await this.postgresService?.query(
          `UPDATE device_instances
           SET is_online = true,
               current_properties = COALESCE(current_properties, '{}'::jsonb) || $1::jsonb,
               last_heartbeat = NOW()::text
           WHERE LOWER(hardware_id) = LOWER($2)`,
          [JSON.stringify(extraProps), hwId]
        );
      } catch (_) { }
      if (this.onStateChangeCallback) {
        this.onStateChangeCallback(hwId, {
          ...extraProps,
          isOnline: true,
          paired: kind === 'ONBOARD',
          action: cleanPayload,
          lastHeartbeat: nowIso,
        });
      }
      this.resolvePendingAck(hwId, cleanPayload);
    }
  }

  /**
   * Lấy khung hình chụp Camera JPEG mới nhất trong cache bộ nhớ
   */
  public getCameraSnapshot(hwId: string): { buffer: Buffer; timestamp: number } | undefined {
    return this.cameraSnapshots.get(hwId) ||
      this.cameraSnapshots.get(hwId.toLowerCase()) ||
      this.cameraSnapshots.get(hwId.toUpperCase());
  }

  /**
   * Phát lệnh điều khiển xuống mạch ESP32:
   * 1. Cửa cuốn: topic {user}/{device_id}/sub/action
   * 2. Camera: topic devices/{device_id}/camera/cmd
   * 3. Ổ cắm: topic {device_id}/set
   */
  public async publishAction(
    userId: string,
    hwId: string,
    actionNumber: string,
    customDownlinkTemplate?: string
  ): Promise<boolean> {
    const regMatch = this.protocolRegistry?.matchDevice(hwId);
    const regDev = regMatch?.device;
    const upperHwId = hwId.toUpperCase();
    const isSocket = regDev
      ? regDev.category === 'lightSwitch'
      : (upperHwId.startsWith('OCAM') || upperHwId.includes('SOCKET') || upperHwId.includes('OCAM') || upperHwId.startsWith('SMARTSW') || upperHwId.includes('SMARTSW'));
    const isCamera = regDev
      ? regDev.category === 'camera'
      : (!isSocket && (upperHwId.startsWith('WIFICAM') || upperHwId.startsWith('CAM') || upperHwId.includes('CAMERA') || upperHwId.includes('OV2640')));
    const isBms = regDev
      ? regDev.modelCode === 'SMART_BMS_PRO'
      : (!isSocket && !isCamera && upperHwId.includes('BMS'));
    const isMeter = regDev
      ? regDev.modelCode === 'SMART_METER_PRO'
      : (!isSocket && !isCamera && !isBms && (upperHwId.startsWith('SMARTMETTER') || upperHwId.startsWith('SMARTMETER') || upperHwId.includes('METER') || upperHwId.includes('CONGTO')));

    const candidateTopics = new Set<string>();
    // Với Camera: chỉ dùng đúng prefix thật của chủ sở hữu / người đang thao tác (tránh spam 00000000-..., USR-330967, amtuong...)
    const userPrefixes = isCamera
      ? new Set<string>()
      : new Set<string>([
          'USR-330967',
          '00000000-0000-0000-0000-000000000001',
          'austec',
          'amtuong',
        ]);
    if (userId && userId.trim()) userPrefixes.add(userId.trim());

    const addSubActionWithEeprom32 = (prefix?: string | null) => {
      const clean = (prefix || '').trim();
      if (!clean) return;
      userPrefixes.add(clean);
      candidateTopics.add(`${clean}/${hwId}/sub/action`);
      if (clean.length > 32) {
        candidateTopics.add(`${clean.slice(0, 32)}/${hwId}/sub/action`);
      }
    };

    const activeDownlinkTpl = (customDownlinkTemplate || regDev?.control.downlinkTopic || '').trim();
    const tplUsesUser =
      activeDownlinkTpl.includes('{user}') ||
      activeDownlinkTpl.includes('{user_32chars}') ||
      activeDownlinkTpl.includes('{userId}');
    const isStandardLegacyTemplate =
      !activeDownlinkTpl ||
      activeDownlinkTpl === '{user}/{hwId}/sub/action' ||
      activeDownlinkTpl === '{user_32chars}/{hwId}/sub/action' ||
      activeDownlinkTpl === 'austec/{hwId}/command' ||
      activeDownlinkTpl === 'devices/{hwId}/camera/cmd';

    // Luôn truy vấn database PostgreSQL để bổ sung owner_id & thành viên cho mọi thiết bị (quy chuẩn chung {user}/{hwId}/sub/action)
    if (true) {
      try {
        if (this.postgresService && typeof this.postgresService.query === 'function') {
          const ownersRes = await this.postgresService.query(
            `SELECT owner_id, current_properties FROM device_instances WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1 LIMIT 1`,
            [hwId]
          );
          if (ownersRes && ownersRes.rows && ownersRes.rows.length > 0) {
            if (ownersRes.rows[0].owner_id) {
              userPrefixes.add(String(ownersRes.rows[0].owner_id).trim());
            }
            const dbLearned = ownersRes.rows[0].current_properties?.learnedControlTopic;
            if (dbLearned && typeof dbLearned === 'string' && dbLearned.trim()) {
              candidateTopics.add(dbLearned.trim());
            }
          }
          const permsRes = await this.postgresService.query(
            `SELECT user_id FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1) OR hardware_id = $1`,
            [hwId]
          );
          if (permsRes && permsRes.rows && permsRes.rows.length > 0) {
            for (const row of permsRes.rows) {
              if (row.user_id) userPrefixes.add(String(row.user_id).trim());
            }
          }
        }
      } catch (_) { }

      try {
        const state = await this.hotCache.getDeviceState(hwId);
        const knownOwner = (state?.currentProperties as any)?.ownerId;
        if (knownOwner) {
          userPrefixes.add(String(knownOwner).trim());
        }
        const learnedTopic = (state?.currentProperties as any)?.learnedControlTopic;
        if (learnedTopic && typeof learnedTopic === 'string' && learnedTopic.trim()) {
          candidateTopics.add(learnedTopic.trim());
        }
      } catch (_) { }
    }

    // 1. Luôn ưu tiên topic ĐỘNG từ Protocol Registry
    if (this.protocolRegistry && activeDownlinkTpl) {
      const dynamicTopics = this.protocolRegistry.renderTopicsForDevice(
        activeDownlinkTpl,
        hwId,
        userPrefixes
      );
      for (const dt of dynamicTopics) {
        candidateTopics.add(dt);
      }
    }

    // 2. Chỉ bổ sung các alias tương thích firmware cũ khi Dev chưa đổi downlinkTopic sang cấu trúc tùy chỉnh
    if (isStandardLegacyTemplate || candidateTopics.size === 0) {
      if (isBms) {
        candidateTopics.add(`austec/${hwId}/command`);
        candidateTopics.add(`austec/${hwId.toLowerCase()}/command`);
        candidateTopics.add(`austec/${hwId.toUpperCase()}/command`);
        candidateTopics.add(`${hwId}/command`);
      } else if (isMeter) {
        candidateTopics.add(`austec/${hwId}/command`);
        candidateTopics.add(`austec/${hwId.toLowerCase()}/command`);
        candidateTopics.add(`austec/${hwId}/sub/action`);
        candidateTopics.add(`${hwId}/command`);
      } else if (isSocket) {
        candidateTopics.add(`USR-330967/${hwId}/sub/action`);
        candidateTopics.add(`USR-330967/${hwId.toLowerCase()}/sub/action`);
        candidateTopics.add(`USR-330967/${hwId.toUpperCase()}/sub/action`);
        for (const p of userPrefixes) addSubActionWithEeprom32(p);
        candidateTopics.add(`${hwId}/sub/action`);
        candidateTopics.add(`${hwId}/set`);
      } else if (isCamera) {
        // Chỉ fallback các topic cũ khi chưa có topic chuẩn {user}/{hwId}/sub/action từ Registry / DB
        if (candidateTopics.size === 0) {
          for (const p of userPrefixes) addSubActionWithEeprom32(p);
          candidateTopics.add(`devices/${hwId}/camera/cmd`);
          candidateTopics.add(`esp32/${hwId}/sub/action`);
        }
      } else {
        candidateTopics.add(`USR-330967/${hwId}/sub/action`);
        candidateTopics.add(`USR-330967/${hwId.toLowerCase()}/sub/action`);
        for (const p of userPrefixes) addSubActionWithEeprom32(p);
        candidateTopics.add(`amtuong/${hwId.toLowerCase()}/sub/action`);
        candidateTopics.add(`${hwId}/sub/action`);
      }
    }

    // Giữ nguyên mã lệnh động từ Protocol Registry; chỉ chuyển đổi fallback khi không có Registry
    let payloadsToSend = [actionNumber];
    if (!this.protocolRegistry && isMeter) {
      if (actionNumber === 'METER_POWER_OFF' || actionNumber === 'OFF' || actionNumber === '14' || actionNumber === '1') {
        payloadsToSend = ['14'];
      } else if (actionNumber === 'METER_POWER_ON' || actionNumber === 'ON' || actionNumber === '13' || actionNumber === '2') {
        payloadsToSend = ['13'];
      } else if (actionNumber === 'RESET' || actionNumber === '0') {
        payloadsToSend = ['0'];
      }
    }

    let anySuccess = false;
    for (const topic of candidateTopics) {
      for (const p of payloadsToSend) {
        const ok = await this.publishMessage(topic, p);
        if (ok) anySuccess = true;
      }
    }

    return anySuccess;
  }

  /**
   * Phát lệnh nạp OTA xuống thiết bị
   */
  public async publishOta(userId: string, hwId: string, otaJson: any): Promise<boolean> {
    const topic = `${userId || 'austec'}/${hwId}/sub/ota`;
    return this.publishMessage(topic, JSON.stringify(otaJson));
  }

  /**
   * Phát thông điệp bất kỳ vào EMQX Broker
   */
  public publishMessage(topic: string, payload: string): Promise<boolean> {
    return new Promise((resolve) => {
      // Ghi nhận gói vừa phát từ Backend để chặn vòng lặp echo nếu BE có subscribe ngược lại topic /sub/
      const now = Date.now();
      this.recentOwnPublishes.set(`${topic}\0${payload}`, now);
      if (this.recentOwnPublishes.size > 200) {
        for (const [k, ts] of this.recentOwnPublishes.entries()) {
          if (now - ts > 4000) this.recentOwnPublishes.delete(k);
        }
      }
      this.recordMessage(topic, payload, 'OUTGOING');
      if (this.client && this.client.connected) {
        this.client.publish(topic, payload, { qos: 0 }, (err) => {
          if (err) {
            console.error(`[MQTT Gateway] Lỗi phát sóng tới ${topic}:`, err);
            resolve(false);
          } else {
            console.log(`[MQTT Gateway] 📤 EMQX đã phát: [${topic}] -> ${payload}`);
            resolve(true);
          }
        });
      } else {
        console.warn(`[MQTT Gateway] ⚠️ Client chưa kết nối EMQX, lưu tạm packet [${topic}]`);
        resolve(true);
      }
    });
  }

  private recordMessage(topic: string, payload: string, direction: 'INCOMING' | 'OUTGOING') {
    this.messageHistory.unshift({
      topic,
      payload,
      timestamp: new Date().toLocaleTimeString('vi-VN'),
      timestampMs: Date.now(),
      direction,
    });
    if (this.messageHistory.length > 50) {
      this.messageHistory.pop();
    }
  }

  public getMessageHistory(): MqttMessageEvent[] {
    return this.messageHistory;
  }

  public getStatus(): { isRunning: boolean; brokerUrl: string; messageCount: number } {
    return {
      isRunning: this.isRunning,
      brokerUrl: this.brokerUrl,
      messageCount: this.messageHistory.length,
    };
  }

  public async isHardwareOnline(hwId: string, userId?: string, forceProbe: boolean = false): Promise<boolean> {
    const cleanId = hwId.trim().toLowerCase();
    const upperHw = hwId.trim().toUpperCase();
    const regMatch = this.protocolRegistry?.matchDevice(hwId);
    const regDev = regMatch?.device;
    const onlineMode = regDev?.pairing.onlineVerifyMode;

    const isTelemetryMode = onlineMode === 'TELEMETRY_WINDOW';
    const isStatusOnceMode = onlineMode === 'STATUS_ONCE';
    const isBypassMode = onlineMode === 'BLE_ONLY_BYPASS';

    const nowMs = Date.now();
    const FRESH_WINDOW_MS =
      regDev?.pairing.offlineTimeoutSec && regDev.pairing.offlineTimeoutSec > 0
        ? regDev.pairing.offlineTimeoutSec * 1000
        : 25000;

    // 1. Kiểm tra HotCache (CHỈ tin khi lastHeartbeat còn mới trong cửa sổ, hoặc chế độ STATUS_ONCE / BLE_ONLY_BYPASS)
    let cachedOwner: string | undefined;
    let cachedOnline = false;
    try {
      const state = (await this.hotCache.getDeviceState(hwId)) ||
        (await this.hotCache.getDeviceState(cleanId)) ||
        (await this.hotCache.getDeviceState(upperHw));
      cachedOwner = (state?.currentProperties as any)?.ownerId;
      cachedOnline = Boolean(state && state.isOnline);
      if (state && state.isOnline && !forceProbe) {
        if (isStatusOnceMode || isBypassMode || this.isPrivateEmqxSysMode()) return true;
        if (state.lastHeartbeat) {
          const hbMs = new Date(state.lastHeartbeat).getTime();
          if (!isNaN(hbMs) && (nowMs - hbMs) <= FRESH_WINDOW_MS) {
            return true;
          }
        }
      }
    } catch (_) { }

    // 2. Kiểm tra gói tin INCOMING thực sự GẦN ĐÂY
    const hasRecentMsg = !forceProbe && this.messageHistory.some((m) => {
      if (m.direction !== 'INCOMING') return false;
      const msgTime = m.timestampMs ?? new Date(m.timestamp).getTime();
      if (isNaN(msgTime) || (nowMs - msgTime) > FRESH_WINDOW_MS) return false;
      const isDownlink = this.protocolRegistry
        ? this.protocolRegistry.isDownlinkTopic(m.topic)
        : (
            m.topic.toLowerCase().includes('/sub/') ||
            m.topic.toLowerCase().endsWith('/command') ||
            m.topic.toLowerCase().endsWith('/cmd') ||
            m.topic.toLowerCase().endsWith('/set')
          );
      if (isDownlink) return false;
      const top = m.topic.toLowerCase();
      return (
        top.includes(`/${cleanId}/`) || top.startsWith(`${cleanId}/`) || top.includes(cleanId)
      );
    });
    if (hasRecentMsg) return true;

    if (isTelemetryMode) return false;
    if (isStatusOnceMode) return false;
    if (isBypassMode) return cachedOnline;

    // 3. Chủ động ping sống theo quy chuẩn mới (mặc định sub/isonline="295" -> chờ pub/isonline="295")
    try {
      const prefixes = new Set<string>([
        'USR-330967',
        'amtuong',
        'austec',
      ]);
      this.addPrefixVariants(prefixes, '00000000-0000-0000-0000-000000000001');
      if (userId && userId.trim().length > 0) this.addPrefixVariants(prefixes, userId);
      if (cachedOwner) this.addPrefixVariants(prefixes, cachedOwner);

      const hbSendTpl = regDev?.pairing.heartbeatSendTopic || '{user}/{hwId}/sub/isonline';
      const hbSendCode = (regDev?.pairing.heartbeatSendCode && regDev.pairing.heartbeatSendCode !== '-')
        ? regDev.pairing.heartbeatSendCode
        : '295';
      const hbReplyCode = (regDev?.pairing.heartbeatReplyCode && regDev.pairing.heartbeatReplyCode !== '-')
        ? regDev.pairing.heartbeatReplyCode
        : '295';
      const expectedHbAcks = splitExpectedAckCodes(hbReplyCode, '295');

      const pingTopics = this.protocolRegistry
        ? this.protocolRegistry.renderTopicsForDevice(hbSendTpl, hwId, prefixes)
        : Array.from(prefixes).map((p) => `${p}/${hwId}/sub/isonline`);
      const lowerPingTopics = (cleanId !== hwId && this.protocolRegistry)
        ? this.protocolRegistry.renderTopicsForDevice(hbSendTpl, cleanId, prefixes)
        : [];
      const allPingTopics = Array.from(new Set([...pingTopics, ...lowerPingTopics]));

      const sendPingAttempt = async (timeoutMs: number): Promise<boolean> => {
        const ackPromise = this.waitForActionAck(hwId, expectedHbAcks, timeoutMs);
        for (const tp of allPingTopics) {
          this.publishMessage(tp, hbSendCode).catch(() => { });
        }
        const ack = await ackPromise;
        return Boolean(ack.success);
      };

      // Lần hỏi sống 1 (1.8s)
      if (await sendPingAttempt(1800)) {
        this.consecutiveHeartbeatMisses.delete(cleanId);
        return true;
      }

      // Chống nhảy trạng thái giả khi Wi-Fi hơi lag: nếu thiết bị trước đó đang Online, tự gửi lại thêm 1 lần (1.5s) trước khi kết luận Offline
      if (cachedOnline) {
        if (await sendPingAttempt(1500)) {
          this.consecutiveHeartbeatMisses.delete(cleanId);
          return true;
        }
      }
    } catch (_) { }

    return false;
  }

  public close(): Promise<void> {
    if (this.heartbeatTimer) clearInterval(this.heartbeatTimer);
    if (this.meterDailyClosingTimer) clearInterval(this.meterDailyClosingTimer);
    return new Promise((resolve) => {
      if (this.client) {
        this.client.end(false, () => resolve());
      } else {
        resolve();
      }
    });
  }
}
