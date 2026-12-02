import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/iot_gateway_client.dart';

/// Widget phát luồng video thật từ MediaMTX WebRTC (WHEP HTTP page :8889/live/<hwId>).
/// Tối ưu state: Lưu cache WebViewController theo hardwareId để khi bấm phóng to hoặc
/// xem chi tiết không phải kết nối lại từ đầu.
/// Tự động ẩn thông báo lỗi kỹ thuật thô của MediaMTX (stream not found) và thay bằng loading tinh tế.
class CameraWebRtcPlayer extends StatefulWidget {
  final String hardwareId;
  final bool isActive;
  final bool isPlayback;
  final int reloadNonce;
  final ValueChanged<Map<String, dynamic>>? onStreamInfoLoaded;

  const CameraWebRtcPlayer({
    super.key,
    required this.hardwareId,
    this.isActive = true,
    this.isPlayback = false,
    this.reloadNonce = 0,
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
  String? _errorMessage;
  Timer? _streamRetryTimer;
  int _streamRetryCount = 0;
  static const int _maxAutoRetries = 3;

  bool get isVideoReady => _isVideoReady;

  /// Chụp khung hình JPEG trực tiếp từ thẻ <video> WebRTC đang phát trong WebView.
  /// Có fallback sang endpoint /camera/snapshot của Backend nếu <video> chưa xuất được canvas.
  Future<Uint8List?> captureFrameJpeg() async {
    final ctrl = _controller;
    if (ctrl != null && !kIsWeb) {
      try {
        final raw = await ctrl.runJavaScriptReturningResult("""
          (function() {
            try {
              const v = document.querySelector('video');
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

    // Fallback: thử lấy khung hình JPEG mới nhất từ Backend nếu có
    try {
      final res = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/api/devices/${widget.hardwareId}/camera/snapshot'))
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
    if (widget.isActive) {
      _resolveAndLoadStream();
    }
  }

  @override
  void dispose() {
    _cancelAutoRetry();
    try {
      _controller?.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
    _controller = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CameraWebRtcPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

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
      setState(() {
        _isLoading = false;
        _controller = null;
        _errorMessage = 'URL endpoints.webrtc không hợp lệ: "$rawWebRtcUrl"';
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
      setState(() {
        _isLoading = false;
        _errorMessage = 'WebRTC player tích hợp hỗ trợ Android/iOS. Mở trực tiếp: $playerUri';
      });
      return;
    }

    late final WebViewController controller;
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel(
        'AustecStreamChannel',
        onMessageReceived: (JavaScriptMessage msg) {
          if (msg.message == 'PLAYING' && mounted) {
            _cancelAutoRetry();
            setState(() {
              _isVideoReady = true;
              _isLoading = false;
            });
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _isLoading = true;
              _errorMessage = null;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            // Tiêm CSS ẩn triệt để text báo lỗi của MediaMTX (stream not found, retry...)
            // Đồng thời kích hoạt script giám sát phát video thực tế
            controller.runJavaScript("""
              (function() {
                try {
                  const style = document.createElement('style');
                  style.innerHTML = `
                    body, html { background: #000000 !important; color: transparent !important; margin: 0; padding: 0; overflow: hidden; width: 100%; height: 100%; }
                    div, p, span, h1, h2, h3 { color: transparent !important; user-select: none !important; }
                    video { width: 100% !important; height: 100% !important; object-fit: cover !important; display: block !important; }
                  `;
                  document.head.appendChild(style);

                  let lastTime = -1;
                  let stallCount = 0;
                  let attached = false;

                  function monitorVideo() {
                    const v = document.querySelector('video');
                    if (v && !attached) {
                      attached = true;
                      v.addEventListener('playing', function() {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('PLAYING');
                        }
                        stallCount = 0;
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

                    if (v) {
                      if (v.readyState >= 2 && v.currentTime > 0) {
                        if (window.AustecStreamChannel) {
                          window.AustecStreamChannel.postMessage('PLAYING');
                        }
                      }
                      // Tự động nhận diện dừng hình/mất track (stalled/freezing) quá 3.5s và reload WHEP tức thì
                      if (v.currentTime === lastTime && !v.paused && v.readyState >= 2) {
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
            setState(() {
              _isLoading = false;
              _errorMessage =
                  'Không kết nối được MediaMTX (${playerUri.host}:${playerUri.port}): ${error.description}';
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
              setState(() {
                _isLoading = false;
                _errorMessage = 'MediaMTX trả về HTTP $code tại $playerUri';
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
