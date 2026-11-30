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

  /// Mở trình quét mã QR Wi-Fi và trả về SSID + Password đã bóc tách
  static Future<WifiQrResult?> show(BuildContext context) {
    return showModalBottomSheet<WifiQrResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const WifiQrScannerSheet(),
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
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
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

  Future<void> _pickQrFromGallery() async {
    try {
      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;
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
      AppToast.showWarning("Không tìm thấy mã QR Wi-Fi trong ảnh đã chọn.");
    } catch (e) {
      AppToast.showError("Không thể đọc mã QR từ ảnh: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final borderCol = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;

    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: const Border(top: BorderSide(color: AppTheme.cyanAccent, width: 1.5)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        children: [
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black12,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_scanner_rounded, color: AppTheme.cyanAccent, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    "Quét Mã QR Wi-Fi 2.4GHz",
                    style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: subCol, size: 22),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            "Đưa camera vào mã QR chia sẻ Wi-Fi trên điện thoại khác hoặc mặt sau modem để tự động điền Tên & Mật khẩu Wi-Fi.",
            style: TextStyle(color: subCol, fontSize: 12, height: 1.35),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderCol, width: 1.5),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _scannerController,
                      onDetect: (capture) {
                        for (final barcode in capture.barcodes) {
                          if (barcode.rawValue != null && barcode.rawValue!.isNotEmpty) {
                            _handleRawValue(barcode.rawValue);
                            break;
                          }
                        }
                      },
                    ),
                    // Khung ngắm QR
                    Center(
                      child: Container(
                        width: 220,
                        height: 220,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.cyanAccent, width: 2.5),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.cyanAccent.withValues(alpha: 0.2),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!kIsWeb)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: IconButton(
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black54,
                            foregroundColor: _torchOn ? AppTheme.amberWarning : Colors.white,
                          ),
                          icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
                          tooltip: "Đèn Flash",
                          onPressed: () async {
                            await _scannerController.toggleTorch();
                            if (mounted) setState(() => _torchOn = !_torchOn);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (!kIsWeb)
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.cyanAccent,
                  side: const BorderSide(color: AppTheme.cyanAccent, width: 1.2),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _pickQrFromGallery,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text(
                  "Chọn ảnh mã QR từ thư viện máy",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

