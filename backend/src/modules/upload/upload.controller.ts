import { Response } from 'express';
import multer from 'multer';
import { Controller, Post } from '../../core/decorators/index.js';
import { authenticate, AuthenticatedRequest } from '../../core/middlewares/auth.middleware.js';
import { createRateLimiter } from '../../core/middlewares/security.middleware.js';
import { storageService } from '../../core/storage/cloudflare-r2.service.js';

const uploadLimiter = createRateLimiter({
  windowMs: 15 * 60 * 1000,
  max: 60,
  keyPrefix: 'upload',
  message: 'Bạn tải tệp quá nhanh. Vui lòng chờ một lát.',
});

const ALLOWED_IMAGE_MIMES = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
  'image/bmp',
  'image/heic',
  'image/heif',
]);

const ALLOWED_ATTACHMENT_MIMES = new Set([
  ...ALLOWED_IMAGE_MIMES,
  'video/mp4',
  'video/quicktime',
  'video/webm',
  'video/3gpp',
  'audio/mpeg',
  'audio/mp4',
  'audio/wav',
  'audio/ogg',
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'application/zip',
]);

function sanitizeFolder(raw: unknown, fallback: string): string {
  const clean = String(raw || fallback)
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]/g, '')
    .slice(0, 40);
  return clean || fallback;
}

export const uploadMulter = multer({
  storage: multer.memoryStorage(),
  limits: {
    fileSize: 20 * 1024 * 1024, // Tối đa 20MB chống Memory DoS
  },
  fileFilter: (_req, file, cb) => {
    const mime = (file.mimetype || '').toLowerCase();
    // Chặn tuyệt đối HTML, SVG, JS, octet-stream (chống Stored XSS)
    if (ALLOWED_ATTACHMENT_MIMES.has(mime)) {
      cb(null, true);
    } else {
      cb(new Error(`Định dạng tệp không được hỗ trợ (${file.mimetype}). Chỉ chấp nhận ảnh (JPG/PNG/WEBP), video, âm thanh, PDF và tài liệu Office.`));
    }
  },
});

function detectMediaType(mimeType: string, filename: string): 'image' | 'video' | 'file' {
  if (mimeType.startsWith('image/')) return 'image';
  if (mimeType.startsWith('video/')) return 'video';
  const ext = filename.split('.').pop()?.toLowerCase();
  if (['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'].includes(ext || '')) return 'image';
  if (['mp4', 'mov', 'avi', 'mkv', 'webm', '3gp'].includes(ext || '')) return 'video';
  return 'file';
}

@Controller('/upload')
export class UploadController {
  @Post('/image', authenticate, uploadLimiter, uploadMulter.single('file'))
  public async uploadImage(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const file = req.file;
      if (!file) {
        res.status(400).json({ success: false, error: 'Vui lòng đính kèm file ảnh hợp lệ!' });
        return;
      }
      if (!ALLOWED_IMAGE_MIMES.has((file.mimetype || '').toLowerCase())) {
        res.status(400).json({ success: false, error: 'Chỉ chấp nhận định dạng ảnh JPG, PNG, WEBP, GIF.' });
        return;
      }

      const folder = sanitizeFolder(req.body?.folder, 'devices');
      const result = await storageService.uploadFile(
        file.buffer,
        file.originalname,
        file.mimetype,
        folder
      );

      res.json({
        success: true,
        message: 'Tải ảnh lên lưu trữ thành công!',
        url: result.url,
        key: result.key,
        filename: file.originalname,
        size: result.size,
        mimeType: result.mimeType,
        mediaType: 'image',
      });
    } catch (err: any) {
      console.error('[UploadController] Lỗi tải file ảnh:', err);
      res.status(500).json({
        success: false,
        error: err.message || 'Lỗi xử lý khi tải ảnh lên máy chủ lưu trữ!',
      });
    }
  }

  @Post('/file', authenticate, uploadLimiter, uploadMulter.single('file'))
  @Post('/chat-attachment', authenticate, uploadLimiter, uploadMulter.single('file'))
  public async uploadAttachment(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const file = req.file;
      if (!file) {
        res.status(400).json({ success: false, error: 'Vui lòng chọn tệp tin hoặc hình ảnh/video hợp lệ!' });
        return;
      }

      const folder = sanitizeFolder(req.body?.folder, 'chat-attachments');
      const result = await storageService.uploadFile(
        file.buffer,
        file.originalname,
        file.mimetype,
        folder
      );

      const mediaType = detectMediaType(file.mimetype, file.originalname);

      res.json({
        success: true,
        message: 'Tải tệp đính kèm thành công!',
        url: result.url,
        key: result.key,
        filename: file.originalname,
        size: result.size,
        mimeType: result.mimeType,
        mediaType,
      });
    } catch (err: any) {
      console.error('[UploadController] Lỗi tải tệp đính kèm:', err);
      res.status(500).json({
        success: false,
        error: err.message || 'Lỗi xử lý khi tải tệp lên máy chủ lưu trữ!',
      });
    }
  }
}
