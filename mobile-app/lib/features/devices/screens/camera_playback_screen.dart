import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/utils/app_toast.dart';
import '../widgets/camera_webrtc_player.dart';

class CameraPlaybackScreen extends StatefulWidget {
  final DeviceItem device;

  const CameraPlaybackScreen({super.key, required this.device});

  @override
  State<CameraPlaybackScreen> createState() => _CameraPlaybackScreenState();
}

class _CameraPlaybackScreenState extends State<CameraPlaybackScreen>
    with WidgetsBindingObserver {
  final IoTGatewayClient _gateway = IoTGatewayClient();

  late DateTime _selectedDate;
  late TimeOfDay _anchorTime;
  bool _isLoading = false;
  bool _isPlaybackActive = false;
  int _reloadNonce = 0;
  String? _errorMessage;
  int _selectedFileIdx = -1;
  List<Map<String, dynamic>> _segments = [];
  StreamSubscription<DeviceItem>? _deviceSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _anchorTime = TimeOfDay(hour: now.hour, minute: now.minute);

    _deviceSub = _gateway.onDeviceUpdated.listen((updated) {
      if (updated.hardwareId.toLowerCase() == widget.device.hardwareId.toLowerCase() &&
          mounted) {
        final rawFiles = updated.currentProperties['playback_files'];
        if (rawFiles is List && _segments.isEmpty) {
          setState(() {
            _segments = _parseSegments(rawFiles);
          });
        }
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestPlaybackWindow();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deviceSub?.cancel();
    if (_isPlaybackActive) {
      unawaited(_gateway.sendCommand(
        hardwareId: widget.device.hardwareId,
        action: "PLAYBACK_STOP",
      ));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      if (_isPlaybackActive) {
        unawaited(_gateway.sendCommand(
          hardwareId: widget.device.hardwareId,
          action: "PLAYBACK_STOP",
        ));
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_isPlaybackActive) {
        unawaited(_requestPlaybackWindow(silent: true));
      }
    }
  }

  String _formatDate(DateTime d) =>
      "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  String _formatTime(TimeOfDay t) =>
      "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";

  List<Map<String, dynamic>> _parseSegments(List rawList) {
    final out = <Map<String, dynamic>>[];
    for (int i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is String) {
        final clean = item.trim();
        // Format như "073000" hoặc "07:30" hoặc "/2026-12-02/073000.mjpeg"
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
    if (_isLoading) return;
    if (!widget.device.canViewCameraStream) {
      setState(() {
        _errorMessage = widget.device.scheduleBlockedReason;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final dateStr = _formatDate(_selectedDate);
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
        _isLoading = false;
        _errorMessage = res.message.isNotEmpty
            ? res.message
            : "Camera chưa phản hồi lệnh xem lại lịch sử (cmd 15).";
      });
      if (!silent) {
        AppToast.showError(_errorMessage!);
      }
      return;
    }

    final rawFiles = res.playbackData?['files'] ??
        widget.device.currentProperties['playback_files'];
    final parsed = rawFiles is List ? _parseSegments(rawFiles) : <Map<String, dynamic>>[];

    setState(() {
      _isLoading = false;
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

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
      await _requestPlaybackWindow();
    }
  }

  Future<void> _pickAnchorTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _anchorTime,
    );
    if (picked != null && mounted) {
      setState(() => _anchorTime = picked);
      await _requestPlaybackWindow();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0A0F1A) : const Color(0xFFF3F6FA);
    final cardBg = isDark ? const Color(0xFF131B2B) : Colors.white;
    final borderCol = isDark ? const Color(0xFF22304A) : AppTheme.lightBorder;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? const Color(0xFF94A3B8) : AppTheme.lightTextSecondary;

    final dateLabel =
        "${_selectedDate.day.toString().padLeft(2, '0')}/${_selectedDate.month.toString().padLeft(2, '0')}/${_selectedDate.year}";
    final anchorLabel = _formatTime(_anchorTime);

    return Scaffold(
      backgroundColor: bgCol,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF0E1525) : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: borderCol, width: 1.0)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new, color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Xem Lại Lịch Sử (Thẻ SD)",
              style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.bold),
            ),
            Text(
              widget.device.name,
              style: TextStyle(color: subCol, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: "Tải lại cửa sổ hiện tại",
            icon: Icon(Icons.refresh_rounded, color: textCol),
            onPressed: _isLoading ? null : () => _requestPlaybackWindow(),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // 1. Khung phát Video Playback (MediaMTX playback/<hwId>)
            Container(
              width: double.infinity,
              height: 230,
              color: Colors.black,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _isPlaybackActive
                        ? CameraWebRtcPlayer(
                            hardwareId: widget.device.hardwareId,
                            isActive: _isPlaybackActive,
                            isPlayback: true,
                            reloadNonce: _reloadNonce,
                          )
                        : Center(
                            child: _isLoading
                                ? const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CircularProgressIndicator(color: AppTheme.brandBlue),
                                      SizedBox(height: 10),
                                      Text(
                                        "Đang tải đoạn video từ thẻ SD...",
                                        style: TextStyle(color: Colors.white70, fontSize: 12),
                                      ),
                                    ],
                                  )
                                : Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Text(
                                      _errorMessage ?? "Chọn ngày & giờ bên dưới để xem lại video từ thẻ SD",
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                                    ),
                                  ),
                          ),
                  ),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        "SD PLAYBACK • $anchorLabel",
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (_isLoading && _isPlaybackActive)
                    const Positioned(
                      top: 10,
                      right: 10,
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),

            // 2. Bộ lọc Ngày & Mốc giờ tâm (±30 phút)
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: borderCol),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "BỘ LỌC THỜI GIAN (CỬA SỔ ±30 PHÚT)",
                            style: TextStyle(
                              color: subCol,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isLoading ? null : _pickDate,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textCol,
                                    side: BorderSide(color: borderCol),
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.brandBlue),
                                  label: Text(dateLabel, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isLoading ? null : _pickAnchorTime,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textCol,
                                    side: BorderSide(color: borderCol),
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.access_time_rounded, size: 17, color: AppTheme.amberWarning),
                                  label: Text(
                                    anchorLabel,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, fontFamily: "monospace"),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isLoading ? null : () => _shiftAnchorMinutes(-30),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textCol,
                                    side: BorderSide(color: borderCol),
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                  ),
                                  icon: const Icon(Icons.fast_rewind_rounded, size: 16),
                                  label: const Text("Lùi 30 phút", style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isLoading ? null : () => _shiftAnchorMinutes(30),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textCol,
                                    side: BorderSide(color: borderCol),
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                  ),
                                  icon: const Icon(Icons.fast_forward_rounded, size: 16),
                                  label: const Text("Tiến 30 phút", style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // 3. Danh sách các đoạn 5 phút trong cửa sổ ±30 phút trả về từ cmd 15
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: borderCol),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                "CÁC ĐOẠN VIDEO QUANH $anchorLabel",
                                style: TextStyle(
                                  color: subCol,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              Text(
                                "${_segments.length} đoạn",
                                style: const TextStyle(
                                  color: AppTheme.brandBlue,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_segments.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: Text(
                                  _isLoading
                                      ? "Đang lấy danh sách đoạn video từ thẻ SD..."
                                      : "Chưa có danh sách đoạn video trong khung giờ này.",
                                  style: TextStyle(color: subCol, fontSize: 12),
                                ),
                              ),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: List.generate(_segments.length, (idx) {
                                final seg = _segments[idx];
                                final isSel = idx == _selectedFileIdx;
                                final isLast = idx == _segments.length - 1;
                                return InkWell(
                                  onTap: _isLoading
                                      ? null
                                      : () async {
                                          final targetAnchor = seg['anchor'].toString();
                                          final parts = targetAnchor.split(':');
                                          if (parts.length == 2) {
                                            setState(() {
                                              _anchorTime = TimeOfDay(
                                                hour: int.tryParse(parts[0]) ?? _anchorTime.hour,
                                                minute: int.tryParse(parts[1]) ?? _anchorTime.minute,
                                              );
                                            });
                                          }
                                          await _requestPlaybackWindow();
                                          if (isLast && mounted) {
                                            AppToast.showInfo("Đang ở đoạn cuối cửa sổ — đã nạp thêm dữ liệu kế tiếp.");
                                          }
                                        },
                                  borderRadius: BorderRadius.circular(9),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: isSel
                                          ? AppTheme.brandBlue
                                          : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9)),
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(
                                        color: isSel ? AppTheme.brandBlue : borderCol,
                                      ),
                                    ),
                                    child: Text(
                                      seg['label'].toString(),
                                      style: TextStyle(
                                        color: isSel ? Colors.white : textCol,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: "monospace",
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

