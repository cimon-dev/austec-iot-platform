import { Response } from 'express';
import path from 'path';
import multer from 'multer';
import { Controller, Post } from '../../core/decorators/index.js';
import { authenticate, AuthenticatedRequest } from '../../core/middlewares/auth.middleware.js';
import { createRateLimiter } from '../../core/middlewares/security.middleware.js';
import { storageService } from '../../core/storage/cloudflare-r2.service.js';

const uploadLimiter = createRateLimiter({
  windowMs: 15 * 60 * 1000,
  max: 120,
  keyPrefix: 'upload',
  message: 'Bạn thao tác quá nhanh. Vui lòng thử lại sau giây lát.',
});

const ALLOWED_IMAGE_MIMES = new Set([
  'image/jpeg',
  'image/jpg',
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
  'application/x-zip-compressed',
  'text/plain',
  'text/csv',
]);

// Safe extension -> MIME map when mobile/native pickers send application/octet-stream
const SAFE_EXT_TO_MIME: Record<string, string> = {
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.bmp': 'image/bmp',
  '.heic': 'image/heic',
  '.heif': 'image/heif',
  '.mp4': 'video/mp4',
  '.mov': 'video/quicktime',
  '.webm': 'video/webm',
  '.3gp': 'video/3gpp',
  '.mp3': 'audio/mpeg',
  '.m4a': 'audio/mp4',
  '.wav': 'audio/wav',
  '.ogg': 'audio/ogg',
  '.pdf': 'application/pdf',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.zip': 'application/zip',
  '.txt': 'text/plain',
  '.csv': 'text/csv',
};

const BLOCKED_EXTENSIONS = new Set([
  '.html', '.htm', '.svg', '.js', '.mjs', '.cjs', '.php', '.sh', '.bat', '.cmd', '.exe', '.dll', '.xml',
]);

function resolveSafeMime(rawMime: string | undefined, originalName: string): string | null {
  const ext = path.extname(originalName || '').toLowerCase();
  if (ext && BLOCKED_EXTENSIONS.has(ext)) {
    return null;
  }

  const mime = (rawMime || '').trim().toLowerCase();
  if (mime === 'image/jpg') return 'image/jpeg';
  if (ALLOWED_ATTACHMENT_MIMES.has(mime)) {
    return mime;
  }

  // Fallback for mobile MultipartFile default 'application/octet-stream' or empty MIME
  if (!mime || mime === 'application/octet-stream' || mime === 'binary/octet-stream') {
    if (ext && SAFE_EXT_TO_MIME[ext]) {
      return SAFE_EXT_TO_MIME[ext];
    }
  }

  return null;
}

function sniffImageMimeFromBuffer(buf: Buffer): string | null {
  if (!buf || buf.length < 12) return null;
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47) return 'image/png';
  if (buf[0] === 0x47 && buf[1] === 0x49 && buf[2] === 0x46 && buf[3] === 0x38) return 'image/gif';
  if (
    buf[0] === 0x52 && buf[1] === 0x49 && buf[2] === 0x46 && buf[3] === 0x46 &&
    buf[8] === 0x57 && buf[9] === 0x45 && buf[10] === 0x42 && buf[11] === 0x50
  ) {
    return 'image/webp';
  }
  return null;
}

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
    const resolved = resolveSafeMime(file.mimetype, file.originalname);
    if (resolved) {
      file.mimetype = resolved;
      cb(null, true);
    } else {
      cb(new Error('Định dạng tệp chưa được hỗ trợ. Vui lòng chọn ảnh, video, PDF hoặc tài liệu văn phòng.'));
    }
  },
});

function detectMediaType(mimeType: string, filename: string): 'image' | 'video' | 'file' {
  if (mimeType.startsWith('image/')) return 'image';
  if (mimeType.startsWith('video/')) return 'video';
  const ext = filename.split('.').pop()?.toLowerCase();
  if (['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif'].includes(ext || '')) return 'image';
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
        res.status(400).json({ success: false, error: 'Vui lòng chọn ảnh hợp lệ.' });
        return;
      }

      const sniffed = sniffImageMimeFromBuffer(file.buffer);
      const effectiveMime = sniffed || resolveSafeMime(file.mimetype, file.originalname) || file.mimetype;
      if (!ALLOWED_IMAGE_MIMES.has((effectiveMime || '').toLowerCase())) {
        res.status(400).json({ success: false, error: 'Chỉ hỗ trợ ảnh JPG, PNG, WEBP, GIF, HEIC.' });
        return;
      }

      const folder = sanitizeFolder(req.body?.folder, 'devices');
      const result = await storageService.uploadFile(
        file.buffer,
        file.originalname,
        effectiveMime,
        folder
      );

      res.json({
        success: true,
        message: 'Tải ảnh thành công!',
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
        error: err.message || 'Không thể tải ảnh lên. Vui lòng thử lại.',
      });
    }
  }

  @Post('/file', authenticate, uploadLimiter, uploadMulter.single('file'))
  @Post('/chat-attachment', authenticate, uploadLimiter, uploadMulter.single('file'))
  public async uploadAttachment(req: AuthenticatedRequest, res: Response): Promise<void> {
    try {
      const file = req.file;
      if (!file) {
        res.status(400).json({ success: false, error: 'Vui lòng chọn tệp hoặc hình ảnh hợp lệ.' });
        return;
      }

      const sniffed = sniffImageMimeFromBuffer(file.buffer);
      const effectiveMime = sniffed || resolveSafeMime(file.mimetype, file.originalname) || file.mimetype;
      const folder = sanitizeFolder(req.body?.folder, 'chat-attachments');
      const result = await storageService.uploadFile(
        file.buffer,
        file.originalname,
        effectiveMime,
        folder
      );

      const mediaType = detectMediaType(effectiveMime, file.originalname);

      res.json({
        success: true,
        message: 'Tải tệp thành công!',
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
        error: err.message || 'Không thể tải tệp lên. Vui lòng thử lại.',
      });
    }
  }
}
