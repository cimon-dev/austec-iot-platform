import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../constants/device_provisioning_catalog.dart';
import 'auth_service.dart';
import 'ble_debug_logger.dart';

class BleDeviceControlService {
  static final BleDeviceControlService _instance = BleDeviceControlService._internal();
  factory BleDeviceControlService() => _instance;
  BleDeviceControlService._internal();

  BluetoothDevice? _connectedDevice;
  String? _lastHardwareId;
  final Map<String, StreamSubscription<List<int>>> _meterBleStreamSubs = {};

  /// Tách JSON payload từ gói BLE TX theo chuẩn `{user}/{hwId}/action/{code}/OK/{json}`
  static Map<String, dynamic>? extractJsonFromBleReply(String rawReply) {
    final clean = rawReply.trim();
    final braceIdx = clean.indexOf('{');
    final endIdx = clean.lastIndexOf('}');
    if (braceIdx >= 0 && endIdx > braceIdx) {
      try {
        final decoded = jsonDecode(clean.substring(braceIdx, endIdx + 1));
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  /// Xin tăng BLE MTU lên 512 byte (Android) để truyền/nhận trọn vẹn chuỗi JSON payload (cmd 4, 5, 7, 9) không bị cắt cụt
  Future<void> _tryNegotiateLargeMtu(BluetoothDevice device) async {
    if (kIsWeb) return;
    try {
      await device.requestMtu(512).timeout(const Duration(milliseconds: 1200));
    } catch (_) {}
  }

  // UUIDs chuẩn phần cứng ESP32-C3 CodeCuaCuonBLE
  static const String serviceUuid = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E";
  static const String rxCharUuid = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E";
  static const String txCharUuid = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E";

  /// Kiểm tra gói BLE TX mạch trả về có khớp chuẩn xác nhận 2 chiều `/OK` hoặc `/OK/{json}` hay không:
  /// - Dạng cơ bản: `{user}/{hwId}/action/{code}/OK`
  /// - Dạng có dữ liệu JSON: `{user}/{hwId}/action/{code}/OK/{json}`
  /// - Dạng mở rộng: `{user}/{hwId}/action/thongtin1/thongtin2/.../OK`
  bool _matchesTwoWayBleTxOk(
    String rawReply, {
    required String code,
    String expectedReply = '',
    String sentPayload = '',
  }) {
    final clean = rawReply.trim();
    if (clean.isEmpty) return false;
    final low = clean.toLowerCase();
    final lowCode = code.trim().toLowerCase();
    final lowExp = expectedReply.trim().toLowerCase();
    final lowSent = sentPayload.trim().toLowerCase();

    if (lowExp.isNotEmpty && low == lowExp) return true;
    if (lowSent.isNotEmpty && (low == '$lowSent/ok' || low.startsWith('$lowSent/ok/'))) return true;
    if (low.contains('/action/$lowCode/ok/') ||
        low.contains('/$lowCode/ok/') ||
        low.contains('/ok/{') ||
        low.endsWith('/action/$lowCode/ok') ||
        low == '$lowCode/ok' ||
        low.endsWith('/$lowCode/ok') ||
        low.endsWith('/ok') ||
        low == 'ok') {
      return true;
    }
    return false;
  }

  String _renderOfflineTemplate(
    String template, {
    required String userId,
    required String hardwareId,
    required String code,
    String? jsonPayload,
    List<String>? extraSegments,
  }) {
    final u32 = userId.length > 32 ? userId.substring(0, 32) : userId;
    final cleanExtras = (extraSegments ?? const <String>[])
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final cleanJson = (jsonPayload ?? '').trim();
    final effectiveCode = cleanExtras.isNotEmpty
        ? '$code/${cleanExtras.join('/')}'
        : code;

    String rendered = template
        .replaceAll('{user_32chars}', u32)
        .replaceAll('{userId}', userId)
        .replaceAll('{user}', userId)
        .replaceAll('{hwId}', hardwareId)
        .replaceAll('{code}', effectiveCode);

    if (rendered.contains('{json}')) {
      if (cleanJson.isNotEmpty) {
        rendered = rendered.replaceAll('{json}', cleanJson);
      } else {
        rendered = rendered.replaceAll('/{json}', '').replaceAll('{json}', '');
      }
    } else if (cleanJson.isNotEmpty) {
      rendered = '$rendered/$cleanJson';
    }
    return rendered;
  }

  /// Điều khiển Offline 2 chiều ĐỘNG hoàn toàn theo quy chuẩn thống nhất Austec:
  /// - Chiều gửi (RX): `{user}/{hwId}/action/{code}` hoặc `{user}/{hwId}/action/{code}/{json}`
  /// - Chiều trả về (TX): `{user}/{hwId}/action/{code}/OK` hoặc `{user}/{hwId}/action/{code}/OK/{json}`
  Future<bool?> sendDynamicOfflineCommand({
    required String hardwareId,
    required String action,
    String? rawCommand,
    String? jsonPayload,
    String? userId,
    List<String>? extraSegments,
    void Function(Map<String, dynamic> parsedJson)? onJsonPayloadReceived,
  }) async {
    if (kIsWeb) return false;
    final spec = DeviceProvisioningCatalog.resolveOfflineBle(hardwareId);
    if (spec == null) {
      // Chưa tải được catalog động -> trả null để caller fallback về luồng cũ
      return null;
    }
    if (!spec.supported) {
      debugPrint("[BLE Dynamic Control] ⛔ Thiết bị [$hardwareId] được cấu hình KHÔNG hỗ trợ Offline BLE (${spec.note})");
      return false;
    }

    final rule = DeviceProvisioningCatalog.resolveCommandRule(hardwareId, action);
    final code = (rawCommand != null && rawCommand.trim().isNotEmpty)
        ? rawCommand.trim()
        : (rule != null && rule.sendCode.isNotEmpty && !rule.sendCode.trim().startsWith('{')
            ? rule.sendCode.trim()
            : action.trim());

    final uid = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : (AuthService().currentUser?.id ?? 'USR-330967');

    final tpl = spec.sendTemplate.isNotEmpty ? spec.sendTemplate : '{user}/{hwId}/action/{code}';
    final primaryPayload = _renderOfflineTemplate(
      tpl,
      userId: uid,
      hardwareId: hardwareId,
      code: code,
      jsonPayload: jsonPayload,
      extraSegments: extraSegments,
    );
    final usesUserVar = tpl.contains('{user}') || tpl.contains('{user_32chars}') || tpl.contains('{userId}');
    final expectedReply = spec.replyTemplate.isNotEmpty
        ? _renderOfflineTemplate(
            spec.replyTemplate,
            userId: uid,
            hardwareId: hardwareId,
            code: code,
            jsonPayload: null,
            extraSegments: extraSegments,
          )
        : '$primaryPayload/OK';

    final normTargetSvc = spec.bleServiceUuid.replaceAll('-', '').toUpperCase();
    final normTargetRx = spec.bleRxCharUuid.replaceAll('-', '').toUpperCase();
    final normTargetTx = spec.bleTxCharUuid.replaceAll('-', '').toUpperCase();

    try {
      final cleanHw = hardwareId.toLowerCase().trim();
      BluetoothDevice? targetDevice;

      try {
        for (final dev in FlutterBluePlus.connectedDevices) {
          final n = dev.platformName.toLowerCase();
          if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
            targetDevice = dev;
            break;
          }
        }
      } catch (_) {}

      if (targetDevice == null) {
        for (final r in FlutterBluePlus.lastScanResults) {
          final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
          if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
            targetDevice = r.device;
            break;
          }
        }
      }

      if (targetDevice == null) {
        try {
          if (FlutterBluePlus.isScanningNow) {
            await FlutterBluePlus.stopScan();
          }
          await FlutterBluePlus.startScan(timeout: const Duration(milliseconds: 1800));
          final freshResults = await FlutterBluePlus.scanResults.first.timeout(
            const Duration(milliseconds: 1900),
            onTimeout: () => FlutterBluePlus.lastScanResults,
          );
          for (final r in freshResults) {
            final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
            if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
              targetDevice = r.device;
              break;
            }
          }
        } catch (_) {}
      }

      if (targetDevice == null) {
        debugPrint("[BLE Dynamic Control] ⚠️ Không tìm thấy thiết bị BLE [$hardwareId] trong tầm gần.");
        return false;
      }

      if (!targetDevice.isConnected) {
        try {
          if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
        } catch (_) {}
        await targetDevice.connect(license: License.nonprofit, timeout: const Duration(seconds: 4)).timeout(const Duration(seconds: 5));
      }
      await _tryNegotiateLargeMtu(targetDevice);

      final services = await targetDevice.discoverServices().timeout(const Duration(seconds: 4));
      BluetoothCharacteristic? rxChar;
      BluetoothCharacteristic? txChar;

      for (final s in services) {
        final sUuid = s.uuid.toString().replaceAll('-', '').toUpperCase();
        final matchSvc = normTargetSvc.isEmpty || sUuid.contains(normTargetSvc) || (normTargetSvc.length >= 8 && sUuid.contains(normTargetSvc.substring(0, 8)));
        if (matchSvc) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if (rxChar == null && normTargetRx.isNotEmpty && (cUuid.contains(normTargetRx) || (normTargetRx.length >= 8 && cUuid.contains(normTargetRx.substring(0, 8))))) {
              rxChar = c;
            }
            if (txChar == null && normTargetTx.isNotEmpty && (cUuid.contains(normTargetTx) || (normTargetTx.length >= 8 && cUuid.contains(normTargetTx.substring(0, 8))))) {
              txChar = c;
            }
          }
        }
      }

      // Fallback tìm trên toàn bộ characteristics có quyền ghi
      if (rxChar == null) {
        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if ((normTargetRx.isNotEmpty && cUuid.contains(normTargetRx.substring(0, normTargetRx.length >= 8 ? 8 : normTargetRx.length))) ||
                c.properties.write ||
                c.properties.writeWithoutResponse) {
              rxChar = c;
              break;
            }
          }
          if (rxChar != null) break;
        }
      }

      if (rxChar == null) {
        debugPrint("[BLE Dynamic Control] ⚠️ Không tìm thấy BLE RX Characteristic (${spec.bleRxCharUuid}) trên [$hardwareId].");
        return false;
      }

      // Fallback tìm TX Characteristic (Notify) nếu chưa khớp trong service chính
      if (txChar == null) {
        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if ((normTargetTx.isNotEmpty && cUuid.contains(normTargetTx.substring(0, normTargetTx.length >= 8 ? 8 : normTargetTx.length))) ||
                cUuid.contains("6E400003") ||
                c.properties.notify ||
                c.properties.indicate) {
              txChar = c;
              break;
            }
          }
          if (txChar != null) break;
        }
      }

      // Lắng nghe chiều trả về 2 chiều (Mạch → App qua BLE TX bắt buộc trả thêm /OK ở cuối)
      final Completer<bool> ackCompleter = Completer<bool>();
      StreamSubscription<List<int>>? txSub;
      if (txChar != null && (txChar.properties.notify || txChar.properties.indicate)) {
        try {
          await txChar.setNotifyValue(true);
          txSub = txChar.onValueReceived.listen((bytes) {
            final reply = utf8.decode(bytes, allowMalformed: true).trim();
            debugPrint("[BLE Dynamic Control] 📥 Mạch [$hardwareId] phản hồi BLE TX: $reply (kỳ vọng: $expectedReply)");
            BleDebugLogger.logIncoming(
              hardwareId: hardwareId,
              deviceName: targetDevice?.platformName,
              phase: 'CONTROL',
              charUuid: txChar?.uuid.toString(),
              payload: reply,
            );
            final parsedJson = extractJsonFromBleReply(reply);
            if (parsedJson != null && onJsonPayloadReceived != null) {
              try {
                onJsonPayloadReceived(parsedJson);
              } catch (_) {}
            }
            if (!ackCompleter.isCompleted &&
                _matchesTwoWayBleTxOk(
                  reply,
                  code: code,
                  expectedReply: expectedReply,
                  sentPayload: primaryPayload,
                )) {
              ackCompleter.complete(true);
            }
          });
        } catch (_) {}
      }

      final bool withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
      await rxChar.write(utf8.encode(primaryPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 2));
      BleDebugLogger.logOutgoing(
        hardwareId: hardwareId,
        deviceName: targetDevice.platformName,
        phase: 'CONTROL',
        charUuid: rxChar.uuid.toString(),
        payload: primaryPayload,
      );

      // Giữ tương thích EEPROM cũ (USR-330967 / austec) khi mẫu gửi có chứa {user} và mạch chưa trả /OK ngay
      if (usesUserVar && uid != 'USR-330967' && !ackCompleter.isCompleted) {
        await Future.delayed(const Duration(milliseconds: 60));
        if (!ackCompleter.isCompleted) {
          final eepromFallback = _renderOfflineTemplate(tpl, userId: 'USR-330967', hardwareId: hardwareId, code: code);
          await rxChar.write(utf8.encode(eepromFallback), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: eepromFallback,
          );
        }
      }

      final int waitMs = (code == '11' || code == '12') ? 8500 : 2200;
      final bool gotTwoWayOk = await ackCompleter.future.timeout(
        Duration(milliseconds: waitMs),
        onTimeout: () => false,
      );
      await txSub?.cancel();

      if (!gotTwoWayOk) {
        BleDebugLogger.logError(
          hardwareId: hardwareId,
          deviceName: targetDevice.platformName,
          phase: 'CONTROL',
          charUuid: txChar?.uuid.toString(),
          payload: 'TIMEOUT: Không nhận được phản hồi 2 chiều /OK từ BLE TX (kỳ vọng: ${expectedReply.isNotEmpty ? expectedReply : "$primaryPayload/OK"})',
        );
        debugPrint("[BLE Dynamic Control] ❌ Mạch [$hardwareId] không phản hồi /OK qua BLE TX sau ${waitMs}ms.");
        return false;
      }

      debugPrint("[BLE Dynamic Control] ✅ Xác nhận 2 chiều BLE TX (/OK) thành công từ [$hardwareId]: $primaryPayload");
      _connectedDevice = targetDevice;
      _lastHardwareId = hardwareId;
      return true;
    } catch (e) {
      debugPrint("[BLE Dynamic Control] ⚠️ Lỗi điều khiển Offline BLE động [$hardwareId]: $e");
      return false;
    }
  }

  /// Bắt đầu lắng nghe luồng dữ liệu liên tục qua BLE (cmd 7 -> nhận liên tục action/7/OK/{json} & action/5/OK/{json}) khi Công tơ mất Wi-Fi
  Future<bool> startMeterBleTelemetry({
    required String hardwareId,
    String? userId,
    required void Function(Map<String, dynamic> payload) onJsonData,
  }) async {
    if (kIsWeb) return false;
    final key = hardwareId.toLowerCase().trim();
    await stopMeterBleTelemetry(hardwareId: hardwareId, sendStopCmd: false);

    final uid = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : (AuthService().currentUser?.id ?? 'USR-330967');

    try {
      final cleanHw = key;
      BluetoothDevice? targetDevice;
      for (final dev in FlutterBluePlus.connectedDevices) {
        final n = dev.platformName.toLowerCase();
        if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
          targetDevice = dev;
          break;
        }
      }
      if (targetDevice == null) {
        for (final r in FlutterBluePlus.lastScanResults) {
          final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
          if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
            targetDevice = r.device;
            break;
          }
        }
      }
      if (targetDevice == null) {
        try {
          if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
          await FlutterBluePlus.startScan(timeout: const Duration(milliseconds: 1800));
          final results = await FlutterBluePlus.scanResults.first.timeout(
            const Duration(milliseconds: 1900),
            onTimeout: () => FlutterBluePlus.lastScanResults,
          );
          for (final r in results) {
            final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
            if (n == cleanHw || n.contains(cleanHw) || (n.isNotEmpty && cleanHw.contains(n))) {
              targetDevice = r.device;
              break;
            }
          }
        } catch (_) {}
      }
      if (targetDevice == null) return false;

      if (!targetDevice.isConnected) {
        await targetDevice.connect(license: License.nonprofit, timeout: const Duration(seconds: 4)).timeout(const Duration(seconds: 5));
      }
      await _tryNegotiateLargeMtu(targetDevice);
      final services = await targetDevice.discoverServices().timeout(const Duration(seconds: 4));

      BluetoothCharacteristic? rxChar;
      BluetoothCharacteristic? txChar;
      for (final s in services) {
        for (final c in s.characteristics) {
          final u = c.uuid.toString().replaceAll('-', '').toUpperCase();
          if (rxChar == null && (u.contains('6E400002') || c.properties.write || c.properties.writeWithoutResponse)) {
            rxChar = c;
          }
          if (txChar == null && (u.contains('6E400003') || c.properties.notify || c.properties.indicate)) {
            txChar = c;
          }
        }
      }
      if (rxChar == null || txChar == null) return false;

      await txChar.setNotifyValue(true);
      _meterBleStreamSubs[key] = txChar.onValueReceived.listen((bytes) {
        final reply = utf8.decode(bytes, allowMalformed: true).trim();
        BleDebugLogger.logIncoming(
          hardwareId: hardwareId,
          deviceName: targetDevice?.platformName,
          phase: 'CONTROL',
          charUuid: txChar?.uuid.toString(),
          payload: reply,
        );
        final parsed = extractJsonFromBleReply(reply);
        if (parsed != null) {
          onJsonData(parsed);
        }
      });

      final startPayload = '$uid/$hardwareId/action/7';
      final withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
      await rxChar.write(utf8.encode(startPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 2));
      BleDebugLogger.logOutgoing(
        hardwareId: hardwareId,
        deviceName: targetDevice.platformName,
        phase: 'CONTROL',
        charUuid: rxChar.uuid.toString(),
        payload: startPayload,
      );
      _connectedDevice = targetDevice;
      _lastHardwareId = hardwareId;
      return true;
    } catch (e) {
      debugPrint("[BLE Meter Stream] ⚠️ Không thể mở luồng BLE cmd 7 [$hardwareId]: $e");
      return false;
    }
  }

  Future<void> stopMeterBleTelemetry({
    required String hardwareId,
    String? userId,
    bool sendStopCmd = true,
  }) async {
    final key = hardwareId.toLowerCase().trim();
    await _meterBleStreamSubs[key]?.cancel();
    _meterBleStreamSubs.remove(key);
    if (sendStopCmd && !kIsWeb) {
      await sendDynamicOfflineCommand(
        hardwareId: hardwareId,
        action: 'STOP_TELEMETRY',
        rawCommand: '8',
        userId: userId,
      );
    }
  }

  /// Gửi lệnh điều khiển trực tiếp tới rơ-le bo mạch ESP32 qua BLE:
  /// Cú pháp firmware CodeCuaCuonBLE (bluetooth.h):
  ///   {userId}/{hardwareId}/action/{actionNumber}
  /// Trong đó actionNumber:
  ///   "1": Mở cửa (Up relay kích hoạt -> tiếng tạch tạch)
  ///   "2": Đóng cửa (Down relay kích hoạt -> tiếng tạch tạch)
  ///   "3": Dừng khẩn cấp (Stop relay kích hoạt -> tiếng tạch tạch)
  Future<bool> sendDoorAction({
    required String hardwareId,
    required String actionNumber,
  }) async {
    if (kIsWeb) return false;

    final currentUser = AuthService().currentUser;
    final currentUserId = (currentUser != null && currentUser.id.isNotEmpty)
        ? currentUser.id
        : 'USR-330967';

    final payloadPrimary = "$currentUserId/$hardwareId/action/$actionNumber";

    try {
      BluetoothDevice? targetDevice;
      if (_connectedDevice != null &&
          _lastHardwareId?.toLowerCase() == hardwareId.toLowerCase() &&
          _connectedDevice!.isConnected) {
        targetDevice = _connectedDevice;
      }

      if (targetDevice == null) {
        try {
          for (final dev in FlutterBluePlus.connectedDevices) {
            final n = dev.platformName.toLowerCase();
            if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
              targetDevice = dev;
              break;
            }
          }
        } catch (_) {}
      }

      if (targetDevice == null) {
        for (final r in FlutterBluePlus.lastScanResults) {
          final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
          if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
            targetDevice = r.device;
            break;
          }
        }
      }

      if (targetDevice == null) {
        try {
          if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
          await FlutterBluePlus.startScan(timeout: const Duration(milliseconds: 1500));
          final freshResults = await FlutterBluePlus.scanResults.first.timeout(
            const Duration(milliseconds: 1600),
            onTimeout: () => FlutterBluePlus.lastScanResults,
          );
          for (final r in freshResults) {
            final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
            if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
              targetDevice = r.device;
              break;
            }
          }
        } catch (_) {}
      }

      if (targetDevice == null) {
        debugPrint("[BLE Door Control] ⚠️ Không tìm thấy thiết bị BLE [$hardwareId] trong tầm quét");
        return false;
      }

      if (!targetDevice.isConnected) {
        try {
          if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
        } catch (_) {}
        await targetDevice.connect(
          license: License.nonprofit,
          timeout: const Duration(seconds: 3),
        ).timeout(const Duration(seconds: 4));
      }

      // 4. Khám phá GATT Services & Characteristic RX / TX
      final services = await targetDevice.discoverServices().timeout(const Duration(seconds: 3));
      BluetoothCharacteristic? rxChar;
      BluetoothCharacteristic? txChar;

      for (final s in services) {
        final sUuid = s.uuid.toString().replaceAll('-', '').toUpperCase();
        if (sUuid.contains("6E400001")) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if (rxChar == null && cUuid.contains("6E400002")) {
              rxChar = c;
            }
            if (txChar == null && (cUuid.contains("6E400003") || c.properties.notify)) {
              txChar = c;
            }
          }
        }
      }

      // Fallback tìm trên tất cả các dịch vụ
      if (rxChar == null || txChar == null) {
        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if (rxChar == null && cUuid.contains("6E400002")) {
              rxChar = c;
            }
            if (txChar == null && (cUuid.contains("6E400003") || c.properties.notify)) {
              txChar = c;
            }
          }
        }
      }

      if (rxChar != null) {
        final Completer<bool> ackCompleter = Completer<bool>();
        StreamSubscription<List<int>>? txSub;
        if (txChar != null && (txChar.properties.notify || txChar.properties.indicate)) {
          try {
            await txChar.setNotifyValue(true);
            txSub = txChar.onValueReceived.listen((bytes) {
              final reply = utf8.decode(bytes, allowMalformed: true).trim();
              BleDebugLogger.logIncoming(
                hardwareId: hardwareId,
                deviceName: targetDevice?.platformName,
                phase: 'CONTROL',
                charUuid: txChar?.uuid.toString(),
                payload: reply,
              );
              if (!ackCompleter.isCompleted &&
                  _matchesTwoWayBleTxOk(
                    reply,
                    code: actionNumber,
                    expectedReply: "$payloadPrimary/OK",
                  )) {
                ackCompleter.complete(true);
              }
            });
          } catch (_) {}
        }

        final bool withoutResponse = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
        await rxChar.write(utf8.encode(payloadPrimary), withoutResponse: withoutResponse).timeout(const Duration(seconds: 2));
        BleDebugLogger.logOutgoing(
          hardwareId: hardwareId,
          deviceName: targetDevice.platformName,
          phase: 'CONTROL',
          charUuid: rxChar.uuid.toString(),
          payload: payloadPrimary,
        );
        if (!ackCompleter.isCompleted) {
          await Future.delayed(const Duration(milliseconds: 40));
          if (!ackCompleter.isCompleted) {
            await rxChar.write(utf8.encode("USR-330967/$hardwareId/action/$actionNumber"), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
          }
        }

        final int waitMs = (actionNumber == '11' || actionNumber == '12') ? 8500 : 2200;
        final bool gotOk = await ackCompleter.future.timeout(
          Duration(milliseconds: waitMs),
          onTimeout: () => false,
        );
        await txSub?.cancel();

        if (!gotOk) {
          BleDebugLogger.logError(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: txChar?.uuid.toString(),
            payload: 'TIMEOUT: Không nhận được phản hồi $payloadPrimary/OK từ BLE TX',
          );
          return false;
        }

        debugPrint("[BLE Door Control] ✅ Xác nhận 2 chiều BLE TX (/OK) thành công: $payloadPrimary/OK");
        _connectedDevice = targetDevice;
        _lastHardwareId = hardwareId;
        return true;
      }
    } catch (e) {
      debugPrint("[BLE Door Control] ⚠️ Lỗi truyền lệnh BLE: $e");
    }
    return false;
  }

  /// Gửi lệnh điều khiển trực tiếp tới Ổ cắm thông minh OCAM qua BLE:
  /// Khớp 100% firmware ocammoi (bluetooth.h - handleReceivedData):
  ///   "13" hoặc "1": ocam.BAT() (Bật rơ-le)
  ///   "14": ocam.TAT() (Tắt rơ-le)
  ///   "3": ocam.dung() (Dừng rơ-le)
  /// Định dạng chuỗi BLE: {uid}/{device_id}/action/{code}
  Future<bool> sendSocketAction({
    required String hardwareId,
    required String actionNumber, // "13" (Bật), "14" (Tắt), "3" (Dừng) hoặc "1"/"0"
    String? userId,
  }) async {
    if (kIsWeb) return false;

    // Chuẩn hóa mã lệnh theo ocammoi (13: BAT, 14: TAT, 3: dung, 11: RF_SETUP, 12: RF_CLEAR)
    final String socketCode = (actionNumber == "TURN_ON" || actionNumber == "ON" || actionNumber == "13" || actionNumber == "1")
        ? "13"
        : (actionNumber == "STOP" || actionNumber == "DUNG" || actionNumber == "3")
            ? "3"
            : (actionNumber == "RF_SETUP" || actionNumber == "RF_PAIR_NEW" || actionNumber == "11")
                ? "11"
                : (actionNumber == "RF_CLEAR" || actionNumber == "RF_CLEAR_ALL" || actionNumber == "12")
                    ? "12"
                    : "14";

    final String uid = (userId != null && userId.isNotEmpty)
        ? userId
        : (AuthService().currentUser?.id ?? '00000000-0000-0000-0000-000000000001');

    final String primaryPayload = "$uid/$hardwareId/action/$socketCode";
    final String eepromPayload = "USR-330967/$hardwareId/action/$socketCode";

    try {
      BluetoothDevice? targetDevice;
      final connectedList = FlutterBluePlus.connectedDevices;
      for (final dev in connectedList) {
        final n = dev.platformName.toLowerCase();
        if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
          targetDevice = dev;
          break;
        }
      }

      if (targetDevice == null) {
        final scanResults = FlutterBluePlus.lastScanResults;
        for (final r in scanResults) {
          final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
          if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
            targetDevice = r.device;
            break;
          }
        }
      }

      // Nếu chưa có trong cache, quét nhanh 1.5s để bắt sóng BLE ổ cắm ở gần
      if (targetDevice == null) {
        try {
          if (FlutterBluePlus.isScanningNow) {
            await FlutterBluePlus.stopScan();
          }
          await FlutterBluePlus.startScan(
            timeout: const Duration(milliseconds: 1500),
          );
          final freshResults = await FlutterBluePlus.scanResults.first.timeout(
            const Duration(milliseconds: 1600),
            onTimeout: () => FlutterBluePlus.lastScanResults,
          );
          for (final r in freshResults) {
            final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
            if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
              targetDevice = r.device;
              break;
            }
          }
        } catch (_) {}
      }

      if (targetDevice != null) {
        if (!targetDevice.isConnected) {
          await targetDevice.connect(license: License.nonprofit, timeout: const Duration(seconds: 4));
        }
        final services = await targetDevice.discoverServices();
        BluetoothCharacteristic? rxChar;
        BluetoothCharacteristic? txChar;

        // 1. Tìm Nordic UART RX (6E400002) & TX (6E400003) Characteristic
        for (final s in services) {
          final sUuid = s.uuid.toString().replaceAll('-', '').toUpperCase();
          if (sUuid.contains("6E400001")) {
            for (final c in s.characteristics) {
              final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
              if (rxChar == null && cUuid.contains("6E400002")) {
                rxChar = c;
              }
              if (txChar == null && (cUuid.contains("6E400003") || c.properties.notify)) {
                txChar = c;
              }
            }
          }
        }

        // 2. Fallback tìm trên tất cả các dịch vụ
        if (rxChar == null || txChar == null) {
          for (final s in services) {
            for (final c in s.characteristics) {
              final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
              if (rxChar == null && (cUuid.contains("6E400002") || cUuid.contains("BEA5A000") || cUuid.contains("BEA5"))) {
                rxChar = c;
              }
              if (txChar == null && (cUuid.contains("6E400003") || c.properties.notify)) {
                txChar = c;
              }
            }
          }
        }

        if (rxChar != null) {
          final Completer<bool> ackCompleter = Completer<bool>();
          StreamSubscription<List<int>>? txSub;
          if (txChar != null && (txChar.properties.notify || txChar.properties.indicate)) {
            try {
              await txChar.setNotifyValue(true);
              txSub = txChar.onValueReceived.listen((bytes) {
                final reply = utf8.decode(bytes, allowMalformed: true).trim();
                BleDebugLogger.logIncoming(
                  hardwareId: hardwareId,
                  deviceName: targetDevice?.platformName,
                  phase: 'CONTROL',
                  charUuid: txChar?.uuid.toString(),
                  payload: reply,
                );
                if (!ackCompleter.isCompleted &&
                    _matchesTwoWayBleTxOk(
                      reply,
                      code: socketCode,
                      expectedReply: "$primaryPayload/OK",
                    )) {
                  ackCompleter.complete(true);
                }
              });
            } catch (_) {}
          }

          final bool withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
          await rxChar.write(utf8.encode(primaryPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 2));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: primaryPayload,
          );
          if (!ackCompleter.isCompleted) {
            await Future.delayed(const Duration(milliseconds: 40));
            if (!ackCompleter.isCompleted) {
              await rxChar.write(utf8.encode(eepromPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
              BleDebugLogger.logOutgoing(
                hardwareId: hardwareId,
                deviceName: targetDevice.platformName,
                phase: 'CONTROL',
                charUuid: rxChar.uuid.toString(),
                payload: eepromPayload,
              );
            }
          }

          final int waitMs = (socketCode == '11' || socketCode == '12') ? 8500 : 2200;
          final bool gotOk = await ackCompleter.future.timeout(
            Duration(milliseconds: waitMs),
            onTimeout: () => false,
          );
          await txSub?.cancel();

          if (!gotOk) {
            BleDebugLogger.logError(
              hardwareId: hardwareId,
              deviceName: targetDevice.platformName,
              phase: 'CONTROL',
              charUuid: txChar?.uuid.toString(),
              payload: 'TIMEOUT: Không nhận được phản hồi $primaryPayload/OK từ BLE TX',
            );
            return false;
          }

          debugPrint("[BLE Socket Control] ✅ Xác nhận 2 chiều BLE TX (/OK) thành công: $primaryPayload/OK");
          return true;
        }
      }
    } catch (e) {
      debugPrint("[BLE Socket Control] ⚠️ Lỗi gửi lệnh ổ cắm qua BLE: $e");
    }
    return false;
  }

  /// Gửi lệnh điều khiển hoặc cấu hình tham số trực tiếp tới BMS qua BLE (khi mất Wi-Fi hoặc không có Internet)
  Future<bool> sendBmsCommand({
    required String hardwareId,
    required String command,
  }) async {
    if (kIsWeb) return false;

    try {
      BluetoothDevice? targetDevice;
      final cleanHwId = hardwareId.toLowerCase().trim();

      // 1. Kiểm tra danh sách thiết bị đang kết nối
      try {
        final connectedList = FlutterBluePlus.connectedDevices;
        for (final dev in connectedList) {
          final n = dev.platformName.toLowerCase();
          if (n == cleanHwId || n.contains(cleanHwId) || cleanHwId.contains(n)) {
            targetDevice = dev;
            break;
          }
        }
      } catch (_) {}

      // 2. Kiểm tra scan results gần nhất
      if (targetDevice == null) {
        final scanResults = FlutterBluePlus.lastScanResults;
        for (final r in scanResults) {
          final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
          if (n == cleanHwId || n.contains(cleanHwId) || cleanHwId.contains(n)) {
            targetDevice = r.device;
            break;
          }
        }
      }

      // 3. Nếu chưa thấy, quét nhanh 2.5s
      if (targetDevice == null) {
        try {
          if (!FlutterBluePlus.isScanningNow) {
            await FlutterBluePlus.startScan(timeout: const Duration(seconds: 3));
            await Future.delayed(const Duration(milliseconds: 2500));
            try { await FlutterBluePlus.stopScan(); } catch (_) {}
            for (final r in FlutterBluePlus.lastScanResults) {
              final n = (r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName).toLowerCase();
              if (n == cleanHwId || n.contains(cleanHwId) || cleanHwId.contains(n)) {
                targetDevice = r.device;
                break;
              }
            }
          }
        } catch (_) {}
      }

      if (targetDevice != null) {
        if (!targetDevice.isConnected) {
          await targetDevice.connect(license: License.nonprofit, timeout: const Duration(seconds: 5));
          await Future.delayed(const Duration(milliseconds: 200));
        }

        final services = await targetDevice.discoverServices();
        BluetoothCharacteristic? rxChar;
        BluetoothCharacteristic? txChar;

        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().toLowerCase().replaceAll('-', '');
            // BMS CHAR_COMMAND_UUID: 8258380b... hoặc BEA5
            if (rxChar == null && (cUuid.contains("8258380b") || cUuid.contains("bea5") || (c.properties.write || c.properties.writeWithoutResponse))) {
              rxChar = c;
            }
            if (txChar == null && (cUuid.contains("beb5483e") || c.properties.notify)) {
              txChar = c;
            }
          }
        }

        if (rxChar != null) {
          final Completer<bool> ackCompleter = Completer<bool>();
          StreamSubscription<List<int>>? txSub;
          if (txChar != null && (txChar.properties.notify || txChar.properties.indicate)) {
            try {
              await txChar.setNotifyValue(true);
              txSub = txChar.onValueReceived.listen((bytes) {
                final reply = utf8.decode(bytes, allowMalformed: true).trim();
                BleDebugLogger.logIncoming(
                  hardwareId: hardwareId,
                  deviceName: targetDevice?.platformName,
                  phase: 'CONTROL',
                  charUuid: txChar?.uuid.toString(),
                  payload: reply,
                );
                if (!ackCompleter.isCompleted &&
                    _matchesTwoWayBleTxOk(
                      reply,
                      code: command,
                      expectedReply: "$command/OK",
                    )) {
                  ackCompleter.complete(true);
                }
              });
            } catch (_) {}
          }

          final bool withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
          await rxChar.write(utf8.encode(command), withoutResponse: withoutResp).timeout(const Duration(seconds: 3));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: command,
          );

          final bool gotOk = await ackCompleter.future.timeout(
            const Duration(milliseconds: 2200),
            onTimeout: () => false,
          );
          await txSub?.cancel();
          if (!gotOk) {
            BleDebugLogger.logError(
              hardwareId: hardwareId,
              deviceName: targetDevice.platformName,
              phase: 'CONTROL',
              charUuid: txChar?.uuid.toString(),
              payload: 'TIMEOUT: Không nhận được phản hồi $command/OK từ BLE TX',
            );
            return false;
          }

          debugPrint("[BLE BMS Control] ✅ Xác nhận 2 chiều BLE TX (/OK) thành công: $command/OK");
          return true;
        }
      }
    } catch (e) {
      debugPrint("[BLE BMS Control] ⚠️ Lỗi gửi lệnh BMS qua BLE: $e");
    }
    return false;
  }
}
