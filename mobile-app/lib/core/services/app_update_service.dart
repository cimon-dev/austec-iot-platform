import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:austec_iot_mobile/core/constants/api_config.dart';
import 'package:austec_iot_mobile/core/constants/app_theme.dart';

/// Dữ liệu thông tin phiên bản mới từ Backend (tuân thủ chính sách CH Play & App Store)
class AppUpdateInfo {
  final String latestVersion;
  final int buildCode;
  final String minRequiredVersion;
  final int minRequiredBuild;
  final String playStoreUrl;
  final String appStoreUrl;
  final String releaseNotes;
  final bool forceUpdate;
  final String? publishedAt;

  AppUpdateInfo({
    required this.latestVersion,
    required this.buildCode,
    required this.minRequiredVersion,
    required this.minRequiredBuild,
    required this.playStoreUrl,
    required this.appStoreUrl,
    required this.releaseNotes,
    required this.forceUpdate,
    this.publishedAt,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      latestVersion: json['latestVersion']?.toString() ?? '2.18.0',
      buildCode: (json['buildCode'] as num?)?.toInt() ?? 52,
      minRequiredVersion: json['minRequiredVersion']?.toString() ?? '2.0.0',
      minRequiredBuild: (json['minRequiredBuild'] as num?)?.toInt() ?? 10,
      playStoreUrl: (json['playStoreUrl']?.toString().trim().isNotEmpty == true)
          ? json['playStoreUrl'].toString().trim()
          : ApiConfig.runtimePlayStoreUrl,
      appStoreUrl: (json['appStoreUrl']?.toString().trim().isNotEmpty == true)
          ? json['appStoreUrl'].toString().trim()
          : ApiConfig.runtimeAppStoreUrl,
      releaseNotes: json['releaseNotes']?.toString().trim().isNotEmpty == true
          ? json['releaseNotes'].toString().trim()
          : AppTheme.tr(
              'Có phiên bản mới với các cải tiến hiệu năng và bảo mật.',
              'A new version is available with performance and security improvements.',
            ),
      forceUpdate: json['forceUpdate'] == true,
      publishedAt: json['publishedAt']?.toString(),
    );
  }
}

/// Service kiểm tra phiên bản ứng dụng và điều hướng người dùng cập nhật qua CH Play / App Store
class AppUpdateService {
  static final AppUpdateService _instance = AppUpdateService._internal();
  factory AppUpdateService() => _instance;
  AppUpdateService._internal();

  bool _isChecking = false;
  bool _dialogShowing = false;
  DateTime? _lastAutoCheck;

  /// So sánh phiên bản dạng X.Y.Z
  static bool isSemanticNewer(String remote, String local) {
    try {
      final rParts = remote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final lParts = local.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      while (rParts.length < 3) {
        rParts.add(0);
      }
      while (lParts.length < 3) {
        lParts.add(0);
      }
      for (int i = 0; i < 3; i++) {
        if (rParts[i] > lParts[i]) return true;
        if (rParts[i] < lParts[i]) return false;
      }
    } catch (_) {}
    return false;
  }

  /// Lấy thông tin phiên bản từ Backend và so sánh với máy hiện tại
  Future<Map<String, dynamic>?> checkUpdate() async {
    if (_isChecking) return null;
    _isChecking = true;
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentBuild = int.tryParse(packageInfo.buildNumber) ?? 0;
      final currentVersion = packageInfo.version;

      final url = Uri.parse('${ApiConfig.baseUrl}/api/system/app-version');
      final res = await http.get(url).timeout(const Duration(seconds: 12));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic> && data['success'] == true) {
          final info = AppUpdateInfo.fromJson(data);
          final hasNewerBuild = info.buildCode > currentBuild;
          final hasNewerVersion = isSemanticNewer(info.latestVersion, currentVersion);
          final hasUpdate = hasNewerBuild || hasNewerVersion;

          return {
            'hasUpdate': hasUpdate,
            'updateInfo': info,
            'packageInfo': packageInfo,
          };
        }
      }
    } catch (e) {
      debugPrint('[AppUpdateService] Lỗi kiểm tra cập nhật: $e');
    } finally {
      _isChecking = false;
    }
    return null;
  }

  /// Kiểm tra và hiển thị hộp thoại mở Google Play / App Store nếu có bản mới
  Future<void> checkForUpdatesAndPrompt(BuildContext context, {bool manualTrigger = false}) async {
    if (kIsWeb) return;

    if (!manualTrigger && _lastAutoCheck != null) {
      if (DateTime.now().difference(_lastAutoCheck!).inMinutes < 15) {
        return;
      }
    }

    final result = await checkUpdate();
    if (!context.mounted) return;

    if (result != null && result['hasUpdate'] == true) {
      final info = result['updateInfo'] as AppUpdateInfo;
      final packageInfo = result['packageInfo'] as PackageInfo;

      if (!_dialogShowing) {
        _dialogShowing = true;
        _lastAutoCheck = DateTime.now();
        await showDialog(
          context: context,
          barrierDismissible: !info.forceUpdate,
          builder: (ctx) => AppUpdateDialog(
            updateInfo: info,
            packageInfo: packageInfo,
          ),
        );
        _dialogShowing = false;
      }
    } else if (manualTrigger) {
      final packageInfo = await PackageInfo.fromPlatform().catchError((_) => PackageInfo(
            appName: 'Austec Green Technology',
            packageName: 'vn.austec.smarthome.app',
            version: '2.18.0',
            buildNumber: '52',
          ));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppTheme.tr(
              'Ứng dụng đang ở phiên bản mới nhất: v${packageInfo.version} (Build ${packageInfo.buildNumber})',
              'You are on the latest version: v${packageInfo.version} (Build ${packageInfo.buildNumber})',
            ),
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
    }
  }
}

/// Dialog thông báo cập nhật chuẩn Store (mở CH Play / App Store)
class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo updateInfo;
  final PackageInfo packageInfo;

  const AppUpdateDialog({
    super.key,
    required this.updateInfo,
    required this.packageInfo,
  });

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _isOpening = false;
  String? _errorMessage;

  Future<void> _openStorePage() async {
    if (_isOpening) return;
    setState(() {
      _isOpening = true;
      _errorMessage = null;
    });

    final String storeUrl = Platform.isIOS
        ? widget.updateInfo.appStoreUrl
        : widget.updateInfo.playStoreUrl;

    try {
      if (storeUrl.isEmpty) {
        setState(() {
          _isOpening = false;
          _errorMessage = AppTheme.tr(
            'Vui lòng mở ${Platform.isIOS ? 'App Store' : 'Google Play'} và tìm "Austec Green Technology" để cập nhật.',
            'Please open ${Platform.isIOS ? 'App Store' : 'Google Play'} and search "Austec Green Technology" to update.',
          );
        });
        return;
      }

      final uri = Uri.parse(storeUrl);
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!mounted) return;
      setState(() => _isOpening = false);
      if (!launched) {
        setState(() {
          _errorMessage = AppTheme.tr(
            'Không thể mở cửa hàng ứng dụng tự động. Vui lòng cập nhật trực tiếp trên ${Platform.isIOS ? 'App Store' : 'Google Play'}.',
            'Could not open the store automatically. Please update directly from ${Platform.isIOS ? 'App Store' : 'Google Play'}.',
          );
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isOpening = false;
        _errorMessage = AppTheme.tr(
          'Không thể mở liên kết cửa hàng ứng dụng.',
          'Unable to open the app store link.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = AppTheme.dynamicSurface;
    final borderCol = AppTheme.dynamicCardBorder;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final storeName = Platform.isIOS ? 'App Store' : 'Google Play';

    return PopScope(
      canPop: !widget.updateInfo.forceUpdate,
      child: AlertDialog(
        backgroundColor: bgCol,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: borderCol),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.brandBlue.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.system_update_rounded, color: AppTheme.brandBlue, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppTheme.tr('Có phiên bản mới', 'New Update Available'),
                    style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'v${widget.packageInfo.version} → v${widget.updateInfo.latestVersion}',
                    style: const TextStyle(
                      color: AppTheme.brandBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? AppTheme.darkSurfaceRaised : AppTheme.lightSurfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderCol),
              ),
              child: Text(
                widget.updateInfo.releaseNotes,
                style: TextStyle(color: subCol, fontSize: 13, height: 1.45),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                style: const TextStyle(color: AppTheme.amberWarning, fontSize: 12, height: 1.35),
              ),
            ],
          ],
        ),
        actions: [
          if (!widget.updateInfo.forceUpdate)
            TextButton(
              onPressed: _isOpening ? null : () => Navigator.of(context).pop(),
              child: Text(
                AppTheme.tr('Để sau', 'Later'),
                style: TextStyle(color: subCol),
              ),
            ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.brandBlue,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isOpening ? null : _openStorePage,
            icon: _isOpening
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                : const Icon(Icons.open_in_new_rounded, size: 16),
            label: Text(
              AppTheme.tr('Cập nhật trên $storeName', 'Update on $storeName'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
