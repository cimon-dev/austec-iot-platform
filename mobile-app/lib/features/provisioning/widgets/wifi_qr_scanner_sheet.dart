import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/utils/app_toast.dart';

class WifiQrResult {
  final String ssid;
  final String password;
  final String securityType;

  const WifiQrResult({
    required this.ssid,
    required this.password,
    this.securityType = 'WPA',
  });
}

class WifiQrScannerSheet extends StatefulWidget {
  const WifiQrScannerSheet({super.key});

  /// Mở màn hình quét mã QR Wi-Fi toàn màn hình (ổn định 100% Surface CameraX trên Android Impeller)
  static Future<WifiQrResult?> show(BuildContext context) {
    return Navigator.of(context).push<WifiQrResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const WifiQrScannerSheet(),
      ),
    );
  }

  /// Giải mã chuỗi QR Wi-Fi chuẩn quốc tế:
  ///   WIFI:S:<SSID>;T:<WEP|WPA|WPA2|nopass>;P:<PASSWORD>;H:<true|false>;;
  /// Hoặc JSON {"ssid":"...","password":"..."} hoặc "SSID\nPASSWORD"
  static WifiQrResult? parseWifiQrPayload(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return null;

    // 1. Định dạng chuẩn WIFI:...
    if (clean.toUpperCase().startsWith('WIFI:')) {
      final body = clean.substring(5);
      String ssid = '';
      String password = '';
      String security = 'WPA';

      // Tách các cặp KEY:VALUE; có xử lý ký tự escape (\;, \:, \\, \,)
      final List<String> tokens = [];
      final StringBuffer current = StringBuffer();
      bool escaped = false;
      for (int i = 0; i < body.length; i++) {
        final ch = body[i];
        if (escaped) {
          current.write(ch);
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == ';') {
          tokens.add(current.toString());
          current.clear();
        } else {
          current.write(ch);
        }
      }
      if (current.isNotEmpty) {
        tokens.add(current.toString());
      }

      for (final token in tokens) {
        if (token.isEmpty) continue;
        final colonIdx = token.indexOf(':');
        if (colonIdx <= 0) continue;
        final key = token.substring(0, colonIdx).trim().toUpperCase();
        final val = token.substring(colonIdx + 1);
        if (key == 'S') {
          ssid = val.trim();
        } else if (key == 'P') {
          password = val;
        } else if (key == 'T') {
          security = val.trim().toUpperCase();
        }
      }

      if (ssid.isNotEmpty) {
        return WifiQrResult(ssid: ssid, password: password, securityType: security);
      }
    }

    // 2. Định dạng JSON {"ssid":"...","password":"..."}
    if (clean.startsWith('{') && clean.endsWith('}')) {
      try {
        final map = jsonDecode(clean);
        if (map is Map) {
          final s = (map['ssid'] ?? map['SSID'] ?? map['s'] ?? '').toString().trim();
          final p = (map['password'] ?? map['pass'] ?? map['P'] ?? '').toString();
          if (s.isNotEmpty) {
            return WifiQrResult(ssid: s, password: p);
          }
        }
      } catch (_) {}
    }

    // 3. Định dạng 2 dòng "SSID\nPASSWORD"
    if (clean.contains('\n')) {
      final lines = clean.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (lines.isNotEmpty) {
        return WifiQrResult(
          ssid: lines[0],
          password: lines.length > 1 ? lines[1] : '',
        );
      }
    }

    return null;
  }

  @override
  State<WifiQrScannerSheet> createState() => _WifiQrScannerSheetState();
}

class _WifiQrScannerSheetState extends State<WifiQrScannerSheet> {
  late MobileScannerController _scannerController;
  bool _handled = false;
  bool _torchOn = false;
  int _scannerKey = 0;

  @override
  void initState() {
    super.initState();
    _scannerController = _buildController();
  }

  MobileScannerController _buildController() {
    return MobileScannerController(
      autoStart: true,
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      torchEnabled: false,
      formats: const [BarcodeFormat.qrCode],
    );
  }

  @override
  void dispose() {
    unawaited(_scannerController.dispose());
    super.dispose();
  }

  String _friendlyScannerError(MobileScannerException error) {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return "Ứng dụng chưa được cấp quyền truy cập Camera. Vui lòng cấp quyền Camera trong cài đặt máy hoặc bấm 'Chụp ảnh QR' bên dưới.";
      case MobileScannerErrorCode.unsupported:
        return "Thiết bị này không hỗ trợ quét trực tiếp. Bạn có thể bấm nút chụp ảnh hoặc chọn ảnh mã QR từ thư viện bên dưới.";
      default:
        final detail = error.errorDetails?.message;
        return (detail != null && detail.isNotEmpty)
            ? detail
            : "Camera chưa sẵn sàng. Bấm 'Thử mở lại Camera' hoặc dùng nút 'Chụp ảnh QR' bên dưới.";
    }
  }

  void _handleCapture(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handleRawValue(raw);
        break;
      }
    }
  }

  void _handleRawValue(String? rawValue) {
    if (_handled || rawValue == null || rawValue.trim().isEmpty) return;
    final parsed = WifiQrScannerSheet.parseWifiQrPayload(rawValue);
    if (parsed == null || parsed.ssid.isEmpty) {
      AppToast.showWarning("Mã QR này không phải mã QR Wi-Fi hợp lệ.");
      return;
    }
    _handled = true;
    Navigator.of(context).pop(parsed);
  }

  Future<void> _pickOrCaptureQrImage(ImageSource source) async {
    try {
      try {
        await _scannerController.stop();
      } catch (_) {}

      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (file == null) {
        if (mounted) unawaited(_scannerController.start());
        return;
      }
      final BarcodeCapture? capture = await _scannerController.analyzeImage(file.path);
      if (!mounted) return;
      if (capture != null && capture.barcodes.isNotEmpty) {
        for (final b in capture.barcodes) {
          if (b.rawValue != null && b.rawValue!.isNotEmpty) {
            _handleRawValue(b.rawValue);
            return;
          }
        }
      }
      AppToast.showWarning("Không tìm thấy mã QR Wi-Fi trong ảnh. Hãy đưa mã QR rõ nét hơn.");
      if (mounted) unawaited(_scannerController.start());
    } catch (e) {
      AppToast.showError("Không thể đọc mã QR từ ảnh: $e");
      if (mounted) unawaited(_scannerController.start());
    }
  }

  Future<void> _retryCamera() async {
    final old = _scannerController;
    setState(() {
      _torchOn = false;
      _scannerController = _buildController();
      _scannerKey++;
    });
    try {
      await old.dispose();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final headerBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final borderCol = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: headerBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: borderCol, width: 1.0)),
        leading: IconButton(
          icon: Icon(Icons.close_rounded, color: textCol, size: 22),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          AppTheme.tr("Quét Mã QR Wi-Fi 2.4GHz", "Scan 2.4GHz Wi-Fi QR"),
          style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        actions: [
          if (!kIsWeb) ...[
            IconButton(
              icon: Icon(Icons.cameraswitch_rounded, color: textCol, size: 21),
              tooltip: AppTheme.tr("Đổi Camera", "Switch camera"),
              onPressed: () async {
                try {
                  await _scannerController.switchCamera();
                } catch (_) {}
              },
            ),
            IconButton(
              icon: Icon(
                _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                color: _torchOn ? AppTheme.amberWarning : textCol,
                size: 21,
              ),
              tooltip: AppTheme.tr("Đèn Flash", "Flashlight"),
              onPressed: () async {
                try {
                  await _scannerController.toggleTorch();
                  if (mounted) setState(() => _torchOn = !_torchOn);
                } catch (_) {}
              },
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  key: ValueKey(_scannerKey),
                  controller: _scannerController,
                  useAppLifecycleState: true,
                  tapToFocus: true,
                  onDetect: _handleCapture,
                  placeholderBuilder: (context) => Container(
                    color: Colors.black,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: AppTheme.cyanAccent),
                          const SizedBox(height: 12),
                          Text(
                            AppTheme.tr("Đang mở Camera quét mã QR...", "Opening QR scanner camera..."),
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                  errorBuilder: (context, error) {
                    final msg = _friendlyScannerError(error);
                    return Container(
                      color: const Color(0xFF0B1120),
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.camera_enhance_rounded,
                            color: AppTheme.cyanAccent,
                            size: 46,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            "Không thể khởi động Camera trực tiếp",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            msg,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.brandBlue,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: _retryCamera,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text("Thử mở lại Camera"),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.cyanAccent,
                                  side: const BorderSide(color: AppTheme.cyanAccent),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () => _pickOrCaptureQrImage(ImageSource.camera),
                                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                                label: const Text("Chụp ảnh QR"),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Khung ngắm mã QR ở giữa màn hình
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 240,
                      height: 240,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppTheme.cyanAccent, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.cyanAccent.withValues(alpha: 0.25),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Dòng hướng dẫn nổi gọn phía trên
                Positioned(
                  top: 16,
                  left: 20,
                  right: 20,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        AppTheme.tr(
                          "Đưa mã QR Wi-Fi vào khung ngắm (chạm màn hình để lấy nét)",
                          "Align the Wi-Fi QR code inside the frame (tap to focus)",
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Thanh công cụ đáy sáng/tối đồng bộ
          Container(
            width: double.infinity,
            color: headerBg,
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              14 + MediaQuery.of(context).padding.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppTheme.tr(
                    "Hỗ trợ mã QR chia sẻ Wi-Fi từ điện thoại hoặc mặt sau modem để tự động điền SSID & Mật khẩu.",
                    "Supports standard Wi-Fi QR codes from phones or routers to auto-fill SSID & Password.",
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: subCol, fontSize: 11.5, height: 1.35),
                ),
                if (!kIsWeb) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.brandBlue,
                              side: const BorderSide(color: AppTheme.brandBlue, width: 1.2),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () => _pickOrCaptureQrImage(ImageSource.camera),
                            icon: const Icon(Icons.camera_alt_outlined, size: 17),
                            label: Text(
                              AppTheme.tr("Chụp ảnh QR", "Snap QR Photo"),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.cyanAccent,
                              side: const BorderSide(color: AppTheme.cyanAccent, width: 1.2),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () => _pickOrCaptureQrImage(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library_outlined, size: 17),
                            label: Text(
                              AppTheme.tr("Chọn ảnh từ máy", "Pick from Gallery"),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
