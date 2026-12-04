import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Quản lý tập trung địa chỉ API, WebSocket, MQTT & MediaMTX động cho Mobile App Austec IoT
class ApiConfig {
  static const String _cloudFromApiUrl = String.fromEnvironment('API_URL');
  static const String _cloudFromEnv = String.fromEnvironment(
    'CLOUD_BACKEND_URL',
    defaultValue: 'https://austec-backend.onrender.com',
  );
  static const bool _allowCustomServerInRelease = bool.fromEnvironment(
    'ALLOW_CUSTOM_SERVER',
    defaultValue: false,
  );

  static bool get allowCustomServerOverride =>
      !kReleaseMode || _allowCustomServerInRelease;

  static String get defaultCloudUrl =>
      _cloudFromApiUrl.isNotEmpty ? _cloudFromApiUrl : _cloudFromEnv;

  static const String defaultLocalUrl = String.fromEnvironment(
    'LOCAL_BACKEND_URL',
    defaultValue: '',
  );

  static const String defaultMediaMtxHost = String.fromEnvironment(
    'MEDIAMTX_HOST',
    defaultValue: '',
  );
  static const String defaultMediaMtxWebRtcPort = String.fromEnvironment(
    'STREAM_SERVER_PORT_WEBRTC',
    defaultValue: '8889',
  );
  static const String defaultMediaMtxRtspPort = String.fromEnvironment(
    'STREAM_SERVER_PORT_RTSP',
    defaultValue: '8554',
  );
  static const String defaultMediaMtxHlsPort = String.fromEnvironment(
    'STREAM_SERVER_PORT_HLS',
    defaultValue: '8888',
  );

  static String? customServerHost;
  static String? lastLocalServerHost;
  static String? customMediaMtxHost;

  // Cấu hình runtime động đồng bộ từ GET /api/config/runtime
  static String? runtimeMqttHost;
  static int? runtimeMqttPort;
  static String? runtimeMediaMtxWebRtcBaseUrl;
  static String? runtimeMediaMtxHlsBaseUrl;
  static String runtimeSupportHotline = '0944333000';
  static String runtimeSupportEmail = 'austecgreentechnology@gmail.com';
  static String runtimePrivacyUrl = 'https://austec-iot-platform.vercel.app/privacy';
  static String runtimeTermsUrl = 'https://austec-iot-platform.vercel.app/terms';
  static String runtimeDeleteAccountUrl = 'https://austec-iot-platform.vercel.app/delete-account';
  static String runtimeGuideUrl = 'https://austec-iot-platform.vercel.app/guides';
  static String runtimePlayStoreUrl =
      'https://play.google.com/store/apps/details?id=vn.austec.smarthome.app';
  static String runtimeAppStoreUrl = '';
  static DateTime? _runtimeFetchedAt;

  /// Nạp URL máy chủ & MediaMTX đã lưu từ SharedPreferences
  static Future<void> loadCustomHost() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (allowCustomServerOverride) {
        customServerHost = prefs.getString('custom_server_host');
        lastLocalServerHost = prefs.getString('last_local_server_host');
        customMediaMtxHost = prefs.getString('custom_mediamtx_host');
      } else {
        customServerHost = null;
        customMediaMtxHost = null;
      }
    } catch (_) {}
  }

  /// Đồng bộ cấu hình động MQTT & MediaMTX từ Backend (`GET /api/config/runtime`)
  static Future<void> fetchRuntimeConfig({bool force = false}) async {
    if (!force &&
        _runtimeFetchedAt != null &&
        DateTime.now().difference(_runtimeFetchedAt!).inMinutes < 5) {
      return;
    }
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/api/config/runtime'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['success'] == true) {
          final mqtt = data['mqtt'];
          if (mqtt is Map) {
            final host = mqtt['host']?.toString().trim() ?? '';
            final port = (mqtt['port'] as num?)?.toInt();
            if (host.isNotEmpty) runtimeMqttHost = host;
            if (port != null && port > 0) runtimeMqttPort = port;
          }
          final media = data['media'];
          if (media is Map) {
            final webrtc = media['webrtcBaseUrl']?.toString().trim() ?? '';
            final hls = media['hlsBaseUrl']?.toString().trim() ?? '';
            if (webrtc.isNotEmpty) {
              runtimeMediaMtxWebRtcBaseUrl = webrtc.replaceAll(RegExp(r'/+$'), '');
            }
            if (hls.isNotEmpty) {
              runtimeMediaMtxHlsBaseUrl = hls.replaceAll(RegExp(r'/+$'), '');
            }
          }
          final support = data['support'];
          if (support is Map) {
            final hotline = support['hotline']?.toString().trim() ?? '';
            final email = support['email']?.toString().trim() ?? '';
            final privacy = support['privacyUrl']?.toString().trim() ?? '';
            final terms = support['termsUrl']?.toString().trim() ?? '';
            final deleteUrl = support['deleteAccountUrl']?.toString().trim() ?? '';
            final guide = support['guideUrl']?.toString().trim() ?? '';
            if (hotline.isNotEmpty) runtimeSupportHotline = hotline;
            if (email.isNotEmpty) runtimeSupportEmail = email;
            if (privacy.isNotEmpty) runtimePrivacyUrl = privacy;
            if (terms.isNotEmpty) runtimeTermsUrl = terms;
            if (deleteUrl.isNotEmpty) runtimeDeleteAccountUrl = deleteUrl;
            if (guide.isNotEmpty) runtimeGuideUrl = guide;
          }
          final store = data['store'];
          if (store is Map) {
            final androidUrl = store['androidUrl']?.toString().trim() ?? '';
            final iosUrl = store['iosUrl']?.toString().trim() ?? '';
            if (androidUrl.isNotEmpty) runtimePlayStoreUrl = androidUrl;
            if (iosUrl.isNotEmpty) runtimeAppStoreUrl = iosUrl;
          }
          _runtimeFetchedAt = DateTime.now();
        }
      }
    } catch (_) {}
  }

  static String? get preferredLocalUrl {
    if (!allowCustomServerOverride) return null;
    if (lastLocalServerHost != null && lastLocalServerHost!.trim().isNotEmpty) {
      return formatBaseUrl(lastLocalServerHost!);
    }
    if (defaultLocalUrl.trim().isNotEmpty) {
      return formatBaseUrl(defaultLocalUrl);
    }
    return null;
  }

  /// Chuẩn hóa MediaMTX WebRTC base URL (hỗ trợ cả https:// và http://<host>:8889)
  static String formatMediaMtxWebRtcBaseUrl(String input) {
    final raw = input.trim().replaceAll(RegExp(r'/+$'), '');
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    final isDomain =
        !raw.contains(':') && raw.contains('.') && !RegExp(r'^\d').hasMatch(raw);
    if (isDomain) {
      return 'https://$raw';
    }
    if (raw.contains(':')) {
      return 'http://$raw';
    }
    return 'http://$raw:$defaultMediaMtxWebRtcPort';
  }

  static String? get resolvedMediaMtxBaseUrl {
    if (allowCustomServerOverride) {
      final custom = customMediaMtxHost?.trim() ?? '';
      if (custom.isNotEmpty) {
        return formatMediaMtxWebRtcBaseUrl(custom);
      }
    }
    if (runtimeMediaMtxWebRtcBaseUrl != null &&
        runtimeMediaMtxWebRtcBaseUrl!.isNotEmpty) {
      return formatMediaMtxWebRtcBaseUrl(runtimeMediaMtxWebRtcBaseUrl!);
    }
    if (isUsingCloud && defaultMediaMtxHost.trim().isNotEmpty) {
      return formatMediaMtxWebRtcBaseUrl(defaultMediaMtxHost);
    }
    return null;
  }

  static Future<void> setCustomMediaMtxHost(String? host) async {
    if (!allowCustomServerOverride) return;
    final cleaned = host?.trim();
    customMediaMtxHost = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (customMediaMtxHost != null) {
        await prefs.setString('custom_mediamtx_host', customMediaMtxHost!);
      } else {
        await prefs.remove('custom_mediamtx_host');
      }
    } catch (_) {}
  }

  static Future<void> setCustomHost(String? host) async {
    if (!allowCustomServerOverride) return;
    final cleaned = host?.trim();
    if (cleaned == null || cleaned.isEmpty || cleaned == defaultCloudUrl) {
      customServerHost = null;
    } else {
      customServerHost = cleaned;
      final formatted = formatBaseUrl(cleaned).toLowerCase();
      if (!formatted.startsWith('https://') && !formatted.contains('onrender.com')) {
        lastLocalServerHost = formatBaseUrl(cleaned);
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (customServerHost != null && customServerHost!.isNotEmpty) {
        await prefs.setString('custom_server_host', customServerHost!);
      } else {
        await prefs.remove('custom_server_host');
      }
      if (lastLocalServerHost != null && lastLocalServerHost!.isNotEmpty) {
        await prefs.setString('last_local_server_host', lastLocalServerHost!);
      }
    } catch (_) {}
  }

  static String formatBaseUrl(String input) {
    var raw = input.trim().replaceAll(RegExp(r'/+$'), '');
    if (raw.endsWith('/api')) {
      raw = raw.substring(0, raw.length - 4);
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    final isLikelyDomain = raw.contains('.onrender.com') ||
        (!raw.contains(':') && raw.contains('.') && !RegExp(r'^\d').hasMatch(raw));
    if (isLikelyDomain) {
      return 'https://$raw';
    }
    if (raw.contains(':')) {
      return 'http://$raw';
    }
    return 'http://$raw:4000';
  }

  static String get baseUrl {
    if (allowCustomServerOverride &&
        customServerHost != null &&
        customServerHost!.isNotEmpty) {
      return formatBaseUrl(customServerHost!);
    }
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://127.0.0.1:4000';
      }
      if (host.isNotEmpty) {
        return formatBaseUrl(host);
      }
    }
    return defaultCloudUrl;
  }

  static String get wsChatUrl {
    final base = baseUrl;
    if (base.startsWith('https://')) {
      return '${base.replaceFirst('https://', 'wss://')}/ws/chat';
    }
    if (base.startsWith('http://')) {
      return '${base.replaceFirst('http://', 'ws://')}/ws/chat';
    }
    return 'ws://$base/ws/chat';
  }

  /// Trả về URL WebSocket có gắn JWT token để xác thực phiên kết nối với Backend
  static String wsChatUrlWithToken(String? token) {
    final base = wsChatUrl;
    final clean = (token ?? '').trim();
    if (clean.isEmpty) return base;
    final sep = base.contains('?') ? '&' : '?';
    return '$base${sep}token=${Uri.encodeQueryComponent(clean)}';
  }

  static bool get isUsingCloud {
    final lower = baseUrl.toLowerCase();
    return lower.startsWith('https://') || lower.contains('onrender.com');
  }

  static String get connectionBadgeText {
    final baseLabel = isUsingCloud ? 'Austec Cloud' : 'Máy chủ riêng';
    final media = resolvedMediaMtxBaseUrl;
    if (isUsingCloud && media != null) {
      return '$baseLabel + MediaMTX (${media.replaceFirst(RegExp(r'^https?://'), '')})';
    }
    return baseLabel;
  }
}
