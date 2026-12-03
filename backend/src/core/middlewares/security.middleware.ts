import { Request, Response, NextFunction } from 'express';

/**
 * Security response headers (equivalent to Helmet core protections, zero external deps)
 */
export function securityHeaders(_req: Request, res: Response, next: NextFunction): void {
  res.removeHeader('X-Powered-By');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
  res.setHeader('X-XSS-Protection', '0');
  res.setHeader('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
  if (process.env.NODE_ENV === 'production') {
    res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  }
  next();
}

interface RateBucket {
  count: number;
  resetAt: number;
}

export interface RateLimiterOptions {
  windowMs: number;
  max: number;
  keyPrefix: string;
  message?: string;
  keyGenerator?: (req: Request) => string;
}

export function extractClientIp(req: Request): string {
  const fwd = req.headers['x-forwarded-for'];
  if (typeof fwd === 'string' && fwd.trim()) {
    return fwd.split(',')[0].trim();
  }
  return req.ip || req.socket?.remoteAddress || 'unknown';
}

/**
 * In-memory fixed/sliding window rate limiter with automatic stale bucket cleanup
 */
export function createRateLimiter(options: RateLimiterOptions) {
  const buckets = new Map<string, RateBucket>();
  const cleanupTimer = setInterval(() => {
    const now = Date.now();
    for (const [k, b] of buckets.entries()) {
      if (b.resetAt <= now) {
        buckets.delete(k);
      }
    }
  }, Math.max(options.windowMs, 60_000));
  if (typeof cleanupTimer.unref === 'function') {
    cleanupTimer.unref();
  }

  return (req: Request, res: Response, next: NextFunction): void => {
    if (process.env.DISABLE_RATE_LIMIT === 'true' && process.env.NODE_ENV === 'test') {
      next();
      return;
    }
    const now = Date.now();
    const rawKey = options.keyGenerator ? options.keyGenerator(req) : extractClientIp(req);
    const key = `${options.keyPrefix}:${rawKey}`;
    const existing = buckets.get(key);

    if (!existing || existing.resetAt <= now) {
      buckets.set(key, { count: 1, resetAt: now + options.windowMs });
      next();
      return;
    }

    existing.count += 1;
    if (existing.count > options.max) {
      const retrySec = Math.max(1, Math.ceil((existing.resetAt - now) / 1000));
      res.setHeader('Retry-After', String(retrySec));
      res.status(429).json({
        success: false,
        error:
          options.message ||
          `Quá nhiều yêu cầu từ địa chỉ của bạn. Vui lòng thử lại sau ${retrySec} giây.`,
      });
      return;
    }

    next();
  };
}

/**
 * Global Express error handler — prevents leaking internal stack traces / SQL details
 */
export function globalErrorHandler(
  err: any,
  _req: Request,
  res: Response,
  next: NextFunction
): void {
  if (res.headersSent) {
    next(err);
    return;
  }

  const isProd = process.env.NODE_ENV === 'production';
  if (err?.code === 'LIMIT_FILE_SIZE') {
    res.status(413).json({
      success: false,
      error: 'Dung lượng tệp vượt quá giới hạn cho phép (tối đa 20MB).',
    });
    return;
  }

  const status = Number(err?.status || err?.statusCode) || 500;
  const safeMessage =
    status < 500
      ? String(err?.message || 'Yêu cầu không hợp lệ.')
      : isProd
      ? 'Đã xảy ra lỗi hệ thống. Vui lòng thử lại sau.'
      : String(err?.message || 'Internal Server Error');

  console.error('[HTTP Error]', status, err?.message || err);
  res.status(status).json({ success: false, error: safeMessage });
}

