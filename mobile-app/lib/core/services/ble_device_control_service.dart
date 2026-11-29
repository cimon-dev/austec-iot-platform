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
  BluetoothCharacteristic? _rxCharacteristic;
  String? _lastHardwareId;

  // UUIDs chuẩn phần cứng ESP32-C3 CodeCuaCuonBLE
  static const String serviceUuid = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E";
  static const String rxCharUuid = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E";

  String _renderOfflineTemplate(
    String template, {
    required String userId,
    required String hardwareId,
    required String code,
  }) {
    final u32 = userId.length > 32 ? userId.substring(0, 32) : userId;
    return template
        .replaceAll('{user_32chars}', u32)
        .replaceAll('{userId}', userId)
        .replaceAll('{user}', userId)
        .replaceAll('{hwId}', hardwareId)
        .replaceAll('{code}', code);
  }

  /// Điều khiển Offline 2 chiều ĐỘNG hoàn toàn theo cấu hình từ Protocol Registry (/protocol -> GET /api/protocols/catalog):
  /// - Tự kiểm tra `offlineBle.supported`
  /// - Tự lấy `bleServiceUuid`, `bleRxCharUuid`, `bleTxCharUuid`, `sendTemplate`, `replyTemplate` và `sendCode`
  /// - Lắng nghe chiều trả về trên `bleTxCharUuid` để ghi nhận xác nhận 2 chiều (VD: `{user}/{hwId}/action/{code}/OK`)
  Future<bool?> sendDynamicOfflineCommand({
    required String hardwareId,
    required String action,
    String? rawCommand,
    String? userId,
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
        : (rule != null && rule.sendCode.isNotEmpty ? rule.sendCode : action.trim());

    final uid = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : (AuthService().currentUser?.id ?? 'USR-330967');

    final tpl = spec.sendTemplate.isNotEmpty ? spec.sendTemplate : '{user}/{hwId}/action/{code}';
    final primaryPayload = _renderOfflineTemplate(tpl, userId: uid, hardwareId: hardwareId, code: code);
    final usesUserVar = tpl.contains('{user}') || tpl.contains('{user_32chars}') || tpl.contains('{userId}');
    final expectedReply = spec.replyTemplate.isNotEmpty
        ? _renderOfflineTemplate(spec.replyTemplate, userId: uid, hardwareId: hardwareId, code: code)
        : '';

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

      // Lắng nghe chiều trả về 2 chiều (Mạch → App qua BLE TX) nếu thiết bị hỗ trợ notify
      StreamSubscription<List<int>>? txSub;
      if (txChar != null && txChar.properties.notify) {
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

      // Giữ tương thích EEPROM cũ (USR-330967 / austec) khi mẫu gửi có chứa {user}
      if (usesUserVar && uid != 'USR-330967') {
        await Future.delayed(const Duration(milliseconds: 30));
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

      await Future.delayed(const Duration(milliseconds: 120));
      await txSub?.cancel();

      debugPrint("[BLE Dynamic Control] ⚡ Đã gửi lệnh Offline BLE động tới [$hardwareId]: $primaryPayload");
      _connectedDevice = targetDevice;
      _rxCharacteristic = rxChar;
      _lastHardwareId = hardwareId;
      return true;
    } catch (e) {
      debugPrint("[BLE Dynamic Control] ⚠️ Lỗi điều khiển Offline BLE động [$hardwareId]: $e");
      return false;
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
      // 1. Tận dụng kết nối BLE sẵn có nếu thiết bị vẫn đang kết nối
      if (_connectedDevice != null &&
          _lastHardwareId?.toLowerCase() == hardwareId.toLowerCase() &&
          _connectedDevice!.isConnected &&
          _rxCharacteristic != null) {
        final bool withoutResponse =
            _rxCharacteristic!.properties.writeWithoutResponse && !_rxCharacteristic!.properties.write;
        await _rxCharacteristic!.write(utf8.encode(payloadPrimary), withoutResponse: withoutResponse).timeout(const Duration(seconds: 2));
        BleDebugLogger.logOutgoing(
          hardwareId: hardwareId,
          deviceName: _connectedDevice?.platformName,
          phase: 'CONTROL',
          charUuid: _rxCharacteristic!.uuid.toString(),
          payload: payloadPrimary,
        );
        await Future.delayed(const Duration(milliseconds: 30));
        await _rxCharacteristic!.write(utf8.encode("austec/$hardwareId/action/$actionNumber"), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
        await Future.delayed(const Duration(milliseconds: 30));
        await _rxCharacteristic!.write(utf8.encode("$hardwareId/action/$actionNumber"), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
        await Future.delayed(const Duration(milliseconds: 30));
        await _rxCharacteristic!.write(utf8.encode(actionNumber), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
        debugPrint("[BLE Door Control] ⚡ Gửi lệnh trực tiếp BLE siêu tốc thành công: $payloadPrimary");
        return true;
      }

      // 2. Tìm thiết bị BLE ở cự ly gần
      BluetoothDevice? targetDevice;

      // Kiểm tra danh sách thiết bị đã kết nối của hệ điều hành
      try {
        final connectedList = FlutterBluePlus.connectedDevices;
        for (final dev in connectedList) {
          final n = dev.platformName.toLowerCase();
          if (n == hardwareId.toLowerCase() || n.contains(hardwareId.toLowerCase())) {
            targetDevice = dev;
            break;
          }
        }
      } catch (_) {}

      // Kiểm tra kết quả quét gần nhất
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

      // Nếu chưa có, quét nhanh 1.5s để bắt sóng BLE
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

      if (targetDevice == null) {
        debugPrint("[BLE Door Control] ⚠️ Không tìm thấy thiết bị BLE [$hardwareId] trong tầm quét");
        return false;
      }

      // 3. Kết nối với thiết bị BLE
      if (!targetDevice.isConnected) {
        try {
          if (FlutterBluePlus.isScanningNow) {
            await FlutterBluePlus.stopScan();
          }
        } catch (_) {}

        await targetDevice.connect(
          license: License.nonprofit,
          timeout: const Duration(seconds: 3),
        ).timeout(const Duration(seconds: 4));
      }

      // 4. Khám phá GATT Services & Characteristic RX
      final services = await targetDevice.discoverServices().timeout(const Duration(seconds: 3));
      BluetoothCharacteristic? rxChar;

      for (final s in services) {
        final sUuid = s.uuid.toString().replaceAll('-', '').toUpperCase();
        if (sUuid.contains("6E400001")) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if (cUuid.contains("6E400002")) {
              rxChar = c;
              break;
            }
          }
        }
        if (rxChar != null) break;
      }

      // Fallback tìm trên tất cả các dịch vụ
      if (rxChar == null) {
        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
            if (cUuid.contains("6E400002")) {
              rxChar = c;
              break;
            }
          }
          if (rxChar != null) break;
        }
      }

      if (rxChar != null) {
        final bool withoutResponse = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
        await rxChar.write(utf8.encode(payloadPrimary), withoutResponse: withoutResponse).timeout(const Duration(seconds: 2));
        BleDebugLogger.logOutgoing(
          hardwareId: hardwareId,
          deviceName: targetDevice.platformName,
          phase: 'CONTROL',
          charUuid: rxChar.uuid.toString(),
          payload: payloadPrimary,
        );
        await Future.delayed(const Duration(milliseconds: 30));
        await rxChar.write(utf8.encode("austec/$hardwareId/action/$actionNumber"), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
        await Future.delayed(const Duration(milliseconds: 30));
        await rxChar.write(utf8.encode("$hardwareId/action/$actionNumber"), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));
        await Future.delayed(const Duration(milliseconds: 30));
        await rxChar.write(utf8.encode(actionNumber), withoutResponse: withoutResponse).timeout(const Duration(seconds: 1));

        debugPrint("[BLE Door Control] ✅ Đã truyền lệnh BLE trực tiếp tới rơ-le bo mạch ESP32: $payloadPrimary");
        _connectedDevice = targetDevice;
        _rxCharacteristic = rxChar;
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

        // 1. Tìm Nordic UART RX Characteristic 6E400002 (chuẩn ocammoi)
        for (final s in services) {
          final sUuid = s.uuid.toString().replaceAll('-', '').toUpperCase();
          if (sUuid.contains("6E400001")) {
            for (final c in s.characteristics) {
              final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
              if (cUuid.contains("6E400002")) {
                rxChar = c;
                break;
              }
            }
          }
          if (rxChar != null) break;
        }

        // 2. Fallback tìm trên tất cả các dịch vụ (hỗ trợ cả UUID BEA5 hoặc characteristic có cờ write)
        if (rxChar == null) {
          for (final s in services) {
            for (final c in s.characteristics) {
              final cUuid = c.uuid.toString().replaceAll('-', '').toUpperCase();
              if (cUuid.contains("6E400002") || cUuid.contains("BEA5A000") || cUuid.contains("BEA5")) {
                rxChar = c;
                break;
              }
            }
            if (rxChar != null) break;
          }
        }

        if (rxChar != null) {
          final bool withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
          // Gửi theo định dạng chuẩn ocammoi với user EEPROM phần cứng (USR-330967)
          await rxChar.write(utf8.encode(eepromPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 2));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: eepromPayload,
          );
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode(primaryPayload), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: primaryPayload,
          );
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode("austec/$hardwareId/action/$socketCode"), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode("$hardwareId/action/$socketCode"), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode(socketCode), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          await Future.delayed(const Duration(milliseconds: 30));

          // Kích hoạt đồng thời cả GPIO 3/4 (mã 3: ON, mã 4: OFF) với USR-330967
          final altCode = (socketCode == "13" || socketCode == "1") ? "3" : "4";
          await rxChar.write(utf8.encode("USR-330967/$hardwareId/action/$altCode"), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode("$uid/$hardwareId/action/$altCode"), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));
          await Future.delayed(const Duration(milliseconds: 30));
          await rxChar.write(utf8.encode(altCode), withoutResponse: withoutResp).timeout(const Duration(seconds: 1));

          debugPrint("[BLE Socket Control] ⚡ Đã truyền lệnh rơ-le ổ cắm $hardwareId: $primaryPayload");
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

        for (final s in services) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().toLowerCase().replaceAll('-', '');
            // BMS CHAR_COMMAND_UUID: 8258380b... hoặc BEA5
            if (cUuid.contains("8258380b") || cUuid.contains("bea5") || (c.properties.write || c.properties.writeWithoutResponse)) {
              rxChar = c;
              break;
            }
          }
          if (rxChar != null) break;
        }

        if (rxChar != null) {
          final bool withoutResp = rxChar.properties.writeWithoutResponse && !rxChar.properties.write;
          await rxChar.write(utf8.encode(command), withoutResponse: withoutResp).timeout(const Duration(seconds: 3));
          BleDebugLogger.logOutgoing(
            hardwareId: hardwareId,
            deviceName: targetDevice.platformName,
            phase: 'CONTROL',
            charUuid: rxChar.uuid.toString(),
            payload: command,
          );
          debugPrint("[BLE BMS Control] ⚡ Đã truyền lệnh xuống BMS qua BLE: $command");
          return true;
        }
      }
    } catch (e) {
      debugPrint("[BLE BMS Control] ⚠️ Lỗi gửi lệnh BMS qua BLE: $e");
    }
    return false;
  }
}
