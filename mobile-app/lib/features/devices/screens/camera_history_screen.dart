import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/gallery_saver_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/utils/app_toast.dart';
import '../widgets/camera_webrtc_player.dart';

class _CameraAuditEvent {
  final String id;
  final DateTime timestamp;
  final String actorId;
  final String actorName;
  final String actionType;
  final String title;
  final String? detail;

  const _CameraAuditEvent({
    required this.id,
    required this.timestamp,
    required this.actorId,
    required this.actorName,
    required this.actionType,
    required this.title,
    this.detail,
  });
}

class _DayInterval {
  final int startSec; // 0..86400
  final int endSec;   // 0..86400

  const _DayInterval(this.startSec, this.endSec);
}

/// Màn hình Lịch Sử Camera chia làm 2 Tab chính:
/// - Tab 0: Xem theo thời gian (Xoay ngang toàn màn hình, thanh trượt liên tục 24h, 5 nút điều khiển, bộ đệm phiên tạm tự giải phóng khi đóng)
/// - Tab 1: Lịch sử xem của từng thành viên (Màn hình dọc — Lọc theo thành viên & khoảng thời gian)
class CameraHistoryScreen extends StatefulWidget {
  final DeviceItem device;
  final int initialTabIndex;

  const CameraHistoryScreen({
    super.key,
    required this.device,
    this.initialTabIndex = 0,
  });

  @override
  State<CameraHistoryScreen> createState() => _CameraHistoryScreenState();
}

class _CameraHistoryScreenState extends State<CameraHistoryScreen> with WidgetsBindingObserver {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  final GlobalKey<CameraWebRtcPlayerState> _playbackPlayerKey = GlobalKey<CameraWebRtcPlayerState>();

  static const int _secondsInDay = 24 * 3600;
  static const int _windowHalfSec = 30 * 60; // ±30 phút mỗi lần tải từ mạch (ẩn hoàn toàn với người dùng)
  static const int _edgePrefetchSec = 5 * 60; // Chạm vùng 5 phút đầu/cuối cửa sổ sẽ tự gọi tải tiếp

  late int _activeTab;

  // ===== TAB 0: XEM THEO THỜI GIAN (24H TIMELINE + SESSION CACHE) =====
  late DateTime _selectedDate;
  late int _cursorSecOfDay; // 0..86399
  bool _isPlaybackLoading = false;
  bool _isPlaybackActive = false;
  bool _isPaused = false;
  bool _isScrubbing = false;
  bool _isPlayingFromCache = false;
  bool _isCapturing = false;
  bool _showShutterFlash = false;
  int _reloadNonce = 0;
  String? _playbackError;

  // Cửa sổ hiện tại đã tải từ mạch & danh sách khoảng đã nạp trong phiên (theo từng ngày YYYY-MM-DD)
  int? _activeWindowStartSec;
  int? _activeWindowEndSec;
  final Map<String, List<_DayInterval>> _loadedWindowsByDate = {};
  List<_DayInterval> _cachedIntervalsToday = [];

  Timer? _playheadTimer;
  int _lastPrefetchTriggerSec = -99999;

  // ===== TAB 1: LỊCH SỬ XEM CỦA TỪNG THÀNH VIÊN (PORTRAIT) =====
  bool _isLogsLoading = false;
  List<_CameraAuditEvent> _allLogs = [];
  String _selectedMember = '__ALL__';
  String _timePreset = 'ALL'; // ALL, TODAY, 7D, 30D, CUSTOM
  DateTimeRange? _customRange;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeTab = widget.initialTabIndex == 1 ? 1 : 0;

    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    // Mặc định bắt đầu lùi 5 phút so với hiện tại để có dữ liệu xem lại ngay
    final initialSec = (now.hour * 3600 + now.minute * 60 + now.second - 300).clamp(0, _secondsInDay - 1);
    _cursorSecOfDay = initialSec;

    _applyOrientationForTab(_activeTab);
    _startPlayheadTicker();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!widget.device.canViewHistory) {
        AppToast.showError(AppTheme.tr(
          "Bạn không có quyền xem lịch sử thiết bị này",
          "You do not have permission to view this device's history",
        ));
        if (mounted) Navigator.of(context).pop();
        return;
      }
      _fetchMemberLogs();
      if (_activeTab == 0) {
        _requestPlaybackWindowAt(_cursorSecOfDay);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playheadTimer?.cancel();
    _loadedWindowsByDate.clear();
    _cachedIntervalsToday.clear();
    // Giải phóng bộ đệm phiên tạm & đóng phiên xem lại trên mạch
    unawaited(_playbackPlayerKey.currentState?.clearSessionCache());
    if (_isPlaybackActive) {
      unawaited(
        _gateway.sendCommand(
          hardwareId: widget.device.hardwareId,
          action: "PLAYBACK_STOP",
        ),
      );
    }
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      if (_isPlaybackActive) {
        unawaited(
          _gateway.sendCommand(
            hardwareId: widget.device.hardwareId,
            action: "PLAYBACK_STOP",
          ),
        );
      }
    } else if (state == AppLifecycleState.resumed && _activeTab == 0 && _isPlaybackActive && !_isPaused) {
      unawaited(_requestPlaybackWindowAt(_cursorSecOfDay, silent: true));
    }
  }

  void _startPlayheadTicker() {
    _playheadTimer?.cancel();
    _playheadTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _activeTab != 0 || !_isPlaybackActive || _isPaused || _isScrubbing || _isPlaybackLoading) {
        return;
      }
      final maxSec = _maxAllowedSecForSelectedDate();
      if (_cursorSecOfDay >= maxSec) return;

      final nextSec = (_cursorSecOfDay + 1).clamp(0, maxSec);
      setState(() {
        _cursorSecOfDay = nextSec;
      });

      // Nếu đang phát gần chạm mép 5 phút cuối của cửa sổ hiện tại -> tự động gọi tải nối tiếp xuống mạch
      if (_activeWindowEndSec != null &&
          nextSec >= (_activeWindowEndSec! - _edgePrefetchSec) &&
          nextSec < maxSec - 30 &&
          (nextSec - _lastPrefetchTriggerSec).abs() > 180) {
        _lastPrefetchTriggerSec = nextSec;
        unawaited(_requestPlaybackWindowAt(nextSec, silent: true));
      }
    });
  }

  int _maxAllowedSecForSelectedDate() {
    final now = DateTime.now();
    final isToday = _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
    if (isToday) {
      return (now.hour * 3600 + now.minute * 60 + now.second).clamp(0, _secondsInDay - 1);
    }
    return _secondsInDay - 1;
  }

  int _epochSecFor(DateTime day, int secOfDay) {
    final dt = DateTime(day.year, day.month, day.day).add(Duration(seconds: secOfDay));
    return dt.millisecondsSinceEpoch ~/ 1000;
  }

  void _refreshCachedIntervalsForSelectedDay() {
    final rawRanges = _playbackPlayerKey.currentState?.cachedRangesSec ?? const [];
    final dayStartEpoch = _epochSecFor(_selectedDate, 0);
    final dayEndEpoch = dayStartEpoch + _secondsInDay;
    final list = <_DayInterval>[];
    for (final r in rawRanges) {
      if (r.length < 2) continue;
      final s = r[0];
      final e = r[1];
      if (e <= dayStartEpoch || s >= dayEndEpoch) continue;
      list.add(
        _DayInterval(
          (s - dayStartEpoch).clamp(0, _secondsInDay),
          (e - dayStartEpoch).clamp(0, _secondsInDay),
        ),
      );
    }
    if (mounted) {
      setState(() {
        _cachedIntervalsToday = _mergeIntervals(list);
      });
    }
  }

  List<_DayInterval> _mergeIntervals(List<_DayInterval> input) {
    if (input.isEmpty) return const [];
    final sorted = List<_DayInterval>.from(input)..sort((a, b) => a.startSec.compareTo(b.startSec));
    final merged = <_DayInterval>[sorted.first];
    for (int i = 1; i < sorted.length; i++) {
      final cur = sorted[i];
      final last = merged.last;
      if (cur.startSec <= last.endSec + 15) {
        merged[merged.length - 1] = _DayInterval(
          last.startSec,
          cur.endSec > last.endSec ? cur.endSec : last.endSec,
        );
      } else {
        merged.add(cur);
      }
    }
    return merged;
  }

  void _recordLoadedWindow(String dateKey, int startSec, int endSec) {
    final existing = List<_DayInterval>.from(_loadedWindowsByDate[dateKey] ?? const []);
    existing.add(_DayInterval(startSec.clamp(0, _secondsInDay), endSec.clamp(0, _secondsInDay)));
    _loadedWindowsByDate[dateKey] = _mergeIntervals(existing);
  }

  void _applyOrientationForTab(int tabIndex) {
    if (tabIndex == 0) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _switchTab(int nextTab) {
    if (nextTab == _activeTab) return;
    if (_activeTab == 0) {
      // Giải phóng bộ đệm phiên tạm & dừng luồng xem lại khi chuyển khỏi Tab Xem theo thời gian
      unawaited(_playbackPlayerKey.currentState?.clearSessionCache());
      _loadedWindowsByDate.clear();
      _cachedIntervalsToday.clear();
      _activeWindowStartSec = null;
      _activeWindowEndSec = null;
      _isPlayingFromCache = false;
      if (_isPlaybackActive) {
        unawaited(
          _gateway.sendCommand(
            hardwareId: widget.device.hardwareId,
            action: "PLAYBACK_STOP",
          ),
        );
        _isPlaybackActive = false;
      }
    }
    setState(() => _activeTab = nextTab);
    _applyOrientationForTab(nextTab);
    if (nextTab == 0) {
      _requestPlaybackWindowAt(_cursorSecOfDay);
    } else {
      _fetchMemberLogs();
    }
  }

  String _formatDateApi(DateTime d) =>
      "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  String _formatDateVn(DateTime d) =>
      "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}";

  String _formatClockHms(int secOfDay) {
    final clamped = secOfDay.clamp(0, _secondsInDay - 1);
    final h = (clamped ~/ 3600).toString().padLeft(2, '0');
    final m = ((clamped % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (clamped % 60).toString().padLeft(2, '0');
    return "$h:$m:$s";
  }

  String _formatClockHm(int secOfDay) {
    final clamped = secOfDay.clamp(0, _secondsInDay - 1);
    final h = (clamped ~/ 3600).toString().padLeft(2, '0');
    final m = ((clamped % 3600) ~/ 60).toString().padLeft(2, '0');
    return "$h:$m";
  }

  /// Tải cửa sổ mới từ mạch quanh mốc targetSecOfDay (cmd 15)
  Future<void> _requestPlaybackWindowAt(int targetSecOfDay, {bool silent = false}) async {
    if (_isPlaybackLoading) return;
    if (!widget.device.canViewCameraStream) {
      setState(() => _playbackError = widget.device.scheduleBlockedReason);
      return;
    }

    final maxSec = _maxAllowedSecForSelectedDate();
    final safeSec = targetSecOfDay.clamp(0, maxSec);
    final dateStr = _formatDateApi(_selectedDate);
    final anchorHm = _formatClockHm(safeSec);
    final originEpoch = _epochSecFor(_selectedDate, safeSec);

    setState(() {
      _cursorSecOfDay = safeSec;
      _isPlaybackLoading = true;
      _isPlayingFromCache = false;
      _playbackError = null;
    });

    await _playbackPlayerKey.currentState?.exitCachedReplayToLive();

    final res = await _gateway.sendCommand(
      hardwareId: widget.device.hardwareId,
      action: "PLAYBACK_START",
      parameters: {
        'date': dateStr,
        'anchor': anchorHm,
        'window_min': 30,
      },
    );

    if (!mounted) return;
    if (!res.success) {
      setState(() {
        _isPlaybackLoading = false;
        _playbackError = res.message.isNotEmpty
            ? res.message
            : AppTheme.tr(
                "Camera chưa phản hồi yêu cầu xem lại lịch sử.",
                "Camera did not respond to playback request.",
              );
      });
      if (!silent) AppToast.showError(_playbackError!);
      return;
    }

    final winStart = (safeSec - _windowHalfSec).clamp(0, _secondsInDay);
    final winEnd = (safeSec + _windowHalfSec).clamp(0, maxSec);
    _recordLoadedWindow(dateStr, winStart, winEnd);

    setState(() {
      _isPlaybackLoading = false;
      _isPlaybackActive = true;
      _isPaused = false;
      _activeWindowStartSec = winStart;
      _activeWindowEndSec = winEnd;
      _reloadNonce++;
    });

    unawaited(_playbackPlayerKey.currentState?.syncPlaybackOrigin(originEpoch));
  }

  /// Tua tới một mốc thời gian bất kỳ trong ngày:
  /// 1. Ưu tiên kiểm tra bộ đệm phiên tạm -> HIT phát ngay tức thì, không phải chờ load lại từ mạch!
  /// 2. Nếu chưa đệm, hoặc người dùng đi tới ngoài cửa sổ hiện tại / chạm vùng biên 5 phút đầu-cuối -> gọi mạch tải dữ liệu mới.
  Future<void> _seekToSecOfDay(int targetSec) async {
    final maxSec = _maxAllowedSecForSelectedDate();
    final clamped = targetSec.clamp(0, maxSec);
    final targetEpoch = _epochSecFor(_selectedDate, clamped);

    setState(() {
      _cursorSecOfDay = clamped;
    });

    // 1. Thử phát ngay từ bộ nhớ đệm phiên (0 độ trễ, không cần gọi mạch)
    final cacheHit = await _playbackPlayerKey.currentState?.trySeekCachedTimestamp(targetEpoch) ?? false;
    if (!mounted) return;
    if (cacheHit) {
      setState(() {
        _isPlayingFromCache = true;
        _isPlaybackLoading = false;
        _playbackError = null;
      });
      return;
    }

    // 2. Chưa có trong đệm -> kiểm tra biên cửa sổ 5 phút hoặc vượt ngoài cửa sổ -> gọi mạch tải
    final outsideCurrentWindow = _activeWindowStartSec == null ||
        _activeWindowEndSec == null ||
        clamped < _activeWindowStartSec! ||
        clamped > _activeWindowEndSec!;
    final nearWindowBoundary = _activeWindowStartSec != null &&
        _activeWindowEndSec != null &&
        (clamped <= _activeWindowStartSec! + _edgePrefetchSec ||
            clamped >= _activeWindowEndSec! - _edgePrefetchSec);

    if (outsideCurrentWindow || nearWindowBoundary || !_isPlaybackActive || _isPlayingFromCache) {
      await _requestPlaybackWindowAt(clamped);
    } else {
      // Mốc nằm trong cửa sổ nhưng chưa được đệm cục bộ -> yêu cầu mạch nhảy tới đúng mốc đó
      await _requestPlaybackWindowAt(clamped);
    }
  }

  Future<void> _seekBySeconds(int deltaSec) async {
    await _seekToSecOfDay(_cursorSecOfDay + deltaSec);
  }

  Future<void> _togglePausePlay() async {
    if (!_isPlaybackActive) {
      await _requestPlaybackWindowAt(_cursorSecOfDay);
      return;
    }
    final nextPaused = !_isPaused;
    setState(() => _isPaused = nextPaused);
    await _playbackPlayerKey.currentState?.setPlaybackPaused(nextPaused);
  }

  Future<void> _pickPlaybackDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked != null && mounted) {
      final isPickedToday = picked.year == now.year && picked.month == now.month && picked.day == now.day;
      final nextSec = isPickedToday
          ? _cursorSecOfDay.clamp(0, now.hour * 3600 + now.minute * 60 + now.second)
          : _cursorSecOfDay;
      setState(() {
        _selectedDate = DateTime(picked.year, picked.month, picked.day);
        _cursorSecOfDay = nextSec;
        _activeWindowStartSec = null;
        _activeWindowEndSec = null;
      });
      _refreshCachedIntervalsForSelectedDay();
      await _seekToSecOfDay(nextSec);
    }
  }

  Future<void> _capturePlaybackScreenshot() async {
    if (_isCapturing) return;
    setState(() => _isCapturing = true);
    try {
      final bytes = await _playbackPlayerKey.currentState?.captureFrameJpeg();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AppToast.showWarning(AppTheme.tr(
          "Video chưa lên khung hình, vui lòng chờ rồi chụp lại.",
          "Video frame not ready yet, please wait and try again.",
        ));
        return;
      }
      setState(() => _showShutterFlash = true);
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted) setState(() => _showShutterFlash = false);
      });

      final now = DateTime.now();
      final ts = "${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}";
      final safeHw = widget.device.hardwareId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final fileName = "Austec_SD_${safeHw}_$ts.jpg";

      final saveRes = await GallerySaverService.saveJpeg(bytes, fileName: fileName, album: 'Austec');
      if (!mounted) return;
      if (saveRes.success) {
        AppToast.showSuccess(AppTheme.tr(
          "Đã lưu ảnh chụp vào kho ảnh (${saveRes.savedPath ?? 'Pictures/Austec'})",
          "Snapshot saved to photo library (${saveRes.savedPath ?? 'Austec'})",
        ));
        unawaited(
          _gateway.sendCommand(
            hardwareId: widget.device.hardwareId,
            action: "TAKE_SNAPSHOT",
            parameters: {'clientCaptured': true, 'fileName': fileName},
          ),
        );
      } else {
        AppToast.showError(AppTheme.tr(
          "Không thể lưu ảnh: ${saveRes.error ?? 'Lỗi hệ thống'}",
          "Failed to save image: ${saveRes.error ?? 'System error'}",
        ));
      }
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  // ===== TAB 1: FETCH & FILTER MEMBER LOGS =====
  Future<void> _fetchMemberLogs() async {
    if (!mounted) return;
    setState(() => _isLogsLoading = true);
    final token = AuthService().token ?? '';
    try {
      final queryParams = <String, String>{'limit': '250'};
      if (_timePreset == 'CUSTOM' && _customRange != null) {
        queryParams['from'] = _formatDateApi(_customRange!.start);
        queryParams['to'] = _formatDateApi(_customRange!.end);
      } else if (_timePreset == 'TODAY') {
        final todayStr = _formatDateApi(DateTime.now());
        queryParams['from'] = todayStr;
        queryParams['to'] = todayStr;
      } else if (_timePreset == '7D') {
        final now = DateTime.now();
        queryParams['from'] = _formatDateApi(now.subtract(const Duration(days: 6)));
        queryParams['to'] = _formatDateApi(now);
      } else if (_timePreset == '30D') {
        final now = DateTime.now();
        queryParams['from'] = _formatDateApi(now.subtract(const Duration(days: 29)));
        queryParams['to'] = _formatDateApi(now);
      }

      final uri = Uri.parse('${ApiConfig.baseUrl}/api/devices/${widget.device.hardwareId}/history')
          .replace(queryParameters: queryParams);
      final res = await http.get(
        uri,
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['logs'] is List) {
          final parsed = <_CameraAuditEvent>[];
          for (final item in (data['logs'] as List)) {
            if (item is! Map) continue;
            final rawAct = (item['actionType'] ?? item['commandType'] ?? '').toString().toUpperCase();
            final payload = item['payloadSent'] is Map
                ? Map<String, dynamic>.from(item['payloadSent'] as Map)
                : <String, dynamic>{};
            final payloadParams = payload['params'] is Map
                ? Map<String, dynamic>.from(payload['params'] as Map)
                : <String, dynamic>{};

            String normType = 'OTHER';
            String title = AppTheme.tr('Thao tác Camera', 'Camera Action');
            String? detail;

            if (rawAct.contains('PLAYBACK_START') || rawAct.contains('SD_PLAYBACK') || rawAct == 'CMD_15' || rawAct == '15') {
              normType = 'PLAYBACK_START';
              title = AppTheme.tr('Xem lại video lịch sử', 'Viewed SD Playback');
              final pDate = payloadParams['date']?.toString();
              final pAnchor = payloadParams['anchor']?.toString();
              if (pDate != null && pDate.isNotEmpty) {
                detail = '${AppTheme.tr('Mốc xem lại', 'Timestamp')}: $pDate ${pAnchor ?? ''}'.trim();
              }
            } else if (rawAct.contains('PLAYBACK_STOP') || rawAct == 'CMD_16' || rawAct == '16') {
              normType = 'PLAYBACK_STOP';
              title = AppTheme.tr('Đóng phiên xem lại', 'Stopped Playback');
            } else if (rawAct.contains('SNAPSHOT') || rawAct.contains('CAPTURE')) {
              normType = 'TAKE_SNAPSHOT';
              title = AppTheme.tr('Chụp ảnh màn hình', 'Captured Snapshot');
              final fName = payload['fileName']?.toString() ?? payloadParams['fileName']?.toString();
              if (fName != null && fName.isNotEmpty) {
                detail = fName;
              }
            } else if (rawAct.contains('STREAM_STOP') || rawAct.contains('STOP_STREAM') || rawAct == 'CMD_14' || rawAct == '14') {
              normType = 'STREAM_STOP';
              title = AppTheme.tr('Kết thúc xem trực tiếp', 'Stopped Live View');
            } else if (rawAct.contains('STREAM_START') || rawAct.contains('START_STREAM') || rawAct == 'CMD_13' || rawAct == '13') {
              normType = 'STREAM_START';
              title = AppTheme.tr('Xem trực tiếp Camera', 'Started Live View');
              final actionCodeStr = payload['actionCode']?.toString() ?? '';
              if (actionCodeStr.contains('"flash_led":1')) {
                detail = AppTheme.tr('Đèn Flash: Bật', 'Flash LED: On');
              } else if (actionCodeStr.contains('"flash_led":0')) {
                detail = AppTheme.tr('Đèn Flash: Tắt', 'Flash LED: Off');
              }
            } else {
              title = AppTheme.tr('Tương tác Camera ($rawAct)', 'Camera Event ($rawAct)');
            }

            final rawTime = (item['timestamp'] ?? item['createdAt'] ?? DateTime.now().toIso8601String()).toString().trim();
            // Hỗ trợ cả '2026-12-02 08:43:58+00' lẫn ISO '2026-12-02T08:43:58Z'
            final normalizedTime = rawTime.contains(' ') && !rawTime.contains('T')
                ? rawTime.replaceFirst(' ', 'T')
                : rawTime;
            final dt = (DateTime.tryParse(normalizedTime) ?? DateTime.now()).toLocal();
            final actorName = (item['actorName'] ?? AuthService().currentUser?.fullName ?? 'Thành viên').toString().trim();

            parsed.add(
              _CameraAuditEvent(
                id: (item['id'] ?? '').toString(),
                timestamp: dt,
                actorId: (item['actorId'] ?? '').toString(),
                actorName: actorName.isNotEmpty ? actorName : 'Thành viên',
                actionType: normType,
                title: title,
                detail: detail,
              ),
            );
          }

          if (mounted) {
            setState(() {
              _allLogs = parsed;
              if (_selectedMember != '__ALL__' && !parsed.any((e) => e.actorName == _selectedMember)) {
                _selectedMember = '__ALL__';
              }
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[CameraHistoryScreen] Lỗi tải nhật ký thành viên: $e');
    } finally {
      if (mounted) setState(() => _isLogsLoading = false);
    }
  }

  Future<void> _pickCustomDateRange() async {
    final now = DateTime.now();
    final initial = _customRange ??
        DateTimeRange(
          start: DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6)),
          end: DateTime(now.year, now.month, now.day),
        );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2025),
      lastDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 1)),
      initialDateRange: initial,
      helpText: AppTheme.tr('Chọn khoảng thời gian xem lịch sử', 'Select date range'),
      saveText: AppTheme.tr('Áp dụng', 'Apply'),
    );
    if (picked != null && mounted) {
      setState(() {
        _timePreset = 'CUSTOM';
        _customRange = picked;
      });
      await _fetchMemberLogs();
    }
  }

  List<_CameraAuditEvent> _getFilteredMemberLogs() {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);

    return _allLogs.where((ev) {
      if (_selectedMember != '__ALL__' && ev.actorName != _selectedMember) {
        return false;
      }
      if (_timePreset == 'TODAY') {
        return !ev.timestamp.isBefore(todayStart);
      }
      if (_timePreset == '7D') {
        return !ev.timestamp.isBefore(todayStart.subtract(const Duration(days: 6)));
      }
      if (_timePreset == '30D') {
        return !ev.timestamp.isBefore(todayStart.subtract(const Duration(days: 29)));
      }
      if (_timePreset == 'CUSTOM' && _customRange != null) {
        final s = DateTime(_customRange!.start.year, _customRange!.start.month, _customRange!.start.day);
        final e = DateTime(_customRange!.end.year, _customRange!.end.month, _customRange!.end.day, 23, 59, 59, 999);
        return !ev.timestamp.isBefore(s) && !ev.timestamp.isAfter(e);
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return _activeTab == 0 ? _buildLandscapePlaybackScaffold() : _buildPortraitMemberHistoryScaffold();
  }

  // ===========================================================================
  // TAB 0: XEM THEO THỜI GIAN — TOÀN CHIỀU NGANG + THANH TRƯỢT 24H + 5 NÚT
  // ===========================================================================
  Widget _buildLandscapePlaybackScaffold() {
    final dateLabel = _formatDateVn(_selectedDate);
    final clockLabel = _formatClockHms(_cursorSecOfDay);
    final dateKey = _formatDateApi(_selectedDate);
    final loadedWindows = _loadedWindowsByDate[dateKey] ?? const <_DayInterval>[];
    final maxAllowedSec = _maxAllowedSecForSelectedDate();

    return Scaffold(
      backgroundColor: const Color(0xFF060A11),
      body: SafeArea(
        child: Column(
          children: [
            // 1. THANH TRÊN CÙNG GỌN GÀNG (Tên cam + 2 Tab + Chọn ngày + Chụp ảnh + Làm mới)
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: const BoxDecoration(
                color: Color(0xFF0D1424),
                border: Border(bottom: BorderSide(color: Color(0xFF1D2940), width: 1)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 17),
                    tooltip: AppTheme.tr('Quay lại', 'Back'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Flexible(
                    flex: 2,
                    child: Text(
                      widget.device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // 2-Tab Switcher
                  Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF152035),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF263654)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildTopTabPill(
                          label: AppTheme.tr('Xem theo thời gian', 'Timeline'),
                          icon: Icons.play_circle_outline_rounded,
                          selected: true,
                          onTap: () => _switchTab(0),
                        ),
                        const SizedBox(width: 3),
                        _buildTopTabPill(
                          label: AppTheme.tr('Lịch sử thành viên', 'Member Logs'),
                          icon: Icons.people_outline_rounded,
                          selected: false,
                          onTap: () => _switchTab(1),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  // Nút chọn ngày gọn trên thanh trên cùng
                  InkWell(
                    onTap: _isPlaybackLoading ? null : _pickPlaybackDate,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF152035),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2B3D5E)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.calendar_today_rounded, color: AppTheme.cyanAccent, size: 13),
                          const SizedBox(width: 5),
                          Text(
                            dateLabel,
                            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),

                  // Nút Chụp ảnh nhanh
                  InkWell(
                    onTap: _isCapturing ? null : _capturePlaybackScreenshot,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF152035),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2B3D5E)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _isCapturing
                              ? const SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 14),
                          const SizedBox(width: 5),
                          Text(
                            AppTheme.tr('Chụp ảnh', 'Snapshot'),
                            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),

                  IconButton(
                    tooltip: AppTheme.tr('Tải lại mốc giờ hiện tại', 'Reload current timestamp'),
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white70, size: 18),
                    onPressed: _isPlaybackLoading ? null : () => _requestPlaybackWindowAt(_cursorSecOfDay),
                  ),
                ],
              ),
            ),

            // 2. KHUNG VIDEO FULL 100% CHIỀU NGANG (KHÔNG CÒN KHỐI BÊN PHẢI)
            Expanded(
              child: Container(
                width: double.infinity,
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_isPlaybackActive)
                      CameraWebRtcPlayer(
                        key: _playbackPlayerKey,
                        hardwareId: widget.device.hardwareId,
                        isActive: _isPlaybackActive,
                        isPlayback: true,
                        reloadNonce: _reloadNonce,
                        playbackOriginEpochSec: _epochSecFor(_selectedDate, _cursorSecOfDay),
                        onVideoPlaying: () {
                          unawaited(
                            _playbackPlayerKey.currentState
                                ?.syncPlaybackOrigin(_epochSecFor(_selectedDate, _cursorSecOfDay)),
                          );
                        },
                        onSessionCacheUpdated: _refreshCachedIntervalsForSelectedDay,
                      )
                    else
                      Center(
                        child: _isPlaybackLoading
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const CircularProgressIndicator(color: AppTheme.brandBlue),
                                  const SizedBox(height: 10),
                                  Text(
                                    AppTheme.tr('Đang tải video lịch sử...', 'Loading recorded video...'),
                                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              )
                            : Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.videocam_off_outlined, color: Colors.white38, size: 36),
                                    const SizedBox(height: 8),
                                    Text(
                                      _playbackError ?? AppTheme.tr(
                                        'Vuốt thanh thời gian bên dưới để chọn thời điểm xem lại',
                                        'Drag the timeline below to select a playback timestamp',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                                    ),
                                  ],
                                ),
                              ),
                      ),

                    if (_showShutterFlash)
                      IgnorePointer(
                        child: Container(color: Colors.white.withValues(alpha: 0.7)),
                      ),

                    // Nhãn thời gian gọn ở góc trên trái
                    Positioned(
                      top: 10,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _isPaused
                                  ? Icons.pause_circle_filled_rounded
                                  : (_isPlayingFromCache ? Icons.bolt_rounded : Icons.fiber_manual_record_rounded),
                              color: _isPaused
                                  ? AppTheme.amberWarning
                                  : (_isPlayingFromCache ? AppTheme.cyanAccent : AppTheme.emeraldSuccess),
                              size: 12,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '$dateLabel  •  $clockLabel',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                              ),
                            ),
                            if (_isPlayingFromCache) ...[
                              const SizedBox(width: 6),
                              Text(
                                AppTheme.tr('ĐÃ ĐỆM', 'CACHED'),
                                style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 9.5, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    if (_isPlaybackLoading && _isPlaybackActive)
                      Positioned(
                        top: 10,
                        right: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                AppTheme.tr('Đang tải dữ liệu...', 'Loading stream...'),
                                style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // 3. KHỐI ĐIỀU KHIỂN DƯỚI CÙNG: 5 NÚT THAO TÁC + THANH TRƯỢT LIÊN TỤC 24 GIỜ
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFF0D1424),
                border: Border(top: BorderSide(color: Color(0xFF1D2940), width: 1)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // HÀNG 1: 5 NÚT THAO TÁC (-1' | -10s | DỪNG/PHÁT | +10s | +1')
                  SizedBox(
                    height: 44,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          // Đồng hồ thời gian đang trỏ
                          SizedBox(
                            width: 82,
                            child: Text(
                              clockLabel,
                              style: const TextStyle(
                                color: AppTheme.cyanAccent,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),

                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _buildTransportBtn(
                                  icon: Icons.fast_rewind_rounded,
                                  label: "-1'",
                                  tooltip: AppTheme.tr("Lùi 1 phút", "Back 1 min"),
                                  onTap: () => _seekBySeconds(-60),
                                ),
                                const SizedBox(width: 8),
                                _buildTransportBtn(
                                  icon: Icons.replay_10_rounded,
                                  label: "-10s",
                                  tooltip: AppTheme.tr("Lùi 10 giây", "Back 10s"),
                                  onTap: () => _seekBySeconds(-10),
                                ),
                                const SizedBox(width: 12),
                                // Nút Dừng / Tiếp tục nổi bật chính giữa
                                InkWell(
                                  onTap: _togglePausePlay,
                                  borderRadius: BorderRadius.circular(20),
                                  child: Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: AppTheme.brandBlue,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.brandBlue.withValues(alpha: 0.45),
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      _isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                _buildTransportBtn(
                                  icon: Icons.forward_10_rounded,
                                  label: "+10s",
                                  tooltip: AppTheme.tr("Tiến 10 giây", "Forward 10s"),
                                  onTap: () => _seekBySeconds(10),
                                ),
                                const SizedBox(width: 8),
                                _buildTransportBtn(
                                  icon: Icons.fast_forward_rounded,
                                  label: "+1'",
                                  tooltip: AppTheme.tr("Tiến 1 phút", "Forward 1 min"),
                                  onTap: () => _seekBySeconds(60),
                                ),
                              ],
                            ),
                          ),

                          SizedBox(
                            width: 82,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Text(
                                _isScrubbing
                                    ? AppTheme.tr('Thả để xem', 'Release')
                                    : (_isPaused
                                        ? AppTheme.tr('Tạm dừng', 'Paused')
                                        : AppTheme.tr('Vuốt 24h', '24h Scrub')),
                                style: TextStyle(
                                  color: _isScrubbing ? AppTheme.cyanAccent : const Color(0xFF94A3B8),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // HÀNG 2: THANH TRƯỢT DÀI 24 GIỜ (00:00 -> 24:00, VUỐT NGANG MƯỢT)
                  _Timeline24hScrubber(
                    currentSecOfDay: _cursorSecOfDay,
                    maxAllowedSec: maxAllowedSec,
                    loadedWindows: loadedWindows,
                    cachedIntervals: _cachedIntervalsToday,
                    onScrubStart: () {
                      setState(() => _isScrubbing = true);
                    },
                    onScrubUpdate: (nextSec) {
                      setState(() => _cursorSecOfDay = nextSec);
                    },
                    onScrubEnd: (finalSec) {
                      setState(() => _isScrubbing = false);
                      _seekToSecOfDay(finalSec);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportBtn({
    required IconData icon,
    required String label,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF152035),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF283A5C)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 16),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopTabPill({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brandBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: selected ? Colors.white : Colors.white60),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 11,
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 1: LỊCH SỬ XEM CỦA TỪNG THÀNH VIÊN — MÀN HÌNH DỌC (PORTRAIT)
  // ===========================================================================
  Widget _buildPortraitMemberHistoryScaffold() {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final cardBg = isDark ? const Color(0xFF141924) : Colors.white;
    final borderCol = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;

    final Map<String, int> memberCounts = {};
    final logsInTimeRange = _allLogs.where((ev) {
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);
      if (_timePreset == 'TODAY') return !ev.timestamp.isBefore(todayStart);
      if (_timePreset == '7D') return !ev.timestamp.isBefore(todayStart.subtract(const Duration(days: 6)));
      if (_timePreset == '30D') return !ev.timestamp.isBefore(todayStart.subtract(const Duration(days: 29)));
      if (_timePreset == 'CUSTOM' && _customRange != null) {
        final s = DateTime(_customRange!.start.year, _customRange!.start.month, _customRange!.start.day);
        final e = DateTime(_customRange!.end.year, _customRange!.end.month, _customRange!.end.day, 23, 59, 59, 999);
        return !ev.timestamp.isBefore(s) && !ev.timestamp.isAfter(e);
      }
      return true;
    }).toList();

    for (final ev in logsInTimeRange) {
      memberCounts[ev.actorName] = (memberCounts[ev.actorName] ?? 0) + 1;
    }
    final memberNames = memberCounts.keys.toList()..sort();

    final filteredLogs = _getFilteredMemberLogs();
    final liveViews = filteredLogs.where((e) => e.actionType == 'STREAM_START').length;
    final sdPlaybacks = filteredLogs.where((e) => e.actionType == 'PLAYBACK_START').length;
    final snapshots = filteredLogs.where((e) => e.actionType == 'TAKE_SNAPSHOT').length;

    return Scaffold(
      backgroundColor: bgCol,
      appBar: AppBar(
        backgroundColor: isDark ? Colors.transparent : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: isDark ? null : const Border(bottom: BorderSide(color: AppTheme.lightBorder, width: 1.0)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new, color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          children: [
            Text(
              AppTheme.tr('Lịch Sử Camera', 'Camera History'),
              style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(
              widget.device.name,
              style: TextStyle(color: subCol, fontSize: 11, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          if (_isLogsLoading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: textCol),
                ),
              ),
            )
          else
            IconButton(
              icon: Icon(Icons.refresh_rounded, color: textCol, size: 20),
              tooltip: AppTheme.tr('Làm mới', 'Refresh'),
              onPressed: _fetchMemberLogs,
            ),
        ],
      ),
      body: Column(
        children: [
          // 1. 2 TAB CHÍNH
          Container(
            margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderCol),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _switchTab(0),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.play_circle_outline_rounded, size: 15, color: subCol),
                          const SizedBox(width: 5),
                          Text(
                            AppTheme.tr('Xem theo thời gian', 'Timeline'),
                            style: TextStyle(color: subCol, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => _switchTab(1),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.people_alt_rounded, size: 15, color: Colors.white),
                          const SizedBox(width: 5),
                          Text(
                            AppTheme.tr('Lịch sử thành viên', 'Member Logs'),
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 2. BỘ LỌC THỜI GIAN
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Row(
              children: [
                _buildTimeChip(AppTheme.tr('Tất cả', 'All'), 'ALL', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip(AppTheme.tr('Hôm nay', 'Today'), 'TODAY', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip(AppTheme.tr('7 ngày', '7 Days'), '7D', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip(AppTheme.tr('30 ngày', '30 Days'), '30D', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: Icon(
                    Icons.date_range_rounded,
                    size: 15,
                    color: _timePreset == 'CUSTOM' ? Colors.white : AppTheme.brandBlue,
                  ),
                  label: Text(
                    _timePreset == 'CUSTOM' && _customRange != null
                        ? '${_customRange!.start.day}/${_customRange!.start.month} – ${_customRange!.end.day}/${_customRange!.end.month}'
                        : AppTheme.tr('Chọn khoảng ngày', 'Date range'),
                    style: TextStyle(
                      color: _timePreset == 'CUSTOM' ? Colors.white : textCol,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  backgroundColor: _timePreset == 'CUSTOM' ? AppTheme.brandBlue : cardBg,
                  side: BorderSide(color: _timePreset == 'CUSTOM' ? AppTheme.brandBlue : borderCol),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  onPressed: _pickCustomDateRange,
                ),
              ],
            ),
          ),

          // 3. BỘ LỌC THEO THÀNH VIÊN
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              children: [
                _buildMemberChip(
                  label: '${AppTheme.tr('Tất cả', 'All')} (${logsInTimeRange.length})',
                  selected: _selectedMember == '__ALL__',
                  onTap: () => setState(() => _selectedMember = '__ALL__'),
                  cardBg: cardBg,
                  borderCol: borderCol,
                  subCol: subCol,
                ),
                ...memberNames.map((name) {
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _buildMemberChip(
                      label: '$name (${memberCounts[name] ?? 0})',
                      selected: _selectedMember == name,
                      onTap: () => setState(() => _selectedMember = name),
                      cardBg: cardBg,
                      borderCol: borderCol,
                      subCol: subCol,
                    ),
                  );
                }),
              ],
            ),
          ),

          // 4. THẺ KPI TỔNG HỢP
          Container(
            margin: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderCol),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildKpi(AppTheme.tr('Xem trực tiếp', 'Live Views'), liveViews, AppTheme.emeraldSuccess, Icons.videocam_rounded),
                Container(width: 1, height: 24, color: borderCol),
                _buildKpi(AppTheme.tr('Xem lại', 'Playbacks'), sdPlaybacks, AppTheme.brandBlue, Icons.history_toggle_off_rounded),
                Container(width: 1, height: 24, color: borderCol),
                _buildKpi(AppTheme.tr('Chụp ảnh', 'Snapshots'), snapshots, AppTheme.cyanAccent, Icons.camera_alt_rounded),
              ],
            ),
          ),

          // 5. DANH SÁCH TIMELINE XEM CAMERA CỦA THÀNH VIÊN
          Expanded(
            child: filteredLogs.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cardBg,
                            shape: BoxShape.circle,
                            border: Border.all(color: borderCol),
                          ),
                          child: const Icon(Icons.visibility_off_outlined, color: AppTheme.textMuted, size: 34),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          AppTheme.tr(
                            'Chưa có lượt xem nào trong khoảng thời gian đã chọn',
                            'No viewing activity found in the selected period',
                          ),
                          style: TextStyle(color: subCol, fontSize: 13),
                        ),
                        if (_timePreset != 'ALL' || _selectedMember != '__ALL__') ...[
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _timePreset = 'ALL';
                                _customRange = null;
                                _selectedMember = '__ALL__';
                              });
                              _fetchMemberLogs();
                            },
                            icon: Icon(Icons.filter_alt_off_outlined, size: 16, color: textCol),
                            label: Text(AppTheme.tr('Xóa bộ lọc', 'Clear filters'), style: TextStyle(color: textCol)),
                          ),
                        ],
                      ],
                    ),
                  )
                : RefreshIndicator(
                    color: AppTheme.brandBlue,
                    onRefresh: _fetchMemberLogs,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: filteredLogs.length,
                      itemBuilder: (ctx, idx) {
                        final ev = filteredLogs[idx];
                        return _buildMemberLogCard(ev, idx == filteredLogs.length - 1, isDark, cardBg, borderCol, textCol, subCol);
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeChip(String label, String key, bool isDark, Color cardBg, Color borderCol, Color subCol) {
    final sel = _timePreset == key;
    return ChoiceChip(
      selected: sel,
      showCheckmark: false,
      label: Text(
        label,
        style: TextStyle(
          color: sel ? Colors.white : subCol,
          fontSize: 11.5,
          fontWeight: sel ? FontWeight.bold : FontWeight.w500,
        ),
      ),
      selectedColor: AppTheme.brandBlue,
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: sel ? AppTheme.brandBlue : borderCol),
      ),
      onSelected: (_) {
        setState(() {
          _timePreset = key;
          if (key != 'CUSTOM') _customRange = null;
        });
        _fetchMemberLogs();
      },
    );
  }

  Widget _buildMemberChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required Color cardBg,
    required Color borderCol,
    required Color subCol,
  }) {
    return ChoiceChip(
      selected: selected,
      showCheckmark: false,
      avatar: Icon(
        Icons.person_outline_rounded,
        size: 14,
        color: selected ? Colors.white : subCol,
      ),
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : subCol,
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.bold : FontWeight.w500,
        ),
      ),
      selectedColor: const Color(0xFF0F766E),
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? const Color(0xFF0F766E) : borderCol),
      ),
      onSelected: (_) => onTap(),
    );
  }

  Widget _buildKpi(String label, int value, Color color, IconData icon) {
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 14),
            const SizedBox(width: 4),
            Text(
              value.toString(),
              style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }

  Widget _buildMemberLogCard(
    _CameraAuditEvent ev,
    bool isLast,
    bool isDark,
    Color cardBg,
    Color borderCol,
    Color textCol,
    Color subCol,
  ) {
    IconData icon;
    Color accent;
    switch (ev.actionType) {
      case 'STREAM_START':
        icon = Icons.videocam_rounded;
        accent = AppTheme.emeraldSuccess;
        break;
      case 'STREAM_STOP':
        icon = Icons.videocam_off_rounded;
        accent = const Color(0xFF64748B);
        break;
      case 'PLAYBACK_START':
        icon = Icons.history_toggle_off_rounded;
        accent = AppTheme.brandBlue;
        break;
      case 'PLAYBACK_STOP':
        icon = Icons.stop_circle_outlined;
        accent = AppTheme.amberWarning;
        break;
      case 'TAKE_SNAPSHOT':
        icon = Icons.camera_alt_rounded;
        accent = AppTheme.cyanAccent;
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = AppTheme.brandBlue;
    }

    final dt = ev.timestamp;
    final timeStr =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    final dateStr =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 68,
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    timeStr,
                    style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 2),
                  Text(dateStr, style: TextStyle(color: subCol, fontSize: 9.5)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                  border: Border.all(color: accent, width: 1.4),
                ),
                child: Icon(icon, color: accent, size: 15),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: borderCol,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderCol),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ev.title,
                    style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.bold),
                  ),
                  if (ev.detail != null && ev.detail!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      ev.detail!,
                      style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.person_outline_rounded, size: 13, color: subCol),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          ev.actorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Thanh trượt thời gian liên tục 24 giờ (00:00 -> 24:00) giống đầu ghi NVR / Ezviz:
/// Vuốt trái/phải để di chuyển mượt toàn bộ 24 giờ dưới kim đỏ/xanh cố định ở chính giữa.
class _Timeline24hScrubber extends StatefulWidget {
  final int currentSecOfDay;
  final int maxAllowedSec;
  final List<_DayInterval> loadedWindows;
  final List<_DayInterval> cachedIntervals;
  final VoidCallback onScrubStart;
  final ValueChanged<int> onScrubUpdate;
  final ValueChanged<int> onScrubEnd;

  const _Timeline24hScrubber({
    required this.currentSecOfDay,
    required this.maxAllowedSec,
    required this.loadedWindows,
    required this.cachedIntervals,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  @override
  State<_Timeline24hScrubber> createState() => _Timeline24hScrubberState();
}

class _Timeline24hScrubberState extends State<_Timeline24hScrubber> {
  static const double _pxPerHour = 144.0; // 24 giờ = 3456px, hiển thị ~5 giờ trên 1 màn ngang
  static const double _pxPerSec = _pxPerHour / 3600.0;

  double _dragAccumSec = 0.0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _dragAccumSec = widget.currentSecOfDay.toDouble();
        widget.onScrubStart();
      },
      onHorizontalDragUpdate: (details) {
        // Kéo sang trái (dx < 0) -> tiến về tương lai (tăng giờ); kéo sang phải (dx > 0) -> lùi về quá khứ
        _dragAccumSec -= details.delta.dx / _pxPerSec;
        _dragAccumSec = _dragAccumSec.clamp(0.0, widget.maxAllowedSec.toDouble());
        widget.onScrubUpdate(_dragAccumSec.round());
      },
      onHorizontalDragEnd: (_) {
        widget.onScrubEnd(_dragAccumSec.round().clamp(0, widget.maxAllowedSec));
      },
      child: SizedBox(
        height: 50,
        width: double.infinity,
        child: CustomPaint(
          painter: _Timeline24hPainter(
            currentSecOfDay: widget.currentSecOfDay,
            maxAllowedSec: widget.maxAllowedSec,
            loadedWindows: widget.loadedWindows,
            cachedIntervals: widget.cachedIntervals,
            pxPerSec: _pxPerSec,
          ),
        ),
      ),
    );
  }
}

class _Timeline24hPainter extends CustomPainter {
  final int currentSecOfDay;
  final int maxAllowedSec;
  final List<_DayInterval> loadedWindows;
  final List<_DayInterval> cachedIntervals;
  final double pxPerSec;

  _Timeline24hPainter({
    required this.currentSecOfDay,
    required this.maxAllowedSec,
    required this.loadedWindows,
    required this.cachedIntervals,
    required this.pxPerSec,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2.0;
    const int secondsInDay = 24 * 3600;

    // 1. Nền thước 24h
    final bgPaint = Paint()..color = const Color(0xFF080D18);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    double secToX(int sec) => centerX + (sec - currentSecOfDay) * pxPerSec;

    // 2. Vùng ngoài phạm vi 00:00..24:00 hoặc sau thời điểm hiện tại (làm tối mờ)
    final dimPaint = Paint()..color = const Color(0xFF04060B);
    final x0 = secToX(0);
    if (x0 > 0) {
      canvas.drawRect(Rect.fromLTWH(0, 0, x0, size.height), dimPaint);
    }
    final xMax = secToX(maxAllowedSec);
    if (xMax < size.width) {
      canvas.drawRect(Rect.fromLTWH(xMax.clamp(0.0, size.width), 0, size.width - xMax.clamp(0.0, size.width), size.height), dimPaint);
    }

    // 3. Dải màu xanh dương dịu cho vùng dữ liệu đã tải trong phiên (liên tục, không chia đoạn 5p)
    final loadedPaint = Paint()..color = AppTheme.brandBlue.withValues(alpha: 0.30);
    for (final w in loadedWindows) {
      final lx = secToX(w.startSec).clamp(0.0, size.width);
      final rx = secToX(w.endSec).clamp(0.0, size.width);
      if (rx > lx) {
        canvas.drawRect(Rect.fromLTWH(lx, 6, rx - lx, 22), loadedPaint);
      }
    }

    // 4. Dải màu xanh ngọc nổi cho đoạn đã đệm sẵn trong phiên (tua lại phát ngay tức thì)
    final cachedPaint = Paint()..color = AppTheme.cyanAccent.withValues(alpha: 0.55);
    for (final c in cachedIntervals) {
      final lx = secToX(c.startSec).clamp(0.0, size.width);
      final rx = secToX(c.endSec).clamp(0.0, size.width);
      if (rx > lx) {
        canvas.drawRect(Rect.fromLTWH(lx, 22, rx - lx, 6), cachedPaint);
      }
    }

    // Đường kẻ chia trên vùng nhãn giờ
    final baselinePaint = Paint()
      ..color = const Color(0xFF23324D)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, 28), Offset(size.width, 28), baselinePaint);

    // 5. Vẽ vạch chia 15 phút & vạch giờ + nhãn HH:00 (chỉ vẽ trong khung nhìn thực tế để đạt 60fps)
    final visibleStartSec = ((currentSecOfDay - centerX / pxPerSec).floor()).clamp(0, secondsInDay);
    final visibleEndSec = ((currentSecOfDay + centerX / pxPerSec).ceil()).clamp(0, secondsInDay);
    final firstQuarter = (visibleStartSec ~/ 900) * 900;

    final hourTickPaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..strokeWidth = 1.2;
    final subTickPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 1.0;

    for (int s = firstQuarter; s <= visibleEndSec; s += 900) {
      if (s < 0 || s > secondsInDay) continue;
      final x = secToX(s);
      final isHour = s % 3600 == 0;
      if (isHour) {
        canvas.drawLine(Offset(x, 12), Offset(x, 28), hourTickPaint);
        final hour = s ~/ 3600;
        final label = '${hour.toString().padLeft(2, '0')}:00';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 32));
      } else {
        canvas.drawLine(Offset(x, 20), Offset(x, 28), subTickPaint);
      }
    }

    // 6. Kim chỉ thị chính giữa (Playhead cố định)
    final needlePaint = Paint()
      ..color = AppTheme.cyanAccent
      ..strokeWidth = 2.0;
    canvas.drawLine(Offset(centerX, 0), Offset(centerX, size.height), needlePaint);

    final triPath = Path()
      ..moveTo(centerX - 6, 0)
      ..lineTo(centerX + 6, 0)
      ..lineTo(centerX, 7)
      ..close();
    canvas.drawPath(triPath, Paint()..color = AppTheme.cyanAccent);
  }

  @override
  bool shouldRepaint(covariant _Timeline24hPainter oldDelegate) {
    return oldDelegate.currentSecOfDay != currentSecOfDay ||
        oldDelegate.maxAllowedSec != maxAllowedSec ||
        oldDelegate.loadedWindows.length != loadedWindows.length ||
        oldDelegate.cachedIntervals.length != cachedIntervals.length;
  }
}
