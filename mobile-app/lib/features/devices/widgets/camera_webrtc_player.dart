import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';

class _SessionVideoSegment {
  final int startEpochSec;
  final int endEpochSec;
  final String filePath;
  final int sizeBytes;
  final String mimeType;

  const _SessionVideoSegment({
    required this.startEpochSec,
    required this.endEpochSec,
    required this.filePath,
    required this.sizeBytes,
    required this.mimeType,
  });
}

/// Widget phát luồng video thật từ MediaMTX WebRTC (WHEP HTTP page :8889/live/<hwId>).
/// Tối ưu state: Lưu cache WebViewController theo hardwareId để khi bấm phóng to hoặc
/// xem chi tiết không phải kết nối lại từ đầu.
/// Hỗ trợ bộ đệm phiên (Session Cache) cho chế độ xem lại SD (isPlayback) và tự động giải phóng dung lượng khi thoát.
class CameraWebRtcPlayer extends StatefulWidget {
  final String hardwareId;
  final bool isActive;
  final bool isPlayback;
  final int reloadNonce;
  final int? playbackOriginEpochSec;
  final VoidCallback? onVideoPlaying;
  final VoidCallback? onSessionCacheUpdated;
  final ValueChanged<Map<String, dynamic>>? onStreamInfoLoaded;

  const CameraWebRtcPlayer({
    super.key,
    required this.hardwareId,
    this.isActive = true,
    this.isPlayback = false,
    this.reloadNonce = 0,
    this.playbackOriginEpochSec,
    this.onVideoPlaying,
    this.onSessionCacheUpdated,
    this.onStreamInfoLoaded,
  });

  static final Map<String, Map<String, dynamic>> _cachedStreamEndpoints = {};

  static void clearCacheFor(String hardwareId) {
    _cachedStreamEndpoints.remove(hardwareId);
  }

  static void clearAllCache() {
    _cachedStreamEndpoints.clear();
  }

  @override
  State<CameraWebRtcPlayer> createState() => CameraWebRtcPlayerState();
}

class CameraWebRtcPlayerState extends State<CameraWebRtcPlayer> {
  WebViewController? _controller;
  bool _isLoading = false;
  bool _isVideoReady = false;
  bool _isPaused = false;
  bool _isPlayingCachedClip = false;
  String? _errorMessage;
  Timer? _streamRetryTimer;
  int _streamRetryCount = 0;
  static const int _maxAutoRetries = 3;

  // Bộ đệm phiên tạm thời cho xem lại SD (giải phóng sạch 100% khi đóng màn xem)
  static const int _maxSessionCacheBytes = 64 * 1024 * 1024; // Giới hạn tối đa 64MB mỗi phiên
  Directory? _sessionCacheDir;
  final List<_SessionVideoSegment> _sessionSegments = [];
  int _sessionTotalBytes = 0;
  int _playbackOriginSec = 0;
  int _segmentCounter = 0;

  bool get isVideoReady => _isVideoReady;
  bool get isPlayingCachedClip => _isPlayingCachedClip;

  /// Danh sách khoảng [startEpochSec, endEpochSec] đã được lưu đệm trong phiên hiện tại
  List<List<int>> get cachedRangesSec =>
      _sessionSegments.map((s) => [s.startEpochSec, s.endEpochSec]).toList();

  Future<Directory?> _ensureSessionCacheDir() async {
    if (!widget.isPlayback || kIsWeb) return null;
    if (_sessionCacheDir != null && await _sessionCacheDir!.exists()) {
      return _sessionCacheDir;
    }
    try {
      final safeHw = widget.hardwareId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final dir = Directory(
        '${Directory.systemTemp.path}/austec_pb_${safeHw}_${DateTime.now().millisecondsSinceEpoch}',
      );
      await dir.create(recursive: true);
      _sessionCacheDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// Giải phóng hoàn toàn bộ nhớ đệm phiên (file tạm + Blob trong WebView)
  Future<void> clearSessionCache() async {
    _sessionSegments.clear();
    _sessionTotalBytes = 0;
    _isPlayingCachedClip = false;
    try {
      await _controller?.runJavaScript(
        'if (window.__austecPlayback && window.__austecPlayback.clearCache) window.__austecPlayback.clearCache();',
      );
    } catch (_) {}
    final dir = _sessionCacheDir;
    _sessionCacheDir = null;
    if (dir != null) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  Future<void> _handleIncomingCachedChunk(String rawJson) async {
    if (!mounted || !widget.isPlayback) return;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return;
      final startSec = (decoded['startSec'] as num?)?.toInt() ?? 0;
      final endSec = (decoded['endSec'] as num?)?.toInt() ?? 0;
      final mime = (decoded['mime'] ?? 'video/webm').toString();
      final b64 = (decoded['b64'] ?? '').toString();
      if (startSec <= 0 || endSec <= startSec || b64.isEmpty) return;

      final bytes = base64Decode(b64);
      if (bytes.isEmpty) return;

      final dir = await _ensureSessionCacheDir();
      if (dir == null) return;

      _segmentCounter++;
      final filePath = '${dir.path}/seg_${startSec}_${endSec}_$_segmentCounter.webm';
      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);

      _sessionSegments.add(
        _SessionVideoSegment(
          startEpochSec: startSec,
          endEpochSec: endSec,
          filePath: filePath,
          sizeBytes: bytes.length,
          mimeType: mime,
        ),
      );
      _sessionTotalBytes += bytes.length;

      // Tự động dọn đoạn cũ nhất nếu vượt trần 64MB
      while (_sessionTotalBytes > _maxSessionCacheBytes && _sessionSegments.length > 1) {
        final oldest = _sessionSegments.removeAt(0);
        _sessionTotalBytes -= oldest.sizeBytes;
        try {
          final f = File(oldest.filePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      if (mounted) {
        widget.onSessionCacheUpdated?.call();
      }
    } catch (e) {
      debugPrint('[CameraWebRtcPlayer] Session cache write error: $e');
    }
  }

  /// Đồng bộ mốc thời gian gốc (epoch giây) cho luồng xem lại đang phát
  Future<void> syncPlaybackOrigin(int epochSec) async {
    _playbackOriginSec = epochSec;
    try {
      await _controller?.runJavaScript(
        'if (window.__austecPlayback) window.__austecPlayback.setOrigin($epochSec);',
      );
    } catch (_) {}
  }

  /// Tạm dừng / tiếp tục phát video (áp dụng cho cả luồng trực tiếp lẫn đoạn đã đệm)
  Future<void> setPlaybackPaused(bool paused) async {
    _isPaused = paused;
    try {
      await _controller?.runJavaScript(
        'if (window.__austecPlayback) window.__austecPlayback.setPaused(${paused ? 'true' : 'false'});',
      );
    } catch (_) {}
  }

  /// Thử tua tức thì tới mốc epochSec từ bộ nhớ đệm phiên hiện tại (không cần gọi lại xuống mạch).
  /// Trả về true nếu HIT (phát ngay từ đệm), false nếu MISS (cần gọi cmd 15 xuống mạch).
  Future<bool> trySeekCachedTimestamp(int targetEpochSec) async {
    if (!widget.isPlayback || _controller == null || _sessionSegments.isEmpty) {
      return false;
    }

    _SessionVideoSegment? matched;
    for (int i = _sessionSegments.length - 1; i >= 0; i--) {
      final seg = _sessionSegments[i];
      if (targetEpochSec >= seg.startEpochSec && targetEpochSec < seg.endEpochSec) {
        matched = seg;
        break;
      }
    }
    if (matched == null) return false;

    try {
      final file = File(matched.filePath);
      if (!await file.exists()) return false;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return false;

      final offsetSec = (targetEpochSec - matched.startEpochSec).clamp(0, matched.endEpochSec - matched.startEpochSec);
      final b64 = base64Encode(bytes);
      final mimeJson = jsonEncode(matched.mimeType);
      await _controller!.runJavaScript(
        'if (window.__austecPlayback) window.__austecPlayback.playCachedBase64("$b64", $mimeJson, $offsetSec, ${_isPaused ? 'true' : 'false'});',
      );
      if (mounted) {
        setState(() {
          _isPlayingCachedClip = true;
          _isVideoReady = true;
          _isLoading = false;
        });
      }
      return true;
    } catch (e) {
      debugPrint('[CameraWebRtcPlayer] Seek cached error: $e');
      return false;
    }
  }

  /// Quay lại hiển thị luồng WebRTC trực tiếp (ẩn lớp phát từ đệm)
  Future<void> exitCachedReplayToLive() async {
    _isPlayingCachedClip = false;
    try {
      await _controller?.runJavaScript(
        'if (window.__austecPlayback) window.__austecPlayback.exitCachedMode();',
      );
    } catch (_) {}
  }

  /// Chụp khung hình JPEG trực tiếp từ thẻ <video> đang hiển thị (ưu tiên video đệm nếu đang xem lại đệm).
  /// Có fallback sang endpoint /camera/snapshot của Backend nếu <video> chưa xuất được canvas.
  Future<Uint8List?> captureFrameJpeg() async {
    final ctrl = _controller;
    if (ctrl != null && !kIsWeb) {
      try {
        final raw = await ctrl.runJavaScriptReturningResult("""
          (function() {
            try {
              const cv = document.getElementById('__austec_cache_video');
              const v = (cv && cv.style.display !== 'none' && cv.readyState >= 2 && cv.videoWidth > 0)
                ? cv
                : document.querySelector('video');
              if (!v || v.readyState < 2 || !v.videoWidth || !v.videoHeight) return '';
              const c = document.createElement('canvas');
              c.width = v.videoWidth;
              c.height = v.videoHeight;
              const ctx = c.getContext('2d');
              if (!ctx) return '';
              ctx.drawImage(v, 0, 0, c.width, c.height);
              return c.toDataURL('image/jpeg', 0.92);
            } catch (e) {
              return '';
            }
          })();
        """);

        String dataUrl = raw.toString().trim();
        if (dataUrl.startsWith('"') && dataUrl.endsWith('"')) {
          try {
            final decoded = jsonDecode(dataUrl);
            if (decoded is String) dataUrl = decoded.trim();
          } catch (_) {
            dataUrl = dataUrl.substring(1, dataUrl.length - 1);
          }
        }
        const prefix = 'data:image/jpeg;base64,';
        if (dataUrl.startsWith(prefix)) {
          final b64 = dataUrl.substring(prefix.length).replaceAll(RegExp(r'\s+'), '');
          if (b64.isNotEmpty) {
            return base64Decode(b64);
          }
        }
      } catch (e) {
        debugPrint('[CameraWebRtcPlayer] JS canvas capture error: $e');
      }
    }

    // Fallback: thử lấy khung hình JPEG mới nhất từ Backend nếu có (kèm Bearer JWT)
    try {
      final token = AuthService().token ?? '';
      final res = await http
          .get(
            Uri.parse('${ApiConfig.baseUrl}/api/devices/${widget.hardwareId}/camera/snapshot'),
            headers: {
              if (token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
          )
          .timeout(const Duration(seconds: 4));
      final ct = (res.headers['content-type'] ?? '').toLowerCase();
      if (res.statusCode == 200 && ct.contains('image/jpeg') && res.bodyBytes.isNotEmpty) {
        return res.bodyBytes;
      }
    } catch (_) {}

    return null;
  }

  void _cancelAutoRetry() {
    _streamRetryTimer?.cancel();
    _streamRetryTimer = null;
  }

  void _scheduleAutoRetryIfNeeded() {
    _cancelAutoRetry();
    if (!widget.isActive || widget.isPlayback || _isVideoReady) return;
    if (_streamRetryCount >= _maxAutoRetries) return;

    final delaySeconds = _streamRetryCount == 0 ? 4 : (_streamRetryCount == 1 ? 6 : 8);
    _streamRetryTimer = Timer(Duration(seconds: delaySeconds), () {
      if (!mounted || !widget.isActive || widget.isPlayback || _isVideoReady) return;
      _streamRetryCount++;
      debugPrint(
        '[CameraWebRtcPlayer] 🔁 [${widget.hardwareId}] Chưa thấy khung hình -> tự gửi lại STREAM_START (cmd 13) lần $_streamRetryCount/$_maxAutoRetries',
      );
      unawaited(
        IoTGatewayClient().sendCommand(
          hardwareId: widget.hardwareId,
          action: "STREAM_START",
          parameters: {'forceDispatch': true},
        ),
      );
      try {
        _controller?.reload();
      } catch (_) {}
      _scheduleAutoRetryIfNeeded();
    });
  }

  @override
  void initState() {
    super.initState();
    _playbackOriginSec = widget.playbackOriginEpochSec ?? 0;
    if (widget.isActive) {
      _resolveAndLoadStream();
    }
  }

  @override
  void dispose() {
    _cancelAutoRetry();
    // Giải phóng ngay toàn bộ file đệm tạm của phiên xem cam
    final dir = _sessionCacheDir;
    _sessionCacheDir = null;
    _sessionSegments.clear();
    _sessionTotalBytes = 0;
    if (dir != null) {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
    try {
      _controller?.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
    _controller = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CameraWebRtcPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.playbackOriginEpochSec != null &&
        widget.playbackOriginEpochSec != oldWidget.playbackOriginEpochSec) {
      _playbackOriginSec = widget.playbackOriginEpochSec!;
    }

    if (!widget.isActive) {
      _cancelAutoRetry();
      if (oldWidget.isActive) {
        try {
          _controller?.loadRequest(Uri.parse('about:blank'));
        } catch (_) {}
        setState(() {
          _controller = null;
          _isLoading = false;
          _isVideoReady = false;
          _errorMessage = null;
        });
      }
      return;
    }

    final String cacheKey = widget.isPlayback ? 'playback_${widget.hardwareId}' : widget.hardwareId;
    final bool shouldReload = !oldWidget.isActive ||
        oldWidget.hardwareId != widget.hardwareId ||
        oldWidget.isPlayback != widget.isPlayback ||
        oldWidget.reloadNonce != widget.reloadNonce;
    if (shouldReload) {
      if (oldWidget.reloadNonce != widget.reloadNonce) {
        CameraWebRtcPlayer.clearCacheFor(cacheKey);
      }
      _resolveAndLoadStream();
    }
  }

  Future<void> _resolveAndLoadStream() async {
    if (!mounted) return;
    _cancelAutoRetry();
    _streamRetryCount = 0;

    final dev = IoTGatewayClient().findByHardwareId(widget.hardwareId);
    if (dev != null && !dev.canViewCameraStream) {
      setState(() {
        _isLoading = false;
        _errorMessage = dev.scheduleBlockedReason;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _isVideoReady = false;
      _errorMessage = null;
    });

    // Tự động kích hoạt luồng camera (chỉ gửi lệnh 13 STREAM_START khi xem trực tiếp, kèm forceDispatch và cơ chế tự gửi lại nếu mạch chưa lên hình)
    if (!widget.isPlayback) {
      try {
        unawaited(
          IoTGatewayClient().sendCommand(
            hardwareId: widget.hardwareId,
            action: "STREAM_START",
            parameters: {'forceDispatch': true},
          ),
        );
      } catch (_) {}
    }

    String rawWebRtcUrl = '';
    final String cacheKey = widget.isPlayback ? 'playback_${widget.hardwareId}' : widget.hardwareId;
    final String apiPath = widget.isPlayback
        ? '/api/devices/${widget.hardwareId}/camera/playback-stream'
        : '/api/devices/${widget.hardwareId}/camera/stream';
    final String mediaSubPath = widget.isPlayback ? 'playback/${widget.hardwareId}' : 'live/${widget.hardwareId}';

    final cachedEndpoints = CameraWebRtcPlayer._cachedStreamEndpoints[cacheKey];
    if (cachedEndpoints != null && cachedEndpoints['webrtc'] != null) {
      rawWebRtcUrl = cachedEndpoints['webrtc']?.toString().trim() ?? '';
    } else {
      // 1. Luôn ưu tiên lấy cấu hình stream động từ Backend Render (đảm bảo luôn khớp IP VPS MediaMTX mới nhất)
      try {
        final response = await ApiClient().get(apiPath);
        if (response.success && response.data is Map) {
          final data = Map<String, dynamic>.from(response.data as Map);
          final rawEndpoints = data['endpoints'];
          if (rawEndpoints is Map) {
            final endpoints = Map<String, dynamic>.from(rawEndpoints);
            CameraWebRtcPlayer._cachedStreamEndpoints[cacheKey] = endpoints;
            widget.onStreamInfoLoaded?.call(data);
            rawWebRtcUrl = endpoints['webrtc']?.toString().trim() ?? '';
          }
        }
      } catch (_) {}

      // 2. Dự phòng (Fallback): Nếu không kết nối được Backend, dùng cấu hình MediaMTX Host đã thiết lập
      if (rawWebRtcUrl.isEmpty) {
        final directMediaBase = ApiConfig.resolvedMediaMtxBaseUrl;
        if (directMediaBase != null) {
          rawWebRtcUrl = '$directMediaBase/$mediaSubPath';
          final directUri = Uri.tryParse(rawWebRtcUrl);
          final mediaHost = directUri?.host ?? '';
          final epData = {
            'webrtc': rawWebRtcUrl,
            if (mediaHost.isNotEmpty) ...{
              'rtsp': 'rtsp://$mediaHost:${ApiConfig.defaultMediaMtxRtspPort}/$mediaSubPath',
              'hls': 'http://$mediaHost:${ApiConfig.defaultMediaMtxHlsPort}/$mediaSubPath/index.m3u8',
            },
          };
          CameraWebRtcPlayer._cachedStreamEndpoints[cacheKey] = epData;
          widget.onStreamInfoLoaded?.call({
            'success': true,
            'hardwareId': widget.hardwareId,
            'streamType': 'webrtc',
            'mediaHost': mediaHost,
            'endpoints': epData,
          });
        }
      }
    }

    final parsed = Uri.tryParse(rawWebRtcUrl);
    if (parsed == null || (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      debugPrint('[CameraWebRtcPlayer] Invalid WebRTC URL: "$rawWebRtcUrl"');
      setState(() {
        _isLoading = false;
        _controller = null;
        _errorMessage = AppTheme.tr(
          'Không thể mở luồng camera. Vui lòng thử lại.',
          'Unable to open camera stream. Please try again.',
        );
      });
      return;
    }

    final playerUri = parsed.replace(
      queryParameters: {
        ...parsed.queryParameters,
        'controls': 'false',
        'muted': 'true',
        'autoplay': 'true',
        'playsinline': 'true',
      },
    );

    if (kIsWeb) {
      debugPrint('[CameraWebRtcPlayer] Web platform unsupported for embedded player: $playerUri');
      setState(() {
        _isLoading = false;
        _errorMessage = AppTheme.tr(
          'Trình phát camera trực tiếp hỗ trợ trên điện thoại.',
          'Live camera player is supported on mobile devices.',
        );
      });
      return;
    }

    late final PlatformWebViewControllerCreationParams creationParams;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      creationParams = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true,
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    } else {
      creationParams = const PlatformWebViewControllerCreationParams();
    }

    late final WebViewController controller;
    controller = WebViewController.fromPlatformCreationParams(creationParams)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel(
        'AustecStreamChannel',
        onMessageReceived: (JavaScriptMessage msg) {
          if (msg.message == 'PLAYING' && mounted) {
            final wasReady = _isVideoReady;
            _cancelAutoRetry();
            setState(() {
              _isVideoReady = true;
              _isLoading = false;
            });
            if (!wasReady) {
              widget.onVideoPlaying?.call();
            }
          }
        },
      )
      ..addJavaScriptChannel(
        'AustecSessionCacheChannel',
        onMessageReceived: (JavaScriptMessage msg) {
          if (widget.isPlayback && msg.message.isNotEmpty) {
            unawaited(_handleIncomingCachedChunk(msg.message));
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            final reqUri = Uri.tryParse(request.url);
            if (reqUri == null) return NavigationDecision.prevent;
            if (request.url == 'about:blank' || reqUri.scheme == 'blob') {
              return NavigationDecision.navigate;
            }
            if ((reqUri.scheme == 'http' || reqUri.scheme == 'https') &&
                reqUri.host.toLowerCase() == playerUri.host.toLowerCase()) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _isLoading = true;
              _isPlayingCachedClip = false;
              _errorMessage = null;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            final isPbJs = widget.isPlayback ? 'true' : 'false';
            final originSecJs = _playbackOriginSec;
            // Tiêm CSS ẩn triệt để text báo lỗi của MediaMTX (stream not found, retry...)
            // Đồng thời kích hoạt script giám sát phát video + bộ đệm phiên tạm (cho playback)
            controller.runJavaScript("""
              (function() {
                try {
                  const isPlaybackMode = $isPbJs;
                  const style = document.createElement('style');
                  style.innerHTML = `
                    body, html { background: #000000 !important; color: transparent !important; margin: 0; padding: 0; overflow: hidden; width: 100%; height: 100%; }
                    div, p, span, h1, h2, h3 { color: transparent !important; user-select: none !important; }
                    video { width: 100% !important; height: 100% !important; object-fit: cover !important; display: block !important; }
                    #__austec_cache_video { position: fixed !important; inset: 0 !important; width: 100% !important; height: 100% !important; object-fit: cover !important; background: #000 !important; z-index: 9999 !important; display: none; }
                  `;
                  document.head.appendChild(style);

                  let lastTime = -1;
                  let stallCount = 0;
                  let attached = false;
                  let originEpochSec = $originSecJs;
                  let recorder = null;
                  let recTimer = null;
                  let recStartWallMs = 0;
                  let recOriginAtStart = originEpochSec;
                  let recElapsedSec = 0;
                  let isPaused = false;
                  let isCachedMode = false;
                  let currentBlobUrl = null;

                  function getMainVideo() {
                    const vids = document.querySelectorAll('video');
                    for (const v of vids) {
                      if (v.id !== '__austec_cache_video') return v;
                    }
                    return null;
                  }

                  function ensureCacheVideo() {
                    let cv = document.getElementById('__austec_cache_video');
                    if (!cv) {
                      cv = document.createElement('video');
                      cv.id = '__austec_cache_video';
                      cv.playsInline = true;
                      cv.muted = true;
                      cv.autoplay = true;
                      document.body.appendChild(cv);
                    }
                    return cv;
                  }

                  function stopSegmentRecorder() {
                    if (recTimer) { clearInterval(recTimer); recTimer = null; }
                    if (recorder) {
                      try { if (recorder.state !== 'inactive') recorder.stop(); } catch (_) {}
                      recorder = null;
                    }
                  }

                  function startNextChunk(v) {
                    if (!isPlaybackMode || !v || isCachedMode || isPaused) return;
                    if (typeof MediaRecorder === 'undefined') return;
                    let stream = v.srcObject;
                    if (!stream && typeof v.captureStream === 'function') {
                      try { stream = v.captureStream(); } catch (_) {}
                    }
                    if (!stream) return;

                    let mime = 'video/webm;codecs=vp8';
                    if (!MediaRecorder.isTypeSupported(mime)) {
                      mime = MediaRecorder.isTypeSupported('video/webm') ? 'video/webm' : '';
                    }
                    try {
                      const chunks = [];
                      const segStartSec = originEpochSec > 0 ? Math.floor(originEpochSec + recElapsedSec) : 0;
                      const startedMs = Date.now();
                      const mr = mime ? new MediaRecorder(stream, { mimeType: mime, videoBitsPerSecond: 900000 }) : new MediaRecorder(stream);
                      recorder = mr;
                      mr.ondataavailable = function(e) {
                        if (e.data && e.data.size > 0) chunks.push(e.data);
                      };
                      mr.onstop = function() {
                        const durSec = Math.max(1, Math.round((Date.now() - startedMs) / 1000));
                        recElapsedSec += durSec;
                        if (chunks.length > 0 && segStartSec > 0 && window.AustecSessionCacheChannel) {
                          const blob = new Blob(chunks, { type: mime || 'video/webm' });
                          if (blob.size > 1024 && blob.size < 6 * 1024 * 1024) {
                            const reader = new FileReader();
                            reader.onloadend = function() {
                              try {
                                const res = String(reader.result || '');
                                const idx = res.indexOf(',');
                                if (idx > 0) {
                                  window.AustecSessionCacheChannel.postMessage(JSON.stringify({
                                    startSec: segStartSec,
                                    endSec: segStartSec + durSec,
                                    mime: mime || 'video/webm',
                                    b64: res.slice(idx + 1)
                                  }));
                                }
                              } catch (_) {}
                            };
                            reader.readAsDataURL(blob);
                          }
                        }
                      };
                      mr.start();
                      setTimeout(function() {
                        if (recorder === mr && mr.state === 'recording') {
                          try { mr.stop(); } catch (_) {}
                          setTimeout(function() { startNextChunk(getMainVideo()); }, 150);
                        }
                      }, 10000);
                    } catch (_) {}
                  }

                  window.__austecPlayback = {
                    setOrigin: function(sec) {
                      originEpochSec = Number(sec) || 0;
                      recOriginAtStart = originEpochSec;
                      recElapsedSec = 0;
                    },
                    setPaused: function(p) {
                      isPaused = !!p;
                      const target = isCachedMode ? ensureCacheVideo() : getMainVideo();
                      if (target) {
                        try {
                          if (isPaused) target.pause();
                          else target.play().catch(function(){});
                        } catch (_) {}
                      }
                    },
                    playCachedBase64: function(b64, mime, offsetSec, paused) {
                      isCachedMode = true;
                      isPaused = !!paused;
                      stopSegmentRecorder();
                      const mv = getMainVideo();
                      if (mv) { try { mv.pause(); } catch (_) {} }
                      const cv = ensureCacheVideo();
                      if (currentBlobUrl) {
                        try { URL.revokeObjectURL(currentBlobUrl); } catch (_) {}
                        currentBlobUrl = null;
                      }
                      const bin = atob(b64);
                      const arr = new Uint8Array(bin.length);
                      for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
                      const blob = new Blob([arr], { type: mime || 'video/webm' });
                      currentBlobUrl = URL.createObjectURL(blob);
                      cv.src = currentBlobUrl;
                      cv.style.display = 'block';
                      cv.onloadedmetadata = function() {
                        try {
                          const targetTime = Math.min(Math.max(0, Number(offsetSec) || 0), Math.max(0, (cv.duration || 10) - 0.2));
                          cv.currentTime = targetTime;
                          if (!isPaused) cv.play().catch(function(){});
                          else cv.pause();
                        } catch (_) {}
                      };
                    },
                    exitCachedMode: function() {
                      isCachedMode = false;
                      const cv = document.getElementById('__austec_cache_video');
                      if (cv) {
                        try { cv.pause(); } catch (_) {}
                        cv.style.display = 'none';
                        cv.removeAttribute('src');
                      }
                      if (currentBlobUrl) {
                        try { URL.revokeObjectURL(currentBlobUrl); } catch (_) {}
                        currentBlobUrl = null;
                      }
                      const mv = getMainVideo();
                      if (mv && !isPaused) {
                        try { mv.play().catch(function(){}); } catch (_) {}
                      }
                    },
                    clearCache: function() {
                      stopSegmentRecorder();
                      this.exitCachedMode();
                    }
                  };

                  function monitorVideo() {
                    const v = getMainVideo();
                    if (v && !attached) {
                      attached = true;
                      v.addEventListener('playing', function() {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('PLAYING');
                        }
                        stallCount = 0;
                        if (isPlaybackMode && !recorder && !isCachedMode) {
                          startNextChunk(v);
                        }
                      });
                      v.addEventListener('waiting', function() {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('BUFFERING');
                        }
                      });
                      v.addEventListener('stalled', function() {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('STALLED');
                        }
                      });
                    }

                    if (v && !isCachedMode) {
                      if (v.readyState >= 2 && v.currentTime > 0) {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('PLAYING');
                        }
                        if (isPlaybackMode && !recorder && !isPaused) {
                          startNextChunk(v);
                        }
                      }
                      // Tự động nhận diện dừng hình/mất track (stalled/freezing) quá 3.5s và reload WHEP tức thì
                      if (v.currentTime === lastTime && !v.paused && !isPaused && v.readyState >= 2) {
                        stallCount++;
                        if (stallCount >= 7) { // 7 * 500ms = 3.5s
                          stallCount = 0;
                          location.reload();
                        }
                      } else {
                        lastTime = v.currentTime;
                        stallCount = 0;
                      }
                    }
                    setTimeout(monitorVideo, 500);
                  }
                  monitorVideo();
                } catch(e) {}
              })();
            """);
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame != true || !mounted) return;
            debugPrint('[CameraWebRtcPlayer] Resource error (${playerUri.host}:${playerUri.port}): ${error.description}');
            setState(() {
              _isLoading = false;
              _errorMessage = AppTheme.tr(
                'Không thể kết nối camera. Vui lòng kiểm tra camera đang bật và thử lại.',
                'Unable to connect to camera. Please ensure the camera is powered on and try again.',
              );
            });
          },
          onHttpError: (HttpResponseError error) {
            final reqUri = error.request?.uri;
            final isMainDoc = reqUri != null &&
                reqUri.host == playerUri.host &&
                reqUri.port == playerUri.port &&
                reqUri.path == playerUri.path;
            if (!isMainDoc || !mounted) return;
            final code = error.response?.statusCode ?? 0;
            if (code >= 400) {
              debugPrint('[CameraWebRtcPlayer] HTTP $code at $playerUri');
              setState(() {
                _isLoading = false;
                _errorMessage = AppTheme.tr(
                  'Camera chưa sẵn sàng phát hình. Vui lòng thử lại sau giây lát.',
                  'Camera stream is not ready yet. Please try again shortly.',
                );
              });
            }
          },
        ),
      );

    if (controller.platform is AndroidWebViewController) {
      final androidCtrl = controller.platform as AndroidWebViewController;
      await androidCtrl.setMediaPlaybackRequiresUserGesture(false);
    }

    await controller.loadRequest(playerUri);
    if (!mounted || !widget.isActive) return;

    setState(() {
      _controller = controller;
    });
    _scheduleAutoRetryIfNeeded();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isActive) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.videocam_off_rounded, color: Colors.white38, size: 36),
            SizedBox(height: 8),
            Text(
              'Camera đang tạm dừng',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      final isScheduleBlock = _errorMessage!.contains('khung giờ') || _errorMessage!.contains('phân quyền');
      return Container(
        color: const Color(0xFF131722),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isScheduleBlock ? Icons.lock_clock_rounded : Icons.error_outline_rounded,
              color: AppTheme.amberWarning,
              size: isScheduleBlock ? 36 : 32,
            ),
            const SizedBox(height: 8),
            if (isScheduleBlock) ...[
              const Text(
                "NGOÀI KHUNG GIỜ ĐƯỢC PHÉP XEM",
                style: TextStyle(
                  color: AppTheme.amberWarning,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
            ),
            if (!isScheduleBlock) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () {
                  CameraWebRtcPlayer.clearCacheFor(widget.hardwareId);
                  _resolveAndLoadStream();
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.cyanAccent,
                  side: const BorderSide(color: AppTheme.cyanAccent),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Thử lại', style: TextStyle(fontSize: 12)),
              ),
            ],
          ],
        ),
      );
    }

    if (_controller == null) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
            ),
            SizedBox(height: 8),
            Text(
              'Đang kết nối camera...',
              style: TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        WebViewWidget(controller: _controller!),
        // Lớp che loading tinh tế: Chỉ biến mất khi khung hình video thực tế đã xuất hiện
        if (!_isVideoReady || _isLoading)
          Container(
            color: Colors.black,
            alignment: Alignment.center,
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: AppTheme.cyanAccent),
                ),
                SizedBox(height: 8),
                Text(
                  'Đang tải luồng camera...',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
