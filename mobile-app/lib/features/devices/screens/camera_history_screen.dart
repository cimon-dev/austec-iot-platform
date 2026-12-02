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
  final String actionType; // STREAM_START, STREAM_STOP, PLAYBACK_START, PLAYBACK_STOP, TAKE_SNAPSHOT, OTHER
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

/// Màn hình Lịch Sử Camera chia làm 2 Tab chính:
/// - Tab 0: Xem theo thời gian (Xoay ngang màn hình — Landscape SD Playback cmd 15 / cmd 16)
/// - Tab 1: Lịch sử xem của từng thành viên (Màn hình dọc — Lọc theo thành viên & khoảng thời gian)
class CameraHistoryScreen extends StatefulWidget {
  final DeviceItem device;
  final int initialTabIndex; // 0 = Xem theo thời gian (Landscape), 1 = Lịch sử thành viên (Portrait)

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

  late int _activeTab;

  // ===== TAB 0: XEM THEO THỜI GIAN (LANDSCAPE SD PLAYBACK) =====
  late DateTime _selectedDate;
  late TimeOfDay _anchorTime;
  double _timelineOffsetMin = 0.0; // -30 -> +30 quanh anchor
  bool _isPlaybackLoading = false;
  bool _isPlaybackActive = false;
  bool _showSidePanel = true;
  bool _isCapturing = false;
  bool _showShutterFlash = false;
  int _reloadNonce = 0;
  String? _playbackError;
  int _selectedFileIdx = -1;
  List<Map<String, dynamic>> _segments = [];
  StreamSubscription<DeviceItem>? _deviceSub;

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
    _anchorTime = TimeOfDay(hour: now.hour, minute: now.minute);

    _applyOrientationForTab(_activeTab);

    _deviceSub = _gateway.onDeviceUpdated.listen((updated) {
      if (updated.hardwareId.toLowerCase() == widget.device.hardwareId.toLowerCase() && mounted) {
        final rawFiles = updated.currentProperties['playback_files'];
        if (rawFiles is List && _segments.isEmpty) {
          setState(() {
            _segments = _parseSegments(rawFiles);
          });
        }
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!widget.device.canViewHistory) {
        AppToast.showError("Bạn không có quyền xem lịch sử thiết bị này");
        if (mounted) Navigator.of(context).pop();
        return;
      }
      _fetchMemberLogs();
      if (_activeTab == 0) {
        _requestPlaybackWindow();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deviceSub?.cancel();
    if (_isPlaybackActive) {
      unawaited(
        _gateway.sendCommand(
          hardwareId: widget.device.hardwareId,
          action: "PLAYBACK_STOP",
        ),
      );
    }
    // Luôn trả lại màn hình dọc khi thoát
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
    } else if (state == AppLifecycleState.resumed && _activeTab == 0 && _isPlaybackActive) {
      unawaited(_requestPlaybackWindow(silent: true));
    }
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
    if (_activeTab == 0 && _isPlaybackActive) {
      unawaited(
        _gateway.sendCommand(
          hardwareId: widget.device.hardwareId,
          action: "PLAYBACK_STOP",
        ),
      );
      _isPlaybackActive = false;
    }
    setState(() => _activeTab = nextTab);
    _applyOrientationForTab(nextTab);
    if (nextTab == 0) {
      _requestPlaybackWindow();
    } else {
      _fetchMemberLogs();
    }
  }

  String _formatDateApi(DateTime d) =>
      "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  String _formatDateVn(DateTime d) =>
      "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}";

  String _formatTime(TimeOfDay t) =>
      "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";

  String _formatOffsetClock(int offsetMinutes) {
    final base = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _anchorTime.hour,
      _anchorTime.minute,
    ).add(Duration(minutes: offsetMinutes));
    return "${base.hour.toString().padLeft(2, '0')}:${base.minute.toString().padLeft(2, '0')}";
  }

  List<Map<String, dynamic>> _parseSegments(List rawList) {
    final out = <Map<String, dynamic>>[];
    for (int i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is String) {
        final clean = item.trim();
        final digits = clean.split('/').last.replaceAll(RegExp(r'[^0-9]'), '');
        String label = clean;
        String anchor = _formatTime(_anchorTime);
        if (digits.length >= 4) {
          final hh = digits.substring(0, 2);
          final mm = digits.substring(2, 4);
          anchor = "$hh:$mm";
          final startMin = (int.tryParse(hh) ?? 0) * 60 + (int.tryParse(mm) ?? 0);
          final endMin = (startMin + 5) % (24 * 60);
          final eH = (endMin ~/ 60).toString().padLeft(2, '0');
          final eM = (endMin % 60).toString().padLeft(2, '0');
          label = "$hh:$mm – $eH:$eM";
        }
        out.add({'raw': clean, 'label': label, 'anchor': anchor});
      } else if (item is Map) {
        final rawFile = (item['file'] ?? item['name'] ?? '').toString();
        final start = (item['start'] ?? '').toString();
        final end = (item['end'] ?? '').toString();
        String anchor = _formatTime(_anchorTime);
        if (start.length >= 5 && start.contains(':')) {
          anchor = start.substring(0, 5);
        }
        final label = (start.isNotEmpty && end.isNotEmpty)
            ? "$start – $end"
            : (rawFile.isNotEmpty ? rawFile : "Đoạn ${i + 1}");
        out.add({'raw': rawFile, 'label': label, 'anchor': anchor});
      }
    }
    return out;
  }

  Future<void> _requestPlaybackWindow({bool silent = false}) async {
    if (_isPlaybackLoading) return;
    if (!widget.device.canViewCameraStream) {
      setState(() => _playbackError = widget.device.scheduleBlockedReason);
      return;
    }

    setState(() {
      _isPlaybackLoading = true;
      _playbackError = null;
      _timelineOffsetMin = 0.0;
    });

    final dateStr = _formatDateApi(_selectedDate);
    final anchorStr = _formatTime(_anchorTime);

    final res = await _gateway.sendCommand(
      hardwareId: widget.device.hardwareId,
      action: "PLAYBACK_START",
      parameters: {
        'date': dateStr,
        'anchor': anchorStr,
        'window_min': 30,
      },
    );

    if (!mounted) return;
    if (!res.success) {
      setState(() {
        _isPlaybackLoading = false;
        _playbackError = res.message.isNotEmpty
            ? res.message
            : "Camera chưa phản hồi lệnh xem lại thẻ SD (cmd 15).";
      });
      if (!silent) AppToast.showError(_playbackError!);
      return;
    }

    final rawFiles = res.playbackData?['files'] ?? widget.device.currentProperties['playback_files'];
    final parsed = rawFiles is List ? _parseSegments(rawFiles) : <Map<String, dynamic>>[];

    setState(() {
      _isPlaybackLoading = false;
      _isPlaybackActive = true;
      _reloadNonce++;
      _segments = parsed;
      _selectedFileIdx = parsed.indexWhere((s) => s['anchor'] == anchorStr);
      if (_selectedFileIdx < 0 && parsed.isNotEmpty) {
        _selectedFileIdx = 0;
      }
    });
  }

  Future<void> _shiftAnchorMinutes(int deltaMinutes) async {
    final baseDt = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _anchorTime.hour,
      _anchorTime.minute,
    ).add(Duration(minutes: deltaMinutes));

    setState(() {
      _selectedDate = DateTime(baseDt.year, baseDt.month, baseDt.day);
      _anchorTime = TimeOfDay(hour: baseDt.hour, minute: baseDt.minute);
    });
    await _requestPlaybackWindow();
  }

  Future<void> _pickPlaybackDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = DateTime(picked.year, picked.month, picked.day));
      await _requestPlaybackWindow();
    }
  }

  Future<void> _pickPlaybackTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _anchorTime,
    );
    if (picked != null && mounted) {
      setState(() => _anchorTime = picked);
      await _requestPlaybackWindow();
    }
  }

  Future<void> _capturePlaybackScreenshot() async {
    if (_isCapturing) return;
    setState(() => _isCapturing = true);
    try {
      final bytes = await _playbackPlayerKey.currentState?.captureFrameJpeg();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AppToast.showWarning("Video xem lại chưa lên khung hình, vui lòng chờ rồi chụp lại.");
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
        AppToast.showSuccess("Đã lưu ảnh chụp vào kho ảnh (${saveRes.savedPath ?? 'Pictures/Austec'})");
        unawaited(
          _gateway.sendCommand(
            hardwareId: widget.device.hardwareId,
            action: "TAKE_SNAPSHOT",
            parameters: {'clientCaptured': true, 'fileName': fileName},
          ),
        );
      } else {
        AppToast.showError("Không thể lưu ảnh: ${saveRes.error ?? 'Lỗi hệ thống'}");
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
      ).timeout(const Duration(seconds: 6));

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
            String title = 'Thao tác Camera';
            String? detail;

            if (rawAct.contains('PLAYBACK_START') || rawAct.contains('SD_PLAYBACK') || rawAct == 'CMD_15' || rawAct == '15') {
              normType = 'PLAYBACK_START';
              title = 'Xem lại video thẻ SD';
              final pDate = payloadParams['date']?.toString();
              final pAnchor = payloadParams['anchor']?.toString();
              if (pDate != null && pDate.isNotEmpty) {
                detail = 'Mốc xem lại: $pDate ${pAnchor ?? ''}'.trim();
              }
            } else if (rawAct.contains('PLAYBACK_STOP') || rawAct == 'CMD_16' || rawAct == '16') {
              normType = 'PLAYBACK_STOP';
              title = 'Đóng phiên xem lại thẻ SD';
            } else if (rawAct.contains('SNAPSHOT') || rawAct.contains('CAPTURE')) {
              normType = 'TAKE_SNAPSHOT';
              title = 'Chụp ảnh màn hình';
              final fName = payload['fileName']?.toString() ?? payloadParams['fileName']?.toString();
              if (fName != null && fName.isNotEmpty) {
                detail = fName;
              }
            } else if (rawAct.contains('STREAM_STOP') || rawAct.contains('STOP_STREAM') || rawAct == 'CMD_14' || rawAct == '14') {
              normType = 'STREAM_STOP';
              title = 'Kết thúc xem trực tiếp';
            } else if (rawAct.contains('STREAM_START') || rawAct.contains('START_STREAM') || rawAct == 'CMD_13' || rawAct == '13') {
              normType = 'STREAM_START';
              title = 'Xem trực tiếp Camera';
              final actionCodeStr = payload['actionCode']?.toString() ?? '';
              if (actionCodeStr.contains('"flash_led":1')) {
                detail = 'Đèn Flash: Bật';
              } else if (actionCodeStr.contains('"flash_led":0')) {
                detail = 'Đèn Flash: Tắt';
              }
            } else {
              // Bỏ qua các bản ghi không liên quan (nếu có) hoặc hiển thị gọn
              title = 'Tương tác Camera ($rawAct)';
            }

            final rawTime = (item['timestamp'] ?? item['createdAt'] ?? DateTime.now().toIso8601String()).toString();
            final dt = (DateTime.tryParse(rawTime) ?? DateTime.now()).toLocal();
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
              // Nếu thành viên đang chọn không còn trong danh sách -> reset về Tất cả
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
      helpText: 'Chọn khoảng thời gian xem lịch sử',
      saveText: 'Áp dụng',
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
  // TAB 0: XEM THEO THỜI GIAN — XOAY NGANG (LANDSCAPE CCTV / NVR STYLE)
  // ===========================================================================
  Widget _buildLandscapePlaybackScaffold() {
    final dateLabel = _formatDateVn(_selectedDate);
    final anchorLabel = _formatTime(_anchorTime);
    final now = DateTime.now();
    final isToday = _selectedDate.year == now.year && _selectedDate.month == now.month && _selectedDate.day == now.day;
    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday = _selectedDate.year == yesterday.year &&
        _selectedDate.month == yesterday.month &&
        _selectedDate.day == yesterday.day;

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      body: SafeArea(
        child: Column(
          children: [
            // 1. TOP BAR GỌN GÀNG CHO CHẾ ĐỘ NGANG
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: const BoxDecoration(
                color: Color(0xFF0E1525),
                border: Border(bottom: BorderSide(color: Color(0xFF1F2B42), width: 1)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                    tooltip: 'Quay lại',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Flexible(
                    flex: 2,
                    child: Text(
                      widget.device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // 2-Tab Switcher gọn giữa thanh ngang
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF162033),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0xFF283855)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildTopTabPill(
                          label: 'Xem theo thời gian',
                          icon: Icons.play_circle_outline_rounded,
                          selected: true,
                          onTap: () => _switchTab(0),
                        ),
                        const SizedBox(width: 4),
                        _buildTopTabPill(
                          label: 'Lịch sử thành viên',
                          icon: Icons.people_outline_rounded,
                          selected: false,
                          onTap: () => _switchTab(1),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  IconButton(
                    tooltip: _showSidePanel ? 'Ẩn bảng điều khiển (xem rộng)' : 'Hiện bảng chọn giờ',
                    icon: Icon(
                      _showSidePanel ? Icons.fullscreen_rounded : Icons.tune_rounded,
                      color: AppTheme.cyanAccent,
                      size: 20,
                    ),
                    onPressed: () => setState(() => _showSidePanel = !_showSidePanel),
                  ),
                  IconButton(
                    tooltip: 'Tải lại mốc giờ hiện tại',
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white70, size: 19),
                    onPressed: _isPlaybackLoading ? null : () => _requestPlaybackWindow(),
                  ),
                ],
              ),
            ),

            // 2. KHU VỰC CHÍNH: VIDEO BÊN TRÁI + BẢNG ĐIỀU KHIỂN THỜI GIAN BÊN PHẢI
            Expanded(
              child: Row(
                children: [
                  // KHUNG VIDEO PLAYBACK
                  Expanded(
                    child: Container(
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
                            )
                          else
                            Center(
                              child: _isPlaybackLoading
                                  ? const Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        CircularProgressIndicator(color: AppTheme.brandBlue),
                                        SizedBox(height: 10),
                                        Text(
                                          'Đang tải video từ thẻ nhớ SD...',
                                          style: TextStyle(color: Colors.white70, fontSize: 12),
                                        ),
                                      ],
                                    )
                                  : Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.sd_card_outlined, color: Colors.white38, size: 36),
                                          const SizedBox(height: 8),
                                          Text(
                                            _playbackError ?? 'Chọn ngày và mốc giờ ở bảng bên phải để xem lại video từ thẻ SD',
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

                          // Badge ngày giờ đang phát ở góc trên trái
                          Positioned(
                            top: 10,
                            left: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.7)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.history_toggle_off_rounded, color: AppTheme.cyanAccent, size: 13),
                                  const SizedBox(width: 5),
                                  Text(
                                    'SD PLAYBACK • $dateLabel  $anchorLabel',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Nút Chụp màn hình trực tiếp khi xem lại SD
                          if (_isPlaybackActive)
                            Positioned(
                              top: 10,
                              right: 10,
                              child: InkWell(
                                onTap: _isCapturing ? null : _capturePlaybackScreenshot,
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: Colors.white24),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _isCapturing
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            )
                                          : const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 15),
                                      const SizedBox(width: 5),
                                      const Text(
                                        'Chụp ảnh',
                                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                          if (_isPlaybackLoading && _isPlaybackActive)
                            const Positioned(
                              bottom: 12,
                              right: 12,
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // BẢNG ĐIỀU KHIỂN THỜI GIAN & DANH SÁCH ĐOẠN GHI BÊN PHẢI
                  if (_showSidePanel)
                    Container(
                      width: 248,
                      decoration: const BoxDecoration(
                        color: Color(0xFF0E1525),
                        border: Border(left: BorderSide(color: Color(0xFF1F2B42), width: 1)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Chọn ngày + Hôm nay / Hôm qua
                                Row(
                                  children: [
                                    Expanded(
                                      child: InkWell(
                                        onTap: _isPlaybackLoading ? null : _pickPlaybackDate,
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF162033),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFF283855)),
                                          ),
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              const Icon(Icons.calendar_today_rounded, size: 13, color: AppTheme.cyanAccent),
                                              const SizedBox(width: 6),
                                              Text(
                                                dateLabel,
                                                style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    InkWell(
                                      onTap: _isPlaybackLoading ? null : _pickPlaybackTime,
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: AppTheme.brandBlue.withValues(alpha: 0.22),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: AppTheme.brandBlue),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.access_time_rounded, size: 13, color: Colors.white),
                                            const SizedBox(width: 4),
                                            Text(
                                              anchorLabel,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                fontFamily: 'monospace',
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _buildQuickMiniBtn(
                                        label: 'Hôm nay',
                                        active: isToday,
                                        onTap: () {
                                          final n = DateTime.now();
                                          setState(() => _selectedDate = DateTime(n.year, n.month, n.day));
                                          _requestPlaybackWindow();
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _buildQuickMiniBtn(
                                        label: 'Hôm qua',
                                        active: isYesterday,
                                        onTap: () {
                                          final y = DateTime.now().subtract(const Duration(days: 1));
                                          setState(() => _selectedDate = DateTime(y.year, y.month, y.day));
                                          _requestPlaybackWindow();
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                // Bước nhảy nhanh -30p / -5p / +5p / +30p
                                Row(
                                  children: [
                                    Expanded(child: _buildQuickMiniBtn(label: '-30p', onTap: () => _shiftAnchorMinutes(-30))),
                                    const SizedBox(width: 4),
                                    Expanded(child: _buildQuickMiniBtn(label: '-5p', onTap: () => _shiftAnchorMinutes(-5))),
                                    const SizedBox(width: 4),
                                    Expanded(child: _buildQuickMiniBtn(label: '+5p', onTap: () => _shiftAnchorMinutes(5))),
                                    const SizedBox(width: 4),
                                    Expanded(child: _buildQuickMiniBtn(label: '+30p', onTap: () => _shiftAnchorMinutes(30))),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1, color: Color(0xFF1F2B42)),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'ĐOẠN VIDEO (±30 PHÚT)',
                                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                                ),
                                Text(
                                  '${_segments.length} đoạn',
                                  style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _segments.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        _isPlaybackLoading
                                            ? 'Đang lấy danh sách đoạn...'
                                            : 'Chưa có danh sách đoạn 5 phút từ thẻ SD cho khung giờ này.',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 11, height: 1.35),
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                                    itemCount: _segments.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 5),
                                    itemBuilder: (ctx, i) {
                                      final seg = _segments[i];
                                      final isSel = i == _selectedFileIdx;
                                      return InkWell(
                                        onTap: () {
                                          final anchor = (seg['anchor'] ?? '').toString();
                                          final parts = anchor.split(':');
                                          if (parts.length == 2) {
                                            final hh = int.tryParse(parts[0]) ?? _anchorTime.hour;
                                            final mm = int.tryParse(parts[1]) ?? _anchorTime.minute;
                                            setState(() {
                                              _selectedFileIdx = i;
                                              _anchorTime = TimeOfDay(hour: hh, minute: mm);
                                            });
                                            _requestPlaybackWindow();
                                          }
                                        },
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                          decoration: BoxDecoration(
                                            color: isSel ? AppTheme.brandBlue : const Color(0xFF162033),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: isSel ? AppTheme.brandBlue : const Color(0xFF283855),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                isSel ? Icons.play_arrow_rounded : Icons.movie_outlined,
                                                size: 14,
                                                color: isSel ? Colors.white : AppTheme.cyanAccent,
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  (seg['label'] ?? '').toString(),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: isSel ? Colors.white : Colors.white70,
                                                    fontSize: 11.5,
                                                    fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                                                    fontFamily: 'monospace',
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            // 3. THANH TIMELINE TRƯỢT NGANG CỬA SỔ 60 PHÚT Ở CẠNH DƯỚI
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: const BoxDecoration(
                color: Color(0xFF0E1525),
                border: Border(top: BorderSide(color: Color(0xFF1F2B42), width: 1)),
              ),
              child: Row(
                children: [
                  Text(
                    _formatOffsetClock(-30),
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: AppTheme.brandBlue,
                        inactiveTrackColor: const Color(0xFF23324D),
                        thumbColor: AppTheme.cyanAccent,
                        overlayColor: AppTheme.cyanAccent.withValues(alpha: 0.2),
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                      ),
                      child: Slider(
                        value: _timelineOffsetMin.clamp(-30.0, 30.0),
                        min: -30,
                        max: 30,
                        divisions: 12, // Bước 5 phút
                        label: _formatOffsetClock(_timelineOffsetMin.round()),
                        onChanged: _isPlaybackLoading
                            ? null
                            : (val) => setState(() => _timelineOffsetMin = val),
                        onChangeEnd: _isPlaybackLoading
                            ? null
                            : (val) {
                                final delta = val.round();
                                if (delta != 0) {
                                  _shiftAnchorMinutes(delta);
                                }
                              },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatOffsetClock(30),
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                ],
              ),
            ),
          ],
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
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brandBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: selected ? Colors.white : Colors.white60),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickMiniBtn({
    required String label,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: _isPlaybackLoading ? null : onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppTheme.brandBlue.withValues(alpha: 0.28) : const Color(0xFF162033),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: active ? AppTheme.brandBlue : const Color(0xFF283855),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : Colors.white70,
            fontSize: 10.5,
            fontWeight: FontWeight.bold,
          ),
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

    // Tính danh sách thành viên + số lượt của từng thành viên (theo bộ lọc thời gian hiện tại)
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
              'Lịch Sử Camera',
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
              tooltip: 'Làm mới',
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
                            'Xem theo thời gian',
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
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.people_alt_rounded, size: 15, color: Colors.white),
                          SizedBox(width: 5),
                          Text(
                            'Lịch sử thành viên',
                            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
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
                _buildTimeChip('Tất cả', 'ALL', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip('Hôm nay', 'TODAY', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip('7 ngày', '7D', isDark, cardBg, borderCol, subCol),
                const SizedBox(width: 8),
                _buildTimeChip('30 ngày', '30D', isDark, cardBg, borderCol, subCol),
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
                        : 'Chọn khoảng ngày',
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
                  label: 'Tất cả (${logsInTimeRange.length})',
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
                _buildKpi('Xem trực tiếp', liveViews, AppTheme.emeraldSuccess, Icons.videocam_rounded),
                Container(width: 1, height: 24, color: borderCol),
                _buildKpi('Xem lại SD', sdPlaybacks, AppTheme.brandBlue, Icons.history_toggle_off_rounded),
                Container(width: 1, height: 24, color: borderCol),
                _buildKpi('Chụp ảnh', snapshots, AppTheme.cyanAccent, Icons.camera_alt_rounded),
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
                          'Chưa có lượt xem nào trong khoảng thời gian đã chọn',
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
                            label: Text('Xóa bộ lọc', style: TextStyle(color: textCol)),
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

