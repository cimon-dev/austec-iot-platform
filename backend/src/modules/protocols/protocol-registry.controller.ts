import crypto from 'crypto';
import { Request, Response } from 'express';
import { Controller, Get, Post } from '../../core/decorators/index.js';
import { ProtocolRegistryService } from './protocol-registry.service.js';

function verifyDevPin(req: Request): { ok: boolean; status?: number; error?: string } {
  const configuredPin = (process.env.DEV_PROTOCOL_PIN || '').trim();
  if (!configuredPin) {
    return {
      ok: false,
      status: 403,
      error: 'API quản trị giao thức Dev bị khóa trên môi trường này (chưa cấu hình DEV_PROTOCOL_PIN trong backend/.env).',
    };
  }

  const provided = String(req.headers['x-dev-pin'] || req.query.pin || '').trim();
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
  @Get('/dev/protocols/versions')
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
  @Post('/dev/protocols/versions')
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
}

