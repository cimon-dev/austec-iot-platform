import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/austec_ui.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/gallery_saver_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/utils/app_toast.dart';
import '../../chat/models/conversation_item.dart';
import '../../chat/screens/chat_room_screen.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../widgets/camera_webrtc_player.dart';
import 'camera_landscape_fullscreen_viewer.dart';
import 'bms_landscape_screen.dart';
import 'device_history_screen.dart';
import 'device_settings_screen.dart';

class DeviceDetailScreen extends StatefulWidget {
  final DeviceItem device;

  final bool isAlreadyStreaming;

  const DeviceDetailScreen({super.key, required this.device, this.isAlreadyStreaming = false});

  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  final GlobalKey<CameraWebRtcPlayerState> _cameraPlayerKey = GlobalKey<CameraWebRtcPlayerState>();
  late DeviceItem _device;
  bool _isBusy = false;
  bool _isCapturingPhoto = false;
  bool _showShutterFlash = false;
  int _streamReloadNonce = 0;
  StreamSubscription<DeviceItem>? _deviceUpdateSub;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
    _deviceUpdateSub = _gateway.onDeviceUpdated.listen((updated) {
      if (updated.hardwareId.toLowerCase() == _device.hardwareId.toLowerCase() && mounted) {
        setState(() {
          _device = updated;
        });
      }
    });
    // CameraWebRtcPlayer tự động phát STREAM_START (kèm auto-retry nếu mạch chưa lên hình)
    // tránh gửi trùng 2 lệnh STREAM_START song song gây xung đột.
  }

  Future<void> _captureCameraScreenshot() async {
    if (_isCapturingPhoto) return;
    if (!_device.canViewCameraStream) {
      AppToast.showWarning(_device.scheduleBlockedReason);
      return;
    }

    setState(() => _isCapturingPhoto = true);
    try {
      final bytes = await _cameraPlayerKey.currentState?.captureFrameJpeg();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AppToast.showWarning(AppTheme.tr(
          "Luồng video chưa sẵn sàng. Vui lòng chờ camera hiển thị hình ảnh rồi chụp lại.",
          "Video stream is not ready yet. Please wait for the frame to appear.",
        ));
        return;
      }

      // Hiệu ứng chớp màn trập ngắn để phản hồi trực quan
      setState(() => _showShutterFlash = true);
      Future.delayed(const Duration(milliseconds: 160), () {
        if (mounted) setState(() => _showShutterFlash = false);
      });

      final now = DateTime.now();
      final ts = "${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}";
      final safeHw = _device.hardwareId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final fileName = "Austec_${safeHw}_$ts.jpg";

      final saveRes = await GallerySaverService.saveJpeg(
        bytes,
        fileName: fileName,
        album: 'Austec',
      );
      if (!mounted) return;

      if (saveRes.success) {
        AppToast.showSuccess(AppTheme.tr(
          "Đã lưu ảnh chụp vào kho ảnh thiết bị (${saveRes.savedPath ?? 'Pictures/Austec'})",
          "Snapshot saved to photo library (${saveRes.savedPath ?? 'Austec'})",
        ));
        // Ghi nhật ký chụp ảnh lên Backend (không ảnh hưởng luồng phát hiện tại)
        unawaited(
          _gateway.sendCommand(
            hardwareId: _device.hardwareId,
            action: "TAKE_SNAPSHOT",
            parameters: {'clientCaptured': true, 'fileName': fileName},
          ),
        );
      } else {
        AppToast.showError(AppTheme.tr(
          "Không thể lưu ảnh vào kho ảnh: ${saveRes.error ?? 'Lỗi hệ thống'}",
          "Failed to save image to gallery: ${saveRes.error ?? 'System error'}",
        ));
      }
    } finally {
      if (mounted) setState(() => _isCapturingPhoto = false);
    }
  }

  @override
  void dispose() {
    _deviceUpdateSub?.cancel();
    if (!widget.isAlreadyStreaming && _device.category == DeviceCategory.camera) {
      // Dừng stream nếu màn hình này tự phát stream
      _gateway.sendCommand(hardwareId: _device.hardwareId, action: "STREAM_STOP");
    }
    super.dispose();
  }

  Future<void> _triggerAction(String action, [Map<String, dynamic>? params]) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final res = await _gateway.sendCommand(
      hardwareId: _device.hardwareId,
      action: action,
      parameters: params,
    );
    if (mounted) {
      setState(() {
        _isBusy = false;
        if (res.success) {
          _device = _gateway.findByHardwareId(_device.hardwareId) ?? _device;
        }
      });
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? AppTheme.dynamicSurfaceRaised : AppTheme.roseDanger,
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _openCameraFullscreen() async {
    final switchedDev = await Navigator.of(context).push<DeviceItem>(
      MaterialPageRoute(
        builder: (ctx) => CameraLandscapeFullscreenViewer(
          initialDevice: _device,
          gateway: _gateway,
        ),
      ),
    );
    if (switchedDev != null && switchedDev.hardwareId != _device.hardwareId && mounted) {
      setState(() {
        _device = switchedDev;
        _streamReloadNonce++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bg = AppTheme.dynamicBackground;
    final textCol = AppTheme.dynamicTextPrimary;

    return Scaffold(
      backgroundColor: bg,
      extendBodyBehindAppBar: isDark,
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
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: DeviceDetailAppBarTitle(
          name: _device.name,
          isOnline: _device.isOnline,
        ),
        centerTitle: false,
        actions: [
          if (_device.canViewHistory)
            IconButton(
              icon: Icon(Icons.history_rounded, color: textCol, size: 20),
              tooltip: AppTheme.tr("Xem lịch sử", "History"),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (context) => DeviceHistoryScreen(device: _device)),
                );
              },
            ),
          IconButton(
            icon: const Icon(Icons.support_agent_rounded, color: AppTheme.cyanAccent, size: 20),
            tooltip: AppTheme.tr("Hỗ trợ CSKH", "Support"),
            onPressed: () {
              final chatDev = ChatDeviceItem(
                isOwned: true,
                hardwareId: widget.device.hardwareId,
                deviceName: widget.device.name,
                modelName: widget.device.modelName,
                categoryTag: widget.device.badgeText.isNotEmpty ? widget.device.badgeText : "AUSTEC",
              );
              final cskhConv = ConversationItem(
                id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
                type: 'CSKH',
                title: 'Hỗ trợ kỹ thuật Austec',
                avatarUrl: '',
                lastMessage: 'Kỹ thuật viên Austec sẵn sàng hỗ trợ.',
              );
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ChatRoomScreen(
                    conversation: cskhConv,
                    initialDevice: chatDev,
                    initialPrompt: "Tôi cần hỗ trợ kỹ thuật về thiết bị ${widget.device.name} (${widget.device.hardwareId}).",
                  ),
                ),
              );
            },
          ),
          if (_device.canConfig)
            IconButton(
              icon: Icon(Icons.settings_outlined, color: textCol, size: 20),
              tooltip: AppTheme.tr("Cài đặt thiết bị", "Device settings"),
              onPressed: () async {
                final deleted = await Navigator.of(context).push(
                  MaterialPageRoute(builder: (context) => DeviceSettingsScreen(device: _device)),
                );
                if (deleted == true && mounted) {
                  Navigator.of(context).pop(true);
                }
              },
            ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Background đặc trưng AUSTEC
            Positioned.fill(
              child: Image.asset(
                'assets/austec_banner_new.png',
                fit: BoxFit.cover,
                alignment: Alignment.center,
                errorBuilder: (_, __, ___) => Container(color: bg),
              ),
            ),
            Positioned.fill(
              child: Container(
                color: Colors.black.withValues(alpha: isDark ? 0.74 : 0.58),
              ),
            ),
            SafeArea(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Logo & Slogan AUSTEC 2026
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 10),
                        child: Image.asset(
                          'assets/austec_logo_2026.png',
                          height: 44,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    _buildWarrantyAndStatusCard(),
                    const SizedBox(height: 12),
                    if (_device.canPerformControl) ...[
                      if (_device.category == DeviceCategory.rollerDoor)
                        _buildRollerDoorDetailedControls()
                      else if (_device.category == DeviceCategory.lightSwitch)
                        _buildLightSwitchDetailedControls()
                      else if (_device.category == DeviceCategory.camera)
                        _buildCameraDetailedControls()
                      else if (_device.category == DeviceCategory.environment)
                        _buildSensorDetailedControls()
                      else if (_device.category == DeviceCategory.energyManage)
                        _buildUpsDetailedControls()
                      else
                        _buildLockDetailedControls(),
                    ] else ...[
                      _buildRestrictedPermissionBanner(),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRestrictedPermissionBanner() {
    final isScheduleLimit = !_device.isWithinAllowedSchedule;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: (isScheduleLimit ? AppTheme.amberWarning : const Color(0xFFEF4444)).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (isScheduleLimit ? AppTheme.amberWarning : const Color(0xFFEF4444)).withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (isScheduleLimit ? AppTheme.amberWarning : const Color(0xFFEF4444)).withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isScheduleLimit ? Icons.schedule_rounded : Icons.lock_outline_rounded,
              color: isScheduleLimit ? AppTheme.amberWarning : const Color(0xFFEF4444),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isScheduleLimit
                      ? AppTheme.tr("Ngoài khung giờ được phép điều khiển", "Outside allowed control hours")
                      : AppTheme.tr("Quyền điều khiển đã bị tạm khóa", "Control permission paused"),
                  style: TextStyle(
                    color: isScheduleLimit ? AppTheme.amberWarning : const Color(0xFFEF4444),
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isScheduleLimit
                      ? AppTheme.tr(
                          "Chủ nhà chỉ cho phép điều khiển trong khung giờ ${_device.accessStartTime} - ${_device.accessEndTime}.",
                          "The owner allows control only between ${_device.accessStartTime} and ${_device.accessEndTime}.",
                        )
                      : AppTheme.tr(
                          "Tài khoản của bạn là thành viên phụ và chưa được chủ nhà cấp quyền điều khiển thiết bị này.",
                          "Your member account has not been granted control access for this device.",
                        ),
                  style: TextStyle(
                    color: AppTheme.dynamicTextSecondary,
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 1. Thẻ thông tin bảo hành & model (gọn gàng như màn hình Cửa, không lặp dòng Trực tuyến đã có ở AppBar)
  Widget _buildWarrantyAndStatusCard() {
    final textPrimary = AppTheme.dynamicTextPrimary;
    final textSecondary = AppTheme.dynamicTextSecondary;
    final raised = AppTheme.dynamicSurfaceRaised;
    final hairline = AppTheme.dynamicHairline;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
      decoration: AppTheme.glassBox(radius: AppRadius.card),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _device.modelName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "${_device.hardwareId} · ${AppTheme.tr("BH", "Warranty")}: ${_device.warrantyUntil.length >= 10 ? _device.warrantyUntil.substring(0, 10) : _device.warrantyUntil}",
                      style: AppTheme.tabular(
                        TextStyle(color: textSecondary, fontSize: 11, fontFamily: "monospace"),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                decoration: BoxDecoration(
                  color: raised,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: hairline),
                ),
                child: Text(
                  _device.roomName.isNotEmpty ? _device.roomName : _device.warrantyCode,
                  style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          if (!_device.isOnline) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppTheme.amberWarning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.inner),
                border: Border.all(color: AppTheme.amberWarning.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.bluetooth_audio_rounded, color: AppTheme.amberWarning, size: 15),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      AppTheme.tr(
                        "Ngoại tuyến Wi-Fi · Điều khiển trực tiếp qua Bluetooth tầm gần",
                        "Wi-Fi Offline · Direct Bluetooth control available",
                      ),
                      style: const TextStyle(color: AppTheme.amberWarning, fontSize: 11.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // 2. Chi Tiết Cửa Cuốn
  Widget _buildRollerDoorDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    final cardBg = isDark ? const Color(0xFF141924) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "ĐIỀU KHIỂN HÀNH TRÌNH CỬA CUỐN",
          style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder, width: 1.2),
          ),
          child: Column(
            children: [
              // Thanh hiển thị trực quan % mở cửa
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "Trạng thái: ${_device.stateSummary}",
                    style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    "${_device.positionPercent}%",
                    style: TextStyle(color: textCol, fontSize: 24, fontWeight: FontWeight.bold, fontFamily: "monospace"),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Thanh Slider trực quan
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: isDark ? Colors.white : AppTheme.brandBlue,
                  inactiveTrackColor: cardBorder,
                  thumbColor: isDark ? Colors.white : AppTheme.brandBlue,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
                  overlayColor: AppTheme.brandBlue.withValues(alpha: 0.1),
                ),
                child: Slider(
                  value: _device.positionPercent.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  label: "${_device.positionPercent}%",
                  onChanged: (val) {
                    setState(() => _device.positionPercent = val.toInt());
                  },
                  onChangeEnd: (val) {
                    _triggerAction("SET_POSITION", {"position": val.toInt()});
                  },
                ),
              ),

              const SizedBox(height: 16),

              // Cụm 3 nút chính Mở (Xanh lá) - Dừng (Vàng) - Đóng (Xanh lam)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildPrimaryActionButton(
                    label: "MỞ CỬA",
                    icon: Icons.arrow_upward_rounded,
                    color: const Color(0xFF10B981),
                    onTap: () => _triggerAction("OPEN_DOOR"),
                  ),
                  _buildPrimaryActionButton(
                    label: "DỪNG LẠI",
                    icon: Icons.stop_rounded,
                    color: const Color(0xFFF59E0B),
                    onTap: () => _triggerAction("STOP_DOOR"),
                  ),
                  _buildPrimaryActionButton(
                    label: "ĐÓNG CỬA",
                    icon: Icons.arrow_downward_rounded,
                    color: const Color(0xFF3B82F6),
                    onTap: () => _triggerAction("CLOSE_DOOR"),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              Divider(color: cardBorder, height: 1),
              const SizedBox(height: 16),

              // Các nút vị trí nhanh
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildQuickPresetButton("Mở hé 20%", 20),
                  _buildQuickPresetButton("Mở 50%", 50),
                  _buildQuickPresetButton("Mở hé 75%", 75),
                  _buildQuickPresetButton("Đóng 0%", 0),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),
        Text(
          "CÀI ĐẶT AN TOÀN & TAY ĐIỀU KHIỂN RF",
          style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder, width: 1.2),
          ),
          child: Column(
            children: [
              // Khóa an toàn trẻ em
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("Khóa An Toàn Trẻ Em", style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600)),
                      const Text("Vô hiệu hóa toàn bộ remote RF chống bấm nhầm", style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                    ],
                  ),
                  Switch(
                    value: _device.isChildLockActive,
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppTheme.crimsonDanger,
                    onChanged: (val) => _triggerAction("TOGGLE_CHILD_LOCK"),
                  ),
                ],
              ),
              Divider(color: cardBorder, height: 20),

              // Quản lý Remote RF
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Remote RF Đã Gán: ${_device.rfRemoteCount} tay cầm",
                        style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const Text("Thêm hoặc xóa tay cầm điều khiển", style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                    ],
                  ),
                  Row(
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.cyanAccent,
                          side: const BorderSide(color: AppTheme.cyanAccent),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => _triggerAction("RF_PAIR_NEW"),
                        child: const Text("Học Lệnh", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.roseDanger,
                          side: const BorderSide(color: AppTheme.roseDanger),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => _triggerAction("RF_CLEAR_ALL"),
                        child: const Text("Xóa Hết", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),
        Text(
          "Thông số hoạt động",
          style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder, width: 1.2),
          ),
          child: Column(
            children: [
              _buildTelemetryRow("Điện áp nguồn bo mạch", "${_device.acVoltage.toStringAsFixed(1)} VAC (Ổn định)", Icons.bolt),
              _buildTelemetryRow("Dòng tải động cơ kéo", "${_device.motorCurrentA.toStringAsFixed(2)} A (Bình thường)", Icons.speed),
              _buildTelemetryRow("Cường độ sóng WiFi RSSI", "-56 dBm (Rất tốt)", Icons.wifi),
              _buildTelemetryRow("Cảm biến chống xô kẹt", "Trạng thái sẵn sàng (HIGH)", Icons.security),
            ],
          ),
        ),
      ],
    );
  }

  // 3. Chi Tiết Ổ Cắm Thông Minh & Chiếu Sáng (Mặt ổ cắm điện thực tế + Công tắc gạt cơ học ON/OFF)
  Widget _buildLightSwitchDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    final isOn = _device.isRelayOn;
    // Trạng thái ON - Công tắc màu xanh lá. Trạng thái OFF - Công tắc màu đỏ.
    const onColor = Color(0xFF10B981); // ON: Xanh lá (Đang cấp điện)
    const offColor = Color(0xFFEF4444); // OFF: Đỏ (Đã ngắt điện)
    final switchColor = isOn ? onColor : offColor;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141924) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder,
          width: 1.2,
        ),
      ),
      child: Column(
        children: [
          // MẶT Ổ CẮM ĐIỆN VỚI CÔNG TẮC GẠT BÊN CẠNH
          GestureDetector(
            onTap: () => _triggerAction(isOn ? "TURN_OFF" : "TURN_ON"),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              width: double.infinity,
              height: 180,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? const [Color(0xFF1E2536), Color(0xFF111520)]
                      : const [Color(0xFFFFFFFF), Color(0xFFF1F5F9)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? const Color(0xFF2C394F) : const Color(0xFFCBD5E1),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.08),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  // 4 Ốc vít bo góc
                  Positioned(top: 2, left: 2, child: _buildPlateScrew()),
                  Positioned(top: 2, right: 2, child: _buildPlateScrew()),
                  Positioned(bottom: 2, left: 2, child: _buildPlateScrew()),
                  Positioned(bottom: 2, right: 2, child: _buildPlateScrew()),

                  // Bên trái: Lỗ cắm điện; Bên phải: Công tắc gạt
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        // BÊN TRÁI: HÌNH DÁNG Ổ CẮM 3 CHẤU TIÊU CHUẨN (Bật -> sáng viền xanh lá, Tắt -> không màu như hiện tại)
                        Expanded(
                          flex: 5,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F131D) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isOn
                                    ? onColor.withValues(alpha: 0.85)
                                    : (isDark ? const Color(0xFF253043) : const Color(0xFFE2E8F0)),
                                width: isOn ? 1.8 : 1.2,
                              ),
                              boxShadow: isOn
                                  ? [
                                      BoxShadow(
                                        color: onColor.withValues(alpha: isDark ? 0.30 : 0.22),
                                        blurRadius: 12,
                                        spreadRadius: 0.5,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  "AUSTEC POWER",
                                  style: TextStyle(
                                    color: isOn ? onColor : const Color(0xFF6B7280),
                                    fontSize: 8,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                // Lỗ cắm tròn trung tâm (Bật -> viền sáng xanh lá, Tắt -> không màu)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 240),
                                  width: 68,
                                  height: 68,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: isDark ? const Color(0xFF0A0D14) : const Color(0xFFE2E8F0),
                                    border: Border.all(
                                      color: isOn
                                          ? onColor.withValues(alpha: 0.85)
                                          : (isDark ? const Color(0xFF1F2937) : const Color(0xFFCBD5E1)),
                                      width: 2,
                                    ),
                                    boxShadow: isOn
                                        ? [
                                            BoxShadow(
                                              color: onColor.withValues(alpha: 0.35),
                                              blurRadius: 10,
                                              spreadRadius: 0.5,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      // Chấu tiếp địa phía trên
                                      Positioned(
                                        top: 9,
                                        child: Container(
                                          width: 7,
                                          height: 9,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF4B5563),
                                            borderRadius: BorderRadius.circular(2),
                                          ),
                                        ),
                                      ),
                                      // 2 lỗ cắm chính tròn
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Container(
                                            width: 11,
                                            height: 11,
                                            decoration: const BoxDecoration(
                                              color: Colors.black,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 20),
                                          Container(
                                            width: 11,
                                            height: 11,
                                            decoration: const BoxDecoration(
                                              color: Colors.black,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ],
                                      ),
                                      // Chấu tiếp địa phía dưới
                                      Positioned(
                                        bottom: 9,
                                        child: Container(
                                          width: 7,
                                          height: 9,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF4B5563),
                                            borderRadius: BorderRadius.circular(2),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  "16A • 250V~",
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 7.5, fontFamily: "monospace"),
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(width: 14),

                        // BÊN PHẢI: CÔNG TẮC GẠT (giữ viền trung tính, chỉ nấc ON/OFF đổi màu)
                        Expanded(
                          flex: 4,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F131D) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isDark ? const Color(0xFF253043) : const Color(0xFFE2E8F0),
                                width: 1.2,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                // Thân công tắc gạt 2 nấc
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 240),
                                  width: 58,
                                  height: 84,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF161B26) : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF2B364A) : const Color(0xFFCBD5E1),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      // Nấc ON (nằm phía trên)
                                      Expanded(
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 200),
                                          decoration: BoxDecoration(
                                            color: isOn
                                                ? onColor
                                                : (isDark ? const Color(0xFF1E2638) : const Color(0xFFF1F5F9)),
                                            borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                                            border: Border(
                                              bottom: BorderSide(
                                                color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
                                              ),
                                            ),
                                          ),
                                          child: Center(
                                            child: Text(
                                              "ON",
                                              style: TextStyle(
                                                color: isOn ? Colors.white : const Color(0xFF64748B),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w900,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Nấc OFF (nằm phía dưới)
                                      Expanded(
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 200),
                                          decoration: BoxDecoration(
                                            color: !isOn
                                                ? offColor
                                                : (isDark ? const Color(0xFF1E2638) : const Color(0xFFF1F5F9)),
                                            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
                                          ),
                                          child: Center(
                                            child: Text(
                                              "OFF",
                                              style: TextStyle(
                                                color: !isOn ? Colors.white : const Color(0xFF64748B),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w900,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                // Đèn LED trạng thái
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: switchColor,
                                    boxShadow: [
                                      BoxShadow(
                                        color: switchColor,
                                        blurRadius: 6,
                                        spreadRadius: 1,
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
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // DÒNG TRẠNG THÁI & HƯỚNG DẪN
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: switchColor),
              ),
              const SizedBox(width: 8),
              Text(
                isOn
                    ? AppTheme.tr("ĐANG CẤP NGUỒN ĐIỆN (BẬT)", "POWER SUPPLY ACTIVE (ON)")
                    : AppTheme.tr("ĐÃ NGẮT NGUỒN ĐIỆN AN TOÀN (TẮT)", "POWER SAFELY OFF"),
                style: TextStyle(
                  color: switchColor,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            AppTheme.tr(
              "Chạm vào công tắc gạt để Bật / Tắt nguồn điện",
              "Tap the rocker switch to toggle power ON / OFF",
            ),
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildPlateScrew() {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF2C384F),
        border: Border.all(color: const Color(0xFF4B5563), width: 0.8),
      ),
      child: Center(
        child: Container(
          width: 3.5,
          height: 1,
          color: const Color(0xFF9CA3AF),
        ),
      ),
    );
  }

  // 4. Chi Tiết Camera (Tối Giản, Không Viền Mờ, Không Endpoint Kỹ Thuật Rối Mắt)
  Widget _buildCameraDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    final cardBg = isDark ? const Color(0xFF141924) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;
    final textCol = AppTheme.dynamicTextPrimary;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: !_device.canViewCameraStream
                ? Container(
                    height: 200,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF131722) : AppTheme.lightSurfaceRaised,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.amberWarning.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.amberWarning.withValues(alpha: 0.15),
                          ),
                          child: const Icon(
                            Icons.lock_clock_rounded,
                            color: AppTheme.amberWarning,
                            size: 36,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          AppTheme.tr(
                            "NGOÀI KHUNG GIỜ ĐƯỢC PHÉP XEM",
                            "OUTSIDE ALLOWED VIEWING HOURS",
                          ),
                          style: const TextStyle(
                            color: AppTheme.amberWarning,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _device.scheduleBlockedReason,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: textCol,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppTheme.tr(
                            "Khung giờ cho phép: ${_device.accessStartTime} - ${_device.accessEndTime} (theo phân quyền của chủ nhà)",
                            "Allowed hours: ${_device.accessStartTime} - ${_device.accessEndTime} (set by owner)",
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  )
                : Container(
                    height: 200,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: Colors.black,
                      border: Border.all(color: cardBorder),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CameraWebRtcPlayer(
                            key: _cameraPlayerKey,
                            hardwareId: _device.hardwareId,
                            isActive: true,
                            reloadNonce: _streamReloadNonce,
                          ),
                        ),
                        if (_showShutterFlash)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Container(color: Colors.white.withValues(alpha: 0.72)),
                            ),
                          ),
                        Positioned(
                          top: 10,
                          left: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: const Color(0xFFEF4444), borderRadius: BorderRadius.circular(6)),
                            child: const Text("LIVE", style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                          ),
                        ),
                        Positioned(
                          top: 10,
                          right: 10,
                          child: InkWell(
                            onTap: _openCameraFullscreen,
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.75),
                                shape: BoxShape.circle,
                                border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.7)),
                              ),
                              child: const Icon(Icons.fullscreen_rounded, color: AppTheme.cyanAccent, size: 20),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.brandBlue,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppTheme.brandBlue.withValues(alpha: 0.55),
                disabledForegroundColor: Colors.white70,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                elevation: 0,
              ),
              onPressed: _isCapturingPhoto ? null : _captureCameraScreenshot,
              icon: _isCapturingPhoto
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : const Icon(Icons.camera_alt_rounded, size: 20),
              label: Text(
                _isCapturingPhoto
                    ? AppTheme.tr("Đang chụp & lưu vào kho ảnh...", "Capturing & saving to gallery...")
                    : AppTheme.tr("Chụp màn hình", "Take Snapshot"),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildCameraFlashQuickBar(isDark, cardBorder, textCol),
        ],
      ),
    );
  }

  Widget _buildCameraFlashQuickBar(bool isDark, Color cardBorder, Color textCol) {
    final props = _device.currentProperties;
    final String flashMode = (props['flash_mode'] ?? 'AUTO').toString().toUpperCase();
    final bool schedEnabled = props['flash_schedule_enabled'] != false;
    String scheduleSummary = "18:00 – 06:00 hàng ngày";
    if (props['flash_schedules'] is List && (props['flash_schedules'] as List).isNotEmpty) {
      final activeList = (props['flash_schedules'] as List)
          .whereType<Map>()
          .where((e) => e['enabled'] != false)
          .toList();
      if (activeList.isNotEmpty) {
        final first = activeList.first;
        final st = (first['startTime'] ?? '18:00').toString();
        final et = (first['endTime'] ?? '06:00').toString();
        final extra = activeList.length > 1 ? " (+${activeList.length - 1})" : "";
        scheduleSummary = "$st – $et$extra";
      } else {
        scheduleSummary = "Đang tắt lịch";
      }
    } else if (props['flash_start_time'] != null && props['flash_end_time'] != null) {
      scheduleSummary = "${props['flash_start_time']} – ${props['flash_end_time']}";
    }

    final bool isFlashCurrentlyOn = props['flash_led'] == 1 || flashMode == 'ON';
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;

    Future<void> setFlashMode(String nextMode) async {
      setState(() {
        _device.currentProperties['flash_mode'] = nextMode;
        if (nextMode == 'ON') _device.currentProperties['flash_led'] = 1;
        if (nextMode == 'OFF') _device.currentProperties['flash_led'] = 0;
      });
      await _gateway.updateDeviceProperties(_device.hardwareId, {'flash_mode': nextMode});
      if (_device.canViewCameraStream) {
        await _gateway.sendCommand(
          hardwareId: _device.hardwareId,
          action: "STREAM_START",
          parameters: {
            'forceUpdateFlash': true,
            'forceDispatch': true,
            if (nextMode == 'ON') 'flash_led': 1,
            if (nextMode == 'OFF') 'flash_led': 0,
          },
        );
      }
    }

    Widget modeChip(String key, String label) {
      final sel = flashMode == key || (key == 'AUTO' && flashMode != 'ON' && flashMode != 'OFF');
      return InkWell(
        onTap: _device.canConfig ? () => setFlashMode(key) : null,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: sel
                ? AppTheme.amberWarning
                : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9)),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: sel ? AppTheme.amberWarning : cardBorder,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: sel ? Colors.black : textCol,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0E1420) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                isFlashCurrentlyOn ? Icons.highlight_rounded : Icons.flashlight_off_rounded,
                color: isFlashCurrentlyOn ? AppTheme.amberWarning : subCol,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppTheme.tr("Đèn Flash chiếu sáng khi xem", "Flash LED When Viewing"),
                      style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      flashMode == 'ON'
                          ? AppTheme.tr("Luôn bật khi mở xem", "Always ON while viewing")
                          : flashMode == 'OFF'
                              ? AppTheme.tr("Luôn tắt khi mở xem", "Always OFF while viewing")
                              : (schedEnabled
                                  ? "${AppTheme.tr("Tự động mở", "Auto-on")}: $scheduleSummary"
                                  : AppTheme.tr("Đã tắt lịch tự động", "Auto schedule disabled")),
                      style: TextStyle(color: subCol, fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (_device.canConfig)
                IconButton(
                  tooltip: AppTheme.tr("Quản lý khung giờ bật đèn", "Manage flash schedule"),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.edit_calendar_rounded, color: AppTheme.brandBlue, size: 19),
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => DeviceSettingsScreen(device: _device),
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          if (_device.canConfig) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                modeChip('AUTO', AppTheme.tr('Hẹn giờ', 'Scheduled')),
                const SizedBox(width: 6),
                modeChip('ON', AppTheme.tr('Luôn bật', 'Always On')),
                const SizedBox(width: 6),
                modeChip('OFF', AppTheme.tr('Luôn tắt', 'Always Off')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // 5. Chi Tiết Cảm Biến
  Widget _buildSensorDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141924) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, width: 1.2),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildSensorBigMetric(AppTheme.tr("Nhiệt Độ", "Temp"), "${_device.temperature.toStringAsFixed(1)}°C", Icons.thermostat, AppTheme.amberWarning),
              _buildSensorBigMetric(AppTheme.tr("Độ Ẩm", "Humidity"), "${_device.humidity.toStringAsFixed(0)}%", Icons.water_drop, AppTheme.cyanAccent),
              _buildSensorBigMetric(AppTheme.tr("Không Khí", "Air"), "AQI ${_device.airQualityAqi}", Icons.air, AppTheme.emeraldSuccess),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            AppTheme.tr(
              "Mức pin trạm cảm biến: ${_device.batteryPercent}% • Tự động kích hoạt thông gió khi nồm ẩm",
              "Sensor battery: ${_device.batteryPercent}% • Auto ventilation enabled",
            ),
            style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 11),
          ),
        ],
      ),
    );
  }

  // 6. Chi Tiết Lưu Điện UPS & Pin Lưu Trữ BMS
  Widget _buildUpsDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    final bool isBms = _device.hardwareId.toUpperCase().contains('BMS') || _device.modelCode.contains('BMS');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141924) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isBms) ...[
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (ctx) => BmsLandscapeScreen(device: _device),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1E3A8A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.crop_landscape_rounded, size: 20),
              label: const Text(
                "MỞ BẢNG ĐIỀU KHIỂN 16 CELL BMS (MÀN HÌNH NGANG)",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              "Cấu hình nhanh hệ pin",
              style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 12, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _triggerAction("SET_LFP"),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.cyanAccent,
                      side: const BorderSide(color: AppTheme.cyanAccent),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    child: const Text("Hệ LFP (3.65V)", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _triggerAction("SET_LIION"),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.amberWarning,
                      side: const BorderSide(color: AppTheme.amberWarning),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    child: const Text("Li-ion (4.20V)", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _triggerAction("CLEAR_LOG"),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    child: const Text("Xóa Lỗi", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Xả Pin Bảo Dưỡng Tự Động", style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold)),
                    Text(_device.isDischarging ? "Đang chạy chu trình xả ắc quy" : "Đang duy trì điện lưới 220V", style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 11)),
                  ],
                ),
                Switch(
                  value: _device.isDischarging,
                  activeThumbColor: AppTheme.emeraldSuccess,
                  onChanged: (val) => _triggerAction("TOGGLE_DISCHARGE"),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          _buildTelemetryRow("Điện áp bộ pin", "${_device.batteryVoltage.toStringAsFixed(1)} VDC", Icons.battery_charging_full),
          _buildTelemetryRow("Mức dung lượng lưu trữ", "${_device.batteryPercent}%", Icons.bolt),
          _buildTelemetryRow("Công suất hiện tại", "${_device.currentPowerKw.toStringAsFixed(2)} kW", Icons.power),
        ],
      ),
    );
  }

  // 7. Chi Tiết Khóa Masaru
  Widget _buildLockDetailedControls() {
    final isDark = AppTheme.isDarkMode;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141924) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, width: 1.2),
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => _triggerAction("TOGGLE_LOCK"),
            child: Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark ? const Color(0xFF27272A) : AppTheme.lightSurfaceRaised,
                border: Border.all(color: isDark ? const Color(0xFF3F3F46) : AppTheme.lightBorder, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: Icon(_device.isLocked ? Icons.lock_rounded : Icons.lock_open_rounded, color: AppTheme.dynamicTextPrimary, size: 38),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _device.isLocked
                ? AppTheme.tr("CỬA ĐANG KHÓA AN TOÀN", "DOOR SAFETY LOCKED")
                : AppTheme.tr("CỬA ĐANG MỞ KHÓA", "DOOR UNLOCKED"),
            style: TextStyle(
              color: _device.isLocked ? const Color(0xFFEF4444) : const Color(0xFF10B981),
              fontSize: 13,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          Text("${AppTheme.tr("Nhật ký", "Last event")}: ${_device.lastUnlockUser}", style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _buildQuickPresetButton(String label, int targetPos) {
    final isDark = AppTheme.isDarkMode;
    final isCurrent = _device.positionPercent == targetPos;
    return GestureDetector(
      onTap: () => _triggerAction("SET_POSITION", {"position": targetPos}),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isCurrent
              ? AppTheme.brandBlue
              : (isDark ? const Color(0xFF1E2024) : AppTheme.lightSurfaceRaised),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isCurrent ? AppTheme.brandBlue : AppTheme.dynamicCardBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isCurrent ? Colors.white : AppTheme.dynamicTextSecondary,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryActionButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    Color color = AppTheme.brandBlue,
  }) {
    return GestureDetector(
      onTap: _isBusy ? null : onTap,
      child: Container(
        width: 95,
        height: 75,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.45), width: 1.2),
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: 0.15), blurRadius: 6, offset: const Offset(0, 2)),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryRow(String title, String val, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, color: AppTheme.dynamicTextSecondary, size: 16),
              const SizedBox(width: 8),
              Text(title, style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 11)),
            ],
          ),
          Text(
            val,
            style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 11, fontWeight: FontWeight.bold, fontFamily: "monospace"),
          ),
        ],
      ),
    );
  }

  Widget _buildSensorBigMetric(String title, String val, IconData icon, Color color) {
    return Column(
      children: [
        Icon(icon, color: color, size: 26),
        const SizedBox(height: 6),
        Text(val, style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
        Text(title, style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 10)),
      ],
    );
  }
}
