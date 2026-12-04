import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/app_theme.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/constants/device_provisioning_catalog.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/ble_provisioning_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/models/device_model.dart';
import '../widgets/wifi_picker_sheet.dart';
import '../widgets/wifi_qr_scanner_sheet.dart';
import '../widgets/pairing_progress_dialog.dart';
import '../../devices/screens/roller_door_control_screen.dart';
import '../../devices/screens/device_detail_screen.dart';
import '../../devices/screens/smartmetter_detail_screen.dart';
import '../../devices/screens/bms_landscape_screen.dart';
import '../../../core/utils/app_toast.dart';
import '../../../core/services/device_location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ProvisioningScreen extends StatefulWidget {
  const ProvisioningScreen({super.key});

  @override
  State<ProvisioningScreen> createState() => _ProvisioningScreenState();
}

class _ProvisioningScreenState extends State<ProvisioningScreen> {
  final BleProvisioningService _bleService = BleProvisioningService();
  bool _isScanning = false;
  List<DiscoveredHardwareBLE> _discoveredDevices = [];
  DiscoveredHardwareBLE? _selectedDevice;
  Timer? _autoDiscoveryTimer;
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  StreamSubscription? _adapterStateSub;
  StreamSubscription<List<ScanResult>>? _scanResultSub;
  StreamSubscription<bool>? _isScanningSub;
  bool _permissionsReadyForBle = false;
  int _scanSessionId = 0;
  String? _bleErrorMessage;

  bool _isScanningWifi = false;
  String _currentWifiSsid = "";
  List<String> _availableNetworks = [];

  PairingMethod _selectedMethod = PairingMethod.bluetooth;
  String _brokerIp = "";
  int _brokerPort = 1883;

  final TextEditingController _qrCodeController = TextEditingController();
  final TextEditingController _ssidController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _locationController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _latController = TextEditingController();
  final TextEditingController _lngController = TextEditingController();
  bool _isGettingLocation = false;

  bool _obscurePassword = true;
  Timer? _progressSmoothTimer;
  double _targetProgress = 0.0;

  bool _isProvisioning = false;
  double _provisioningProgress = 0.0;
  String _provisioningStep = "";
  PairingResult? _pairingResult;

  @override
  void initState() {
    super.initState();
    _detectCurrentWifi();

    if (!kIsWeb) {
      _adapterStateSub = FlutterBluePlus.adapterState.listen((state) {
        if (!mounted) return;
        final prevState = _adapterState;
        setState(() => _adapterState = state);
        if (state == BluetoothAdapterState.on) {
          // Chỉ tự động quét khi bước xin quyền lần đầu đã hoàn tất và Bluetooth vừa bật lại
          if (_permissionsReadyForBle &&
              prevState != BluetoothAdapterState.on) {
            _triggerScan(clearPrevious: true, forceRestart: true);
          }
        } else {
          setState(() => _isScanning = false);
        }
      });

      _isScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
        if (mounted) setState(() => _isScanning = scanning);
      });
    }

    // Tuần tự hóa xin quyền Vị trí trước rồi mới xin quyền & quét BLE mới mỗi lần vào màn hình
    // Tránh Android hủy dialog quyền BLUETOOTH_SCAN khi hai hộp thoại xin quyền OS bật cùng lúc.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initPermissionsAndFreshScan();
    });
  }

  Future<void> _initPermissionsAndFreshScan() async {
    if (!mounted) return;

    if (!kIsWeb) {
      try {
        LocationPermission locPerm = await Geolocator.checkPermission();
        if (locPerm == LocationPermission.denied) {
          await Geolocator.requestPermission();
        }
      } catch (_) {}
    }
    if (!mounted) return;

    // Lấy tọa độ GPS & đọc tên Wi-Fi ngầm (không bật thêm dialog OS nữa vì vừa xử lý xong ở trên)
    unawaited(_getCurrentGpsLocation(
        promptIfDenied: false, showSuccessSnackbar: false));

    _permissionsReadyForBle = true;

    if (kIsWeb) {
      _startContinuousBleScanning();
    } else {
      await _triggerScan(clearPrevious: true, forceRestart: true);
    }
  }

  @override
  void dispose() {
    _scanSessionId++;
    _progressSmoothTimer?.cancel();
    _autoDiscoveryTimer?.cancel();
    _scanResultSub?.cancel();
    _isScanningSub?.cancel();
    _adapterStateSub?.cancel();
    if (!kIsWeb) {
      try {
        FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    _qrCodeController.dispose();
    _ssidController.dispose();
    _passwordController.dispose();
    _locationController.dispose();
    _addressController.dispose();
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  Future<void> _triggerScan(
      {bool clearPrevious = true, bool forceRestart = true}) async {
    if (!forceRestart && _isScanning) return;
    final int mySession = ++_scanSessionId;

    if (clearPrevious && mounted) {
      setState(() {
        _discoveredDevices = [];
        _selectedDevice = null;
        _bleErrorMessage = null;
        _isScanning = true;
      });
    } else if (mounted) {
      setState(() {
        _bleErrorMessage = null;
        _isScanning = true;
      });
    }

    if (kIsWeb) {
      final devs = await _bleService.scanForHardwareDevices(
        triggerWebBle: true,
        includeCachedBle: false,
      );
      if (mounted && mySession == _scanSessionId) {
        setState(() {
          _isScanning = false;
          _mergeDevices(devs);
        });
      }
      return;
    }

    // Native Flutter trên iOS / Android
    try {
      await _scanResultSub?.cancel();
      _scanResultSub = null;
      if (FlutterBluePlus.isScanningNow) {
        try {
          await FlutterBluePlus.stopScan();
          await Future.delayed(const Duration(milliseconds: 180));
        } catch (_) {}
      }
      if (!mounted || mySession != _scanSessionId) return;

      var currentState = FlutterBluePlus.adapterStateNow;
      if (currentState == BluetoothAdapterState.unknown) {
        currentState = await FlutterBluePlus.adapterState
            .where((s) => s != BluetoothAdapterState.unknown)
            .first
            .timeout(const Duration(seconds: 3),
                onTimeout: () => FlutterBluePlus.adapterStateNow);
      }

      if (!mounted || mySession != _scanSessionId) return;
      setState(() => _adapterState = currentState);

      if (currentState == BluetoothAdapterState.on) {
        await FlutterBluePlus.startScan(
          timeout: const Duration(seconds: 12),
          continuousUpdates: true,
          androidUsesFineLocation: false,
        );

        if (!mounted || mySession != _scanSessionId) return;
        // Đăng ký lắng nghe SAU khi startScan reset buffer để không lấy lại kết quả quét cũ
        _scanResultSub = FlutterBluePlus.scanResults.listen((results) {
          if (mySession == _scanSessionId) {
            _processNativeScanResults(results);
          }
        });
      } else {
        debugPrint("Bluetooth state is not ON: $currentState");
        if (mounted && mySession == _scanSessionId) {
          setState(() => _isScanning = false);
        }
      }
    } catch (e) {
      debugPrint("Native startScan error: $e");
      if (mounted && mySession == _scanSessionId) {
        final lower = e.toString().toLowerCase();
        String msg = "Không thể quét Bluetooth: $e";
        if (lower.contains('permission')) {
          msg =
              "Ứng dụng cần quyền Thiết bị ở gần (Bluetooth) để quét thiết bị. Hãy bấm 'Quét lại BLE' và chọn Cho phép.";
        } else if (lower.contains('location')) {
          msg =
              "Điện thoại yêu cầu bật Vị trí (GPS) để quét Bluetooth BLE. Hãy bật GPS rồi bấm 'Quét lại BLE'.";
        }
        setState(() {
          _bleErrorMessage = msg;
          _isScanning = false;
        });
      }
    }

    // Dò thêm thiết bị qua SoftAP/Backend (không nạp lại lastScanResults BLE cũ)
    final softApDevs = await _bleService.scanForHardwareDevices(
      triggerWebBle: false,
      includeCachedBle: false,
    );
    if (mounted && mySession == _scanSessionId) {
      setState(() {
        _mergeDevices(softApDevs);
        if (!FlutterBluePlus.isScanningNow) {
          _isScanning = false;
        }
      });
    }
  }

  void _mergeDevices(List<DiscoveredHardwareBLE> incoming) {
    for (final d in incoming) {
      final idx = _discoveredDevices.indexWhere(
          (x) => x.hardwareId.toLowerCase() == d.hardwareId.toLowerCase());
      if (idx >= 0) {
        _discoveredDevices[idx] = d;
      } else {
        _discoveredDevices.add(d);
      }
    }
    // Ưu tiên hiển thị 4 thiết bị trọng tâm lên trên đầu: Cửa cuốn, Ổ cắm, Camera, Công tơ
    _discoveredDevices.sort((a, b) {
      final aOfficial = a.profile.category != DeviceCategory.othersControl;
      final bOfficial = b.profile.category != DeviceCategory.othersControl;
      if (aOfficial && !bOfficial) return -1;
      if (!aOfficial && bOfficial) return 1;
      return a.modelName.compareTo(b.modelName);
    });
    if (_selectedDevice == null && _discoveredDevices.isNotEmpty) {
      _selectedDevice = _discoveredDevices.first;
    }
  }

  void _startContinuousBleScanning() {
    _autoDiscoveryTimer?.cancel();
    _isScanning = true;
    _runSingleScanCycle();
    _autoDiscoveryTimer =
        Timer.periodic(const Duration(milliseconds: 2500), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (!_isProvisioning) {
        _runSingleScanCycle();
      }
    });
  }

  void _processNativeScanResults(List<ScanResult> results) {
    if (!mounted) return;
    final targetId = _qrCodeController.text.trim();
    final List<DiscoveredHardwareBLE> list = List.from(_discoveredDevices);
    bool changed = false;

    for (final r in results) {
      final adv = r.advertisementData;
      final rawName = (r.device.platformName.isNotEmpty
              ? r.device.platformName
              : adv.advName)
          .trim();
      final serviceUuids =
          adv.serviceUuids.map((u) => u.toString().toLowerCase()).toList();

      final matchedProfile = DeviceProvisioningCatalog.resolveProfile(
        rawName: rawName,
        advertisedUuids: serviceUuids,
      );
      final bool isRecognized = matchedProfile.matches(
          rawName: rawName, advertisedUuids: serviceUuids);
      final bool isTargetMatch = targetId.isNotEmpty &&
          (rawName.toLowerCase() == targetId.toLowerCase() ||
              r.device.remoteId.str.toLowerCase() == targetId.toLowerCase());

      final bool isAustec = isRecognized || isTargetMatch;
      // Chấp nhận mọi thiết bị Austec/ESP32 hoặc thiết bị BLE có tên xung quanh
      if (isAustec || rawName.isNotEmpty) {
        String devId = rawName.isNotEmpty
            ? rawName
            : (targetId.isNotEmpty ? targetId : r.device.remoteId.str);

        // Tự động chuẩn hóa mã phần cứng Camera nếu hệ điều hành chỉ trả về địa chỉ MAC Bluetooth
        if (matchedProfile.category == DeviceCategory.camera &&
            devId.contains(':')) {
          final cleanHex = devId.replaceAll(':', '').toUpperCase();
          if (cleanHex.length == 12) {
            try {
              final prefix = cleanHex.substring(0, 10);
              final lastByteVal =
                  int.parse(cleanHex.substring(10, 12), radix: 16);
              final staByteVal =
                  (lastByteVal >= 2) ? (lastByteVal - 2) : lastByteVal;
              final staHex =
                  staByteVal.toRadixString(16).padLeft(2, '0').toUpperCase();
              devId = "CAM$prefix$staHex";
            } catch (_) {
              devId = "CAM$cleanHex";
            }
          } else {
            devId = "CAM$cleanHex";
          }
        }

        // Tự động chuẩn hóa mã phần cứng BMS nếu hệ điều hành chỉ trả về địa chỉ MAC Bluetooth
        if ((matchedProfile.defaultModelCode == 'SMART_BMS_PRO' ||
                matchedProfile == DeviceProvisioningCatalog.bmsProfile) &&
            devId.contains(':')) {
          final cleanHex = devId.replaceAll(':', '').toUpperCase();
          if (cleanHex.length == 12) {
            try {
              final prefix = cleanHex.substring(0, 10);
              final lastByteVal =
                  int.parse(cleanHex.substring(10, 12), radix: 16);
              final staByteVal =
                  (lastByteVal >= 2) ? (lastByteVal - 2) : lastByteVal;
              final staHex =
                  staByteVal.toRadixString(16).padLeft(2, '0').toUpperCase();
              devId = "BMS$prefix$staHex";
            } catch (_) {
              devId = "BMS$cleanHex";
            }
          } else {
            devId = "BMS$cleanHex";
          }
        }

        final idx = list.indexWhere(
            (d) => d.hardwareId.toLowerCase() == devId.toLowerCase());
        final newDev = DiscoveredHardwareBLE(
          hardwareId: devId,
          modelName: isRecognized
              ? "${matchedProfile.defaultTitle} ($devId)"
              : "Thiết Bị BLE ($devId)",
          category: matchedProfile.category,
          rssi: r.rssi,
          bleUuid: matchedProfile.bleServiceUuids.first,
          isRealHardware: true,
          nativeDevice: r.device,
          profile: matchedProfile,
        );
        if (idx >= 0) {
          list[idx] = newDev;
        } else {
          if (isAustec) {
            list.insert(0, newDev);
          } else {
            list.add(newDev);
          }
          changed = true;
        }
      }
    }

    if (changed || list.length != _discoveredDevices.length) {
      setState(() {
        _discoveredDevices = list;
        if (_selectedDevice == null) {
          final known = list
              .where((d) => d.profile.category != DeviceCategory.othersControl);
          if (known.isNotEmpty) {
            _selectedDevice = known.first;
          }
        }
      });
    }
  }

  Future<void> _runSingleScanCycle() async {
    final targetId = _qrCodeController.text.trim();
    final devices = await _bleService.scanForHardwareDevices(
      targetHardwareId: targetId.isNotEmpty ? targetId : null,
      triggerWebBle: false,
    );

    if (mounted) {
      setState(() {
        _isScanning = false;
        _mergeDevices(devices);
      });
    }
  }

  Future<void> _detectCurrentWifi({bool showFeedback = false}) async {
    setState(() => _isScanningWifi = true);

    String detectedSsid = '';
    final List<String> detectedNetworks = [];

    // 1. Nạp danh sách mạng Wi-Fi đã từng dùng từ SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final history = prefs.getStringList('saved_wifi_history') ?? [];
      for (final h in history) {
        final clean = h.trim();
        if (clean.isNotEmpty && !detectedNetworks.contains(clean)) {
          detectedNetworks.add(clean);
        }
      }
    } catch (_) {}

    // 2. Quét Wi-Fi trực tiếp từ phần cứng điện thoại (iOS / Android)
    try {
      final networkInfo = NetworkInfo();
      final rawSsid = await networkInfo.getWifiName();
      if (rawSsid != null && rawSsid.isNotEmpty) {
        // iOS/Android thường bọc chuỗi SSID trong dấu ngoặc kép: "MyWiFi"
        final clean = rawSsid.replaceAll('"', '').trim();
        if (clean.isNotEmpty &&
            !clean.toLowerCase().contains('unknown') &&
            clean != '0x') {
          detectedSsid = clean;
          if (!detectedNetworks.contains(clean)) {
            detectedNetworks.insert(0, clean);
          }
        }
      }
    } catch (e) {
      debugPrint("Native WiFi info read note: $e");
    }

    // 2.5. Lấy cấu hình MQTT Broker động từ /api/config/runtime
    await ApiConfig.fetchRuntimeConfig();
    if (ApiConfig.runtimeMqttHost != null && ApiConfig.runtimeMqttHost!.isNotEmpty) {
      _brokerIp = ApiConfig.runtimeMqttHost!;
    }
    if (ApiConfig.runtimeMqttPort != null && ApiConfig.runtimeMqttPort! > 0) {
      _brokerPort = ApiConfig.runtimeMqttPort!;
    }

    // 3. Quét bổ sung từ Backend API (kèm Bearer JWT)
    try {
      final token = AuthService().token ?? '';
      final res = await http
          .get(
            Uri.parse('${ApiConfig.baseUrl}/api/wifi/current'),
            headers: {
              if (token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
          )
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true) {
          final serverSsid = (data['currentSsid'] ?? '').toString().trim();
          final serverNetworks = (data['networks'] as List?)
                  ?.map((e) => e.toString().trim())
                  .where((s) => s.isNotEmpty)
                  .toList() ??
              [];
          final bIp = (data['brokerIp'] ?? '').toString();
          final bPort = (data['brokerPort'] as num?)?.toInt() ?? 1883;

          if (detectedSsid.isEmpty && serverSsid.isNotEmpty) {
            detectedSsid = serverSsid;
          }
          for (final net in serverNetworks) {
            if (!detectedNetworks.contains(net)) {
              detectedNetworks.add(net);
            }
          }
          if (bIp.isNotEmpty) {
            _brokerIp = bIp;
          }
          _brokerPort = bPort;
        }
      }
    } catch (_) {}

    if (_brokerIp.isEmpty) {
      _brokerIp = Uri.tryParse(ApiConfig.baseUrl)?.host ?? '';
    }

    if (mounted) {
      setState(() {
        _isScanningWifi = false;
        if (detectedSsid.isNotEmpty) {
          _currentWifiSsid = detectedSsid;
          if (_ssidController.text.isEmpty) {
            _ssidController.text = detectedSsid;
          }
        }
        _availableNetworks = detectedNetworks;
      });

      if (showFeedback) {
        if (detectedSsid.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content:
                  Text("Đã nhận diện Wi-Fi máy đang kết nối: $detectedSsid"),
              backgroundColor: AppTheme.emeraldSuccess,
              duration: const Duration(seconds: 3),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  "Chưa tự động đọc được tên Wi-Fi. Bạn hãy gõ trực tiếp tên Wi-Fi vào ô bên dưới."),
              backgroundColor: AppTheme.amberWarning,
              duration: Duration(seconds: 4),
            ),
          );
        }
      }
    }
  }

  /// Lấy tọa độ GPS chính xác trực tiếp từ điện thoại của người dùng (Xin quyền OS chuẩn ngay khi mở)
  Future<void> _getCurrentGpsLocation(
      {bool promptIfDenied = true, bool showSuccessSnackbar = false}) async {
    setState(() => _isGettingLocation = true);
    try {
      final result =
          await getDeviceGpsLocation(requestPermissionIfDenied: promptIfDenied);

      if (result.success && result.coordinates != null && mounted) {
        final coords = result.coordinates!;
        setState(() {
          _latController.text = coords.lat.toStringAsFixed(6);
          _lngController.text = coords.lng.toStringAsFixed(6);
          if (coords.address != null && coords.address!.isNotEmpty) {
            _addressController.text = coords.address!;
          }
        });

        // Tự động nhận diện Wi-Fi ngay sau khi đã được cấp quyền vị trí trên iOS/Android
        _detectCurrentWifi();

        if (showSuccessSnackbar) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  "Đã lấy tọa độ GPS vệ tinh điện thoại: ${coords.lat.toStringAsFixed(5)}, ${coords.lng.toStringAsFixed(5)}"),
              backgroundColor: AppTheme.emeraldSuccess,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        return;
      }

      if (promptIfDenied && mounted) {
        if (result.needsOpenSettings) {
          _showLocationSettingsDialog(result.errorMessage ??
              "Vui lòng bật định vị GPS trong Cài đặt của điện thoại để lấy tọa độ chính xác.");
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.errorMessage ??
                  "Không thể lấy vị trí GPS! Hãy kiểm tra quyền vị trí trên máy."),
              backgroundColor: AppTheme.roseDanger,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint("Lỗi lấy tọa độ từ thiết bị/điện thoại: $e");
      if (promptIfDenied && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text("Không thể xác định vị trí hiện tại. Vui lòng thử lại!"),
            backgroundColor: AppTheme.roseDanger,
            duration: Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isGettingLocation = false);
    }
  }

  void _showLocationSettingsDialog(String message) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppTheme.amberWarning, width: 1.5),
        ),
        title: Row(
          children: [
            const Icon(Icons.location_off_rounded,
                color: AppTheme.amberWarning, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                "Yêu Cầu Bật Định Vị GPS",
                style: TextStyle(
                    color: textCol,
                    fontSize: 16,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: TextStyle(
              color: subCol, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text("Đóng", style: TextStyle(color: AppTheme.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.brandBlue,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final opened = await Geolocator.openAppSettings();
                if (!opened) {
                  await Geolocator.openLocationSettings();
                }
              } catch (_) {
                await Geolocator.openLocationSettings();
              }
            },
            child: const Text("Mở Cài Đặt",
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _openWifiQrScanner() async {
    final res = await WifiQrScannerSheet.show(context);
    if (res == null || !mounted) return;
    setState(() {
      _ssidController.text = res.ssid;
      if (res.password.isNotEmpty) {
        _passwordController.text = res.password;
      }
      if (!_availableNetworks.contains(res.ssid)) {
        _availableNetworks.insert(0, res.ssid);
      }
    });
    final upper = res.ssid.toUpperCase();
    if (upper.contains('5G') || upper.contains('5GHZ')) {
      AppToast.showWarning("Đã quét Wi-Fi '${res.ssid}' — Lưu ý bo mạch ESP32 chỉ hỗ trợ băng tần 2.4GHz!");
    } else {
      AppToast.showSuccess("Đã điền thông tin Wi-Fi '${res.ssid}' từ mã QR!");
    }
  }

  void _openWifiPickerSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => WifiPickerSheet(
        availableNetworks: _availableNetworks,
        currentWifiSsid: _currentWifiSsid,
        selectedSsid: _ssidController.text,
        isScanning: _isScanningWifi,
        onRefresh: _detectCurrentWifi,
        onScanQr: _openWifiQrScanner,
        onSelectNetwork: (ssid) {
          setState(() => _ssidController.text = ssid);
        },
      ),
    );
  }

  Future<void> _runProvisioningPipeline() async {
    // 1. Kiểm tra thiết bị BLE đã được chọn
    if (_selectedDevice == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              "Vui lòng chọn thiết bị BLE cần ghép nối từ danh sách phía trên."),
          backgroundColor: AppTheme.roseDanger,
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    final ssid = _ssidController.text.trim();
    final pass = _passwordController.text;
    final location = _locationController.text.trim();
    final address = _addressController.text.trim();
    final latStr = _latController.text.trim();
    final lngStr = _lngController.text.trim();

    // 2. Kiểm tra tính hợp lệ của Wi-Fi (SSID)
    if (ssid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Vui lòng chọn hoặc nhập tên mạng Wi-Fi (SSID)."),
          backgroundColor: AppTheme.roseDanger,
        ),
      );
      return;
    }

    // 2.1. Cảnh báo mạng 5GHz không tương thích bo mạch ESP32
    final upperSsid = ssid.toUpperCase();
    if (upperSsid.contains('5G') || upperSsid.contains('5GHZ')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              "Cảnh báo: Mạng Wi-Fi '$ssid' có vẻ là băng tần 5GHz. Bo mạch ESP32 chỉ hỗ trợ sóng 2.4GHz! Vui lòng chọn mạng Wi-Fi 2.4GHz để ghép nối thành công."),
          backgroundColor: AppTheme.amberWarning,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    // 2.2. Kiểm tra ký tự phân tách đặc biệt (tránh làm vỡ cú pháp nạp của bo mạch)
    if (ssid.contains(',') ||
        ssid.contains('/') ||
        pass.contains(',') ||
        pass.contains('/')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              "Tên Wi-Fi hoặc mật khẩu không được chứa dấu phẩy ',' hoặc gạch chéo '/' vì sẽ làm sai cú pháp phân tích của vi điều khiển ESP32."),
          backgroundColor: AppTheme.roseDanger,
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }

    // 3. Kiểm tra mật khẩu Wi-Fi
    if (pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Vui lòng nhập mật khẩu Wi-Fi."),
          backgroundColor: AppTheme.roseDanger,
        ),
      );
      return;
    }

    if (pass.length < 8 || pass.length > 63) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              "Mật khẩu Wi-Fi không hợp lệ! Chuẩn bảo mật WPA2 yêu cầu từ 8 đến 63 ký tự."),
          backgroundColor: AppTheme.roseDanger,
        ),
      );
      return;
    }

    // 3.1. Kiểm tra tính hợp lệ & kết nối Wi-Fi TRƯỚC TẤT CẢ CÁC BƯỚC (Trước khi kết nối BLE với thiết bị)
    final wifiPreCheck =
        await _bleService.checkWifiValidity(ssid: ssid, password: pass);
    if (wifiPreCheck != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Kiểm tra Wi-Fi thất bại: $wifiPreCheck"),
            backgroundColor: AppTheme.roseDanger,
            duration: const Duration(seconds: 4),
          ),
        );
      }
      return;
    }

    // 4. Vị trí lắp đặt: Tùy chọn (nếu trống sẽ lấy mặc định)

    // 5. Kiểm tra thông tin GPS bắt buộc
    if (address.isEmpty || latStr.isEmpty || lngStr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              "Chưa có thông tin tọa độ GPS! Đang tự động xin quyền và lấy vị trí, vui lòng đợi trong giây lát..."),
          backgroundColor: AppTheme.amberWarning,
          duration: Duration(seconds: 3),
        ),
      );
      await _getCurrentGpsLocation(
          promptIfDenied: true, showSuccessSnackbar: false);
      // Kiểm tra lại sau khi thử lấy GPS
      if (_latController.text.trim().isEmpty ||
          _lngController.text.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  "Không thể lấy tọa độ GPS! Vui lòng ấn nút 'Lấy GPS' hoặc bật định vị trên máy."),
              backgroundColor: AppTheme.roseDanger,
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }

    _progressSmoothTimer?.cancel();
    setState(() {
      _isProvisioning = true;
      _provisioningProgress = 0.01;
      _targetProgress = 0.15;
      _provisioningStep =
          "Giai đoạn 1/3: Đang kiểm tra tính hợp lệ & kết nối mạng Wi-Fi [$ssid]...";
      _pairingResult = null;
    });

    StateSetter? dialogSetState;

    // Timer chạy mượt mà từng 1% một (0% -> 100%)
    _progressSmoothTimer =
        Timer.periodic(const Duration(milliseconds: 32), (timer) {
      if (!mounted || !_isProvisioning) {
        timer.cancel();
        return;
      }
      if (_provisioningProgress < _targetProgress) {
        final next = (_provisioningProgress + 0.01).clamp(0.0, 1.0);
        final rounded = double.parse(next.toStringAsFixed(2));
        setState(() {
          _provisioningProgress = rounded;
        });
        dialogSetState?.call(() {});
      } else if (_provisioningProgress >= 1.0 && _pairingResult != null) {
        timer.cancel();
      }
    });

    final locationStr = location;
    final addressStr = _addressController.text.trim();
    final double lat = double.tryParse(_latController.text.trim()) ?? 21.028511;
    final double lng =
        double.tryParse(_lngController.text.trim()) ?? 105.854167;

    _bleService
        .provisionDevice(
      targetDevice: _selectedDevice!,
      wifiSsid: ssid,
      wifiPassword: pass,
      location: locationStr,
      address: addressStr,
      lat: lat,
      lng: lng,
      method: _selectedMethod,
      brokerIp: _brokerIp,
      brokerPort: _brokerPort,
      skipWifiPreCheck: true,
      isCancelled: () => !_isProvisioning,
      onProgress: (step, progress) {
        if (mounted && _isProvisioning) {
          setState(() {
            _provisioningStep = step;
            _targetProgress = progress;
          });
          dialogSetState?.call(() {});
        }
      },
    )
        .then((result) async {
      if (mounted && _isProvisioning) {
        if (!result.success) {
          _progressSmoothTimer?.cancel();
          setState(() {
            _isProvisioning = false;
            _pairingResult = result;
          });
          dialogSetState?.call(() {});
          return;
        }

        // Lưu tên Wi-Fi vào lịch sử SharedPreferences để gợi ý cho các lần ghép nối sau
        try {
          final prefs = await SharedPreferences.getInstance();
          final history = prefs.getStringList('saved_wifi_history') ?? [];
          if (!history.contains(ssid)) {
            history.insert(0, ssid);
            if (history.length > 8) history.removeLast();
            await prefs.setStringList('saved_wifi_history', history);
          }
        } catch (_) {}

        // Tăng dần 1% một chạm 100%
        setState(() {
          _targetProgress = 1.0;
          _provisioningStep = "Ghép nối thiết bị thành công 100%!";
        });
        dialogSetState?.call(() {});

        while (mounted && _isProvisioning && _provisioningProgress < 1.0) {
          await Future.delayed(const Duration(milliseconds: 30));
        }

        if (mounted) {
          _progressSmoothTimer?.cancel();
          setState(() {
            _isProvisioning = false;
            _provisioningProgress = 1.0;
            _pairingResult = result;
          });
          dialogSetState?.call(() {});
        }
      }
    }).catchError((err) {
      if (mounted && _isProvisioning) {
        _progressSmoothTimer?.cancel();
        setState(() {
          _isProvisioning = false;
          _pairingResult = PairingResult(
            success: false,
            hardwareId: _selectedDevice?.hardwareId ?? "",
            modelName: _selectedDevice?.modelName ?? "",
            ownerName: "",
            warrantyCode: "",
            warrantyUntil: "",
            errorMessage: "Lỗi ghép nối thiết bị: $err",
          );
        });
        dialogSetState?.call(() {});
      }
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          dialogSetState = setDialogState;
          return PairingProgressDialog(
            isProvisioning: _isProvisioning,
            provisioningProgress: _provisioningProgress,
            provisioningStep: _provisioningStep,
            pairingResult: _pairingResult,
            wifiSsid: _ssidController.text,
            onCancel: () {
              _progressSmoothTimer?.cancel();
              setState(() {
                _isProvisioning = false;
                _provisioningProgress = 0.0;
                _pairingResult = null;
              });
              Navigator.of(ctx).pop();
            },
            onDone: () async {
              await IoTGatewayClient().fetchDevicesFromBackend();
              if (mounted) {
                Navigator.of(context).pop(true);
              }
            },
            onControlDevice: (hwId) async {
              await IoTGatewayClient().fetchDevicesFromBackend();
              DeviceItem? dev = IoTGatewayClient().findByHardwareId(hwId);
              if (dev == null) {
                AppToast.showError("Không tìm thấy thông tin thiết bị [$hwId] trên hệ thống.");
                return;
              }

              if (mounted) {
                if (dev.category == DeviceCategory.rollerDoor) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                        builder: (context) =>
                            RollerDoorControlScreen(device: dev)),
                  );
                } else if (dev.hardwareId.toUpperCase().contains("BMS") ||
                    dev.modelCode.toUpperCase().contains("BMS")) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                        builder: (context) =>
                            BmsLandscapeScreen(device: dev)),
                  );
                } else if (dev.category == DeviceCategory.energyManage ||
                    dev.modelCode.contains("SmartMetter") ||
                    dev.hardwareId.contains("SmartMetter")) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                        builder: (context) =>
                            SmartMetterDetailScreen(device: dev)),
                  );
                } else {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                        builder: (context) => DeviceDetailScreen(device: dev)),
                  );
                }
              }
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = AppTheme.dynamicBackground;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = isDark ? const Color(0xFF141924) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;

    return Scaffold(
      backgroundColor: bgCol,
      appBar: AppBar(
        backgroundColor: isDark ? Colors.transparent : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: isDark
            ? null
            : const Border(
                bottom: BorderSide(color: AppTheme.lightBorder, width: 1.0),
              ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new,
              color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(AppTheme.tr("Ghép Nối Thiết Bị IoT", "Pair IoT Device"),
            style: TextStyle(
                color: textCol,
                fontSize: 16,
                fontWeight: FontWeight.bold)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. THIẾT BỊ BLUETOOTH TÌM THẤY
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppTheme.tr("THIẾT BỊ TÌM THẤY", "DISCOVERED DEVICES"),
                      style: const TextStyle(
                          color: AppTheme.cyanAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold)),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      visualDensity: VisualDensity.compact,
                      backgroundColor:
                          AppTheme.cyanAccent.withValues(alpha: 0.12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                    ),
                    onPressed: () =>
                        _triggerScan(clearPrevious: true, forceRestart: true),
                    icon: _isScanning
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppTheme.cyanAccent))
                        : const Icon(Icons.refresh,
                            size: 14, color: AppTheme.cyanAccent),
                    label: Text(
                      _isScanning
                          ? AppTheme.tr("Đang quét...", "Scanning...")
                          : AppTheme.tr("Quét lại", "Rescan"),
                      style: const TextStyle(
                          color: AppTheme.cyanAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              if (_discoveredDevices.isEmpty)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bluetooth_searching_rounded,
                          color: AppTheme.cyanAccent, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _bleErrorMessage ??
                              (_isScanning
                                  ? AppTheme.tr(
                                      "Đang tìm thiết bị gần bạn...",
                                      "Searching for nearby devices...",
                                    )
                                  : AppTheme.tr(
                                      "Chưa tìm thấy thiết bị nào. Hãy kiểm tra nguồn điện thiết bị.",
                                      "No devices found yet. Please check device power.",
                                    )),
                          style: TextStyle(
                              color: _bleErrorMessage != null
                                  ? AppTheme.roseDanger
                                  : subCol,
                              fontSize: 11.5,
                              height: 1.3),
                        ),
                      ),
                    ],
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView(
                    shrinkWrap: true,
                    children: _discoveredDevices.map((dev) {
                      final isSelected =
                          _selectedDevice?.hardwareId == dev.hardwareId;
                      final accent = dev.profile.accentColor;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? accent.withValues(alpha: 0.15)
                              : cardBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: isSelected
                                  ? accent
                                  : cardBorder),
                        ),
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 0),
                          leading:
                              Icon(dev.profile.icon, color: accent, size: 20),
                          title: Text(dev.modelName,
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                  color: textCol)),
                          subtitle: Text("ID: ${dev.hardwareId}",
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.cyanAccent,
                                  fontFamily: "monospace")),
                          trailing: isSelected
                              ? Icon(Icons.check_circle,
                                  color: accent, size: 18)
                              : null,
                          onTap: () => setState(() => _selectedDevice = dev),
                        ),
                      );
                    }).toList(),
                  ),
                ),

              const SizedBox(height: 20),

              // 2. CẤU HÌNH WI-FI 2.4GHZ
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppTheme.tr("CẤU HÌNH MẠNG WI-FI", "WI-FI CONFIGURATION"),
                      style: const TextStyle(
                          color: AppTheme.cyanAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: _openWifiQrScanner,
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.cyanAccent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.qr_code_scanner_rounded,
                                  color: AppTheme.cyanAccent, size: 14),
                              const SizedBox(width: 4),
                              Text(AppTheme.tr("Quét QR Wi-Fi", "Scan QR"),
                                  style: const TextStyle(
                                      color: AppTheme.cyanAccent,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      InkWell(
                        onTap: _isScanningWifi
                            ? null
                            : () => _detectCurrentWifi(showFeedback: true),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _isScanningWifi
                                ? const SizedBox(
                                    width: 10,
                                    height: 10,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 1.5,
                                        color: AppTheme.cyanAccent))
                                : const Icon(Icons.wifi_find_rounded,
                                    color: AppTheme.cyanAccent, size: 14),
                            const SizedBox(width: 4),
                            Text(AppTheme.tr("Lấy Wi-Fi máy", "Current Wi-Fi"),
                                style: const TextStyle(
                                    color: AppTheme.cyanAccent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),

              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _ssidController,
                      style: TextStyle(color: textCol, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: AppTheme.tr("Tên mạng Wi-Fi (SSID)", "Wi-Fi Name (SSID)"),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        prefixIcon: const Icon(Icons.wifi_rounded,
                            color: AppTheme.cyanAccent, size: 18),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: AppTheme.tr("Quét mã QR Wi-Fi", "Scan Wi-Fi QR"),
                              icon: const Icon(Icons.qr_code_scanner_rounded,
                                  color: AppTheme.cyanAccent, size: 19),
                              onPressed: _openWifiQrScanner,
                            ),
                            IconButton(
                              tooltip: AppTheme.tr("Chọn mạng Wi-Fi", "Select Wi-Fi network"),
                              icon: const Icon(Icons.arrow_drop_down,
                                  color: AppTheme.cyanAccent, size: 22),
                              onPressed: _openWifiPickerSheet,
                            ),
                          ],
                        ),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      style: TextStyle(color: textCol, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: AppTheme.tr("Mật khẩu Wi-Fi", "Wi-Fi Password"),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        prefixIcon: const Icon(Icons.lock_outline,
                            color: AppTheme.cyanAccent, size: 18),
                        suffixIcon: IconButton(
                          icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                              size: 18,
                              color: AppTheme.textMuted),
                          onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword),
                        ),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              // 3. VỊ TRÍ & TỌA ĐỘ GPS
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppTheme.tr("VỊ TRÍ & TỌA ĐỘ LẮP ĐẶT", "INSTALLATION LOCATION & GPS"),
                      style: const TextStyle(
                          color: AppTheme.cyanAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold)),
                  InkWell(
                    onTap: _isGettingLocation
                        ? null
                        : () => _getCurrentGpsLocation(
                            promptIfDenied: true, showSuccessSnackbar: true),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _isGettingLocation
                            ? const SizedBox(
                                width: 10,
                                height: 10,
                                child: CircularProgressIndicator(
                                    strokeWidth: 1.5,
                                    color: AppTheme.cyanAccent))
                            : const Icon(Icons.my_location,
                                color: AppTheme.cyanAccent, size: 14),
                        const SizedBox(width: 4),
                        Text(AppTheme.tr("Lấy GPS", "Get GPS"),
                            style: const TextStyle(
                                color: AppTheme.cyanAccent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _locationController,
                      style: TextStyle(color: textCol, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: AppTheme.tr(
                            "Khu vực lắp đặt (Tùy chọn - ví dụ: Cửa chính, Phòng khách)",
                            "Room / Area (Optional - e.g., Main Gate, Living Room)"),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        prefixIcon: const Icon(Icons.meeting_room_outlined,
                            color: AppTheme.cyanAccent, size: 18),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _addressController,
                      readOnly: true,
                      style: TextStyle(
                          color: subCol, fontSize: 11.5),
                      decoration: InputDecoration(
                        labelText: AppTheme.tr("Địa chỉ GPS tự động", "Auto GPS Address"),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        prefixIcon: const Icon(Icons.location_on_outlined,
                            color: AppTheme.cyanAccent, size: 18),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 4. NÚT BẮT ĐẦU GHÉP NỐI
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  onPressed: _runProvisioningPipeline,
                  icon: const Icon(Icons.bolt, size: 20),
                  label: Text(AppTheme.tr("BẮT ĐẦU GHÉP NỐI THIẾT BỊ", "START DEVICE PAIRING"),
                      style:
                          const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                ),
              ),

              const SizedBox(height: 16),

              // 5. LƯU Ý HƯỚNG DẪN THOÁNG ĐẸP PHÍA DƯỚI
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.03) : AppTheme.lightSurfaceRaised,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.08) : cardBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        color: AppTheme.cyanAccent, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        AppTheme.tr(
                          "Đảm bảo thiết bị đã được cấp nguồn, điện thoại bật sẵn Bluetooth và ở gần thiết bị (< 5m). Mạng Wi-Fi cần hỗ trợ băng tần 2.4GHz.",
                          "Make sure the device is powered on, Bluetooth is enabled on your phone (< 5m away), and your Wi-Fi network supports 2.4GHz.",
                        ),
                        style: TextStyle(
                          color: subCol,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
