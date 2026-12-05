import { Request, Response } from 'express';
import path from 'path';
import fs from 'fs';
import { SettingsService } from './settings.service.js';
import { Controller, Get, Put } from '../../core/decorators/index.js';
import {
  authenticate,
  AuthenticatedRequest,
  requireRole,
  assertStepUpFromRequest,
} from '../../core/middlewares/auth.middleware.js';

@Controller()
export class SettingsController {
  constructor(private settingsService: SettingsService) {}

  /**
   * GET /api/config/runtime
   * Endpoint cấu hình động trung tâm cho Mobile App & Web — chỉ cần 1 URL Backend duy nhất,
   * mọi cấu hình MQTT / MediaMTX / Support / Store đều đọc động từ biến môi trường!
   */
  @Get('/config/runtime')
  public async getRuntimeConfig(_req: Request, res: Response) {
    let mqttHost = (process.env.MQTT_PUBLIC_HOST || process.env.MQTT_BROKER_HOST || '').trim();
    if (!mqttHost && process.env.MQTT_BROKER_URL) {
      try {
        mqttHost = new URL(process.env.MQTT_BROKER_URL).hostname;
      } catch (_) {}
    }
    const mqttPort = Number(process.env.MQTT_PUBLIC_PORT || process.env.MQTT_BROKER_PORT || 1883);
    const mqttTlsPort = Number(process.env.MQTT_TLS_PORT || 8883);

    const mediaHost = (process.env.MEDIAMTX_HOST || process.env.STREAM_SERVER_HOST || '').trim();
    const webrtcPort = (process.env.STREAM_SERVER_PORT_WEBRTC || '8889').trim();
    const hlsPort = (process.env.STREAM_SERVER_PORT_HLS || '8888').trim();
    const rtspPort = Number(process.env.STREAM_SERVER_PORT_RTSP || 8554);

    const webrtcBaseUrl = (process.env.MEDIAMTX_PUBLIC_WEBRTC_BASE_URL || '').trim().replace(/\/+$/, '') ||
      (mediaHost ? `http://${mediaHost}:${webrtcPort}` : '');
    const hlsBaseUrl = (process.env.MEDIAMTX_PUBLIC_HLS_BASE_URL || '').trim().replace(/\/+$/, '') ||
      (mediaHost ? `http://${mediaHost}:${hlsPort}` : '');

    const webBaseUrl = (
      process.env.WEB_PUBLIC_URL ||
      process.env.WEB_ADMIN_URL ||
      process.env.FRONTEND_URL ||
      'https://austec-iot-platform.vercel.app'
    )
      .trim()
      .replace(/\/+$/, '');

    let dynamicHotline = (process.env.SUPPORT_HOTLINE || '').trim();
    if (!dynamicHotline) {
      try {
        const dbSettings = await this.settingsService.getSettings();
        const dbHotline = (dbSettings?.hotline || '').trim();
        if (dbHotline && dbHotline !== '1900 6868') {
          dynamicHotline = dbHotline;
        }
      } catch (_) {}
    }
    if (!dynamicHotline) {
      dynamicHotline = '0944333000';
    }

    res.setHeader('Cache-Control', 'public, max-age=300');
    res.json({
      success: true,
      mqtt: {
        host: mqttHost,
        port: mqttPort,
        tlsPort: mqttTlsPort,
      },
      media: {
        host: mediaHost,
        webrtcBaseUrl,
        hlsBaseUrl,
        rtspHost: mediaHost,
        rtspPort,
      },
      support: {
        hotline: dynamicHotline,
        email: (process.env.SUPPORT_EMAIL || 'austecgreentechnology@gmail.com').trim(),
        privacyUrl: (process.env.PRIVACY_POLICY_URL || `${webBaseUrl}/privacy`).trim(),
        termsUrl: (process.env.TERMS_OF_SERVICE_URL || `${webBaseUrl}/terms`).trim(),
        deleteAccountUrl: (process.env.DELETE_ACCOUNT_URL || `${webBaseUrl}/delete-account`).trim(),
        guideUrl: (process.env.USER_GUIDE_URL || `${webBaseUrl}/guides`).trim(),
      },
      store: {
        androidUrl: (process.env.PLAY_STORE_URL || 'https://play.google.com/store/apps/details?id=vn.austec.smarthome.app').trim(),
        iosUrl: (process.env.APP_STORE_URL || '').trim(),
        minSupportedVersion: (process.env.APP_MIN_VERSION || '2.0.0').trim(),
        latestVersion: (process.env.APP_LATEST_VERSION || '2.20.0').trim(),
      },
    });
  }

  @Get('/admin/settings', authenticate, requireRole(['ADMIN', 'CSKH']))
  @Get('/settings', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getSettings(_req: Request, res: Response) {
    try {
      const settings = await this.settingsService.getSettings();
      res.json({ success: true, settings });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Put('/admin/settings', authenticate, requireRole(['ADMIN']))
  @Put('/settings', authenticate, requireRole(['ADMIN']))
  public async updateSettings(req: AuthenticatedRequest, res: Response) {
    try {
      const current = await this.settingsService.getSettings();
      const body = req.body || {};
      const mqttChanged =
        (body.mqttBrokerUrl !== undefined && body.mqttBrokerUrl !== current?.mqttBrokerUrl) ||
        (body.mqttPort !== undefined && Number(body.mqttPort) !== Number(current?.mqttPort)) ||
        (body.tlsEnabled !== undefined && Boolean(body.tlsEnabled) !== Boolean(current?.tlsEnabled)) ||
        (body.keepAliveSeconds !== undefined &&
          Number(body.keepAliveSeconds) !== Number(current?.keepAliveSeconds));

      if (mqttChanged) {
        if (!assertStepUpFromRequest(req, res, 'SYSTEM_SETTINGS')) {
          return;
        }
      }

      const settings = await this.settingsService.updateSettings(body);
      res.json({
        success: true,
        message: 'Cập nhật thiết lập hệ thống thành công!',
        settings,
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/system/app-version hoặc /api/app/version
   */
  @Get('/system/app-version')
  @Get('/app/version')
  public async getAppVersion(req: Request, res: Response) {
    try {
      const latestVersion = (process.env.APP_LATEST_VERSION || '2.18.0').trim();
      const buildCode = parseInt(process.env.APP_BUILD_CODE || '52', 10);
      const minRequiredVersion = (process.env.APP_MIN_VERSION || '2.0.0').trim();
      const minRequiredBuild = parseInt(process.env.APP_MIN_BUILD || '10', 10);
      const forceUpdate = process.env.APP_FORCE_UPDATE === 'true';

      const host = req.get('host') || 'localhost:4000';
      const protocol = req.protocol === 'https' || req.get('x-forwarded-proto') === 'https' ? 'https' : 'http';
      const baseUrl = `${protocol}://${host}`;

      const directApkUrl = (process.env.APP_DIRECT_APK_URL || '').trim();
      const apkUrl = (process.env.APP_APK_URL || (directApkUrl ? directApkUrl : `${baseUrl}/api/system/download-apk`)).trim();
      const releaseNotes = (process.env.APP_RELEASE_NOTES || '').trim();

      res.json({
        success: true,
        latestVersion,
        buildCode,
        minRequiredVersion,
        minRequiredBuild,
        apkUrl,
        directApkUrl,
        playStoreUrl: (process.env.PLAY_STORE_URL || '').trim(),
        appStoreUrl: (process.env.APP_STORE_URL || '').trim(),
        releaseNotes,
        forceUpdate,
        publishedAt: new Date().toISOString(),
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Get('/system/download-apk')
  @Get('/app/download')
  public async downloadLatestApk(_req: Request, res: Response) {
    try {
      const candidates = [
        path.resolve(process.cwd(), 'public/downloads/Austec_IoT_latest.apk'),
        path.resolve(process.cwd(), '../dist-apk/Austec_IoT_latest.apk'),
        path.resolve(process.cwd(), '../../dist-apk/Austec_IoT_latest.apk'),
      ];

      for (const p of candidates) {
        if (fs.existsSync(p)) {
          return res.download(p, 'Austec_IoT_latest.apk');
        }
      }

      const fallbackUrl = (process.env.APP_APK_URL || process.env.APP_DIRECT_APK_URL || '').trim();
      if (fallbackUrl) {
        return res.redirect(fallbackUrl);
      }
      return res.status(404).json({ success: false, error: 'Chưa có tệp APK phát hành trên máy chủ.' });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }
}
