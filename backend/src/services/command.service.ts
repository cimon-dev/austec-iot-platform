import { BlackboxService } from './blackbox.service.js';
import { HotCacheClient } from '@austec/database';
import { ActorRole, AckStatus } from '@austec/database';
import type { MqttGateway } from './mqtt.gateway.js';
import { resolveCameraFlashLed, type ProtocolRegistryService } from '../modules/protocols/protocol-registry.service.js';

export interface CommandRequest {
  hardwareId: string;
  command: string;          // e.g. "OPEN", "CLOSE", "STOP", "LOCK", "UNLOCK"
  params?: Record<string, any>;
  actorId: string;
  actorRole: ActorRole;
  actorIp?: string;
}

export interface CommandResponse {
  success: boolean;
  ackStatus: AckStatus;
  latencyMs: number;
  message: string;
  deviceStillOnline?: boolean;
  ackPayload?: string;
  learnedRfId?: string;
  deletedRfId?: string | number;
  rfRemotes?: Array<{ rfId: string; name: string; createdAt?: string }>;
  deviceState?: Record<string, any>;
  resolvedActionCode?: string;
  resolvedCanonicalAction?: string;
  resolvedDownlinkTopic?: string;
  resolvedCategory?: string;
  resolvedModelCode?: string;
  activeViewerCount?: number;
  skippedHardwareDispatch?: boolean;
  playbackData?: Record<string, any>;
}

type StreamKind = 'METER_TELEMETRY' | 'CAMERA_STREAM';

interface ActiveViewerEntry {
  viewerKey: string;
  actorId: string;
  hardwareId: string;
  streamKind: StreamKind;
  stopCode: string;
  downlinkTopic?: string;
  lastSeenMs: number;
}

export class CommandService {
  private static readonly VIEWER_TTL_MS = 5 * 60 * 1000; // 5 phút tự dọn nếu app sập nguồn / mất mạng ngang
  private activeStreamViewers = new Map<string, Map<string, ActiveViewerEntry>>();
  private publishedCameraStreams = new Map<string, number>();
  private viewerSweepTimer?: ReturnType<typeof setInterval>;

  public markCameraStreamPublished(hardwareId: string, published: boolean) {
    const key = hardwareId.trim().toLowerCase();
    if (!key) return;
    if (published) {
      this.publishedCameraStreams.set(key, Date.now());
    } else {
      this.publishedCameraStreams.delete(key);
    }
  }

  constructor(
    private blackboxService: BlackboxService,
    private hotCache: HotCacheClient,
    private mqttGateway?: MqttGateway,
    private protocolRegistry?: ProtocolRegistryService
  ) {
    this.startViewerSweepTimer();
  }

  private startViewerSweepTimer() {
    if (this.viewerSweepTimer) return;
    this.viewerSweepTimer = setInterval(() => {
      void this.sweepExpiredViewers();
    }, 30000);
    this.viewerSweepTimer.unref?.();
  }

  private async sweepExpiredViewers() {
    const now = Date.now();
    for (const [bucketKey, viewers] of this.activeStreamViewers.entries()) {
      let sampleEntry: ActiveViewerEntry | undefined;
      for (const [vKey, entry] of viewers.entries()) {
        sampleEntry = entry;
        if (now - entry.lastSeenMs > CommandService.VIEWER_TTL_MS) {
          viewers.delete(vKey);
        }
      }
      if (viewers.size === 0) {
        this.activeStreamViewers.delete(bucketKey);
        if (sampleEntry && this.mqttGateway) {
          console.log(
            `[CommandService] 🧹 [${sampleEntry.hardwareId}] Hết phiên xem ${sampleEntry.streamKind} (TTL) -> tự gửi mã dừng ${sampleEntry.stopCode} xuống mạch`
          );
          try {
            await this.mqttGateway.publishAction(
              sampleEntry.actorId,
              sampleEntry.hardwareId,
              sampleEntry.stopCode,
              sampleEntry.downlinkTopic
            );
          } catch (_) {}
        }
      }
    }
  }

  private resolveViewerKey(req: CommandRequest): string {
    const explicit = req.params?.viewerId ?? req.params?.clientSessionId ?? req.params?.sessionId;
    if (explicit !== undefined && explicit !== null && String(explicit).trim() !== '') {
      return String(explicit).trim();
    }
    return `${req.actorId || 'anon'}:${req.actorIp || 'default'}`;
  }

  public getActiveViewerCount(streamKind: StreamKind, hardwareId: string): number {
    const bucketKey = `${streamKind}:${hardwareId.trim().toLowerCase()}`;
    return this.activeStreamViewers.get(bucketKey)?.size ?? 0;
  }

  public setMqttGateway(gateway: MqttGateway) {
    this.mqttGateway = gateway;
  }

  public setProtocolRegistry(registry: ProtocolRegistryService) {
    this.protocolRegistry = registry;
  }

  /**
   * Phát lệnh điều khiển khẩn cấp xuống thiết bị qua kênh thời gian thực
   */
  public async dispatchCommand(req: CommandRequest): Promise<CommandResponse> {
    const startTime = performance.now();

    // 1. Kiểm tra thiết bị có đang online không trong Hot Cache (< 0.1ms)
    const currentState = await this.hotCache.getDeviceState(req.hardwareId);
    if (!currentState || !currentState.isOnline) {
      // Ưu tiên kiểm tra danh sách tiền tố ĐỘNG trong Protocol Registry (chỉ dùng danh sách tĩnh khi không có Registry)
      const hwLower = req.hardwareId.toLowerCase();
      const isHardwareDevice = this.protocolRegistry
        ? this.protocolRegistry.isKnownHardware(req.hardwareId)
        : (
            hwLower.startsWith('amtuong') ||
            hwLower.startsWith('cuacuon') ||
            hwLower.startsWith('glsdoor') ||
            hwLower.startsWith('rolldoor') ||
            hwLower.startsWith('austec') ||
            hwLower.startsWith('esp') ||
            hwLower.startsWith('cam') ||
            hwLower.startsWith('ocam') ||
            hwLower.includes('socket') ||
            hwLower.startsWith('wifirf') ||
            hwLower.startsWith('wifrf') ||
            hwLower.startsWith('smartsw') ||
            hwLower.startsWith('smartmetter') ||
            hwLower.startsWith('smartmeter') ||
            hwLower.includes('bms') ||
            hwLower.startsWith('ups') ||
            req.hardwareId.startsWith('AT-')
          );
      if (!isHardwareDevice) {
        const latencyMs = Math.round(performance.now() - startTime);

        this.blackboxService.logCommand({
          hardwareId: req.hardwareId,
          actorId: req.actorId,
          actorRole: req.actorRole,
          actorIp: req.actorIp,
          actionType: `CMD_${req.command}`,
          payloadSent: req.params || {},
          ackStatus: 'TIMEOUT',
          latencyMs,
        });

        return {
          success: false,
          ackStatus: 'TIMEOUT',
          latencyMs,
          message: `Thiết bị '${req.hardwareId}' hiện đang Offline hoặc mất kết nối mạng.`,
        };
      }
    }

    // 2. Phân loại thiết bị & Ánh xạ mã lệnh phần cứng ĐỘNG từ ProtocolRegistryService
    const resolvedSpec = this.protocolRegistry
      ? this.protocolRegistry.resolveCommandSpec(
          req.hardwareId,
          req.command,
          req.params,
          currentState?.currentProperties
        )
      : null;

    const upperHwId = req.hardwareId.toUpperCase();
    const isSocket = resolvedSpec
      ? resolvedSpec.isSocket
      : (upperHwId.startsWith('OCAM') || upperHwId.includes('SOCKET') || upperHwId.startsWith('SMARTSW') || upperHwId.includes('SMARTSW'));
    const isCamera = resolvedSpec
      ? resolvedSpec.isCamera
      : (!isSocket && (upperHwId.startsWith('CAM') || upperHwId.includes('CAMERA') || upperHwId.includes('OV2640')));
    const isBms = resolvedSpec
      ? resolvedSpec.isBms
      : (!isSocket && !isCamera && upperHwId.includes('BMS'));
    const isMeter = resolvedSpec
      ? resolvedSpec.isMeter
      : (!isSocket && !isCamera && !isBms && (upperHwId.startsWith('SMARTMETTER') || upperHwId.startsWith('SMARTMETER') || upperHwId.includes('METER') || upperHwId.includes('CONGTO')));

    let actionCode = resolvedSpec ? resolvedSpec.actionCode : req.command;
    if (!resolvedSpec) {
      if (isBms) {
        actionCode = req.command.trim();
      } else if (isMeter) {
        if (req.command === 'TURN_ON' || req.command === 'ON' || req.command === 'METER_POWER_ON' || req.command === '1') {
          actionCode = '1';
        } else if (req.command === 'TURN_OFF' || req.command === 'OFF' || req.command === 'METER_POWER_OFF' || req.command === '2') {
          actionCode = '2';
        } else if (req.command === 'RESET' || req.command === 'METER_RESET' || req.command === 'CLEAR_ALERT' || req.command === '3') {
          actionCode = '3';
        } else if (req.command === 'DAILY_CLOSING' || req.command === '4') {
          actionCode = '4';
        } else if (req.command === 'ACK_FAULT' || req.command === 'CONFIRM_ERROR' || req.command === '6') {
          actionCode = '6';
        } else if (req.command === 'START_TELEMETRY' || req.command === 'METER_STREAM_START' || req.command === '7') {
          actionCode = '7';
        } else if (req.command === 'STOP_TELEMETRY' || req.command === 'METER_STREAM_STOP' || req.command === '8') {
          actionCode = '8';
        } else if (
          req.command === 'CONFIG_METER_LIMITS' ||
          req.command === 'CONFIG_POWER_LIMIT' ||
          req.command === '9' ||
          (req.params && (req.params.max_voltage !== undefined || req.params.max_power !== undefined || req.params.power_limit !== undefined))
        ) {
          const curP = currentState?.currentProperties || {};
          actionCode = JSON.stringify({
            cmd: 9,
            max_voltage: Number(req.params?.max_voltage ?? curP.max_voltage ?? curP.default_max_voltage ?? 250),
            min_voltage: Number(req.params?.min_voltage ?? curP.min_voltage ?? curP.default_min_voltage ?? 180),
            max_current: Number(req.params?.max_current ?? curP.max_current ?? curP.default_max_current ?? 30),
            max_power: Number(req.params?.max_power ?? req.params?.power_limit ?? curP.max_power ?? curP.default_max_power ?? 5000),
          });
        }
      } else if (isSocket) {
        if (req.command === 'TURN_ON' || req.command === 'ON' || req.command === '13' || req.command === '1') {
          actionCode = '13';
        } else if (req.command === 'TURN_OFF' || req.command === 'OFF' || req.command === '14' || req.command === '0') {
          actionCode = '14';
        } else if (req.command === 'STOP' || req.command === '3') {
          actionCode = '3';
        } else if (req.command === 'RF_SETUP' || req.command === 'RF_PAIR_NEW' || req.command === '11') {
          actionCode = '11';
        } else if (req.command === 'RF_CLEAR' || req.command === 'RF_CLEAR_ALL' || req.command === '12') {
          actionCode = '12';
        } else if (req.command === 'TOGGLE_RELAY') {
          const isCurrentlyOn = currentState?.currentProperties?.is_relay_on === true || currentState?.currentProperties?.relay_state === 'ON';
          actionCode = isCurrentlyOn ? '14' : '13';
        } else if (req.command === 'LOCK' || req.command === 'CHILD_LOCK_ON') {
          actionCode = 'LOCK';
        } else if (req.command === 'UNLOCK' || req.command === 'CHILD_LOCK_OFF') {
          actionCode = 'UNLOCK';
        } else if (req.command === 'TOGGLE_CHILD_LOCK') {
          const isCurrentlyLocked = currentState?.currentProperties?.is_child_lock === true;
          actionCode = isCurrentlyLocked ? 'UNLOCK' : 'LOCK';
        }
      } else if (isCamera) {
        if (req.command === 'STREAM_START' || req.command === 'START_STREAM' || req.command === '13') {
          const flashLed = resolveCameraFlashLed(req.params, currentState?.currentProperties);
          actionCode = JSON.stringify({ cmd: 13, flash_led: flashLed });
        } else if (req.command === 'TAKE_SNAPSHOT') {
          actionCode = '13';
        } else if (req.command === 'STREAM_STOP' || req.command === 'STOP_STREAM' || req.command === '14') {
          actionCode = '14';
        } else if (req.command === 'PLAYBACK_START' || req.command === 'CAMERA_PLAYBACK_START' || req.command === 'SD_PLAYBACK' || req.command === '15') {
          const vnNow = new Date(Date.now() + 7 * 3600 * 1000);
          actionCode = JSON.stringify({
            cmd: 15,
            date: String(req.params?.date || vnNow.toISOString().slice(0, 10)).trim(),
            anchor: String(req.params?.anchor || `${String(vnNow.getUTCHours()).padStart(2, '0')}:${String(vnNow.getUTCMinutes()).padStart(2, '0')}`).trim(),
            window_min: Number(req.params?.window_min ?? req.params?.windowMin ?? 30) || 30,
          });
        } else if (req.command === 'PLAYBACK_STOP' || req.command === 'CAMERA_PLAYBACK_STOP' || req.command === 'SD_PLAYBACK_STOP' || req.command === '16') {
          actionCode = '16';
        }
      } else {
        const actionMap: Record<string, string> = {
          OPEN: '1',
          CLOSE: '2',
          STOP: '3',
          '1': '1',
          '2': '2',
          '3': '3',
          REVERSE_DIRECTION: '6',
          REVERSE_DOOR: '6',
          '6': '6',
          RF_SETUP: JSON.stringify({ cmd: 11 }),
          RF_PAIR_NEW: JSON.stringify({ cmd: 11 }),
          RF_CLEAR: JSON.stringify({
            cmd: 12,
            rfId: (req.params?.rfId !== undefined && req.params?.rfId !== null && String(req.params.rfId).trim() !== '' && String(req.params.rfId).trim() !== '12')
              ? String(req.params.rfId).trim()
              : 12,
          }),
          RF_CLEAR_ALL: JSON.stringify({ cmd: 12, rfId: 12 }),
          RF_DELETE_ONE: JSON.stringify({
            cmd: 12,
            rfId: (req.params?.rfId !== undefined && req.params?.rfId !== null && String(req.params.rfId).trim() !== '')
              ? String(req.params.rfId).trim()
              : 12,
          }),
        };
        actionCode = actionMap[req.command] || req.command || '3';
      }
    }

    // Mã ACK kỳ vọng, timeout và chế độ xác thực đọc trực tiếp từ Protocol Registry
    const expectedAckCodes: string[] = resolvedSpec && resolvedSpec.expectedAckCodes.length > 0
      ? resolvedSpec.expectedAckCodes
      : [actionCode];
    const ackTimeoutMs = resolvedSpec
      ? resolvedSpec.timeoutMs
      : ((actionCode === '11' || actionCode === '12') ? 10000 : 3500);
    const ackMode = resolvedSpec
      ? resolvedSpec.ackMode
      : (isCamera ? 'WEBHOOK_STREAM' : (isMeter || isBms ? 'TELEMETRY_GUARD' : 'STRICT_2WAY_ACK'));
    const telemetryWindowMs =
      resolvedSpec && resolvedSpec.device.pairing.offlineTimeoutSec > 0
        ? resolvedSpec.device.pairing.offlineTimeoutSec * 1000
        : 25000;

    if (ackMode === 'TELEMETRY_GUARD' && this.mqttGateway) {
      const lastHbRaw = currentState?.lastHeartbeat;
      const hbTime = lastHbRaw ? new Date(lastHbRaw).getTime() : 0;
      const isTelemetryAlive = Boolean(currentState?.isOnline && hbTime > 0 && (Date.now() - hbTime) <= telemetryWindowMs);
      if (!isTelemetryAlive) {
        await this.mqttGateway.markDeviceOffline(req.hardwareId);
        const latencyMs = Math.round(performance.now() - startTime);
        return {
          success: false,
          ackStatus: 'TIMEOUT',
          latencyMs,
          message: 'Thiết bị đang ngoại tuyến hoặc không phản hồi.',
        };
      }
    }

    const skipStrictAck = ackMode !== 'STRICT_2WAY_ACK';
    const canonicalAction = (resolvedSpec?.canonicalAction || req.command || '').trim().toUpperCase();

    // 2.5. Quản lý đồng bộ nhiều người cùng xem (Multi-Viewer Reference Counting)
    // Áp dụng cho cả Công tơ điện tử (cmd 7/8) và Camera (STREAM_START 13 / STREAM_STOP 14):
    // - Người đầu tiên vào (0 -> 1): gửi lệnh BẬT luồng xuống mạch.
    // - Người thứ 2+ vào (1 -> 2+): mạch đang chạy sẵn -> KHÔNG ngắt/reset mạch, đồng bộ xem chung luôn.
    // - Một người thoát nhưng vẫn còn người khác (2 -> 1): KHÔNG gửi lệnh DỪNG xuống mạch.
    // - Người cuối cùng thoát (1 -> 0): mới gửi lệnh DỪNG (cmd 8 / cmd 14) xuống mạch.
    const isMeterStart = isMeter && (canonicalAction === 'START_TELEMETRY' || actionCode === '7');
    const isMeterStop = isMeter && (canonicalAction === 'STOP_TELEMETRY' || actionCode === '8');
    const isCamStart =
      isCamera &&
      (canonicalAction === 'STREAM_START' || req.command === 'STREAM_START' || req.command === 'START_STREAM' || actionCode === '13') &&
      req.command !== 'TAKE_SNAPSHOT';
    const isCamStop =
      isCamera &&
      (canonicalAction === 'STREAM_STOP' || req.command === 'STREAM_STOP' || req.command === 'STOP_STREAM' || actionCode === '14');

    const streamKind: StreamKind | null =
      (isMeterStart || isMeterStop) ? 'METER_TELEMETRY' : ((isCamStart || isCamStop) ? 'CAMERA_STREAM' : null);
    let activeViewerCount: number | undefined;

    if (streamKind) {
      const bucketKey = `${streamKind}:${req.hardwareId.trim().toLowerCase()}`;
      const viewerKey = this.resolveViewerKey(req);
      const now = Date.now();
      let viewers = this.activeStreamViewers.get(bucketKey);
      if (viewers) {
        for (const [k, v] of viewers.entries()) {
          if (now - v.lastSeenMs > CommandService.VIEWER_TTL_MS) {
            viewers.delete(k);
          }
        }
      }

      if (isMeterStart || isCamStart) {
        const hadOtherActiveViewer = Boolean(
          viewers && Array.from(viewers.keys()).some((k) => k !== viewerKey)
        );
        const wasActive = Boolean(viewers && viewers.size > 0);
        if (!viewers) {
          viewers = new Map<string, ActiveViewerEntry>();
          this.activeStreamViewers.set(bucketKey, viewers);
        }
        viewers.set(viewerKey, {
          viewerKey,
          actorId: req.actorId,
          hardwareId: req.hardwareId,
          streamKind,
          stopCode: isMeterStart ? '8' : '14',
          downlinkTopic: resolvedSpec?.downlinkTopic,
          lastSeenMs: now,
        });
        activeViewerCount = viewers.size;

        const lastHbMs = currentState?.lastHeartbeat ? new Date(currentState.lastHeartbeat).getTime() : 0;
        const recentlyAlive = Boolean(currentState?.isOnline && lastHbMs > 0 && now - lastHbMs < 60000);
        const forceUpdateFlash = Boolean(isCamStart && req.params?.forceUpdateFlash === true);
        const forceDispatch = Boolean(req.params?.forceDispatch === true);
        const hwLowerKey = req.hardwareId.trim().toLowerCase();
        const publishedAt = this.publishedCameraStreams.get(hwLowerKey) || 0;
        const isCamStreamActuallyPublished = publishedAt > 0 && now - publishedAt < 10 * 60 * 1000;

        // Với Camera: CHỈ tái sử dụng luồng nếu CÓ NGƯỜI XEM KHÁC đang xem VÀ MediaMTX thực sự đã xác nhận luồng đang phát (on_publish).
        // Cùng 1 người vào lại / retry / luồng chưa publish -> LUÔN gửi lại {"cmd":13,"flash_led":0|1} xuống mạch để tránh kẹt không mở cam!
        const shouldReuseExistingStream = isCamStart
          ? (hadOtherActiveViewer && isCamStreamActuallyPublished && !forceUpdateFlash && !forceDispatch)
          : (wasActive && recentlyAlive && !forceDispatch);

        if (shouldReuseExistingStream) {
          const latencyMs = Math.max(1, Math.round(performance.now() - startTime));
          console.log(
            `[CommandService] 👥 [${req.hardwareId}] Viewer ${viewerKey} tham gia xem chung ${streamKind} (tổng ${activeViewerCount} người) -> tái sử dụng luồng đang chạy.`
          );
          return {
            success: true,
            ackStatus: 'SUCCESS',
            latencyMs,
            message: `Đang đồng bộ luồng xem trực tiếp (${activeViewerCount} người đang xem).`,
            activeViewerCount,
            skippedHardwareDispatch: true,
            resolvedActionCode: actionCode,
            resolvedCanonicalAction: canonicalAction,
            resolvedDownlinkTopic: resolvedSpec?.downlinkTopic,
            resolvedCategory: resolvedSpec?.category,
            resolvedModelCode: resolvedSpec?.device.modelCode,
          };
        }
        console.log(
          `[CommandService] ▶️ [${req.hardwareId}] Viewer ${viewerKey} mở luồng ${streamKind} (tổng ${activeViewerCount} người) -> gửi mã ${actionCode} xuống mạch.`
        );
      } else if (isMeterStop || isCamStop) {
        if (viewers) {
          viewers.delete(viewerKey);
          activeViewerCount = viewers.size;
          if (viewers.size > 0) {
            const latencyMs = Math.max(1, Math.round(performance.now() - startTime));
            console.log(
              `[CommandService] 👥 [${req.hardwareId}] Viewer ${viewerKey} rời phiên xem ${streamKind}, vẫn còn ${viewers.size} người -> GIỮ NGUYÊN luồng trên mạch (không gửi mã ${actionCode}).`
            );
            return {
              success: true,
              ackStatus: 'SUCCESS',
              latencyMs,
              message: `Đã rời phiên xem (vẫn giữ luồng cho ${viewers.size} người khác đang xem).`,
              activeViewerCount: viewers.size,
              skippedHardwareDispatch: true,
              resolvedActionCode: actionCode,
              resolvedCanonicalAction: canonicalAction,
              resolvedDownlinkTopic: resolvedSpec?.downlinkTopic,
              resolvedCategory: resolvedSpec?.category,
              resolvedModelCode: resolvedSpec?.device.modelCode,
            };
          }
          this.activeStreamViewers.delete(bucketKey);
        } else {
          activeViewerCount = 0;
        }
        console.log(
          `[CommandService] ⏹️ [${req.hardwareId}] Người xem cuối cùng (${viewerKey}) đã rời ${streamKind} -> gửi mã dừng ${actionCode} xuống mạch.`
        );
      }
    }

    // Nếu là sự kiện chụp màn hình từ phía Mobile App (đã chụp khung hình trực tiếp từ WebRTC và lưu vào kho ảnh):
    // Chỉ ghi nhận vào Hộp đen kiểm toán (lịch sử thành viên) mà KHÔNG gửi gói MQTT thừa xuống mạch làm ảnh hưởng luồng đang phát.
    if (isCamera && req.command === 'TAKE_SNAPSHOT' && req.params?.clientCaptured === true) {
      const latencyMs = Math.max(1, Math.round(performance.now() - startTime));
      this.blackboxService.logCommand({
        hardwareId: req.hardwareId,
        actorId: req.actorId,
        actorRole: req.actorRole,
        actorIp: req.actorIp,
        actionType: 'CMD_TAKE_SNAPSHOT',
        payloadSent: {
          source: 'MOBILE_WEBRTC_GALLERY',
          fileName: req.params?.fileName,
        },
        ackStatus: 'SUCCESS',
        latencyMs,
      });
      return {
        success: true,
        ackStatus: 'SUCCESS',
        latencyMs,
        message: 'Đã lưu nhật ký chụp ảnh màn hình.',
        skippedHardwareDispatch: true,
      };
    }

    let rawAckPayload: string | undefined;
    if (this.mqttGateway) {
      const isRfLearn = canonicalAction === 'RF_SETUP' || req.command === 'RF_SETUP' || req.command === 'RF_PAIR_NEW' || req.command === '11';
      const isTelemetryToggle =
        isMeter &&
        (canonicalAction === 'START_TELEMETRY' ||
          canonicalAction === 'STOP_TELEMETRY' ||
          actionCode === '7' ||
          actionCode === '8');
      const firstAttemptTimeoutMs = (!skipStrictAck && !isRfLearn && ackTimeoutMs <= 4500)
        ? Math.min(isTelemetryToggle ? 1800 : 2500, ackTimeoutMs)
        : ackTimeoutMs;

      const sendOnceAndWaitAck = async (timeoutMs: number) => {
        const ackPromise = !skipStrictAck
          ? this.mqttGateway!.waitForActionAck(req.hardwareId, expectedAckCodes, timeoutMs)
          : Promise.resolve({ success: true, payload: actionCode });

        await this.mqttGateway!.publishAction(
          req.actorId,
          req.hardwareId,
          actionCode,
          resolvedSpec?.downlinkTopic
        );

        return await ackPromise;
      };

      let ack = await sendOnceAndWaitAck(firstAttemptTimeoutMs);

      // Tự động gửi lại thêm 1 lần (Retry) khi lệnh thường bị timeout do mạng Wi-Fi chập chờn — tránh vội báo lỗi & lật Offline sai
      if (!ack.success && !skipStrictAck && !isRfLearn && !isTelemetryToggle) {
        console.log(`[CommandService] 🔁 [${req.hardwareId}] Lần 1 chưa có ACK cho '${req.command}' -> Tự động gửi lại lần 2...`);
        ack = await sendOnceAndWaitAck(2500);
      }

      rawAckPayload = ack.payload;
      if (!ack.success) {
        let deviceStillOnline = false;
        if (!isRfLearn && !isTelemetryToggle) {
          // Xác minh lại 1 nhịp hỏi sống trước khi kết luận thiết bị đã thật sự Offline
          deviceStillOnline = await this.mqttGateway.isHardwareOnline(req.hardwareId, req.actorId, true);
          if (!deviceStillOnline) {
            await this.mqttGateway.markDeviceOffline(req.hardwareId);
          } else {
            console.log(`[CommandService] ⚠️ [${req.hardwareId}] Lệnh '${req.command}' không kịp ACK nhưng mạch vẫn ONLINE -> giữ trạng thái ONLINE, báo người dùng thử lại.`);
          }
        }
        const latencyMs = Math.round(performance.now() - startTime);
        this.blackboxService.logCommand({
          hardwareId: req.hardwareId,
          actorId: req.actorId,
          actorRole: req.actorRole,
          actorIp: req.actorIp,
          actionType: `CMD_${req.command}`,
          payloadSent: { actionCode, expectedAckCodes, params: req.params || {}, deviceStillOnline },
          ackStatus: 'TIMEOUT',
          latencyMs,
        });

        return {
          success: false,
          ackStatus: 'TIMEOUT',
          latencyMs,
          deviceStillOnline: isRfLearn ? true : deviceStillOnline,
          message: isRfLearn
            ? 'Thêm mới thất bại, vui lòng thử lại (không nhận được phản hồi từ mạch sau 10 giây).'
            : deviceStillOnline
              ? 'Thiết bị phản hồi chậm hoặc mạng chập chờn, vui lòng thử lại.'
              : 'Không thể điều khiển thiết bị. Thiết bị đã chuyển sang ngoại tuyến.',
        };
      }
    } else {
      const hardwareResponseTimeMs = Math.floor(40 + Math.random() * 50);
      await new Promise(resolve => setTimeout(resolve, hardwareResponseTimeMs));
    }

    // 3. Cập nhật trạng thái sau khi thực thi lệnh vào Hot Cache (ưu tiên canonicalAction động từ Registry)
    const updatedProperties = { ...(currentState?.currentProperties || {}) };
    if (isMeter) {
      if (canonicalAction === 'TURN_ON' || actionCode === '1') {
        updatedProperties.is_meter_on = true;
        updatedProperties.relay_status = 'ON';
      } else if (canonicalAction === 'TURN_OFF' || actionCode === '2') {
        updatedProperties.is_meter_on = false;
        updatedProperties.relay_status = 'OFF';
      } else if (canonicalAction === 'RESET' || actionCode === '3') {
        updatedProperties.alarm = null;
        updatedProperties.active_fault = null;
        updatedProperties.err_voltage = -1;
        updatedProperties.err_current = -1;
        updatedProperties.err_power = -1;
        updatedProperties.leak_current = 0;
        if (updatedProperties.default_max_voltage !== undefined) updatedProperties.max_voltage = updatedProperties.default_max_voltage;
        if (updatedProperties.default_min_voltage !== undefined) updatedProperties.min_voltage = updatedProperties.default_min_voltage;
        if (updatedProperties.default_max_current !== undefined) updatedProperties.max_current = updatedProperties.default_max_current;
        if (updatedProperties.default_max_power !== undefined) updatedProperties.max_power = updatedProperties.default_max_power;
      } else if (canonicalAction === 'ACK_FAULT' || actionCode === '6') {
        updatedProperties.alarm = null;
        updatedProperties.active_fault = null;
        updatedProperties.err_voltage = -1;
        updatedProperties.err_current = -1;
        updatedProperties.err_power = -1;
        updatedProperties.leak_current = 0;
      } else if (canonicalAction === 'START_TELEMETRY' || actionCode === '7') {
        updatedProperties.is_telemetry_streaming = true;
      } else if (canonicalAction === 'STOP_TELEMETRY' || actionCode === '8') {
        updatedProperties.is_telemetry_streaming = false;
      } else if (canonicalAction === 'CONFIG_METER_LIMITS' || canonicalAction === 'CONFIG_POWER_LIMIT' || actionCode.includes('"cmd":9')) {
        if (req.params?.max_voltage !== undefined) updatedProperties.max_voltage = Number(req.params.max_voltage);
        if (req.params?.min_voltage !== undefined) updatedProperties.min_voltage = Number(req.params.min_voltage);
        if (req.params?.max_current !== undefined) updatedProperties.max_current = Number(req.params.max_current);
        if (req.params?.max_power !== undefined) updatedProperties.max_power = Number(req.params.max_power);
        else if (req.params?.power_limit !== undefined) updatedProperties.max_power = Number(req.params.power_limit);
      }
    } else if (isSocket) {
      if (canonicalAction === 'TURN_ON' || actionCode === '13') {
        updatedProperties.is_relay_on = true;
        updatedProperties.relay_state = 'ON';
      } else if (canonicalAction === 'TURN_OFF' || actionCode === '14' || actionCode === '4') {
        updatedProperties.is_relay_on = false;
        updatedProperties.relay_state = 'OFF';
      } else if (canonicalAction === 'LOCK' || actionCode === 'LOCK') {
        updatedProperties.is_child_lock = true;
        updatedProperties.is_locked = true;
      } else if (canonicalAction === 'UNLOCK' || actionCode === 'UNLOCK') {
        updatedProperties.is_child_lock = false;
        updatedProperties.is_locked = false;
      }
    } else if (isCamera) {
      if (canonicalAction === 'STREAM_START' || actionCode === '13') {
        updatedProperties.is_streaming = true;
      } else if (canonicalAction === 'STREAM_STOP' || actionCode === '14') {
        updatedProperties.is_streaming = false;
      }
    } else {
      if (canonicalAction === 'OPEN' || req.command === 'OPEN') updatedProperties.open_state = 'OPENING';
      if (canonicalAction === 'CLOSE' || req.command === 'CLOSE') updatedProperties.open_state = 'CLOSING';
      if (canonicalAction === 'STOP' || req.command === 'STOP') updatedProperties.open_state = 'PAUSED';
      if (canonicalAction === 'LOCK' || req.command === 'LOCK') updatedProperties.is_locked = true;
      if (canonicalAction === 'UNLOCK' || req.command === 'UNLOCK') updatedProperties.is_locked = false;
      if (req.command === 'TOGGLE_CHILD_LOCK') updatedProperties.is_child_lock = !updatedProperties.is_child_lock;
    }

    await this.hotCache.setDeviceState(req.hardwareId, {
      currentProperties: updatedProperties,
      lastHeartbeat: new Date().toISOString(),
    });

    const latencyMs = Math.round(performance.now() - startTime);

    // 4. Ghi nhận bất biến vào Hộp đen kiểm toán
    this.blackboxService.logCommand({
      hardwareId: req.hardwareId,
      actorId: req.actorId,
      actorRole: req.actorRole,
      actorIp: req.actorIp,
      actionType: `CMD_${req.command}`,
      payloadSent: {
        actionCode,
        canonicalAction,
        downlinkTopic: resolvedSpec?.downlinkTopic,
        params: req.params || {},
      },
      ackStatus: 'SUCCESS',
      latencyMs,
    });

    let learnedRfId: string | undefined;
    let deletedRfId: string | number | undefined;
    let playbackData: Record<string, any> | undefined;
    if (rawAckPayload && rawAckPayload.trim().startsWith('{') && rawAckPayload.trim().endsWith('}')) {
      try {
        const parsedAck = JSON.parse(rawAckPayload.trim());
        const ackCmd = Number(parsedAck.cmd ?? parsedAck.action);
        const ackRfId = parsedAck.rfId ?? parsedAck.rf_id;
        if (ackCmd === 11 && ackRfId !== undefined && ackRfId !== null && String(ackRfId).trim() !== '') {
          learnedRfId = String(ackRfId).trim();
        } else if (ackCmd === 12 && ackRfId !== undefined && ackRfId !== null) {
          deletedRfId = (String(ackRfId).trim() === '12' || ackRfId === 12) ? 12 : String(ackRfId).trim();
        } else if (ackCmd === 15) {
          playbackData = parsedAck;
        }
      } catch (_) {}
    }

    return {
      success: true,
      ackStatus: 'SUCCESS',
      latencyMs,
      message: 'Thực hiện thành công',
      ackPayload: rawAckPayload,
      learnedRfId,
      deletedRfId,
      ...(playbackData ? { playbackData } : {}),
      deviceState: updatedProperties,
      resolvedActionCode: actionCode,
      resolvedCanonicalAction: canonicalAction,
      resolvedDownlinkTopic: resolvedSpec?.downlinkTopic,
      resolvedCategory: resolvedSpec?.category,
      resolvedModelCode: resolvedSpec?.device.modelCode,
      ...(activeViewerCount !== undefined ? { activeViewerCount } : {}),
    };
  }
}
