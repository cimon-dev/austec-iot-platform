import { PostgresClient } from '../../core/database/postgres.client.js';
import {
  CommandAckMode,
  DeviceProtocolDefinition,
  FIXED_USER_CATEGORIES,
  FixedCategoryMeta,
  ProtocolRegistryVersion,
  RegistryStoreState,
} from './protocol-registry.types.js';
import { INITIAL_V1_DEVICES } from './protocol-registry.seed.js';

function deepClone<T>(v: T): T {
  return JSON.parse(JSON.stringify(v));
}

/**
 * Tách chuỗi expectedAckCodes như `1, {"cmd":1}` hoặc `33, 3` thành mảng mã kỳ vọng,
 * không tách nhầm dấu phẩy nằm bên trong `{...}`.
 */
export function splitExpectedAckCodes(raw: string, fallbackCode: string): string[] {
  const clean = (raw || '').trim();
  if (!clean || clean.startsWith('(')) {
    return fallbackCode ? [fallbackCode] : [];
  }

  const results: string[] = [];
  let buf = '';
  let depth = 0;

  for (let i = 0; i < clean.length; i++) {
    const ch = clean[i];
    if (ch === '{' || ch === '[') depth++;
    if (ch === '}' || ch === ']') depth = Math.max(0, depth - 1);
    if ((ch === ',' || ch === '|' || ch === '/') && depth === 0) {
      const part = buf.trim();
      if (part) results.push(part);
      buf = '';
    } else {
      buf += ch;
    }
  }
  const tail = buf.trim();
  if (tail) results.push(tail);

  return results.length > 0 ? results : (fallbackCode ? [fallbackCode] : []);
}

function parseHhMmToMinutes(raw: any, fallbackMinutes: number): number {
  if (typeof raw !== 'string') return fallbackMinutes;
  const m = raw.trim().match(/^(\d{1,2}):(\d{1,2})$/);
  if (!m) return fallbackMinutes;
  const hh = Math.max(0, Math.min(23, parseInt(m[1], 10)));
  const mm = Math.max(0, Math.min(59, parseInt(m[2], 10)));
  return hh * 60 + mm;
}

function isVietnamTimeInWindow(
  vnMinutes: number,
  vnDayIdx: number,
  startStr: string,
  endStr: string,
  days?: any
): boolean {
  const hasDays = Array.isArray(days) && days.length >= 7;
  const isDayEnabled = (dIdx: number) => (!hasDays ? true : Boolean(days[(dIdx + 7) % 7]));

  const startMin = parseHhMmToMinutes(startStr, 18 * 60);
  const endMin = parseHhMmToMinutes(endStr, 6 * 60);

  if (startMin === endMin) {
    return isDayEnabled(vnDayIdx);
  }
  if (startMin < endMin) {
    return isDayEnabled(vnDayIdx) && vnMinutes >= startMin && vnMinutes < endMin;
  }
  // Khung giờ qua đêm (mặc định 18:00 tối hôm trước -> 06:00 sáng hôm sau)
  if (vnMinutes >= startMin) {
    return isDayEnabled(vnDayIdx);
  }
  if (vnMinutes < endMin) {
    return isDayEnabled(vnDayIdx - 1);
  }
  return false;
}

/**
 * Xác định trạng thái bật/tắt đèn Flash Camera (`flash_led`: 0 | 1) khi gửi lệnh xem `cmd: 13`.
 * Mặc định tự động mở đèn (`1`) từ 18:00 tối đến 06:00 sáng hàng ngày (giờ Việt Nam GMT+7),
 * hỗ trợ danh sách lịch tùy chỉnh `flash_schedules` & chế độ bật/tắt trên Mobile App.
 */
export function resolveCameraFlashLed(
  params?: Record<string, any>,
  currentProperties?: Record<string, any>
): 0 | 1 {
  if (params?.flash_led === 1 || params?.flash_led === '1' || params?.flash_led === true) {
    return 1;
  }
  if (params?.flash_led === 0 || params?.flash_led === '0' || params?.flash_led === false) {
    return 0;
  }

  const props: Record<string, any> = {
    ...(currentProperties || {}),
    ...(params?.deviceProperties && typeof params.deviceProperties === 'object' ? params.deviceProperties : {}),
  };

  const mode = String(props.flash_mode || 'AUTO').trim().toUpperCase();
  if (mode === 'ON' || mode === 'ALWAYS_ON') return 1;
  if (mode === 'OFF' || mode === 'ALWAYS_OFF') return 0;

  if (props.flash_schedule_enabled === false) {
    return 0;
  }

  const vnNow = new Date(Date.now() + 7 * 3600 * 1000);
  const vnMinutes = vnNow.getUTCHours() * 60 + vnNow.getUTCMinutes();
  const vnDayIdx = (vnNow.getUTCDay() + 6) % 7; // 0=T2..6=CN

  const rawSchedules = props.flash_schedules;
  if (Array.isArray(rawSchedules) && rawSchedules.length > 0) {
    for (const item of rawSchedules) {
      if (!item || typeof item !== 'object') continue;
      if (item.enabled === false) continue;
      const st = String(item.startTime || item.start || '18:00');
      const et = String(item.endTime || item.end || '06:00');
      const days = item.selectedDays ?? item.days;
      if (isVietnamTimeInWindow(vnMinutes, vnDayIdx, st, et, days)) {
        return 1;
      }
    }
    return 0;
  }

  const defaultStart = String(props.flash_start_time || '18:00');
  const defaultEnd = String(props.flash_end_time || '06:00');
  return isVietnamTimeInWindow(vnMinutes, vnDayIdx, defaultStart, defaultEnd, props.flash_days) ? 1 : 0;
}

export function validateRegistryDraft(devices: DeviceProtocolDefinition[]): string[] {
  const errors: string[] = [];
  const prefixOwner = new Map<string, string>();

  for (const d of devices) {
    if (!d.name?.trim()) {
      errors.push(`Thiết bị [${d.id}] chưa nhập tên hiển thị.`);
    }
    if (!d.modelCode?.trim()) {
      errors.push(`Thiết bị "${d.name || d.id}" chưa nhập Mã Model.`);
    }

    const checkTopics = [
      d.pairing?.mqttOnboardTopic,
      d.control?.downlinkTopic,
      d.control?.uplinkTopic,
    ];
    for (const tp of checkTopics) {
      const clean = (tp || '').trim();
      if (clean === '#' || clean === '+/#' || clean === '+/+') {
        errors.push(`Thiết bị "${d.name}" chứa topic quá rộng "${clean}" (nguy hiểm trên EMQX công cộng).`);
      }
    }

    if (d.enabled) {
      for (const rawP of d.matchPrefixes || []) {
        const key = rawP.trim().toLowerCase();
        if (!key) continue;
        const existing = prefixOwner.get(key);
        if (existing && existing !== d.name) {
          errors.push(`Tiền tố "${rawP}" bị trùng giữa "${existing}" và "${d.name}".`);
        } else {
          prefixOwner.set(key, d.name);
        }
      }
    }
  }

  return errors;
}

export function computeRegistryDiff(
  baseDevices: DeviceProtocolDefinition[],
  draftDevices: DeviceProtocolDefinition[]
): string[] {
  const diffs: string[] = [];
  const baseMap = new Map(baseDevices.map((d) => [d.id, d]));
  const draftMap = new Map(draftDevices.map((d) => [d.id, d]));

  for (const d of draftDevices) {
    const old = baseMap.get(d.id);
    if (!old) {
      diffs.push(`[THÊM MỚI] Thiết bị "${d.name}" vào nhóm ${d.category} (tiền tố: ${d.matchPrefixes.join(', ') || 'trống'})`);
      continue;
    }

    if (old.name !== d.name) diffs.push(`[SỬA TÊN] "${old.name}" → "${d.name}"`);
    if (old.category !== d.category) diffs.push(`[${d.name}] Đổi nhóm: "${old.category}" → "${d.category}"`);
    if (old.modelCode !== d.modelCode) diffs.push(`[${d.name}] Đổi modelCode: "${old.modelCode}" → "${d.modelCode}"`);
    if (old.enabled !== d.enabled) diffs.push(`[${d.name}] Trạng thái: ${old.enabled ? 'Bật' : 'Tắt'} → ${d.enabled ? 'Bật' : 'Tắt'}`);
    if (old.description !== d.description) diffs.push(`[${d.name}] Cập nhật mô tả thiết bị`);

    if ((old.matchPrefixes || []).join('|') !== (d.matchPrefixes || []).join('|')) {
      diffs.push(`[${d.name}] Tiền tố nhận biết: [${old.matchPrefixes.join(', ')}] → [${d.matchPrefixes.join(', ')}]`);
    }
    if ((old.excludePrefixes || []).join('|') !== (d.excludePrefixes || []).join('|')) {
      diffs.push(`[${d.name}] Tiền tố loại trừ: [${old.excludePrefixes.join(', ')}] → [${d.excludePrefixes.join(', ')}]`);
    }

    const pairingFields: Array<[keyof DeviceProtocolDefinition['pairing'], string]> = [
      ['bleServiceUuid', 'BLE Service UUID'],
      ['bleRxCharUuid', 'BLE RX UUID'],
      ['bleTxCharUuid', 'BLE TX UUID'],
      ['blePayloadTemplate', 'Chuỗi nạp BLE (App → Mạch)'],
      ['bleReplyExpected', 'Phản hồi BLE (Mạch → App)'],
      ['softApTemplate', 'Chuỗi nạp SoftAP'],
      ['mqttOnboardTopic', 'Topic báo ghép nối'],
      ['mqttOnboardPayload', 'Payload báo ghép nối'],
      ['onlineVerifyMode', 'Kiểu xác nhận Online'],
      ['heartbeatSendTopic', 'Topic ping sống'],
      ['heartbeatSendCode', 'Mã ping sống'],
      ['heartbeatReplyTopic', 'Topic trả lời sống'],
      ['heartbeatReplyCode', 'Mã trả lời sống'],
      ['offlineTimeoutSec', 'Ngưỡng Offline (giây)'],
    ];
    for (const [field, label] of pairingFields) {
      if (String(old.pairing?.[field] ?? '') !== String(d.pairing?.[field] ?? '')) {
        diffs.push(`[${d.name}] Ghép nối • ${label}: "${old.pairing?.[field] ?? ''}" → "${d.pairing?.[field] ?? ''}"`);
      }
    }

    if (old.control.downlinkTopic !== d.control.downlinkTopic) {
      diffs.push(`[${d.name}] Topic gửi lệnh: "${old.control.downlinkTopic}" → "${d.control.downlinkTopic}"`);
    }
    if (old.control.uplinkTopic !== d.control.uplinkTopic) {
      diffs.push(`[${d.name}] Topic nhận ACK: "${old.control.uplinkTopic}" → "${d.control.uplinkTopic}"`);
    }
    if (old.control.ackMode !== d.control.ackMode) {
      diffs.push(`[${d.name}] Kiểu xác nhận lệnh: "${old.control.ackMode}" → "${d.control.ackMode}"`);
    }
    if (old.control.defaultTimeoutMs !== d.control.defaultTimeoutMs) {
      diffs.push(`[${d.name}] Timeout mặc định: ${old.control.defaultTimeoutMs}ms → ${d.control.defaultTimeoutMs}ms`);
    }

    if (JSON.stringify(old.control.offlineBle || {}) !== JSON.stringify(d.control.offlineBle || {})) {
      diffs.push(`[${d.name}] Cập nhật cấu hình Điều khiển Offline qua BLE`);
    }

    const oldCmdMap = new Map((old.control.commands || []).map((c) => [c.id, c]));
    const newCmdMap = new Map((d.control.commands || []).map((c) => [c.id, c]));
    for (const c of d.control.commands || []) {
      const oc = oldCmdMap.get(c.id);
      if (!oc) {
        diffs.push(`[${d.name}] Thêm lệnh "${c.label}" (${c.canonicalAction}: gửi "${c.sendCode}" → nhận "${c.expectedAckCodes}")`);
      } else if (
        oc.label !== c.label ||
        oc.canonicalAction !== c.canonicalAction ||
        oc.sendCode !== c.sendCode ||
        oc.expectedAckCodes !== c.expectedAckCodes ||
        oc.timeoutMs !== c.timeoutMs ||
        oc.note !== c.note
      ) {
        diffs.push(
          `[${d.name}] Sửa lệnh "${c.label}" (${c.canonicalAction}): gửi "${oc.sendCode}"→"${c.sendCode}", nhận "${oc.expectedAckCodes}"→"${c.expectedAckCodes}", timeout ${oc.timeoutMs}→${c.timeoutMs}ms`
        );
      }
    }
    for (const oc of old.control.commands || []) {
      if (!newCmdMap.has(oc.id)) {
        diffs.push(`[${d.name}] Xóa lệnh "${oc.label}" (${oc.canonicalAction})`);
      }
    }

    const oldEvtMap = new Map((old.uplinkEvents || []).map((e) => [e.id, e]));
    const newEvtMap = new Map((d.uplinkEvents || []).map((e) => [e.id, e]));
    for (const e of d.uplinkEvents || []) {
      const oe = oldEvtMap.get(e.id);
      if (!oe) {
        diffs.push(`[${d.name}] Thêm sự kiện đẩy lên "${e.name}" (${e.topic})`);
      } else if (
        oe.name !== e.name ||
        oe.topic !== e.topic ||
        oe.frequency !== e.frequency ||
        oe.payloadSample !== e.payloadSample ||
        oe.fieldMappingNote !== e.fieldMappingNote
      ) {
        diffs.push(`[${d.name}] Sửa sự kiện đẩy lên "${e.name}" (${e.topic})`);
      }
    }
    for (const oe of old.uplinkEvents || []) {
      if (!newEvtMap.has(oe.id)) {
        diffs.push(`[${d.name}] Xóa sự kiện đẩy lên "${oe.name}"`);
      }
    }
  }

  for (const old of baseDevices) {
    if (!draftMap.has(old.id)) {
      diffs.push(`[XÓA] Thiết bị "${old.name}" khỏi nhóm ${old.category}`);
    }
  }

  return diffs;
}

export interface DeviceMatchResult {
  matched: boolean;
  device: DeviceProtocolDefinition;
  matchedPrefix: string | null;
  categoryMeta: FixedCategoryMeta;
}

export interface ResolvedCommandSpec {
  device: DeviceProtocolDefinition;
  category: DeviceProtocolDefinition['category'];
  canonicalAction: string;
  downlinkTopic: string;
  uplinkTopic: string;
  actionCode: string;
  expectedAckCodes: string[];
  timeoutMs: number;
  ackMode: CommandAckMode;
  isSocket: boolean;
  isCamera: boolean;
  isBms: boolean;
  isMeter: boolean;
}

const CANONICAL_ALIASES: Record<string, string[]> = {
  OPEN: ['OPEN', 'OPEN_DOOR', 'UP'],
  CLOSE: ['CLOSE', 'CLOSE_DOOR', 'DOWN'],
  STOP: ['STOP', 'STOP_DOOR', 'DUNG'],
  RF_SETUP: ['RF_SETUP', 'RF_PAIR_NEW'],
  RF_CLEAR: ['RF_CLEAR', 'RF_CLEAR_ALL'],
  TURN_ON: ['TURN_ON', 'ON', 'METER_POWER_ON'],
  TURN_OFF: ['TURN_OFF', 'OFF', 'METER_POWER_OFF'],
  RESET: ['RESET', 'METER_RESET', 'CLEAR_ALERT'],
  DAILY_CLOSING: ['DAILY_CLOSING'],
  ACK_FAULT: ['ACK_FAULT', 'CONFIRM_ERROR', 'ACK_ERROR'],
  START_TELEMETRY: ['START_TELEMETRY', 'METER_STREAM_START'],
  STOP_TELEMETRY: ['STOP_TELEMETRY', 'METER_STREAM_STOP'],
  CONFIG_METER_LIMITS: ['CONFIG_METER_LIMITS', 'CONFIG_POWER_LIMIT', 'SET_METER_CONFIG'],
  CONFIG_POWER_LIMIT: ['CONFIG_POWER_LIMIT', 'CONFIG_METER_LIMITS'],
  STREAM_START: ['STREAM_START', 'START_STREAM', 'TAKE_SNAPSHOT'],
  STREAM_STOP: ['STREAM_STOP', 'STOP_STREAM'],
  PLAYBACK_START: ['PLAYBACK_START', 'CAMERA_PLAYBACK_START', 'SD_PLAYBACK'],
  PLAYBACK_STOP: ['PLAYBACK_STOP', 'CAMERA_PLAYBACK_STOP', 'SD_PLAYBACK_STOP'],
  RESET_FACTORY: ['RESET_FACTORY', 'FACTORY_RESET'],
};

function normalizeDevice(dev: DeviceProtocolDefinition): DeviceProtocolDefinition {
  const seed = INITIAL_V1_DEVICES.find((s) => s.id === dev.id);
  return {
    ...dev,
    matchPrefixes: Array.isArray(dev.matchPrefixes) ? dev.matchPrefixes : [],
    excludePrefixes: Array.isArray(dev.excludePrefixes) ? dev.excludePrefixes : [],
    pairing: {
      ...(seed?.pairing || {
        bleServiceUuid: '6E400001-B5A3-F393-E0A9-E50E24DCCA9E',
        bleRxCharUuid: '6E400002-B5A3-F393-E0A9-E50E24DCCA9E',
        bleTxCharUuid: '6E400003-B5A3-F393-E0A9-E50E24DCCA9E',
        blePayloadTemplate: 'onboard/{ssid}/{pass}/{userId}/{brokerIp}/{brokerPort}',
        bleReplyExpected: 'BLE TX trả về {hwId} → reboot',
        softApTemplate: 'GET http://192.168.4.1/?SSID={ssid}&PASS={pass}&USER={userId}&IP={brokerIp}&PORT={brokerPort}',
        mqttOnboardTopic: '{user}/{hwId}/onboard',
        mqttOnboardPayload: '1',
        onlineVerifyMode: 'ONBOARD_AND_PING' as const,
        heartbeatSendTopic: '{user}/{hwId}/sub/isonline',
        heartbeatSendCode: '295',
        heartbeatReplyTopic: '{user}/{hwId}/pub/isonline',
        heartbeatReplyCode: '295',
        offlineTimeoutSec: 30,
      }),
      ...(dev.pairing || {}),
    },
    control: {
      ...(seed?.control || {
        downlinkTopic: '{user}/{hwId}/sub/action',
        uplinkTopic: '{user}/{hwId}/pub/action',
        ackMode: 'STRICT_2WAY_ACK' as const,
        defaultTimeoutMs: 3500,
        commands: [],
        offlineBle: {
          supported: false,
          bleServiceUuid: '',
          bleRxCharUuid: '',
          bleTxCharUuid: '',
          sendTemplate: '',
          replyTemplate: '',
          note: '',
        },
      }),
      ...(dev.control || {}),
      commands: Array.isArray(dev.control?.commands) ? dev.control.commands : [],
      offlineBle: dev.control?.offlineBle || seed?.control.offlineBle || {
        supported: false,
        bleServiceUuid: '',
        bleRxCharUuid: '',
        bleTxCharUuid: '',
        sendTemplate: '',
        replyTemplate: '',
        note: '',
      },
    },
    uplinkEvents: Array.isArray(dev.uplinkEvents) ? dev.uplinkEvents : [],
  };
}

export class ProtocolRegistryService {
  private currentVersion: number = 1;
  private versions: ProtocolRegistryVersion[] = [];
  private activeDevices: DeviceProtocolDefinition[] = [];
  private updateListeners: Array<() => void> = [];

  constructor(private db: PostgresClient) {
    const seedVer: ProtocolRegistryVersion = {
      version: 1,
      title: 'Khởi tạo danh mục chuẩn (v1)',
      authorName: 'System Seed',
      reason: 'Khởi tạo 6 nhóm cố định & 14 thiết bị theo tài liệu làmmm.docx, PDF và firmware gốc.',
      createdAt: new Date().toISOString(),
      diffSummary: ['Khởi tạo 14 dòng thiết bị thuộc 6 nhóm cố định.'],
      devices: deepClone(INITIAL_V1_DEVICES),
    };
    this.versions = [seedVer];
    this.currentVersion = 1;
    this.activeDevices = deepClone(INITIAL_V1_DEVICES);
  }

  public onUpdate(listener: () => void) {
    this.updateListeners.push(listener);
  }

  private notifyListeners() {
    for (const fn of this.updateListeners) {
      try {
        fn();
      } catch (e: any) {
        console.warn('[ProtocolRegistry] Listener error:', e?.message);
      }
    }
  }

  /**
   * Khởi tạo bảng PostgreSQL device_protocol_versions & nạp toàn bộ phiên bản vào RAM.
   */
  public async init(): Promise<void> {
    if (!this.db.getConnected()) {
      console.log('[ProtocolRegistry] ⚠️ PostgreSQL chưa kết nối, chạy với bản seed v1 trong RAM.');
      return;
    }

    try {
      await this.db.query(`
        CREATE TABLE IF NOT EXISTS device_protocol_versions (
          version INTEGER PRIMARY KEY,
          title TEXT NOT NULL,
          author_name TEXT NOT NULL,
          reason TEXT NOT NULL,
          diff_summary JSONB NOT NULL DEFAULT '[]'::jsonb,
          devices_json JSONB NOT NULL,
          is_active BOOLEAN NOT NULL DEFAULT false,
          created_at TEXT NOT NULL
        );
      `);

      const existing = await this.db.query(
        `SELECT version, title, author_name, reason, diff_summary, devices_json, is_active, created_at
         FROM device_protocol_versions
         ORDER BY version ASC`
      );

      if (existing.rows.length === 0) {
        const seedVer = this.versions[0];
        await this.db.query(
          `INSERT INTO device_protocol_versions (version, title, author_name, reason, diff_summary, devices_json, is_active, created_at)
           VALUES ($1, $2, $3, $4, $5::jsonb, $6::jsonb, true, $7)
           ON CONFLICT (version) DO NOTHING`,
          [
            seedVer.version,
            seedVer.title,
            seedVer.authorName,
            seedVer.reason,
            JSON.stringify(seedVer.diffSummary),
            JSON.stringify(seedVer.devices),
            seedVer.createdAt,
          ]
        );
        console.log('[ProtocolRegistry] 🌱 Đã seed phiên bản v1 (14 dòng thiết bị) vào PostgreSQL.');
        this.notifyListeners();
        return;
      }

      const loaded: ProtocolRegistryVersion[] = existing.rows.map((r: any) => {
        const rawDevs = typeof r.devices_json === 'string' ? JSON.parse(r.devices_json) : (r.devices_json || []);
        const rawDiff = typeof r.diff_summary === 'string' ? JSON.parse(r.diff_summary) : (r.diff_summary || []);
        return {
          version: Number(r.version),
          title: String(r.title || `v${r.version}`),
          authorName: String(r.author_name || 'Dev'),
          reason: String(r.reason || ''),
          createdAt: String(r.created_at || new Date().toISOString()),
          diffSummary: Array.isArray(rawDiff) ? rawDiff : [],
          devices: Array.isArray(rawDevs) ? rawDevs.map(normalizeDevice) : deepClone(INITIAL_V1_DEVICES),
        };
      });

      const activeRow = existing.rows.find((r: any) => r.is_active === true);
      const activeVerNum = activeRow ? Number(activeRow.version) : loaded[loaded.length - 1].version;
      const activeVerObj = loaded.find((v) => v.version === activeVerNum) || loaded[loaded.length - 1];

      this.versions = loaded;
      this.currentVersion = activeVerObj.version;
      this.activeDevices = deepClone(activeVerObj.devices);

      console.log(
        `[ProtocolRegistry] ✅ Đã nạp ${loaded.length} phiên bản từ PostgreSQL (đang áp dụng v${this.currentVersion}, ${this.activeDevices.length} thiết bị).`
      );
      this.notifyListeners();
    } catch (e: any) {
      console.warn('[ProtocolRegistry] ⚠️ Không thể nạp bảng device_protocol_versions, dùng fallback v1:', e?.message);
    }
  }

  public getCurrentVersion(): number {
    return this.currentVersion;
  }

  public getActiveDevices(): DeviceProtocolDefinition[] {
    return this.activeDevices;
  }

  public getStoreState(): RegistryStoreState {
    return {
      currentVersion: this.currentVersion,
      versions: this.versions,
    };
  }

  public getPublicCatalog() {
    return {
      version: this.currentVersion,
      categories: FIXED_USER_CATEGORIES,
      devices: this.activeDevices.filter((d) => d.enabled),
    };
  }

  /**
   * Nhận diện dòng thiết bị từ Hardware ID dựa theo danh sách tiền tố động trong RAM.
   * Ưu tiên khớp tiền tố dài nhất trước (VD: "ocam" dài hơn "cam", "SmartSW" dài hơn "SW").
   */
  public matchDevice(rawHardwareId: string): DeviceMatchResult {
    const clean = (rawHardwareId || '').trim().toLowerCase();
    type Candidate = { device: DeviceProtocolDefinition; prefix: string; score: number };
    const candidates: Candidate[] = [];

    if (clean) {
      for (const d of this.activeDevices) {
        if (!d.enabled) continue;
        const isExcluded = (d.excludePrefixes || []).some(
          (ex) => ex.trim() && clean.includes(ex.trim().toLowerCase())
        );
        if (isExcluded) continue;

        for (const rawP of d.matchPrefixes || []) {
          const p = rawP.trim().toLowerCase();
          if (!p) continue;
          if (clean.startsWith(p)) {
            candidates.push({ device: d, prefix: rawP, score: p.length * 10 + 5 });
          } else if (clean.includes(p)) {
            candidates.push({ device: d, prefix: rawP, score: p.length * 10 });
          }
        }
      }
    }

    if (candidates.length > 0) {
      candidates.sort((a, b) => b.score - a.score);
      const best = candidates[0];
      const catMeta =
        FIXED_USER_CATEGORIES.find((c) => c.key === best.device.category) ||
        FIXED_USER_CATEGORIES[FIXED_USER_CATEGORIES.length - 1];
      return {
        matched: true,
        device: best.device,
        matchedPrefix: best.prefix,
        categoryMeta: catMeta,
      };
    }

    const fallback =
      this.activeDevices.find((d) => d.category === 'othersControl' && d.enabled) ||
      INITIAL_V1_DEVICES[INITIAL_V1_DEVICES.length - 1];
    const fallbackCat =
      FIXED_USER_CATEGORIES.find((c) => c.key === 'othersControl') ||
      FIXED_USER_CATEGORIES[FIXED_USER_CATEGORIES.length - 1];
    return {
      matched: false,
      device: fallback,
      matchedPrefix: null,
      categoryMeta: fallbackCat,
    };
  }

  public isKnownHardware(rawHardwareId: string): boolean {
    return this.matchDevice(rawHardwareId).matched;
  }

  public getDeviceClassification(rawHardwareId: string): {
    matched: boolean;
    device: DeviceProtocolDefinition;
    category: DeviceProtocolDefinition['category'];
    deviceType: string;
    modelCode: string;
    modelName: string;
    defaultCustomName: string;
  } {
    const m = this.matchDevice(rawHardwareId);
    const d = m.device;

    const deviceType =
      d.category === 'camera'
        ? 'Camera'
        : d.category === 'lightSwitch'
          ? 'Ổ cắm'
          : d.modelCode === 'SMART_METER_PRO'
            ? 'Công tơ điện tử'
            : d.modelCode === 'SMART_BMS_PRO'
              ? 'Hệ thống Pin BMS'
              : d.modelCode === 'SMART_UPS_PRO'
                ? 'Bộ lưu điện UPS'
                : d.category === 'environment'
                  ? 'Cảm biến môi trường'
                  : d.modelCode === 'DOOR_INWALL_ECO'
                    ? 'Cửa cuốn âm tường'
                    : d.modelCode === 'DOOR_GLSDOOR'
                      ? 'Cửa kính lùa'
                      : d.modelCode === 'DOOR_ROLLDOOR'
                        ? 'Cửa tay quay'
                        : d.category === 'rollerDoor'
                          ? 'Cửa cuốn chính'
                          : d.name || 'Thiết bị khác';

    const defaultCustomName =
      d.category === 'camera'
        ? `Camera ${rawHardwareId}`
        : d.category === 'lightSwitch'
          ? `Ổ cắm ${rawHardwareId}`
          : d.modelCode === 'SMART_METER_PRO'
            ? `Công tơ ${rawHardwareId}`
            : d.modelCode === 'SMART_BMS_PRO'
              ? `BMS ${rawHardwareId}`
              : d.modelCode === 'SMART_UPS_PRO'
                ? `UPS ${rawHardwareId}`
                : d.category === 'rollerDoor'
                  ? d.name
                  : `Thiết bị ${rawHardwareId}`;

    return {
      matched: m.matched,
      device: d,
      category: d.category,
      deviceType,
      modelCode: d.modelCode,
      modelName: d.name,
      defaultCustomName,
    };
  }

  /**
   * Tra cứu lệnh điều khiển động cho 1 thiết bị (mã gửi xuống, danh sách mã ACK kỳ vọng, timeout, ackMode).
   */
  public resolveCommandSpec(
    hardwareId: string,
    rawCommand: string,
    params?: Record<string, any>,
    currentProperties?: Record<string, any>
  ): ResolvedCommandSpec {
    const match = this.matchDevice(hardwareId);
    const d = match.device;
    const cmdTrim = (rawCommand || '').trim();
    const cmdUpper = cmdTrim.toUpperCase();

    const isSocket = d.category === 'lightSwitch';
    const isCamera = d.category === 'camera';
    const isBms = d.modelCode === 'SMART_BMS_PRO' || d.id === 'energy-bms' || hardwareId.toUpperCase().includes('BMS');
    const isMeter = !isBms && (d.modelCode === 'SMART_METER_PRO' || d.id === 'energy-smartmetter');

    // Chuyển đổi các lệnh toggle / tham số động trước khi tra bảng
    let effectiveCmd = cmdUpper;
    if (isSocket && cmdUpper === 'TOGGLE_RELAY') {
      const isCurrentlyOn =
        currentProperties?.is_relay_on === true || currentProperties?.relay_state === 'ON';
      effectiveCmd = isCurrentlyOn ? 'TURN_OFF' : 'TURN_ON';
    }
    if (isSocket && cmdUpper === 'TOGGLE_CHILD_LOCK') {
      const isCurrentlyLocked = currentProperties?.is_child_lock === true;
      effectiveCmd = isCurrentlyLocked ? 'UNLOCK' : 'LOCK';
    }

    // Tìm rule khớp trong device.control.commands
    const commands = d.control.commands || [];
    let matchedRule = commands.find((c) => {
      const ruleAction = c.canonicalAction.trim().toUpperCase();
      if (ruleAction === effectiveCmd) return true;
      const aliases = CANONICAL_ALIASES[ruleAction] || [];
      if (aliases.includes(effectiveCmd)) return true;
      if (c.sendCode.trim().toUpperCase() === cmdUpper) return true;
      return false;
    });

    // Riêng công tơ hỗ trợ cài đặt 4 ngưỡng bảo vệ (cmd: 9): max_voltage, min_voltage, max_current, max_power
    if (
      isMeter &&
      (effectiveCmd === 'CONFIG_METER_LIMITS' ||
        effectiveCmd === 'CONFIG_POWER_LIMIT' ||
        effectiveCmd === 'SET_METER_CONFIG' ||
        effectiveCmd === '9' ||
        params?.max_voltage !== undefined ||
        params?.min_voltage !== undefined ||
        params?.max_current !== undefined ||
        params?.max_power !== undefined ||
        params?.power_limit !== undefined)
    ) {
      const maxVoltage = Number(params?.max_voltage ?? currentProperties?.max_voltage ?? currentProperties?.default_max_voltage ?? 250);
      const minVoltage = Number(params?.min_voltage ?? currentProperties?.min_voltage ?? currentProperties?.default_min_voltage ?? 180);
      const maxCurrent = Number(params?.max_current ?? currentProperties?.max_current ?? currentProperties?.default_max_current ?? 30);
      const maxPower = Number(params?.max_power ?? params?.power_limit ?? currentProperties?.max_power ?? currentProperties?.default_max_power ?? 5000);
      return {
        device: d,
        category: d.category,
        canonicalAction: 'CONFIG_METER_LIMITS',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: JSON.stringify({
          cmd: 9,
          max_voltage: maxVoltage,
          min_voltage: minVoltage,
          max_current: maxCurrent,
          max_power: maxPower,
        }),
        expectedAckCodes: ['9', '9/OK', '{"cmd":9}'],
        timeoutMs: matchedRule?.timeoutMs || d.control.defaultTimeoutMs || 3500,
        ackMode: 'STRICT_2WAY_ACK',
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    // Riêng BMS: gửi thẳng chuỗi thô như SET_LFP, SET_LIION, SET_LTO, CFG:..., CLEAR_LOG (nhưng vẫn cho phép sửa sendCode nếu khớp rule)
    if (isBms) {
      const bmsActionCode = matchedRule && matchedRule.sendCode.trim() && !matchedRule.sendCode.includes('{')
        ? matchedRule.sendCode.trim()
        : cmdTrim;
      return {
        device: d,
        category: d.category,
        canonicalAction: matchedRule?.canonicalAction?.trim().toUpperCase() || effectiveCmd,
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: bmsActionCode,
        expectedAckCodes: matchedRule ? splitExpectedAckCodes(matchedRule.expectedAckCodes, '') : [],
        timeoutMs: matchedRule?.timeoutMs || d.control.defaultTimeoutMs || 3500,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    // Xử lý lệnh Học RF (cmd 11) và Xóa RF (cmd 12) của Cửa cuốn trung tâm theo chuẩn JSON:
    // - Học RF: {"cmd":11} -> phản hồi {"cmd":11,"rfId":"..."}
    // - Xóa RF: {"cmd":12,"rfId":"<rfId>"} (xóa 1) hoặc {"cmd":12,"rfId":12} (xóa tất cả)
    const isCentralDoor = d.modelCode === 'DOOR_HUB_WIFRFTT' || d.id === 'door-hub-wifirf-tt';
    if (isCentralDoor && (effectiveCmd === 'RF_SETUP' || effectiveCmd === 'RF_PAIR_NEW' || matchedRule?.canonicalAction?.toUpperCase() === 'RF_SETUP')) {
      return {
        device: d,
        category: d.category,
        canonicalAction: 'RF_SETUP',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: JSON.stringify({ cmd: 11 }),
        expectedAckCodes: ['11', '11/OK', '{"cmd":11}'],
        timeoutMs: 10000,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    if (isCentralDoor && (effectiveCmd === 'RF_CLEAR' || effectiveCmd === 'RF_CLEAR_ALL' || effectiveCmd === 'RF_DELETE_ONE' || matchedRule?.canonicalAction?.toUpperCase() === 'RF_CLEAR')) {
      const rawRfId = params?.rfId ?? params?.rf_id;
      const rfIdPayload = (rawRfId === undefined || rawRfId === null || String(rawRfId).trim() === '' || String(rawRfId).trim() === '12' || effectiveCmd === 'RF_CLEAR_ALL')
        ? 12
        : String(rawRfId).trim();
      return {
        device: d,
        category: d.category,
        canonicalAction: 'RF_CLEAR',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: JSON.stringify({ cmd: 12, rfId: rfIdPayload }),
        expectedAckCodes: ['12', '12/OK', '{"cmd":12}'],
        timeoutMs: matchedRule?.timeoutMs || 10000,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    // Xử lý lệnh Camera (cmd 13 bật xem kèm flash_led: 0|1 theo lịch trình đèn; cmd 14 tắt xem)
    if (
      isCamera &&
      (effectiveCmd === 'STREAM_START' ||
        effectiveCmd === 'START_STREAM' ||
        cmdTrim === '13' ||
        matchedRule?.canonicalAction?.toUpperCase() === 'STREAM_START') &&
      effectiveCmd !== 'TAKE_SNAPSHOT'
    ) {
      const flashLed = resolveCameraFlashLed(params, currentProperties);
      const jsonCmd13 = JSON.stringify({ cmd: 13, flash_led: flashLed });
      return {
        device: d,
        category: d.category,
        canonicalAction: 'STREAM_START',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: jsonCmd13,
        expectedAckCodes: [jsonCmd13, '{"cmd":13}', '13', '13/OK'],
        timeoutMs: matchedRule?.timeoutMs || d.control.defaultTimeoutMs || 5000,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    if (
      isCamera &&
      (effectiveCmd === 'STREAM_STOP' ||
        effectiveCmd === 'STOP_STREAM' ||
        cmdTrim === '14' ||
        matchedRule?.canonicalAction?.toUpperCase() === 'STREAM_STOP')
    ) {
      return {
        device: d,
        category: d.category,
        canonicalAction: 'STREAM_STOP',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: '14',
        expectedAckCodes: ['14', '14/OK', '{"cmd":14}'],
        timeoutMs: matchedRule?.timeoutMs || d.control.defaultTimeoutMs || 5000,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    // Xử lý lệnh Xem lại lịch sử từ thẻ SD Camera (cmd 15: mở/tua cửa sổ ±30p; cmd 16: đóng phiên playback)
    if (
      isCamera &&
      (effectiveCmd === 'PLAYBACK_START' ||
        effectiveCmd === 'CAMERA_PLAYBACK_START' ||
        effectiveCmd === 'SD_PLAYBACK' ||
        cmdTrim === '15' ||
        matchedRule?.canonicalAction?.toUpperCase() === 'PLAYBACK_START')
    ) {
      const vnNow = new Date(Date.now() + 7 * 3600 * 1000);
      const defaultDate = vnNow.toISOString().slice(0, 10);
      const defaultAnchor = `${String(vnNow.getUTCHours()).padStart(2, '0')}:${String(vnNow.getUTCMinutes()).padStart(2, '0')}`;
      const dateStr = String(params?.date || defaultDate).trim();
      const anchorStr = String(params?.anchor || defaultAnchor).trim();
      const windowMin = Number(params?.window_min ?? params?.windowMin ?? 30) || 30;
      const jsonCmd15 = JSON.stringify({
        cmd: 15,
        date: dateStr,
        anchor: anchorStr,
        window_min: windowMin,
      });
      return {
        device: d,
        category: d.category,
        canonicalAction: 'PLAYBACK_START',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: jsonCmd15,
        expectedAckCodes: ['15', '15/OK', '{"cmd":15}'],
        timeoutMs: matchedRule?.timeoutMs || 6000,
        ackMode: 'STRICT_2WAY_ACK',
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    if (
      isCamera &&
      (effectiveCmd === 'PLAYBACK_STOP' ||
        effectiveCmd === 'CAMERA_PLAYBACK_STOP' ||
        effectiveCmd === 'SD_PLAYBACK_STOP' ||
        cmdTrim === '16' ||
        matchedRule?.canonicalAction?.toUpperCase() === 'PLAYBACK_STOP')
    ) {
      return {
        device: d,
        category: d.category,
        canonicalAction: 'PLAYBACK_STOP',
        downlinkTopic: d.control.downlinkTopic,
        uplinkTopic: d.control.uplinkTopic,
        actionCode: '16',
        expectedAckCodes: ['16', '16/OK', '{"cmd":16}'],
        timeoutMs: matchedRule?.timeoutMs || d.control.defaultTimeoutMs || 5000,
        ackMode: d.control.ackMode,
        isSocket,
        isCamera,
        isBms,
        isMeter,
      };
    }

    const actionCode = matchedRule ? matchedRule.sendCode.trim() : cmdTrim;
    const canonicalAction = matchedRule ? matchedRule.canonicalAction.trim().toUpperCase() : effectiveCmd;
    const expectedAckCodes = matchedRule
      ? splitExpectedAckCodes(matchedRule.expectedAckCodes, actionCode)
      : [actionCode];
    const timeoutMs =
      matchedRule?.timeoutMs && matchedRule.timeoutMs > 0
        ? matchedRule.timeoutMs
        : (d.control.defaultTimeoutMs || 3500);

    return {
      device: d,
      category: d.category,
      canonicalAction,
      downlinkTopic: d.control.downlinkTopic,
      uplinkTopic: d.control.uplinkTopic,
      actionCode,
      expectedAckCodes,
      timeoutMs,
      ackMode: d.control.ackMode,
      isSocket,
      isCamera,
      isBms,
      isMeter,
    };
  }

  /**
   * Từ payload phản hồi thực tế của thiết bị (VD "1", '{"cmd":1}', "13", "99"...),
   * suy ngược ra canonicalAction (OPEN, CLOSE, STOP, TURN_ON, TURN_OFF...) dựa theo bảng lệnh động trong Registry.
   */
  public resolveCanonicalActionFromUplink(
    hardwareId: string,
    rawPayload: string
  ): string | null {
    const clean = (rawPayload || '').trim();
    if (!clean) return null;
    const cleanLower = clean.toLowerCase();

    let extractedVal: string | null = null;
    if (clean.startsWith('{') && clean.endsWith('}')) {
      try {
        const parsed = JSON.parse(clean);
        const cand = parsed.cmd ?? parsed.action ?? parsed.code;
        if (cand !== undefined && cand !== null) {
          extractedVal = String(cand).trim().toLowerCase();
        }
      } catch (_) {}
    }

    let strippedLower = cleanLower;
    if (strippedLower.endsWith('/ok') || strippedLower.endsWith('_ok')) {
      strippedLower = strippedLower.slice(0, -3).trim();
    }
    if (strippedLower.includes('/')) {
      strippedLower = strippedLower.split('/').filter(Boolean).pop() || strippedLower;
    }

    const { device } = this.matchDevice(hardwareId);
    for (const cmd of device.control.commands || []) {
      const sendLower = (cmd.sendCode || '').trim().toLowerCase();
      const ackList = splitExpectedAckCodes(cmd.expectedAckCodes, cmd.sendCode).map((x) =>
        x.trim().toLowerCase()
      );
      if (
        cleanLower === sendLower ||
        strippedLower === sendLower ||
        ackList.includes(cleanLower) ||
        ackList.includes(strippedLower) ||
        (extractedVal !== null && (extractedVal === sendLower || ackList.includes(extractedVal)))
      ) {
        return cmd.canonicalAction.trim().toUpperCase();
      }
    }
    return null;
  }

  /**
   * Kiểm tra 1 topic thực tế có phải là kênh Downlink (Backend → Thiết bị) của bất kỳ thiết bị nào trong Registry không,
   * để MqttGateway bỏ qua gói tin echo ngược lại từ Broker.
   */
  public isDownlinkTopic(actualTopic: string): boolean {
    const clean = (actualTopic || '').trim();
    if (!clean) return false;
    const lower = clean.toLowerCase();
    if (
      lower.includes('/sub/') ||
      lower.endsWith('/command') ||
      lower.endsWith('/cmd') ||
      lower.endsWith('/set')
    ) {
      return true;
    }

    for (const d of this.activeDevices) {
      if (!d.enabled) continue;
      if (
        d.control.downlinkTopic &&
        this.matchTopicTemplate(d.control.downlinkTopic, clean).matched
      ) {
        return true;
      }
      if (
        d.pairing.heartbeatSendTopic &&
        this.matchTopicTemplate(d.pairing.heartbeatSendTopic, clean).matched
      ) {
        return true;
      }
    }
    return false;
  }

  /**
   * Biến 1 hoặc nhiều topic template (phân tách bằng "|") thành danh sách MQTT subscribe wildcard an toàn.
   */
  public templateToSubscribePatterns(template: string): string[] {
    const rawList = String(template || '')
      .split('|')
      .map((s) => s.trim())
      .filter(Boolean);
    const out: string[] = [];
    for (const item of rawList) {
      const p = this.templateToSubscribePattern(item);
      if (p) out.push(p);
    }
    return out;
  }

  /**
   * Biến 1 topic template (VD "{user}/{hwId}/pub/action" hay "custom/{hwId}/ack") thành MQTT subscribe wildcard an toàn.
   */
  public templateToSubscribePattern(template: string): string | null {
    const clean = (template || '').trim();
    if (!clean) return null;
    if (clean.startsWith('(') || clean.toUpperCase().startsWith('HTTP')) return null;

    const pattern = clean
      .replace(/\{user_32chars\}/g, '+')
      .replace(/\{userId\}/g, '+')
      .replace(/\{user\}/g, '+')
      .replace(/\{hwId\}/g, '+');

    // Chặn các wildcard quá rộng trên EMQX công cộng
    const segs = pattern.split('/').filter(Boolean);
    if (segs.length < 2) return null;
    if (pattern === '#' || pattern === '+/#' || pattern === '+/+' || pattern === '+/+/+') return null;
    if (segs.every((s) => s === '+' || s === '#')) return null;

    return pattern;
  }

  /**
   * Tổng hợp toàn bộ danh sách MQTT Topic cần subscribe từ cả danh mục động lẫn các kênh chuẩn Austec.
   */
  public getSubscribeTopics(): string[] {
    const topics = new Set<string>([
      'USR-330967/#',
      'amtuong/#',
      'austec/#',
      '+/+/pub/#',
      '+/+/onboard',
      '+/+/sub/action',
      'devices/+/camera/#',
      'devices/+/status',
      'esp32/+/status',
      'esp32/+/photo',
      '$SYS/brokers/+/clients/+/connected',
      '$SYS/brokers/+/clients/+/disconnected',
    ]);

    for (const d of this.activeDevices) {
      if (!d.enabled) continue;
      const rawTemplates = [
        d.pairing.mqttOnboardTopic,
        d.pairing.heartbeatReplyTopic,
        d.control.uplinkTopic,
        ...(d.uplinkEvents || []).map((e) => e.topic),
      ];
      for (const tpl of rawTemplates) {
        for (const pat of this.templateToSubscribePatterns(tpl)) {
          topics.add(pat);
        }
      }
    }

    return Array.from(topics);
  }

  /**
   * Kiểm tra 1 topic thực tế nhận từ EMQX có khớp với 1 topic template nào không (và trích xuất user, hwId).
   */
  public matchTopicTemplate(
    template: string,
    actualTopic: string
  ): { matched: boolean; user?: string; hwId?: string } {
    const rawTemplates = String(template || '')
      .split('|')
      .map((s) => s.trim())
      .filter(Boolean);
    const actParts = (actualTopic || '').trim().split('/').filter(Boolean);

    for (const tpl of rawTemplates) {
      if (!tpl || tpl.startsWith('(') || tpl.toUpperCase().startsWith('HTTP')) {
        continue;
      }
      const tplParts = tpl.split('/').filter(Boolean);
      if (tplParts.length !== actParts.length) continue;

      let user: string | undefined;
      let hwId: string | undefined;
      let ok = true;

      for (let i = 0; i < tplParts.length; i++) {
        const t = tplParts[i];
        const a = actParts[i];
        if (t === '{user}' || t === '{user_32chars}' || t === '{userId}') {
          user = a;
        } else if (t === '{hwId}') {
          hwId = a;
        } else if (t !== '+' && t.toLowerCase() !== a.toLowerCase()) {
          ok = false;
          break;
        }
      }

      if (ok) {
        return { matched: true, user, hwId };
      }
    }

    return { matched: false };
  }

  /**
   * Dò xem gói tin MQTT đến có khớp với topic tùy chỉnh (onboard / heartbeatReply / control.uplinkTopic / uplinkEvents)
   * của bất kỳ thiết bị nào trong Danh mục hay không.
   */
  public findCustomUplinkMatch(actualTopic: string): {
    kind: 'ONBOARD' | 'HEARTBEAT' | 'CONTROL_UPLINK' | 'UPLINK_EVENT';
    device: DeviceProtocolDefinition;
    hwId: string;
    user?: string;
    eventName?: string;
  } | null {
    for (const d of this.activeDevices) {
      if (!d.enabled) continue;

      const checks: Array<{
        kind: 'ONBOARD' | 'HEARTBEAT' | 'CONTROL_UPLINK' | 'UPLINK_EVENT';
        tpl: string;
        eventName?: string;
      }> = [
        { kind: 'ONBOARD', tpl: d.pairing.mqttOnboardTopic },
        { kind: 'HEARTBEAT', tpl: d.pairing.heartbeatReplyTopic },
        { kind: 'CONTROL_UPLINK', tpl: d.control.uplinkTopic },
        ...(d.uplinkEvents || []).map((ev) => ({
          kind: 'UPLINK_EVENT' as const,
          tpl: ev.topic,
          eventName: ev.name,
        })),
      ];

      for (const ch of checks) {
        const res = this.matchTopicTemplate(ch.tpl, actualTopic);
        if (res.matched && res.hwId) {
          // Xác nhận hwId thực sự khớp tiền tố của dòng thiết bị này
          const devMatch = this.matchDevice(res.hwId);
          if (devMatch.device.id === d.id || !devMatch.matched) {
            return {
              kind: ch.kind,
              device: d,
              hwId: res.hwId,
              user: res.user,
              eventName: ch.eventName,
            };
          }
        }
      }
    }
    return null;
  }

  /**
   * Render 1 topic template thành tập các topic thực tế với các biến thể prefix (hỗ trợ 32 ký tự EEPROM).
   */
  public renderTopicsForDevice(
    template: string,
    hwId: string,
    userPrefixes: Iterable<string>
  ): string[] {
    const tpl = (template || '').trim();
    if (!tpl || tpl.startsWith('(') || tpl.toUpperCase().startsWith('HTTP')) return [];

    const out = new Set<string>();
    const usesUser = tpl.includes('{user}') || tpl.includes('{user_32chars}') || tpl.includes('{userId}');

    if (!usesUser) {
      out.add(tpl.replace(/\{hwId\}/g, hwId));
      return Array.from(out);
    }

    for (const rawPrefix of userPrefixes) {
      const p = (rawPrefix || '').trim();
      if (!p) continue;
      const p32 = p.length > 32 ? p.slice(0, 32) : p;
      out.add(
        tpl
          .replace(/\{user_32chars\}/g, p32)
          .replace(/\{userId\}/g, p)
          .replace(/\{user\}/g, p)
          .replace(/\{hwId\}/g, hwId)
      );
      if (p.length > 32 && !tpl.includes('{user_32chars}')) {
        out.add(
          tpl
            .replace(/\{userId\}/g, p32)
            .replace(/\{user\}/g, p32)
            .replace(/\{hwId\}/g, hwId)
        );
      }
    }

    return Array.from(out);
  }

  /**
   * Phát hành phiên bản mới (v + 1), lưu snapshot vào PostgreSQL, nạp vào RAM và kích hoạt EMQX subscribe mới.
   */
  public async publishNewVersion(input: {
    title: string;
    authorName: string;
    reason: string;
    devices: DeviceProtocolDefinition[];
  }): Promise<{ success: boolean; version?: ProtocolRegistryVersion; errors?: string[] }> {
    const title = (input.title || '').trim();
    const authorName = (input.authorName || '').trim();
    const reason = (input.reason || '').trim();

    if (!title || !authorName || !reason) {
      return { success: false, errors: ['Vui lòng nhập đầy đủ Tên bản cập nhật, Người thực hiện và Lý do thay đổi.'] };
    }

    const normalizedDevices = (input.devices || []).map(normalizeDevice);
    const errors = validateRegistryDraft(normalizedDevices);
    if (errors.length > 0) {
      return { success: false, errors };
    }

    const diffSummary = computeRegistryDiff(this.activeDevices, normalizedDevices);
    if (diffSummary.length === 0) {
      return { success: false, errors: ['Không có thay đổi nào so với phiên bản đang áp dụng.'] };
    }

    const maxVer = this.versions.reduce((acc, v) => Math.max(acc, v.version), 0);
    const nextVersion: ProtocolRegistryVersion = {
      version: maxVer + 1,
      title,
      authorName,
      reason,
      createdAt: new Date().toISOString(),
      diffSummary,
      devices: deepClone(normalizedDevices),
    };

    if (this.db.getConnected()) {
      try {
        await this.db.transaction(async (client) => {
          await client.query(`UPDATE device_protocol_versions SET is_active = false WHERE is_active = true`);
          await client.query(
            `INSERT INTO device_protocol_versions (version, title, author_name, reason, diff_summary, devices_json, is_active, created_at)
             VALUES ($1, $2, $3, $4, $5::jsonb, $6::jsonb, true, $7)`,
            [
              nextVersion.version,
              nextVersion.title,
              nextVersion.authorName,
              nextVersion.reason,
              JSON.stringify(nextVersion.diffSummary),
              JSON.stringify(nextVersion.devices),
              nextVersion.createdAt,
            ]
          );
        });
      } catch (e: any) {
        return { success: false, errors: [`Lỗi lưu phiên bản vào PostgreSQL: ${e?.message || e}`] };
      }
    }

    this.versions = [...this.versions, nextVersion];
    this.currentVersion = nextVersion.version;
    this.activeDevices = deepClone(nextVersion.devices);

    console.log(
      `[ProtocolRegistry] 🚀 Đã phát hành phiên bản v${nextVersion.version} (${nextVersion.title}) bởi ${nextVersion.authorName} — ${diffSummary.length} thay đổi.`
    );
    this.notifyListeners();

    return { success: true, version: nextVersion };
  }
}

