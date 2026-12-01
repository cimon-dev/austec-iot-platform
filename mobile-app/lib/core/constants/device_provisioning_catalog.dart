import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device_model.dart';
import 'api_config.dart';
import 'app_theme.dart';

/// Dữ liệu đầu vào cần nạp xuống bo mạch phần cứng ESP32
class ProvisioningInputData {
  final String ssid;
  final String password;
  final String userId;
  final String brokerIp;
  final int brokerPort;

  const ProvisioningInputData({
    required this.ssid,
    required this.password,
    required this.userId,
    required this.brokerIp,
    this.brokerPort = 1883,
  });
}

/// Đặc tả điều khiển Offline 2 chiều qua Bluetooth BLE (đồng bộ từ GET /api/protocols/catalog)
class OfflineBleControlSpec {
  final bool supported;
  final String bleServiceUuid;
  final String bleRxCharUuid;
  final String bleTxCharUuid;
  final String sendTemplate;
  final String replyTemplate;
  final String note;

  const OfflineBleControlSpec({
    required this.supported,
    required this.bleServiceUuid,
    required this.bleRxCharUuid,
    required this.bleTxCharUuid,
    required this.sendTemplate,
    required this.replyTemplate,
    this.note = '',
  });
}

/// Quy tắc mã lệnh điều khiển động (đồng bộ từ GET /api/protocols/catalog)
class DynamicCommandRule {
  final String canonicalAction;
  final String sendCode;
  final String expectedAckCodes;
  final int timeoutMs;

  const DynamicCommandRule({
    required this.canonicalAction,
    required this.sendCode,
    required this.expectedAckCodes,
    required this.timeoutMs,
  });
}

/// Định nghĩa Hồ sơ Ghép nối (Profile) cho từng chủng loại thiết bị IoT
class DeviceProvisioningProfile {
  /// Mã phân loại thiết bị trong hệ thống
  final DeviceCategory category;

  /// Tên gọi hiển thị tiêu chuẩn (VD: Cửa Cuốn Austec, Camera An Ninh AI)
  final String defaultTitle;

  /// Mã Model lưu trong CSDL PostgreSQL (phục vụ kích hoạt bảo hành điện tử)
  final String defaultModelCode;

  /// Icon nhận diện trực quan trên giao diện Mobile
  final IconData icon;

  /// Màu sắc chủ đạo (Badge, viền card)
  final Color accentColor;

  /// Danh sách các Service UUID BLE đặc trưng của thiết bị (viết thường, không dấu gạch ngang hoặc có gạch ngang)
  final List<String> bleServiceUuids;

  /// Danh sách từ khóa nhận diện trong Tên sóng Bluetooth quảng bá (advName)
  final List<String> nameKeywords;

  /// Danh sách từ khóa loại trừ (VD: Camera loại trừ ocam, socket, smartsw)
  final List<String> excludeKeywords;

  /// Chế độ xác nhận Online từ Protocol Registry (ONBOARD_AND_PING, TELEMETRY_WINDOW, STATUS_ONCE, BLE_ONLY_BYPASS)
  final String? onlineVerifyMode;

  /// Cấu hình Điều khiển Offline 2 chiều qua BLE đồng bộ từ Protocol Registry
  final OfflineBleControlSpec? offlineBle;

  /// Danh sách mã lệnh động đồng bộ từ Protocol Registry
  final List<DynamicCommandRule> commands;

  /// BLE Characteristic UUID nhận dữ liệu nạp (RX Characteristic)
  final String bleRxCharUuid;

  /// BLE Characteristic UUID phát dữ liệu phản hồi (TX Characteristic / Notify)
  final String? bleTxCharUuid;

  /// Hàm đóng gói chuỗi payload gửi qua sóng Bluetooth BLE
  final String Function(ProvisioningInputData data) buildBlePayload;

  /// Hàm xây dựng đường dẫn nạp qua kênh Wi-Fi SoftAP (nếu không dùng BLE)
  final Uri Function(ProvisioningInputData data, {String apHost}) buildSoftApUri;

  const DeviceProvisioningProfile({
    required this.category,
    required this.defaultTitle,
    required this.defaultModelCode,
    required this.icon,
    required this.accentColor,
    required this.bleServiceUuids,
    required this.nameKeywords,
    this.excludeKeywords = const [],
    this.onlineVerifyMode,
    this.offlineBle,
    this.commands = const [],
    required this.bleRxCharUuid,
    this.bleTxCharUuid,
    required this.buildBlePayload,
    required this.buildSoftApUri,
  });

  /// Kiểm tra xem một thiết bị quét được có khớp với Hồ sơ này không
  bool matches({required String rawName, List<String> advertisedUuids = const []}) {
    final lowerName = rawName.toLowerCase().trim();

    if (lowerName.isNotEmpty) {
      // Kiểm tra danh sách tiền tố loại trừ động trước tiên
      for (final ex in excludeKeywords) {
        final cleanEx = ex.toLowerCase().trim();
        if (cleanEx.isNotEmpty && lowerName.contains(cleanEx)) {
          return false;
        }
      }
      // Bảo đảm Camera không bao giờ nhận nhầm Ổ cắm (OCAM / SMARTSW)
      if (category == DeviceCategory.camera && (lowerName.startsWith('ocam') || lowerName.contains('socket') || lowerName.startsWith('smartsw'))) {
        return false;
      }
    }

    // 1. Khớp theo Service UUID
    final normAdvUuids = advertisedUuids.map((u) => u.toLowerCase().replaceAll('-', '')).toList();
    for (final targetUuid in bleServiceUuids) {
      final normTarget = targetUuid.toLowerCase().replaceAll('-', '');
      if (normTarget.isNotEmpty && normAdvUuids.any((adv) => adv.contains(normTarget))) {
        return true;
      }
    }

    // 2. Khớp theo Từ khóa tên thiết bị
    if (lowerName.isNotEmpty) {
      for (final kw in nameKeywords) {
        final cleanKw = kw.toLowerCase().trim();
        if (cleanKw.isNotEmpty && lowerName.contains(cleanKw)) {
          return true;
        }
      }
    }

    return false;
  }
}

/// DANH MỤC TẬP TRUNG TẤT CẢ THIẾT BỊ GHÉP NỐI (DEVICE PROVISIONING CATALOG)
/// Khi công ty có thêm thiết bị mới (Khóa vân tay, Cảm biến, UPS,...), 
/// lập trình viên chỉ cần thêm 1 Profile vào danh sách này, không cần sửa đổi giao diện!
class DeviceProvisioningCatalog {
  // ---------------------------------------------------------------------------
  // 1. CỬA CUỐN CHÍNH (cuacuon, WIFIRF-TT+MAC, vvcucuon)
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile rollerDoorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.rollerDoor,
    defaultTitle: "Cửa Cuốn Chính",
    defaultModelCode: "DOOR_HUB_WIFRFTT",
    icon: Icons.roller_shades_rounded,
    accentColor: AppTheme.cyanAccent,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
    ],
    nameKeywords: ["cuacuon", "wifirf_tt", "wifirf-tt", "wifirftt", "wifrf_tt", "wifrftt", "vvcucuon"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 2. THIẾT BỊ ĐIỀU KHIỂN GẮN TƯỜNG / ÂM TƯỜNG (amtuong, WIFIRF-ECO+MAC, vvamtuong)
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile wallDoorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.rollerDoor,
    defaultTitle: "Cửa Cuốn Gắn Tường",
    defaultModelCode: "DOOR_INWALL_ECO",
    icon: Icons.roller_shades_closed_rounded,
    accentColor: AppTheme.amberWarning,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
    ],
    nameKeywords: ["amtuong", "wifirf_eco", "wifirf-eco", "wifirfeco", "wifrf_eco", "wifrfeco", "vvamtuong"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 3. CỬA KÍNH LÙA (Glsdoor + MAC)
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile glsDoorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.rollerDoor,
    defaultTitle: "Cửa Kính Lùa",
    defaultModelCode: "DOOR_GLSDOOR",
    icon: Icons.meeting_room_rounded,
    accentColor: AppTheme.cyanAccent,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
    ],
    nameKeywords: ["glsdoor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 4. CỬA TAY QUAY (Rolldoor + MAC)
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile rollDoorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.rollerDoor,
    defaultTitle: "Cửa Tay Quay",
    defaultModelCode: "DOOR_ROLLDOOR",
    icon: Icons.swap_horiz_rounded,
    accentColor: AppTheme.amberWarning,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
    ],
    nameKeywords: ["rolldoor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 5. Ổ CẮM & CÔNG TẮC (ocam + MAC, SW + MAC) -> Lights Switch
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile smartSocketProfile = DeviceProvisioningProfile(
    category: DeviceCategory.lightSwitch,
    defaultTitle: "Ổ Cắm Công Tắc Thông Minh",
    defaultModelCode: "SMART_SOCKET_SW",
    icon: Icons.power_rounded,
    accentColor: AppTheme.amberWarning,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "4faac861-11a3-45d6-964d-c57406320509",
      "4faac861",
      "6e400001",
    ],
    nameKeywords: ["ocam", "sw", "smartsw"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 6. CÔNG TƠ ĐIỆN TỬ CHỐNG GIẬT (Smartmetter + MAC) -> Energy Manages
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile smartMeterProfile = DeviceProvisioningProfile(
    category: DeviceCategory.energyManage,
    defaultTitle: "Công Tơ Điện Tử Chống Giật",
    defaultModelCode: "SMART_METER_PRO",
    icon: Icons.electric_bolt_rounded,
    accentColor: AppTheme.emeraldSuccess,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
      "4fafc201-1fb5-459e-8fcc-c5c9c331914b",
      "4fafc201",
    ],
    nameKeywords: ["smartmetter", "smartmeter"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 7. THIẾT BỊ QUẢN LÝ VÀ GIÁM SÁT PIN LITHIUM BMS (BMS + MAC) -> Energy Manages
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile bmsProfile = DeviceProvisioningProfile(
    category: DeviceCategory.energyManage,
    defaultTitle: "Hệ Thống Pin Lưu Trữ BMS",
    defaultModelCode: "SMART_BMS_PRO",
    icon: Icons.battery_charging_full_rounded,
    accentColor: AppTheme.emeraldSuccess,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
      "4fafc201-1fb5-459e-8fcc-c5c9c331914b",
      "4fafc201",
    ],
    nameKeywords: ["bms"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 8. THIẾT BỊ LƯU TRỮ NĂNG LƯỢNG UPS (UPS + MAC) -> Energy Manages
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile upsProfile = DeviceProvisioningProfile(
    category: DeviceCategory.energyManage,
    defaultTitle: "Bộ Lưu Điện UPS",
    defaultModelCode: "SMART_UPS_PRO",
    icon: Icons.power_input_rounded,
    accentColor: AppTheme.emeraldSuccess,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
      "4fafc201-1fb5-459e-8fcc-c5c9c331914b",
      "4fafc201",
    ],
    nameKeywords: ["ups"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 9. CẢM BIẾN NHIỆT ĐỘ (Tempsensor + MAC) -> Thiết bị môi trường
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile tempSensorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.environment,
    defaultTitle: "Cảm Biến Nhiệt Độ",
    defaultModelCode: "SENSOR_TEMP",
    icon: Icons.thermostat_rounded,
    accentColor: Colors.orangeAccent,
    bleServiceUuids: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
    nameKeywords: ["tempsensor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 10. CẢM BIẾN KHÍ GAS (Gassensor + MAC) -> Thiết bị môi trường
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile gasSensorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.environment,
    defaultTitle: "Cảm Biến Khí Gas",
    defaultModelCode: "SENSOR_GAS",
    icon: Icons.cloud_queue_rounded,
    accentColor: Colors.amberAccent,
    bleServiceUuids: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
    nameKeywords: ["gassensor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 11. CẢM BIẾN NỒNG ĐỘ OXY (O2sensor + MAC) -> Thiết bị môi trường
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile o2SensorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.environment,
    defaultTitle: "Cảm Biến Nồng Độ Oxy",
    defaultModelCode: "SENSOR_O2",
    icon: Icons.air_rounded,
    accentColor: Colors.lightBlueAccent,
    bleServiceUuids: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
    nameKeywords: ["o2sensor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 12. CẢM BIẾN BÁO CHÁY (Flamsensor + MAC) -> Thiết bị môi trường
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile flamSensorProfile = DeviceProvisioningProfile(
    category: DeviceCategory.environment,
    defaultTitle: "Cảm Biến Báo Cháy",
    defaultModelCode: "SENSOR_FLAM",
    icon: Icons.local_fire_department_rounded,
    accentColor: Colors.redAccent,
    bleServiceUuids: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
    nameKeywords: ["flamsensor"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 13. CAMERA AN NINH AI (CAM + MAC)
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile cameraProfile = DeviceProvisioningProfile(
    category: DeviceCategory.camera,
    defaultTitle: "Camera An Ninh AI",
    defaultModelCode: "AI_CAMERA_360",
    icon: Icons.videocam_rounded,
    accentColor: AppTheme.purpleAccent,
    bleServiceUuids: [
      "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
      "6e400001",
      "4fafc201-1fb5-459e-8fcc-c5c9c331914b",
      "4fafc201",
    ],
    nameKeywords: ["cam"],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    bleTxCharUuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
    ),
  );

  // ---------------------------------------------------------------------------
  // 14. THIẾT BỊ KHÁC (TẤT CẢ CÁC THIẾT BỊ CÒN LẠI KHI GHÉP NỐI) -> Other Control
  // ---------------------------------------------------------------------------
  static final DeviceProvisioningProfile unregisteredDeviceProfile = DeviceProvisioningProfile(
    category: DeviceCategory.othersControl,
    defaultTitle: "Thiết Bị Khác",
    defaultModelCode: "OTHER_CONTROL_DEVICE",
    icon: Icons.device_unknown_rounded,
    accentColor: Colors.blueGrey,
    bleServiceUuids: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
    nameKeywords: [],
    bleRxCharUuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
    buildBlePayload: (data) =>
        "onboard/${data.ssid}/${data.password}/${data.userId}/${data.brokerIp}/${data.brokerPort}",
    buildSoftApUri: (data, {String apHost = "192.168.4.1"}) => Uri.parse(
      'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}',
    ),
  );

  /// Danh sách tất cả Profile chuẩn hóa theo file yêu cầu
  static final List<DeviceProvisioningProfile> allProfiles = [
    rollerDoorProfile,   // Cửa cuốn chính
    wallDoorProfile,     // Gắn tường / Âm tường
    glsDoorProfile,      // Cửa kính lùa
    rollDoorProfile,     // Cửa tay quay
    smartSocketProfile,  // Lights & Switch
    smartMeterProfile,   // Công tơ điện tử
    bmsProfile,          // Pin lithium BMS
    upsProfile,          // Bộ lưu điện UPS
    tempSensorProfile,   // Cảm biến nhiệt độ
    gasSensorProfile,    // Cảm biến Gas
    o2SensorProfile,     // Cảm biến Oxy
    flamSensorProfile,   // Cảm biến báo cháy
    cameraProfile,       // Camera
  ];

  static const String _catalogCacheKey = 'austec_protocol_catalog_cache_v1';
  static List<DeviceProvisioningProfile> _dynamicProfiles = [];
  static bool _isSyncing = false;
  static DateTime? _lastSyncAt;

  static DeviceCategory _parseCategoryKey(String key) {
    switch (key.trim().toLowerCase()) {
      case 'rollerdoor':
      case 'door':
        return DeviceCategory.rollerDoor;
      case 'lightswitch':
      case 'socket':
        return DeviceCategory.lightSwitch;
      case 'energymanage':
      case 'energy':
        return DeviceCategory.energyManage;
      case 'camera':
        return DeviceCategory.camera;
      case 'environment':
        return DeviceCategory.environment;
      case 'dataanalytics':
        return DeviceCategory.dataAnalytics;
      default:
        return DeviceCategory.othersControl;
    }
  }

  static IconData _iconForCategory(DeviceCategory cat, String modelCode) {
    if (modelCode.contains('BMS')) return Icons.battery_charging_full_rounded;
    if (modelCode.contains('UPS')) return Icons.power_input_rounded;
    if (modelCode.contains('TEMP')) return Icons.thermostat_rounded;
    if (modelCode.contains('GAS')) return Icons.cloud_queue_rounded;
    if (modelCode.contains('O2')) return Icons.air_rounded;
    if (modelCode.contains('FLAM')) return Icons.local_fire_department_rounded;
    switch (cat) {
      case DeviceCategory.rollerDoor:
        return Icons.roller_shades_rounded;
      case DeviceCategory.lightSwitch:
        return Icons.power_rounded;
      case DeviceCategory.energyManage:
        return Icons.electric_bolt_rounded;
      case DeviceCategory.camera:
        return Icons.videocam_rounded;
      case DeviceCategory.environment:
        return Icons.thermostat_rounded;
      default:
        return Icons.device_unknown_rounded;
    }
  }

  static Color _colorForCategory(DeviceCategory cat) {
    switch (cat) {
      case DeviceCategory.rollerDoor:
        return AppTheme.cyanAccent;
      case DeviceCategory.lightSwitch:
        return AppTheme.amberWarning;
      case DeviceCategory.energyManage:
        return AppTheme.emeraldSuccess;
      case DeviceCategory.camera:
        return AppTheme.purpleAccent;
      case DeviceCategory.environment:
        return Colors.orangeAccent;
      default:
        return Colors.blueGrey;
    }
  }

  static List<DeviceProvisioningProfile> _parseDynamicCatalogJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final list = (decoded is Map && decoded['devices'] is List)
        ? (decoded['devices'] as List)
        : <dynamic>[];
    final parsed = <DeviceProvisioningProfile>[];

    for (final item in list) {
      if (item is! Map) continue;
      if (item['enabled'] == false) continue;

      final cat = _parseCategoryKey((item['category'] ?? '').toString());
      final name = (item['name'] ?? 'Thiết bị Austec').toString();
      final modelCode = (item['modelCode'] ?? 'OTHER_CONTROL_DEVICE').toString();
      final prefixes = (item['matchPrefixes'] is List)
          ? (item['matchPrefixes'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
          : <String>[];
      final excludes = (item['excludePrefixes'] is List)
          ? (item['excludePrefixes'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
          : <String>[];

      final pairing = item['pairing'] is Map ? (item['pairing'] as Map) : const {};
      final control = item['control'] is Map ? (item['control'] as Map) : const {};
      final serviceUuid = (pairing['bleServiceUuid'] ?? '6e400001-b5a3-f393-e0a9-e50e24dcca9e').toString().trim();
      final rxUuid = (pairing['bleRxCharUuid'] ?? '6e400002-b5a3-f393-e0a9-e50e24dcca9e').toString().trim();
      final txUuid = (pairing['bleTxCharUuid'] ?? '').toString().trim();
      final bleTpl = (pairing['blePayloadTemplate'] ?? 'onboard/{ssid}/{pass}/{userId}/{brokerIp}/{brokerPort}').toString();
      final softApTpl = (pairing['softApTemplate'] ?? '').toString().trim();
      final onlineMode = (pairing['onlineVerifyMode'] ?? '').toString().trim();
      final shortSvc = serviceUuid.length >= 8 ? serviceUuid.substring(0, 8).toLowerCase() : serviceUuid.toLowerCase();

      // Parse danh sách mã lệnh động
      final List<DynamicCommandRule> parsedCommands = [];
      if (control['commands'] is List) {
        for (final c in (control['commands'] as List)) {
          if (c is! Map) continue;
          final ca = (c['canonicalAction'] ?? '').toString().trim();
          final sc = (c['sendCode'] ?? '').toString().trim();
          if (ca.isEmpty && sc.isEmpty) continue;
          parsedCommands.add(
            DynamicCommandRule(
              canonicalAction: ca.toUpperCase(),
              sendCode: sc,
              expectedAckCodes: (c['expectedAckCodes'] ?? '').toString(),
              timeoutMs: (c['timeoutMs'] is num) ? (c['timeoutMs'] as num).toInt() : 3500,
            ),
          );
        }
      }

      // Parse cấu hình Điều khiển Offline 2 chiều qua BLE
      OfflineBleControlSpec? parsedOfflineBle;
      if (control['offlineBle'] is Map) {
        final ob = control['offlineBle'] as Map;
        parsedOfflineBle = OfflineBleControlSpec(
          supported: ob['supported'] == true,
          bleServiceUuid: (ob['bleServiceUuid'] ?? serviceUuid).toString().trim(),
          bleRxCharUuid: (ob['bleRxCharUuid'] ?? rxUuid).toString().trim(),
          bleTxCharUuid: (ob['bleTxCharUuid'] ?? txUuid).toString().trim(),
          sendTemplate: (ob['sendTemplate'] ?? '').toString().trim(),
          replyTemplate: (ob['replyTemplate'] ?? '').toString().trim(),
          note: (ob['note'] ?? '').toString().trim(),
        );
      }

      parsed.add(
        DeviceProvisioningProfile(
          category: cat,
          defaultTitle: name,
          defaultModelCode: modelCode,
          icon: _iconForCategory(cat, modelCode.toUpperCase()),
          accentColor: _colorForCategory(cat),
          bleServiceUuids: [serviceUuid.toLowerCase(), if (shortSvc.isNotEmpty) shortSvc],
          nameKeywords: prefixes,
          excludeKeywords: excludes,
          onlineVerifyMode: onlineMode.isNotEmpty ? onlineMode : null,
          offlineBle: parsedOfflineBle,
          commands: parsedCommands,
          bleRxCharUuid: rxUuid.toLowerCase(),
          bleTxCharUuid: txUuid.isNotEmpty ? txUuid.toLowerCase() : null,
          buildBlePayload: (data) {
            final u32 = data.userId.length > 32 ? data.userId.substring(0, 32) : data.userId;
            return bleTpl
                .replaceAll('{ssid}', data.ssid)
                .replaceAll('{pass}', data.password)
                .replaceAll('{user_32chars}', u32)
                .replaceAll('{userId}', data.userId)
                .replaceAll('{user}', data.userId)
                .replaceAll('{brokerIp}', data.brokerIp)
                .replaceAll('{brokerPort}', data.brokerPort.toString())
                .replaceAll('{port}', data.brokerPort.toString());
          },
          buildSoftApUri: (data, {String apHost = '192.168.4.1'}) {
            if (softApTpl.isNotEmpty && softApTpl.contains('http')) {
              final cleaned = softApTpl
                  .replaceFirst(RegExp(r'^(GET|POST)\s+', caseSensitive: false), '')
                  .split(' ')
                  .first
                  .trim();
              final u32 = data.userId.length > 32 ? data.userId.substring(0, 32) : data.userId;
              final rendered = cleaned
                  .replaceAll('192.168.4.1', apHost)
                  .replaceAll('{ssid}', Uri.encodeComponent(data.ssid))
                  .replaceAll('{pass}', Uri.encodeComponent(data.password))
                  .replaceAll('{user_32chars}', Uri.encodeComponent(u32))
                  .replaceAll('{userId}', Uri.encodeComponent(data.userId))
                  .replaceAll('{user}', Uri.encodeComponent(data.userId))
                  .replaceAll('{brokerIp}', Uri.encodeComponent(data.brokerIp))
                  .replaceAll('{brokerPort}', data.brokerPort.toString())
                  .replaceAll('{port}', data.brokerPort.toString());
              final parsedUri = Uri.tryParse(rendered);
              if (parsedUri != null && parsedUri.hasScheme) {
                return parsedUri;
              }
            }
            if (cat == DeviceCategory.camera) {
              return Uri.parse(
                'http://$apHost/save?ssid=${Uri.encodeComponent(data.ssid)}&pass=${Uri.encodeComponent(data.password)}&mqtt=${Uri.encodeComponent(data.brokerIp)}',
              );
            }
            if (cat == DeviceCategory.energyManage) {
              return Uri.parse(
                'http://$apHost/config?ssid=${Uri.encodeComponent(data.ssid)}&pass=${Uri.encodeComponent(data.password)}&server=${Uri.encodeComponent(data.brokerIp)}&port=${data.brokerPort}',
              );
            }
            return Uri.parse(
              'http://$apHost/?SSID=${Uri.encodeComponent(data.ssid)}&PASS=${Uri.encodeComponent(data.password)}&USER=${Uri.encodeComponent(data.userId)}&IP=${Uri.encodeComponent(data.brokerIp)}&PORT=${data.brokerPort}',
            );
          },
        ),
      );
    }
    return parsed;
  }

  /// Đồng bộ danh mục giao thức động từ Backend (GET /api/protocols/catalog), kèm cache offline SharedPreferences.
  static Future<void> syncFromBackend({bool force = false}) async {
    if (_isSyncing) return;
    if (!force && _lastSyncAt != null && DateTime.now().difference(_lastSyncAt!).inSeconds < 60) {
      return;
    }
    _isSyncing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_dynamicProfiles.isEmpty) {
        final cached = prefs.getString(_catalogCacheKey);
        if (cached != null && cached.isNotEmpty) {
          try {
            _dynamicProfiles = _parseDynamicCatalogJson(cached);
          } catch (_) {}
        }
      }

      final res = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/api/protocols/catalog'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final parsed = _parseDynamicCatalogJson(res.body);
        if (parsed.isNotEmpty) {
          _dynamicProfiles = parsed;
          _lastSyncAt = DateTime.now();
          await prefs.setString(_catalogCacheKey, res.body);
        }
      }
    } catch (_) {
      // Giữ cache local hoặc bảng profile mặc định built-in khi offline
    } finally {
      _isSyncing = false;
    }
  }

  static DeviceProvisioningProfile? _matchDynamicProfile(String rawName) {
    final clean = rawName.toLowerCase().trim();
    if (clean.isEmpty || _dynamicProfiles.isEmpty) return null;

    DeviceProvisioningProfile? best;
    int bestScore = -1;

    for (final p in _dynamicProfiles) {
      if (p.category == DeviceCategory.othersControl || p.nameKeywords.isEmpty) continue;
      final excluded = p.excludeKeywords.any((ex) => ex.isNotEmpty && clean.contains(ex.toLowerCase()));
      if (excluded) continue;

      for (final kw in p.nameKeywords) {
        final lowerKw = kw.toLowerCase().trim();
        if (lowerKw.isEmpty) continue;
        int score = -1;
        if (clean.startsWith(lowerKw)) {
          score = lowerKw.length * 10 + 5;
        } else if (clean.contains(lowerKw)) {
          score = lowerKw.length * 10;
        }
        if (score > bestScore) {
          bestScore = score;
          best = p;
        }
      }
    }
    return best;
  }

  static DeviceCategory? resolveDynamicCategory(String rawName) {
    return _matchDynamicProfile(rawName)?.category;
  }

  static String? resolveDynamicOnlineMode(String rawName) {
    return _matchDynamicProfile(rawName)?.onlineVerifyMode;
  }

  static OfflineBleControlSpec? resolveOfflineBle(String rawName) {
    return _matchDynamicProfile(rawName)?.offlineBle;
  }

  static const Map<String, List<String>> _canonicalAliases = {
    'OPEN': ['OPEN', 'OPEN_DOOR', 'UP'],
    'CLOSE': ['CLOSE', 'CLOSE_DOOR', 'DOWN'],
    'STOP': ['STOP', 'STOP_DOOR', 'DUNG'],
    'REVERSE_DIRECTION': ['REVERSE_DIRECTION', 'REVERSE_DOOR', '6'],
    'RF_SETUP': ['RF_SETUP', 'RF_PAIR_NEW'],
    'RF_CLEAR': ['RF_CLEAR', 'RF_CLEAR_ALL'],
    'TURN_ON': ['TURN_ON', 'ON', 'METER_POWER_ON', 'METER_ON'],
    'TURN_OFF': ['TURN_OFF', 'OFF', 'METER_POWER_OFF', 'METER_OFF'],
    'RESET': ['RESET', 'CLEAR_ALERT'],
    'DAILY_CLOSING': ['DAILY_CLOSING'],
    'STREAM_START': ['STREAM_START', 'START_STREAM', 'TAKE_SNAPSHOT'],
    'STREAM_STOP': ['STREAM_STOP', 'STOP_STREAM'],
  };

  /// Tra cứu mã lệnh & timeout động từ Protocol Registry cho một thiết bị + hành động chuẩn
  static DynamicCommandRule? resolveCommandRule(String rawName, String action) {
    final profile = _matchDynamicProfile(rawName);
    if (profile == null || profile.commands.isEmpty) return null;
    final cleanUpper = action.trim().toUpperCase();
    for (final rule in profile.commands) {
      final ra = rule.canonicalAction.trim().toUpperCase();
      if (ra == cleanUpper) return rule;
      final aliases = _canonicalAliases[ra] ?? const <String>[];
      if (aliases.contains(cleanUpper)) return rule;
      if (rule.sendCode.trim().toUpperCase() == cleanUpper) return rule;
    }
    return null;
  }

  /// Tính timeout HTTP hợp lý cho /api/devices/control theo timeoutMs cấu hình trong /protocol
  static int resolveHttpTimeoutMs(String rawName, String action) {
    final rule = resolveCommandRule(rawName, action);
    if (rule != null && rule.timeoutMs > 0) {
      // Đủ thời gian để Backend thực hiện retry 1 lần + xác minh ping sống khi mạng chập chờn
      final computed = rule.timeoutMs + 5500;
      return computed < 10500 ? 10500 : computed;
    }
    final upper = action.trim().toUpperCase();
    final isSlow = upper == 'RF_SETUP' ||
        upper == 'RF_PAIR_NEW' ||
        upper == 'RF_CLEAR' ||
        upper == 'RF_CLEAR_ALL' ||
        upper == '11' ||
        upper == '12';
    return isSlow ? 13500 : 10500;
  }

  /// Hàm tìm và khớp Profile: ưu tiên danh mục động đồng bộ từ Backend, fallback sang bảng chuẩn built-in.
  static DeviceProvisioningProfile resolveProfile({
    required String rawName,
    List<String> advertisedUuids = const [],
  }) {
    final dynamicHit = _matchDynamicProfile(rawName);
    if (dynamicHit != null) {
      return dynamicHit;
    }

    final lowerName = rawName.toLowerCase().trim();

    // 1. Nhóm Cửa (4 loại: Cửa cuốn chính, Âm tường, Kính lùa, Tay quay)
    if (lowerName.contains("cuacuon") || lowerName.contains("wifirf_tt") || lowerName.contains("wifirf-tt") || lowerName.contains("wifirftt") || lowerName.contains("wifrf_tt") || lowerName.contains("wifrftt") || lowerName.contains("vvcucuon")) {
      return rollerDoorProfile;
    }
    if (lowerName.contains("amtuong") || lowerName.contains("wifirf_eco") || lowerName.contains("wifirf-eco") || lowerName.contains("wifirfeco") || lowerName.contains("wifrf_eco") || lowerName.contains("wifrfeco") || lowerName.contains("vvamtuong")) {
      return wallDoorProfile;
    }
    if (lowerName.contains("glsdoor")) {
      return glsDoorProfile;
    }
    if (lowerName.contains("rolldoor")) {
      return rollDoorProfile;
    }

    // 2. Lights & Switch: ocam, sw, smartsw
    if (lowerName.contains("ocam") || lowerName.contains("smartsw") || lowerName.startsWith("sw") || lowerName.contains("sw-") || lowerName.contains("sw_") || lowerName.contains("sw+")) {
      return smartSocketProfile;
    }

    // 3. Energy Manages: Smartmetter, BMS, UPS
    if (lowerName.contains("smartmetter") || lowerName.contains("smartmeter")) {
      return smartMeterProfile;
    }
    if (lowerName.contains("bms")) {
      return bmsProfile;
    }
    if (lowerName.contains("ups")) {
      return upsProfile;
    }

    // 4. Thiết bị môi trường: Tempsensor, Gassensor, O2sensor, Flamsensor
    if (lowerName.contains("tempsensor")) {
      return tempSensorProfile;
    }
    if (lowerName.contains("gassensor")) {
      return gasSensorProfile;
    }
    if (lowerName.contains("o2sensor")) {
      return o2SensorProfile;
    }
    if (lowerName.contains("flamsensor")) {
      return flamSensorProfile;
    }

    // 5. Camera an ninh: cam (loại trừ ocam)
    if (lowerName.contains("cam") && !lowerName.contains("ocam")) {
      return cameraProfile;
    }

    // 6. Fallback theo Service UUID đặc thù nếu OS chưa đọc được tên quảng bá
    if (advertisedUuids.isNotEmpty) {
      final normAdv = advertisedUuids.map((u) => u.toLowerCase().replaceAll('-', '')).toList();
      if (normAdv.any((u) => u.contains('4faac861'))) {
        return smartSocketProfile;
      }
    }

    // 7. TẤT CẢ CÁC THIẾT BỊ CÒN LẠI: Vào Others Control
    return unregisteredDeviceProfile;
  }
}
