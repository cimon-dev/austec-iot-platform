import crypto from 'crypto';
import { Request, Response } from 'express';
import { Controller, Delete, Get, Post } from '../../core/decorators/index.js';
import { authenticate } from '../../core/middlewares/auth.middleware.js';
import { createRateLimiter } from '../../core/middlewares/security.middleware.js';
import { ProtocolRegistryService } from './protocol-registry.service.js';

const devPinLimiter = createRateLimiter({
  windowMs: 15 * 60 * 1000,
  max: 40,
  keyPrefix: 'dev-pin',
  message: 'Thử mã PIN Dev quá nhiều lần. Vui lòng thử lại sau.',
});

function redactSensitiveBlePayload(raw: string): string {
  // Che mật khẩu Wi-Fi trong chuỗi BLE onboarding: onboard/{ssid}/{pass}/{user}/{ip}/{port} hoặc {ssid},{pass},...
  if (/^onboard\//i.test(raw)) {
    const parts = raw.split('/');
    if (parts.length >= 3) {
      parts[2] = '******';
      return parts.join('/');
    }
  }
  if (/^PAIR:/i.test(raw)) {
    const rest = raw.slice(5).split(',');
    if (rest.length >= 2) {
      rest[1] = '******';
      return `PAIR:${rest.join(',')}`;
    }
  }
  return raw.replace(/("pass(?:word)?"\s*:\s*")([^"]*)(")/gi, '$1******$3');
}

export interface BleDebugLogEntry {
  id: string;
  timestamp: string;
  timestampMs: number;
  direction: 'OUTGOING' | 'INCOMING' | 'INFO';
  hardwareId: string;
  deviceName?: string;
  phase: 'ONBOARD' | 'CONTROL' | 'RAW';
  charUuid?: string;
  payload: string;
  status?: 'OK' | 'ERROR' | 'INFO';
  latencyMs?: number;
  appPlatform?: string;
}

const MAX_BLE_LOGS = 400;
const bleDebugLogs: BleDebugLogEntry[] = [];

function normalizeBleLogItem(raw: any): BleDebugLogEntry | null {
  if (!raw || typeof raw !== 'object') return null;
  const payload = redactSensitiveBlePayload(String(raw.payload ?? '').slice(0, 2048));
  const hardwareId = String(raw.hardwareId ?? raw.hwId ?? 'UNKNOWN').trim().slice(0, 120) || 'UNKNOWN';
  if (!payload && !raw.status) return null;

  const tsMs = typeof raw.timestampMs === 'number' && Number.isFinite(raw.timestampMs)
    ? raw.timestampMs
    : Date.now();
  const d = new Date(tsMs);
  const timeStr = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}:${String(d.getSeconds()).padStart(2, '0')}.${String(d.getMilliseconds()).padStart(3, '0')}`;

  const dirRaw = String(raw.direction || '').toUpperCase();
  const direction: BleDebugLogEntry['direction'] =
    dirRaw === 'INCOMING' ? 'INCOMING' : dirRaw === 'INFO' ? 'INFO' : 'OUTGOING';

  const phaseRaw = String(raw.phase || '').toUpperCase();
  const phase: BleDebugLogEntry['phase'] =
    phaseRaw === 'ONBOARD' ? 'ONBOARD' : phaseRaw === 'RAW' ? 'RAW' : 'CONTROL';

  const statusRaw = String(raw.status || '').toUpperCase();
  const status: BleDebugLogEntry['status'] =
    statusRaw === 'ERROR' ? 'ERROR' : statusRaw === 'INFO' ? 'INFO' : 'OK';

  return {
    id: `${tsMs}-${Math.random().toString(36).slice(2, 8)}`,
    timestamp: String(raw.timestamp || timeStr),
    timestampMs: tsMs,
    direction,
    hardwareId,
    deviceName: raw.deviceName ? String(raw.deviceName).slice(0, 120) : undefined,
    phase,
    charUuid: raw.charUuid ? String(raw.charUuid).slice(0, 64) : undefined,
    payload,
    status,
    latencyMs: typeof raw.latencyMs === 'number' ? Math.round(raw.latencyMs) : undefined,
    appPlatform: raw.appPlatform ? String(raw.appPlatform).slice(0, 32) : undefined,
  };
}

function verifyDevPin(req: Request): { ok: boolean; status?: number; error?: string } {
  const configuredPin = (process.env.DEV_PROTOCOL_PIN || '').trim();
  if (!configuredPin) {
    return {
      ok: false,
      status: 403,
      error: 'API quản trị giao thức Dev bị khóa trên môi trường này (chưa cấu hình DEV_PROTOCOL_PIN trong backend/.env).',
    };
  }

  // Chỉ nhận PIN qua header x-dev-pin (KHÔNG nhận qua query string ?pin= tránh lộ vào server logs)
  const provided = String(req.headers['x-dev-pin'] || '').trim();
  if (!provided) {
    return { ok: false, status: 401, error: 'Thiếu mã PIN Dev (header x-dev-pin).' };
  }

  const bufA = Buffer.from(provided, 'utf-8');
  const bufB = Buffer.from(configuredPin, 'utf-8');
  if (bufA.length !== bufB.length || !crypto.timingSafeEqual(bufA, bufB)) {
    return { ok: false, status: 401, error: 'Mã PIN Dev không chính xác.' };
  }

  return { ok: true };
}

@Controller()
export class ProtocolRegistryController {
  constructor(private registryService: ProtocolRegistryService) {}

  /**
   * GET /api/protocols/catalog
   * API công khai (chỉ đọc) cho Mobile App & Web Customer tự đồng bộ danh sách tiền tố nhận diện,
   * UUID BLE, mẫu chuỗi nạp Wi-Fi và cấu hình điều khiển Offline BLE mới nhất mà không cần build lại App.
   */
  @Get('/protocols/catalog')
  public async getPublicCatalog(_req: Request, res: Response) {
    res.json({
      success: true,
      ...this.registryService.getPublicCatalog(),
    });
  }

  /**
   * GET /api/dev/protocols/versions
   * Trả về toàn bộ lịch sử phiên bản (v1, v2, v3...) cho trang Dev local (/protocol).
   */
  @Get('/dev/protocols/versions', devPinLimiter)
  public async getDevVersions(req: Request, res: Response) {
    const auth = verifyDevPin(req);
    if (!auth.ok) {
      res.status(auth.status || 401).json({ success: false, error: auth.error });
      return;
    }

    res.json({
      success: true,
      ...this.registryService.getStoreState(),
    });
  }

  /**
   * POST /api/dev/protocols/versions
   * Xác nhận cập nhật tổng thể → lưu phiên bản mới (+1) vào PostgreSQL & hot-reload RAM + EMQX ngay lập tức.
   */
  @Post('/dev/protocols/versions', devPinLimiter)
  public async publishDevVersion(req: Request, res: Response) {
    const auth = verifyDevPin(req);
    if (!auth.ok) {
      res.status(auth.status || 401).json({ success: false, error: auth.error });
      return;
    }

    try {
      const { title, authorName, reason, devices } = req.body || {};
      const result = await this.registryService.publishNewVersion({
        title,
        authorName,
        reason,
        devices,
      });

      if (!result.success) {
        res.status(400).json({
          success: false,
          error: result.errors?.[0] || 'Không thể phát hành phiên bản mới.',
          errors: result.errors || [],
        });
        return;
      }

      res.json({
        success: true,
        version: result.version,
        ...this.registryService.getStoreState(),
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e?.message || 'Lỗi máy chủ khi lưu phiên bản.' });
    }
  }

  /**
   * POST /api/protocols/ble-logs
   * Mobile App gửi log giao tiếp BLE (RX gửi xuống & TX mạch trả về) để soi realtime trên /protocol
   * kể cả khi mạch phần cứng đang offline (chỉ cần điện thoại có mạng).
   */
  @Post('/protocols/ble-logs', authenticate)
  public async ingestBleLogs(req: Request, res: Response) {
    const body = req.body || {};
    const items = Array.isArray(body.logs) ? body.logs : [body];
    let added = 0;

    for (const item of items) {
      const normalized = normalizeBleLogItem(item);
      if (!normalized) continue;
      bleDebugLogs.unshift(normalized);
      added++;
    }

    if (bleDebugLogs.length > MAX_BLE_LOGS) {
      bleDebugLogs.length = MAX_BLE_LOGS;
    }

    res.json({ success: true, added, total: bleDebugLogs.length });
  }

  /**
   * GET /api/dev/protocols/ble-logs
   * Trang /protocol poll danh sách gói BLE mới nhất.
   */
  @Get('/dev/protocols/ble-logs', devPinLimiter)
  public async getDevBleLogs(req: Request, res: Response) {
    const auth = verifyDevPin(req);
    if (!auth.ok) {
      res.status(auth.status || 401).json({ success: false, error: auth.error });
      return;
    }

    const sinceMs = Number(req.query.sinceMs || 0);
    const limit = Math.min(Math.max(Number(req.query.limit || 250), 1), MAX_BLE_LOGS);
    const filtered = sinceMs > 0
      ? bleDebugLogs.filter((l) => l.timestampMs > sinceMs)
      : bleDebugLogs;

    res.json({
      success: true,
      logs: filtered.slice(0, limit),
      total: bleDebugLogs.length,
    });
  }

  /**
   * DELETE /api/dev/protocols/ble-logs
   * Xóa bộ đệm log BLE trên Backend.
   */
  @Delete('/dev/protocols/ble-logs', devPinLimiter)
  public async clearDevBleLogs(req: Request, res: Response) {
    const auth = verifyDevPin(req);
    if (!auth.ok) {
      res.status(auth.status || 401).json({ success: false, error: auth.error });
      return;
    }
    bleDebugLogs.length = 0;
    res.json({ success: true, total: 0 });
  }
}

