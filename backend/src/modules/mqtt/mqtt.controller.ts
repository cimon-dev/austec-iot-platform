import { Request, Response } from 'express';
import { Controller, Get, Post } from '../../core/decorators/index.js';
import { authenticate, AuthenticatedRequest, requireRole } from '../../core/middlewares/auth.middleware.js';
import { MqttGateway } from '../../services/mqtt.gateway.js';
import { liveScannerService } from '../../services/live-scanner.service.js';
import { ProtocolRegistryService } from '../protocols/protocol-registry.service.js';

@Controller()
export class MqttController {
  constructor(
    private mqttGateway: MqttGateway,
    private protocolRegistry?: ProtocolRegistryService
  ) {}

  @Get('/mqtt/status', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getMqttStatus(_req: Request, res: Response) {
    res.json({ success: true, ...this.mqttGateway.getStatus() });
  }

  @Get('/mqtt/history', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getMqttHistory(_req: Request, res: Response) {
    res.json({ success: true, history: this.mqttGateway.getMessageHistory() });
  }

  @Post('/mqtt/publish', authenticate, requireRole(['ADMIN']))
  public async publishMqttMessage(req: Request, res: Response) {
    try {
      const { topic, payload } = req.body || {};
      if (!topic || typeof topic !== 'string' || !topic.trim()) {
        res.status(400).json({ success: false, error: 'Thiếu topic MQTT hợp lệ.' });
        return;
      }
      const ok = await this.mqttGateway.publishMessage(topic.trim(), String(payload ?? ''));
      res.json({ success: ok, topic: topic.trim(), payload: String(payload ?? '') });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Get('/devices/hardware-online-check', authenticate)
  public async checkHardwareOnline(req: AuthenticatedRequest, res: Response) {
    try {
      const hwId = (req.query.hardwareId || '').toString().trim();
      const userId = req.user!.id;
      if (!hwId) {
        res.status(400).json({ success: false, isOnline: false, error: 'hardwareId is required' });
        return;
      }
      const upperHw = hwId.toUpperCase();
      const matched = this.protocolRegistry?.matchDevice(hwId);
      const isBypassMode = matched
        ? matched.device.pairing.onlineVerifyMode === 'BLE_ONLY_BYPASS'
        : (upperHw.startsWith('WIFIRF') || upperHw.startsWith('WIFRF'));
      let isOnline = await this.mqttGateway.isHardwareOnline(hwId, userId);

      if (!isOnline && isBypassMode) {
        isOnline = true;
      }

      res.json({ success: true, hardwareId: hwId, isOnline });
    } catch (e: any) {
      res.status(500).json({ success: false, isOnline: false, error: e.message });
    }
  }

  @Get('/wifi/current', authenticate)
  public async getCurrentWifi(req: Request, res: Response) {
    let brokerHost = (process.env.MQTT_PUBLIC_HOST || process.env.MQTT_BROKER_HOST || '').trim();
    if (!brokerHost && process.env.MQTT_BROKER_URL) {
      try {
        const parsed = new URL(process.env.MQTT_BROKER_URL);
        brokerHost = parsed.hostname;
      } catch (_) {}
    }
    const brokerPort = Number(process.env.MQTT_PUBLIC_PORT || process.env.MQTT_BROKER_PORT || 1883);

    // Ở môi trường production/cloud KHÔNG chạy netsh/PowerShell quét Wi-Fi của server
    if (process.env.NODE_ENV === 'production' || process.platform !== 'win32') {
      res.json({
        success: true,
        currentSsid: '',
        band: '',
        signal: '',
        networks: [],
        networkDetails: [],
        brokerIp: brokerHost || req.hostname || '',
        brokerPort,
      });
      return;
    }

    try {
      const data = await liveScannerService.scanLiveNetworks();
      res.json({
        success: true,
        currentSsid: data.currentSsid,
        band: data.band,
        signal: data.signal,
        networks: data.networks,
        networkDetails: data.networkDetails,
        brokerIp: brokerHost || req.hostname || '',
        brokerPort,
      });
    } catch {
      res.json({
        success: true,
        currentSsid: '',
        band: '',
        signal: '',
        networks: [],
        networkDetails: [],
        brokerIp: brokerHost || req.hostname || '',
        brokerPort,
      });
    }
  }

  @Get('/devices/discovered-hardware', authenticate)
  public async getDiscoveredHardware(_req: Request, res: Response) {
    if (process.env.NODE_ENV === 'production' || process.platform !== 'win32') {
      res.json({ success: true, devices: [] });
      return;
    }
    try {
      const devices = await liveScannerService.getDiscoveredDevices(this.protocolRegistry);
      res.json({ success: true, devices });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/wifi/verify
   * Chỉ kiểm tra chuẩn hợp lệ SSID/WPA2 phía ứng dụng (ĐÃ GỠ HOÀN TOÀN exec netsh chống command injection & lộ mật khẩu máy chủ)
   */
  @Post('/wifi/verify', authenticate)
  public async verifyWifi(req: Request, res: Response) {
    try {
      const { ssid, password } = req.body || {};
      if (!ssid || typeof ssid !== 'string' || !ssid.trim()) {
        res.status(400).json({ success: false, error: 'Vui lòng chọn tên mạng Wi-Fi (SSID)' });
        return;
      }
      if (!password || typeof password !== 'string' || password.length < 8) {
        res.status(400).json({
          success: false,
          error: 'Mật khẩu Wi-Fi không chính xác! Chuẩn bảo mật WPA2 yêu cầu tối thiểu 8 ký tự.',
        });
        return;
      }
      if (password.length > 63) {
        res.status(400).json({
          success: false,
          error: 'Mật khẩu Wi-Fi vượt quá độ dài tối đa (63 ký tự).',
        });
        return;
      }
      if (ssid.includes('/') || password.includes('/')) {
        res.status(400).json({
          success: false,
          error: 'Tên mạng Wi-Fi và mật khẩu không được chứa ký tự "/" khi ghép nối BLE.',
        });
        return;
      }

      res.json({
        success: true,
        message: 'Thông tin Wi-Fi hợp lệ',
        verifiedProfile: false,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Get('/location/current', authenticate)
  public async getCurrentLocation(_req: Request, res: Response) {
    res.json({
      success: true,
      lat: 21.028511,
      lng: 105.854167,
      city: '',
      address: '',
    });
  }
}
