import 'package:flutter/material.dart';
import 'dart:async';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/austec_ui.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../chat/screens/chat_room_screen.dart';
import '../../chat/models/conversation_item.dart';
import '../../provisioning/screens/provisioning_screen.dart';
import 'device_history_screen.dart';
import 'device_settings_screen.dart';
import 'camera_landscape_fullscreen_viewer.dart';
import '../widgets/camera_webrtc_player.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../../../core/utils/app_toast.dart';

class RollerDoorControlScreen extends StatefulWidget {
  final DeviceItem device;

  const RollerDoorControlScreen({super.key, required this.device});

  @override
  State<RollerDoorControlScreen> createState() => _RollerDoorControlScreenState();
}

class _RollerDoorControlScreenState extends State<RollerDoorControlScreen> with TickerProviderStateMixin {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  late DeviceItem _device;

  // Trạng thái vận hành thực tế
  Timer? _travelTimer;
  double _currentPercent = 0.0;
  bool _isOpening = false;
  bool _isClosing = false;

  // Quản lý Camera giám sát liên kết với cửa cuốn
  String? _linkedCameraHwId;

  late AnimationController _pulseController;

  StreamSubscription<DeviceItem>? _deviceUpdateSub;

  @override
  void initState() {
    super.initState();
    _device = _gateway.findByHardwareId(widget.device.hardwareId) ?? widget.device;
    _currentPercent = _device.exactPositionPercent;
    _isOpening = _device.isMoving && _device.movingDirection == 'up';
    _isClosing = _device.isMoving && _device.movingDirection == 'down';

    _deviceUpdateSub = _gateway.onDeviceUpdated.listen((updatedDev) {
      if (updatedDev.hardwareId.toLowerCase() == _device.hardwareId.toLowerCase() && mounted) {
        setState(() {
          _device = updatedDev;
          _currentPercent = updatedDev.exactPositionPercent;
          _isOpening = updatedDev.isMoving && updatedDev.movingDirection == 'up';
          _isClosing = updatedDev.isMoving && updatedDev.movingDirection == 'down';
        });
      }
    });

    _linkedCameraHwId = _device.currentProperties['linked_camera_id']?.toString();
    // CameraWebRtcPlayer tự động phát STREAM_START (kèm forceDispatch & auto-retry nếu mạch chưa lên hình)
    // tránh gửi 2 lệnh STREAM_START trùng nhau cùng lúc.

    _pulseController = AnimationController(
      vsync: this,
      duration: AppMotion.normal,
    );
  }

  @override
  void dispose() {
    _deviceUpdateSub?.cancel();
    _travelTimer?.cancel();
    _pulseController.dispose();

    if (_linkedCameraHwId != null && _linkedCameraHwId!.isNotEmpty) {
      _gateway.sendCommand(hardwareId: _linkedCameraHwId!, action: "STREAM_STOP");
    }

    super.dispose();
  }

  // 1. MỞ CỬA DẦN DẦN (Đồng bộ ngầm toàn hệ thống)
  void _startOpenDoor() async {
    if (!_device.canPerformControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(!_device.canControl
              ? "Tài khoản của bạn đã bị chủ nhà giới hạn quyền điều khiển"
              : "Hiện ngoài khung giờ cho phép điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})"),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_device.isChildLockActive) {
      _showLockedWarning();
      return;
    }

    // Nếu cửa đang đóng hoặc đang chạy mở thêm (+25/50/75%), chốt ngay % hiện tại & hủy mức mở thêm để mở liên tục lên 100%
    if (_isClosing || _device.activeIncrementalOpenPercent != null) {
      _currentPercent = _gateway.freezeDoorMotionAtCurrentPosition(_device.hardwareId);
    }

    setState(() {
      _isOpening = true;
      _isClosing = false;
      _device.activeIncrementalOpenPercent = null;
    });

    final res = await _gateway.sendCommand(hardwareId: _device.hardwareId, action: "OPEN_DOOR");
    if (!res.success && mounted) {
      setState(() {
        _isOpening = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Thao tác mở cửa không thành công"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _notifyBleIfOffline("mở cửa");
  }

  // 2. ĐÓNG CỬA DẦN DẦN (Đồng bộ ngầm toàn hệ thống)
  void _startCloseDoor() async {
    if (!_device.canPerformControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(!_device.canControl
              ? "Tài khoản của bạn đã bị chủ nhà giới hạn quyền điều khiển"
              : "Hiện ngoài khung giờ cho phép điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})"),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_device.isChildLockActive) {
      _showLockedWarning();
      return;
    }

    // Nếu cửa đang mở hoặc đang chạy mở/đóng thêm (+/-25/50/75%), chốt ngay % hiện tại & hủy mức mở/đóng thêm
    if (_isOpening || _device.activeIncrementalOpenPercent != null) {
      _currentPercent = _gateway.freezeDoorMotionAtCurrentPosition(_device.hardwareId);
    }

    setState(() {
      _isClosing = true;
      _isOpening = false;
      _device.activeIncrementalOpenPercent = null;
    });

    final res = await _gateway.sendCommand(hardwareId: _device.hardwareId, action: "CLOSE_DOOR");
    if (!res.success && mounted) {
      setState(() {
        _isClosing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Thao tác đóng cửa không thành công"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _notifyBleIfOffline("đóng cửa");
  }

  // 3. DỪNG CỬA NGAY TẠI VỊ TRÍ HIỆN TẠI (Immediate STOP)
  void _stopDoor() async {
    if (!_device.canPerformControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(!_device.canControl
              ? "Tài khoản của bạn đã bị chủ nhà giới hạn quyền điều khiển"
              : "Hiện ngoài khung giờ cho phép điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})"),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final frozenPos = _gateway.freezeDoorMotionAtCurrentPosition(_device.hardwareId);
    _gateway.triggerStopHighlight(_device.hardwareId);
    setState(() {
      _isOpening = false;
      _isClosing = false;
      _currentPercent = frozenPos;
      _device.exactPositionPercent = frozenPos;
    });

    final res = await _gateway.sendCommand(hardwareId: _device.hardwareId, action: "STOP_DOOR");
    if (!res.success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Thao tác dừng cửa không thành công"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _notifyBleIfOffline("dừng cửa");
  }

  // 3.1. MỞ LÊN THÊM +25% / +50% / +75% (Cộng thêm so với vị trí hiện tại, dựa trên thời gian lên cài đặt)
  Future<void> _openDoorIncremental(int deltaPercent) async {
    if (!_device.canPerformControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(!_device.canControl
              ? "Tài khoản của bạn đã bị chủ nhà giới hạn quyền điều khiển"
              : "Hiện ngoài khung giờ cho phép điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})"),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_device.isChildLockActive) {
      _showLockedWarning();
      return;
    }

    if (_currentPercent >= 99.5) {
      AppToast.showInfo("Cửa cuốn hiện đã mở hoàn toàn 100%.");
      return;
    }

    setState(() {
      _isOpening = true;
      _isClosing = false;
      _device.activeIncrementalOpenPercent = deltaPercent;
    });

    final res = await _gateway.openDoorIncrementally(
      hardwareId: _device.hardwareId,
      deltaPercent: deltaPercent,
    );
    if (!mounted) return;
    if (!res.success) {
      setState(() {
        _isOpening = false;
        _device.activeIncrementalOpenPercent = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Thao tác mở lên thêm không thành công"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _notifyBleIfOffline("mở lên thêm $deltaPercent%");
  }

  // 3.2. ĐÓNG XUỐNG THÊM -25% / -50% / -75% (Trừ thêm so với vị trí hiện tại, dựa trên thời gian xuống cài đặt)
  Future<void> _closeDoorIncremental(int deltaPercent) async {
    if (!_device.canPerformControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(!_device.canControl
              ? "Tài khoản của bạn đã bị chủ nhà giới hạn quyền điều khiển"
              : "Hiện ngoài khung giờ cho phép điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})"),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_device.isChildLockActive) {
      _showLockedWarning();
      return;
    }

    if (_currentPercent <= 0.5) {
      AppToast.showInfo("Cửa cuốn hiện đã đóng kín 0%.");
      return;
    }

    setState(() {
      _isClosing = true;
      _isOpening = false;
      _device.activeIncrementalOpenPercent = -deltaPercent;
    });

    final res = await _gateway.closeDoorIncrementally(
      hardwareId: _device.hardwareId,
      deltaPercent: deltaPercent,
    );
    if (!mounted) return;
    if (!res.success) {
      setState(() {
        _isClosing = false;
        _device.activeIncrementalOpenPercent = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Thao tác đóng xuống thêm không thành công"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _notifyBleIfOffline("đóng xuống thêm $deltaPercent%");
  }

  // 4. BẬT / TẮT KHÓA THIẾT BỊ REALTIME (CHỈ CHỦ SỞ HỮU — LƯU SERVER/APP, KHÔNG GỬI XUỐNG MẠCH)
  void _toggleLock() async {
    if (!_device.isOwner) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr(
            "Chỉ chủ sở hữu thiết bị mới có quyền khóa hoặc mở khóa thiết bị",
            "Only the device owner can lock or unlock this device",
          )),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final res = await _gateway.sendCommand(hardwareId: _device.hardwareId, action: "TOGGLE_CHILD_LOCK");
    if (!mounted) return;
    if (!res.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message.isNotEmpty ? res.message : "Không thể thay đổi trạng thái khóa thiết bị"),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() {
      if (_device.isChildLockActive) {
        _isOpening = false;
        _isClosing = false;
      }
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: _device.isChildLockActive ? const Color(0xFFDC2626) : AppTheme.emeraldSuccess,
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _notifyBleIfOffline(String actionName) {
    if (!_device.isOnline && mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.bluetooth_audio_rounded, color: Colors.black, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Đang $actionName qua Bluetooth...",
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ],
          ),
          backgroundColor: AppTheme.amberWarning,
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showLockedWarning() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppTheme.tr(
          "Cửa đang KHÓA AN TOÀN! Vui lòng mở khóa trước khi điều khiển.",
          "Door is SAFETY LOCKED! Please unlock before operating.",
        )),
        backgroundColor: AppTheme.amberWarning,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    return Scaffold(
      backgroundColor: bgCol,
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
          icon: Icon(Icons.arrow_back_ios_new, color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: DeviceDetailAppBarTitle(
          name: _device.name,
          isOnline: _device.isOnline,
        ),
        centerTitle: false,
        actions: [
          // Icon Xem lịch sử đặt bên trái Icon CSKH
          if (_device.canViewHistory)
            IconButton(
              icon: Icon(Icons.history_rounded, color: textCol, size: 22),
              tooltip: AppTheme.tr("Lịch sử điều khiển", "Control history"),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (context) => DeviceHistoryScreen(device: _device)),
                );
              },
            ),
          // Icon CSKH hỗ trợ trực tuyến (Mở màn chat CSKH thật)
          IconButton(
            icon: const Icon(Icons.support_agent_rounded, color: AppTheme.cyanAccent, size: 22),
            tooltip: AppTheme.tr("Hỗ trợ CSKH", "Support"),
            onPressed: () {
              final chatDev = ChatDeviceItem(
                isOwned: true,
                hardwareId: _device.hardwareId,
                deviceName: _device.name,
                modelName: _device.modelName,
                categoryTag: _device.badgeText.isNotEmpty ? _device.badgeText : "AUSTEC",
              );
              final cskhConv = ConversationItem(
                id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
                type: 'CSKH',
                title: 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC 24/7',
                avatarUrl: '',
                lastMessage: 'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.',
              );
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ChatRoomScreen(
                    conversation: cskhConv,
                    initialDevice: chatDev,
                    initialPrompt: "Xin chào CSKH Austec! Tôi cần hỗ trợ kỹ thuật về thiết bị ${_device.name} (HWID: ${_device.hardwareId}).",
                  ),
                ),
              );
            },
          ),
          // Icon Cài đặt tham số
          if (_device.canConfig)
            IconButton(
              icon: Icon(Icons.settings_outlined, color: textCol, size: 22),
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
          const SizedBox(width: 4),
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
                errorBuilder: (_, __, ___) => Container(color: bgCol),
              ),
            ),
            Positioned.fill(
              child: Container(
                color: Colors.black.withValues(alpha: isDark ? 0.74 : 0.58),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final bool hasLinkedCamera = _linkedCameraHwId != null && _linkedCameraHwId!.isNotEmpty;
                  final bool isLocked = _device.isChildLockActive;
                  final double extraBannersHeight = (!_device.isOnline ? 34.0 : 0.0) + (isLocked ? 48.0 : 0.0);
                  final double doorCardHeight = hasLinkedCamera
                      ? (constraints.maxHeight * 0.30).clamp(168.0, 235.0)
                      : (constraints.maxHeight - 220.0 - extraBannersHeight).clamp(235.0, 355.0);
                  // Tính chiều cao còn trống phía dưới để khối hiển thị Camera giãn dài hết xuống đáy màn hình
                  // Logo (42) + DoorCard + IncrementalBar (76) + CameraCard chrome (header + padding + nút Gỡ = 114) + khoảng đệm (28)
                  final double reservedAboveAndChrome =
                      42.0 + extraBannersHeight + doorCardHeight + 76.0 + 114.0 + 28.0;
                  final double cameraVideoHeight = (constraints.maxHeight - reservedAboveAndChrome).clamp(190.0, 560.0);

                  return SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Logo & Slogan AUSTEC 2026
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 1, bottom: 5),
                            child: Image.asset(
                              'assets/austec_logo_2026.png',
                              height: 36,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                          ),
                        ),
                        if (!_device.isOnline)
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppTheme.amberWarning.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: AppTheme.amberWarning.withValues(alpha: 0.35)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.bluetooth_audio_rounded, color: AppTheme.amberWarning, size: 14),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    AppTheme.tr(
                                      "Ngoại tuyến Wi-Fi · Điều khiển qua Bluetooth tầm gần",
                                      "Wi-Fi Offline · Direct Bluetooth control available",
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: AppTheme.amberWarning, fontSize: 10.5, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),

                        _buildRollerDoorGraphicWithControls(cardBg, cardBorder, doorCardHeight),
                        const SizedBox(height: 8),
                        _buildIncrementalOpenBar(cardBg, cardBorder, textCol),
                        if (_device.isChildLockActive) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626).withValues(alpha: isDark ? 0.16 : 0.92),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFDC2626).withValues(alpha: isDark ? 0.55 : 1.0),
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.lock_rounded, color: Colors.white, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _device.isOwner
                                        ? AppTheme.tr(
                                            "Thiết bị đang KHÓA — Bấm nút khóa màu đỏ để mở khóa.",
                                            "Device is LOCKED — Tap the red lock button to unlock.",
                                          )
                                        : AppTheme.tr(
                                            "Thiết bị đang được chủ sở hữu KHÓA — Hiện không thể điều khiển.",
                                            "Device is LOCKED by the owner — Control is currently disabled.",
                                          ),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      height: 1.25,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        _buildDoorCameraSection(cardBg, cardBorder, textCol, cameraVideoHeight),
                        const SizedBox(height: 8),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Khung mô phỏng nan cửa cuốn: đầu khối có tên cửa + % mở ở góc trên phải; dưới đáy là nút Khóa đỏ (chỉ Chủ sở hữu) + 3 nút Lên/Dừng/Xuống
  Widget _buildRollerDoorGraphicWithControls(Color cardBg, Color cardBorder, double doorCardHeight) {
    final isDark = AppTheme.isDarkMode;
    final closedFrac = (1.0 - (_currentPercent / 100.0)).clamp(0.0, 1.0);
    final isLocked = _device.isChildLockActive;
    final isOwner = _device.isOwner;
    final Color pctColor = _isOpening
        ? const Color(0xFF10B981)
        : _isClosing
            ? const Color(0xFF2563EB)
            : _currentPercent >= 98
                ? const Color(0xFF10B981)
                : _currentPercent <= 2
                    ? const Color(0xFF2563EB)
                    : const Color(0xFFF59E0B);

    return Container(
      width: double.infinity,
      height: doorCardHeight,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 1.2),
      ),
      child: Stack(
        children: [
          // Ray dẫn hướng 2 bên
          Positioned(
            left: 12,
            top: 44,
            bottom: 64,
            width: 8,
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          Positioned(
            right: 12,
            top: 44,
            bottom: 64,
            width: 8,
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),

          // Hộp lô cuốn phía trên: Tên cửa cuốn bên trái + % mở thực tế ở góc trên bên phải
          Positioned(
            left: 10,
            right: 10,
            top: 8,
            height: 34,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF18181B) : const Color(0xFFF4F4F5),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFE4E4E7)),
              ),
              child: Row(
                children: [
                  Icon(Icons.roller_shades_closed_outlined, color: isDark ? Colors.white70 : Colors.black87, size: 15),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white : AppTheme.lightTextPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Huy hiệu % mở ở góc trên bên phải cạnh tên cửa cuốn
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: pctColor.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: pctColor.withValues(alpha: 0.45), width: 1.0),
                    ),
                    child: Text(
                      "${_currentPercent.round()}%",
                      style: TextStyle(
                        color: pctColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Nan cửa cuốn chuyển động
          Positioned(
            left: 22,
            right: 22,
            top: 44,
            bottom: 64,
            child: Stack(
              children: [
                // Không gian bên trong nhà (khi mở hé thấy không gian)
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? Colors.black.withValues(alpha: 0.35) : const Color(0xFFFAFAFA),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Center(
                    child: Icon(Icons.home_outlined, size: 54, color: isDark ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.1)),
                  ),
                ),

                // Thân nan cửa cuốn hạ xuống / cuộn lên theo tỷ lệ thời gian thực (tự co giãn số nan theo chiều cao, không bao giờ overflow)
                FractionallySizedBox(
                  heightFactor: closedFrac,
                  alignment: Alignment.topCenter,
                  child: ClipRect(
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
                        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
                        border: Border(
                          bottom: BorderSide(
                            color: isDark ? Colors.white : Colors.black,
                            width: 2.5,
                          ),
                        ),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final int slatCount = (constraints.maxHeight / 26.0).floor().clamp(0, 16);
                          if (slatCount <= 0) return const SizedBox.shrink();
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: List.generate(
                              slatCount,
                              (index) => Container(
                                height: 2.2,
                                margin: const EdgeInsets.symmetric(horizontal: 6),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFD4D4D8),
                                  borderRadius: BorderRadius.circular(1),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // THANH NÚT ĐIỀU KHIỂN DƯỚI ĐÁY: [KHÓA ĐỎ (CHỈ CHỦ SỞ HỮU)] + [LÊN] + [DỪNG] + [XUỐNG]
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 58,
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F141F) : const Color(0xFFF1F5F9),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(15)),
                border: Border(top: BorderSide(color: cardBorder, width: 1.0)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  // 0. NÚT KHÓA MÀU ĐỎ — BÊN TRÁI NGOÀI CÙNG (CHỈ CHỦ SỞ HỮU MỚI THẤY & LUÔN BẤM ĐƯỢC ĐỂ KHÓA/MỞ KHÓA)
                  if (isOwner)
                    _buildEmbeddedCircleBtn(
                      icon: isLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
                      isActive: isLocked,
                      actionColor: const Color(0xFFDC2626),
                      tooltip: isLocked ? AppTheme.tr("Mở khóa thiết bị", "Unlock device") : AppTheme.tr("Khóa thiết bị", "Lock device"),
                      onTap: _toggleLock,
                    ),

                  // 1. NÚT LÊN (MỞ CỬA) - MỜ & KHÔNG ẤN ĐƯỢC KHI ĐANG KHÓA
                  Opacity(
                    opacity: isLocked ? 0.28 : 1.0,
                    child: IgnorePointer(
                      ignoring: isLocked,
                      child: _buildEmbeddedCircleBtn(
                        icon: Icons.arrow_upward_rounded,
                        isActive: !isLocked && _isOpening,
                        actionColor: const Color(0xFF10B981),
                        tooltip: AppTheme.tr("Mở cửa", "Open door"),
                        onTap: _startOpenDoor,
                      ),
                    ),
                  ),

                  // 2. NÚT DỪNG - CHỈ SÁNG TRONG 1 GIÂY SAU KHI DỪNG RỒI MỜ VỀ BAN ĐẦU
                  Opacity(
                    opacity: isLocked ? 0.28 : 1.0,
                    child: IgnorePointer(
                      ignoring: isLocked,
                      child: _buildEmbeddedCircleBtn(
                        icon: Icons.stop_rounded,
                        isActive: !isLocked && _device.isStopHighlighted && !_isOpening && !_isClosing,
                        actionColor: const Color(0xFFF59E0B),
                        tooltip: AppTheme.tr("Dừng cửa", "Stop door"),
                        onTap: _stopDoor,
                      ),
                    ),
                  ),

                  // 3. NÚT XUỐNG (ĐÓNG CỬA) - MỜ & KHÔNG ẤN ĐƯỢC KHI ĐANG KHÓA
                  Opacity(
                    opacity: isLocked ? 0.28 : 1.0,
                    child: IgnorePointer(
                      ignoring: isLocked,
                      child: _buildEmbeddedCircleBtn(
                        icon: Icons.arrow_downward_rounded,
                        isActive: !isLocked && _isClosing,
                        actionColor: const Color(0xFF2563EB),
                        tooltip: AppTheme.tr("Đóng cửa", "Close door"),
                        onTap: _startCloseDoor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmbeddedCircleBtn({
    required IconData icon,
    required bool isActive,
    required Color actionColor,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final isDark = AppTheme.isDarkMode;

    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, child) {
        final pulseScale = isActive ? 1.0 + _pulseController.value * 0.05 : 1.0;

        return Transform.scale(
          scale: pulseScale,
          child: Tooltip(
            message: tooltip,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(25),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isActive
                      ? actionColor
                      : actionColor.withValues(alpha: isDark ? 0.16 : 0.10),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isActive ? actionColor : actionColor.withValues(alpha: isDark ? 0.6 : 0.4),
                    width: isActive ? 2.0 : 1.2,
                  ),
                ),
                child: Icon(
                  icon,
                  color: isActive ? Colors.white : actionColor,
                  size: 26,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // Khối 6 nút gọn (không tiêu đề): hàng trên Mở lên thêm +25/+50/+75% (Xanh lá), hàng dưới Đóng xuống thêm -25/-50/-75% (Đỏ)
  Widget _buildIncrementalOpenBar(Color cardBg, Color cardBorder, Color textCol) {
    final isDark = AppTheme.isDarkMode;
    final bool isLocked = _device.isChildLockActive;
    final int? activePreset = (_isOpening || _isClosing) ? _device.activeIncrementalOpenPercent : null;

    Widget buildPresetBtn({
      required int pct,
      required bool isUp,
    }) {
      final int signedKey = isUp ? pct : -pct;
      final bool isActive = !isLocked && activePreset == signedKey;
      final Color accent = isUp ? const Color(0xFF10B981) : const Color(0xFFDC2626);

      return Expanded(
        child: Opacity(
          opacity: isLocked ? 0.28 : 1.0,
          child: IgnorePointer(
            ignoring: isLocked,
            child: InkWell(
              onTap: () => isUp ? _openDoorIncremental(pct) : _closeDoorIncremental(pct),
              borderRadius: BorderRadius.circular(9),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: 32,
                decoration: BoxDecoration(
                  color: isActive
                      ? accent
                      : accent.withValues(alpha: isDark ? 0.14 : 0.09),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: isActive
                        ? accent
                        : accent.withValues(alpha: isDark ? 0.52 : 0.36),
                    width: isActive ? 1.8 : 1.1,
                  ),
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.35),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isUp
                          ? Icons.keyboard_double_arrow_up_rounded
                          : Icons.keyboard_double_arrow_down_rounded,
                      size: 15,
                      color: isActive ? Colors.white : accent,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      "$pct%",
                      style: TextStyle(
                        color: isActive ? Colors.white : accent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder, width: 1.2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              buildPresetBtn(pct: 25, isUp: true),
              const SizedBox(width: 6),
              buildPresetBtn(pct: 50, isUp: true),
              const SizedBox(width: 6),
              buildPresetBtn(pct: 75, isUp: true),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              buildPresetBtn(pct: 25, isUp: false),
              const SizedBox(width: 6),
              buildPresetBtn(pct: 50, isUp: false),
              const SizedBox(width: 6),
              buildPresetBtn(pct: 75, isUp: false),
            ],
          ),
        ],
      ),
    );
  }

  // 6. GIAO DIỆN CAMERA GIÁM SÁT CỬA CUỐN (THÊM / GỠ CAMERA THEO YÊU CẦU)
  Widget _buildDoorCameraSection(Color cardBg, Color cardBorder, Color textCol, double cameraVideoHeight) {
    if (_linkedCameraHwId == null || _linkedCameraHwId!.isEmpty) {
      return _buildAddCameraButton(cardBg, cardBorder);
    }

    final isDark = AppTheme.isDarkMode;
    final linkedCam = _gateway.findByHardwareId(_linkedCameraHwId!);
    final camName = linkedCam?.name ?? "Camera ($_linkedCameraHwId)";

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tiêu đề & badge LIVE
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF27272A) : const Color(0xFFF4F4F5),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: cardBorder),
                      ),
                      child: Icon(Icons.videocam_rounded, color: textCol, size: 18),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            camName,
                            style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            AppTheme.tr("Góc quan sát cửa cuốn", "Roller door view"),
                            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: AppTheme.emeraldSuccess.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.emeraldSuccess.withValues(alpha: 0.4)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, color: AppTheme.emeraldSuccess, size: 7),
                    SizedBox(width: 4),
                    Text(
                      "LIVE",
                      style: TextStyle(color: AppTheme.emeraldSuccess, fontSize: 9.5, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Khung xem video camera chiếu vào cửa cuốn (hỗ trợ bấm vào để phóng to)
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              onTap: () => _showDoorCameraZoomDialog(camName),
              child: Container(
                height: cameraVideoHeight,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black,
                  border: Border.all(color: cardBorder),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_linkedCameraHwId != null)
                      Builder(builder: (ctx) {
                        final cam = _gateway.findByHardwareId(_linkedCameraHwId!);
                        if (cam != null && !cam.canViewCameraStream) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.lock_clock_rounded, color: AppTheme.amberWarning, size: 28),
                                  const SizedBox(height: 6),
                                  Text(
                                    cam.scheduleBlockedReason,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    "${cam.accessStartTime} - ${cam.accessEndTime}",
                                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        return CameraWebRtcPlayer(
                          hardwareId: _linkedCameraHwId!,
                          isActive: true,
                        );
                      }),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 18),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        color: Colors.black.withValues(alpha: 0.65),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              AppTheme.tr("Góc chiếu cửa cuốn", "Door angle"),
                              style: const TextStyle(color: Colors.white70, fontSize: 10),
                            ),
                            Text(
                              AppTheme.tr("Chạm để phóng to xem khóa", "Tap to zoom"),
                              style: const TextStyle(color: Colors.white70, fontSize: 9.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Nút gỡ camera khỏi cửa cuốn (Có dialog xác nhận hỏi lại trước khi gỡ)
          SizedBox(
            width: double.infinity,
            height: 34,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.crimsonDanger,
                side: BorderSide(color: AppTheme.crimsonDanger.withValues(alpha: 0.7)),
                padding: const EdgeInsets.symmetric(vertical: 4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              icon: const Icon(Icons.link_off_rounded, size: 15),
              label: Text(
                AppTheme.tr("Gỡ camera khỏi cửa cuốn", "Unlink camera from door"),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
              ),
              onPressed: () => _showUnlinkConfirmationDialog(camName),
            ),
          ),
        ],
      ),
    );
  }

  // Nút Thêm Camera Giám Sát Cửa Cuốn
  Widget _buildAddCameraButton(Color cardBg, Color cardBorder) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;

    return InkWell(
      onTap: _showAddCameraBottomSheet,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cardBorder, width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppTheme.brandBlue.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.3)),
              ),
              child: const Icon(Icons.add_a_photo_outlined, color: AppTheme.brandBlue, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppTheme.tr("Thêm camera giám sát", "Link Monitoring Camera"),
                    style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    AppTheme.tr(
                      "Chiếu vào cửa cuốn để check xem đã khóa & đóng kín chưa",
                      "Monitor your roller door live to verify lock & closure status",
                    ),
                    style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.brandBlue,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add, color: Colors.white, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    AppTheme.tr("Thêm cam", "Link Cam"),
                    style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Modal chọn camera người dùng sở hữu để gán vào cửa cuốn
  void _showAddCameraBottomSheet() {
    final cameras = _gateway.getDevicesByCategory(DeviceCategory.camera);
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final bottomSysPad = MediaQuery.of(ctx).viewPadding.bottom;
        return Container(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomSysPad),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.surfaceDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: cardBorder, width: 1.5)),
          ),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(color: Colors.grey[500], borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Icons.videocam_outlined, color: textCol, size: 22),
                const SizedBox(width: 8),
                Text(
                  AppTheme.tr("Chọn Camera Giám Sát Cửa Cuốn", "Select Monitoring Camera"),
                  style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              AppTheme.tr(
                "Chọn camera đang chiếu vào cửa cuốn này để kiểm tra khóa an toàn",
                "Select the camera facing this roller door to monitor its status",
              ),
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11.5),
            ),
            const SizedBox(height: 16),
            if (cameras.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Column(
                  children: [
                    Text(
                      AppTheme.tr(
                        "Bạn chưa có thiết bị camera nào trong tài khoản",
                        "You have no cameras in your account yet",
                      ),
                      style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandBlue,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.add),
                      label: Text(AppTheme.tr("Ghép nối camera mới", "Pair New Camera")),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (context) => const ProvisioningScreen()),
                        );
                        await _gateway.fetchDevicesFromBackend();
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ),
              ),
            ] else ...[
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: cameras.length,
                  itemBuilder: (context, index) {
                    final cam = cameras[index];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cardBorder),
                      ),
                      child: ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.brandBlue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.videocam_rounded, color: AppTheme.brandBlue, size: 20),
                        ),
                        title: Text(cam.name, style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.bold)),
                        subtitle: Text("${cam.hardwareId} • ${cam.roomName}", style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                        trailing: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandBlue,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            minimumSize: const Size(0, 32),
                          ),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _linkCamera(cam);
                          },
                          child: Text(AppTheme.tr("Liên kết", "Link"), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      );
      },
    );
  }

  void _linkCamera(DeviceItem cam) {
    setState(() {
      _linkedCameraHwId = cam.hardwareId;
      _device.currentProperties['linked_camera_id'] = cam.hardwareId;
    });

    _gateway.updateDeviceProperties(_device.hardwareId, {'linked_camera_id': cam.hardwareId});
    _gateway.sendCommand(hardwareId: cam.hardwareId, action: "STREAM_START");

    AppToast.showSuccess(AppTheme.tr(
      "Đã liên kết camera '${cam.name}' với cửa cuốn này thành công!",
      "Linked camera '${cam.name}' to this roller door!",
    ));
  }

  // Dialog xác nhận hỏi lại trước khi gỡ camera
  void _showUnlinkConfirmationDialog(String camName) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.isDarkMode ? AppTheme.surfaceDark : Colors.white,
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: AppTheme.crimsonDanger),
            const SizedBox(width: 8),
            Expanded(child: Text(AppTheme.tr("Gỡ camera giám sát?", "Unlink camera?"))),
          ],
        ),
        content: Text(
          AppTheme.tr(
            "Bạn có chắc chắn muốn gỡ camera '$camName' khỏi cửa cuốn này không? Bạn có thể thêm lại camera bất cứ lúc nào.",
            "Are you sure you want to unlink '$camName' from this door? You can link it again anytime.",
          ),
          style: TextStyle(color: AppTheme.isDarkMode ? AppTheme.textSecondary : Colors.grey[700]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppTheme.t("cancel")),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.crimsonDanger, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.of(ctx).pop();
              _unlinkCamera();
            },
            child: Text(AppTheme.tr("Gỡ camera", "Unlink")),
          ),
        ],
      ),
    );
  }

  void _unlinkCamera() {
    if (_linkedCameraHwId != null) {
      _gateway.sendCommand(hardwareId: _linkedCameraHwId!, action: "STREAM_STOP");
    }

    setState(() {
      _linkedCameraHwId = null;
      _device.currentProperties.remove('linked_camera_id');
    });

    _gateway.updateDeviceProperties(_device.hardwareId, {'linked_camera_id': null});

    AppToast.showInfo(AppTheme.tr("Đã gỡ camera khỏi cửa cuốn.", "Camera unlinked from roller door."));
  }

  // Phóng to camera giám sát cửa cuốn theo chuẩn xoay ngang toàn màn hình
  void _showDoorCameraZoomDialog(String camName) {
    if (_linkedCameraHwId == null) return;
    final linkedCam = _gateway.findByHardwareId(_linkedCameraHwId!) ??
        DeviceItem(
          id: _linkedCameraHwId!,
          hardwareId: _linkedCameraHwId!,
          name: camName,
          category: DeviceCategory.camera,
          isOnline: true,
          modelName: 'Austec Vision Cam',
          roomName: 'Khu vực cửa cuốn',
        );

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => CameraLandscapeFullscreenViewer(
          initialDevice: linkedCam,
          gateway: _gateway,
        ),
      ),
    );
  }
}
