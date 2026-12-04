import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/biometric_auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../cskh/screens/customer_support_tickets_screen.dart';
import '../../devices/devices.dart';
import '../../family_sharing/screens/family_sharing_screen.dart';
import '../../profile/screens/user_profile_screen.dart';
import '../../auth/auth.dart';
import '../../../core/services/app_update_service.dart';

class AppSettingsScreen extends StatefulWidget {
  final VoidCallback onThemeChanged;
  final VoidCallback onLanguageChanged;

  const AppSettingsScreen({
    super.key,
    required this.onThemeChanged,
    required this.onLanguageChanged,
  });

  @override
  State<AppSettingsScreen> createState() => _AppSettingsScreenState();
}

class _AppSettingsScreenState extends State<AppSettingsScreen> {
  bool _biometricLock = false;
  bool _biometricSupported = false;
  bool _isTogglingBiometric = false;
  bool _isClosingAllDoors = false;
  bool _isCheckingUpdate = false;
  bool _isLoggingOut = false;
  String _currentVersionText = '...';

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
    _loadBiometricState();
    ApiConfig.fetchRuntimeConfig().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadBiometricState() async {
    final supported = await BiometricAuthService().isHardwareAvailable();
    final enabled = await BiometricAuthService().isEnabled();
    if (mounted) {
      setState(() {
        _biometricSupported = supported;
        _biometricLock = enabled;
      });
    }
  }

  Future<void> _toggleBiometricLock(bool enable) async {
    if (_isTogglingBiometric) return;
    setState(() => _isTogglingBiometric = true);
    try {
      if (!enable) {
        await BiometricAuthService().disable();
        if (mounted) {
          setState(() => _biometricLock = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppTheme.tr(
                'Đã tắt đăng nhập nhanh bằng sinh trắc học.',
                'Biometric quick sign-in disabled.',
              )),
            ),
          );
        }
        return;
      }

      final auth = AuthService();
      final tok = auth.token;
      final user = auth.currentUser;
      if (tok == null || tok.isEmpty || user == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppTheme.tr(
                'Vui lòng đăng nhập lại trước khi bật sinh trắc học.',
                'Please sign in again before enabling biometrics.',
              )),
              backgroundColor: AppTheme.roseDanger,
            ),
          );
        }
        return;
      }

      final res = await BiometricAuthService().enable(
        token: tok,
        identifier: user.email.isNotEmpty ? user.email : user.phoneNumber,
        displayName: user.fullName,
      );

      if (!mounted) return;
      if (res.success) {
        setState(() => _biometricLock = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppTheme.tr(
              'Đã bật đăng nhập nhanh bằng Vân tay / FaceID thành công!',
              'Biometric / FaceID sign-in enabled!',
            )),
            backgroundColor: AppTheme.emeraldSuccess,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.error ??
                AppTheme.tr('Không thể bật sinh trắc học.', 'Could not enable biometrics.')),
            backgroundColor: AppTheme.roseDanger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isTogglingBiometric = false);
    }
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _currentVersionText = 'v${info.version}';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _currentVersionText = 'v2.18.0';
        });
      }
    }
  }

  /// Lấy toàn bộ thiết bị cửa (cả cửa cuốn CUACUON lẫn cửa âm tường AMTUONG) mà người dùng được phép điều khiển
  List<DeviceItem> _getControllableDoorDevices() {
    final gateway = IoTGatewayClient();
    return gateway.devices.where((d) {
      final upperHw = d.hardwareId.toUpperCase();
      final isDoor = d.category == DeviceCategory.rollerDoor ||
          upperHw.startsWith('CUACUON') ||
          upperHw.startsWith('AMTUONG') ||
          upperHw.contains('AMTUONG');
      return isDoor && d.canPerformControl;
    }).toList();
  }

  Future<void> _triggerEmergencyCloseAllDoors() async {
    if (_isClosingAllDoors) return;
    final doors = _getControllableDoorDevices();
    final isDark = AppTheme.isDarkMode;

    if (doors.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr(
            'Bạn chưa có thiết bị cửa cuốn hoặc cửa âm tường nào có quyền điều khiển.',
            'No controllable roller or wall-mounted doors found.',
          )),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final doorNamesPreview = doors.take(4).map((d) => '• ${d.name} (${d.hardwareId})').join('\n') +
        (doors.length > 4
            ? '\n${AppTheme.tr('... và ${doors.length - 4} cửa khác', '... and ${doors.length - 4} more door(s)')}'
            : '');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: AppTheme.amberWarning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                AppTheme.tr('ĐÓNG KHẨN CẤP TOÀN BỘ CỬA', 'EMERGENCY CLOSE ALL DOORS'),
                style: const TextStyle(
                  color: AppTheme.amberWarning,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppTheme.tr(
                'Hệ thống sẽ gửi lệnh ĐÓNG đồng loạt đến toàn bộ ${doors.length} thiết bị cửa (cửa cuốn & âm tường) của bạn. Vui lòng đảm bảo khu vực cửa không có vật cản.',
                'This will send a CLOSE command simultaneously to all ${doors.length} of your roller & wall-mounted doors. Please ensure all door paths are clear.',
              ),
              style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.dynamicSurfaceRaised,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                doorNamesPreview,
                style: TextStyle(
                  color: AppTheme.dynamicTextSecondary,
                  fontSize: 11.5,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppTheme.tr('Hủy', 'Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.amberWarning,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              AppTheme.tr('Xác nhận Đóng tất cả', 'Confirm Close All'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isClosingAllDoors = true);
    int successCount = 0;
    final List<String> failedNames = [];

    try {
      final gateway = IoTGatewayClient();
      final results = await Future.wait(
        doors.map((d) async {
          try {
            final res = await gateway.sendCommand(
              hardwareId: d.hardwareId,
              action: 'CLOSE_DOOR',
            );
            return MapEntry(d, res.success);
          } catch (_) {
            return MapEntry(d, false);
          }
        }),
      );

      for (final entry in results) {
        if (entry.value) {
          successCount++;
        } else {
          failedNames.add(entry.key.name);
        }
      }
    } finally {
      if (mounted) setState(() => _isClosingAllDoors = false);
    }

    if (!mounted) return;
    if (failedNames.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr(
            'Đã gửi lệnh ĐÓNG khẩn cấp thành công tới $successCount/${doors.length} cửa!',
            'Emergency CLOSE sent to all $successCount/${doors.length} door(s)!',
          )),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr(
            'Đã gửi lệnh ĐÓNG $successCount/${doors.length} cửa. Không phản hồi: ${failedNames.join(", ")}',
            'Sent CLOSE to $successCount/${doors.length} doors. Failed: ${failedNames.join(", ")}',
          )),
          backgroundColor: AppTheme.amberWarning,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  String _formatHotlineDisplay(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) {
      return '${digits.substring(0, 4)} ${digits.substring(4, 7)} ${digits.substring(7)}';
    }
    return raw.isNotEmpty ? raw : '0984 806 086';
  }

  Future<void> _callHotline() async {
    final raw = ApiConfig.runtimeSupportHotline.trim();
    final digits = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    final phone = digits.isNotEmpty ? digits : '0984806086';
    final uri = Uri(scheme: 'tel', path: phone);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppTheme.tr(
              'Không thể mở ứng dụng gọi điện. Hotline CSKH: ${_formatHotlineDisplay(phone)}',
              'Could not open phone dialer. Support hotline: ${_formatHotlineDisplay(phone)}',
            )),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppTheme.tr(
              'Hotline CSKH Austec: ${_formatHotlineDisplay(phone)}',
              'Austec Support Hotline: ${_formatHotlineDisplay(phone)}',
            )),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppTheme.tr('Không thể mở liên kết này.', 'Could not open this link.')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {}
  }

  void _showUserGuideSheet() {
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final borderCol = AppTheme.dynamicCardBorder;
    final steps = [
      (
        Icons.power_settings_new_rounded,
        AppTheme.tr('Bước 1: Cấp nguồn & vào chế độ ghép nối', 'Step 1: Power on & enter pairing mode'),
        AppTheme.tr(
          'Cấp nguồn cho bộ điều khiển Austec (cửa cuốn, công tơ điện, ổ cắm hoặc camera). Đảm bảo Bluetooth và Wi-Fi 2.4GHz trên điện thoại đang bật.',
          'Power on your Austec controller (door, smart meter, socket or camera). Make sure Bluetooth and 2.4GHz Wi-Fi are enabled on your phone.',
        ),
      ),
      (
        Icons.add_circle_outline_rounded,
        AppTheme.tr('Bước 2: Bấm "+ Thêm thiết bị" trên màn chính', 'Step 2: Tap "+ Add device" on Home'),
        AppTheme.tr(
          'Chọn thiết bị tìm thấy qua Bluetooth hoặc quét mã QR, nhập mật khẩu Wi-Fi gia đình để mạch kết nối Cloud.',
          'Select your discovered device via Bluetooth or QR scan, then enter your home 2.4GHz Wi-Fi credentials.',
        ),
      ),
      (
        Icons.group_add_outlined,
        AppTheme.tr('Bước 3: Điều khiển & chia sẻ thành viên', 'Step 3: Control & share with family'),
        AppTheme.tr(
          'Chạm vào từng nhóm thiết bị quanh vòng tròn trung tâm để điều khiển, xem lịch sử và chia sẻ quyền dùng cho người thân theo khung giờ.',
          'Tap any device category on the hub to control devices, review activity logs, and share scheduled access with family members.',
        ),
      ),
      (
        Icons.support_agent_rounded,
        AppTheme.tr('Bước 4: Hỗ trợ kỹ thuật 24/7', 'Step 4: 24/7 Technical Support'),
        AppTheme.tr(
          'Cần hỗ trợ lắp đặt hoặc bảo hành? Nhắn trực tiếp tại tab Tin nhắn hoặc gọi Hotline ${_formatHotlineDisplay(ApiConfig.runtimeSupportHotline)}.',
          'Need installation or warranty help? Chat with CSKH in the Chat tab or call Hotline ${_formatHotlineDisplay(ApiConfig.runtimeSupportHotline)}.',
        ),
      ),
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        decoration: BoxDecoration(
          color: AppTheme.dynamicSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: borderCol, width: 1.2)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: subCol.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.menu_book_rounded, color: AppTheme.brandBlue, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      AppTheme.tr('Hướng dẫn sử dụng & Ghép nối', 'User & Pairing Guide'),
                      style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: subCol, size: 20),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: steps.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final s = steps[idx];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.dynamicSurfaceRaised,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: borderCol),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppTheme.brandBlue.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(s.$1, color: AppTheme.brandBlue, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.$2,
                                  style: TextStyle(
                                    color: textCol,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  s.$3,
                                  style: TextStyle(color: subCol, fontSize: 12, height: 1.4),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _callHotline();
                      },
                      icon: const Icon(Icons.call_rounded, size: 16),
                      label: Text(AppTheme.tr('Gọi hỗ trợ', 'Call Support')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(AppTheme.tr('Đã hiểu', 'Got it')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleCheckUpdate() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    try {
      await AppUpdateService().checkForUpdatesAndPrompt(context, manualTrigger: true);
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  void _showLogoutDialog() {
    if (_isLoggingOut) return;
    final isDark = AppTheme.isDarkMode;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.logout_rounded, color: AppTheme.roseDanger),
            const SizedBox(width: 8),
            Text(
              AppTheme.tr('Đăng xuất tài khoản', 'Sign Out'),
              style: TextStyle(
                color: AppTheme.dynamicTextPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          AppTheme.tr(
            'Bạn có chắc chắn muốn đăng xuất khỏi ứng dụng Austec Green Technology?',
            'Are you sure you want to sign out of Austec Green Technology?',
          ),
          style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppTheme.tr('Ở lại', 'Stay')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.roseDanger,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              if (!mounted) return;
              setState(() => _isLoggingOut = true);
              try {
                await AuthService().logout();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(AppTheme.tr(
                      'Đã đăng xuất tài khoản thành công.',
                      'Signed out successfully.',
                    )),
                  ),
                );
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              } finally {
                if (mounted) setState(() => _isLoggingOut = false);
              }
            },
            child: Text(AppTheme.tr('Đăng xuất', 'Sign Out')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;
    final iconCol = AppTheme.dynamicAccent;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Thẻ Thông Tin Chủ Nhà / Hồ Sơ
          InkWell(
            onTap: () {
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const UserProfileScreen()))
                  .then((_) {
                if (mounted) setState(() {});
              });
            },
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: _cardBox(isDark, cardBg, cardBorder),
              child: Row(
                children: [
                  Builder(
                    builder: (context) {
                      final user = AuthService().currentUser;
                      return Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.16 : 0.10),
                          border: Border.all(
                            color: AppTheme.brandBlue.withValues(alpha: 0.45),
                            width: 1.4,
                          ),
                        ),
                        child: ClipOval(
                          child: (user?.avatarUrl != null && user!.avatarUrl!.isNotEmpty)
                              ? Image.network(
                                  user.avatarUrl!.startsWith('http')
                                      ? user.avatarUrl!
                                      : '${ApiConfig.baseUrl}${user.avatarUrl!}',
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      Icon(Icons.person_outline_rounded, color: iconCol, size: 22),
                                )
                              : Icon(Icons.person_outline_rounded, color: iconCol, size: 22),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final user = AuthService().currentUser;
                        final userName = (user?.fullName.trim().isNotEmpty == true)
                            ? user!.fullName
                            : AppTheme.tr('Người dùng Austec', 'Austec User');
                        final contactInfo = (user?.phoneNumber.trim().isNotEmpty == true)
                            ? user!.phoneNumber
                            : (user?.email ?? '');
                        final userLocation = (user?.province.trim().isNotEmpty == true)
                            ? user!.province
                            : 'Việt Nam';

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    userName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textCol,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1E293B)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    user?.role == 'ADMIN'
                                        ? AppTheme.tr('QUẢN TRỊ', 'ADMIN')
                                        : user?.role == 'CSKH'
                                            ? AppTheme.tr('CSKH', 'SUPPORT')
                                            : AppTheme.tr('CHỦ NHÀ', 'OWNER'),
                                    style: TextStyle(
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF475569),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              contactInfo.isNotEmpty
                                  ? '$contactInfo • $userLocation'
                                  : userLocation,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark
                                    ? AppTheme.textSecondary
                                    : AppTheme.lightTextSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios_rounded, color: iconCol, size: 14),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Nhóm 1: Quản trị thiết bị & hệ thống
          _buildGroupHeader(
            AppTheme.tr('Quản trị thiết bị và hệ thống', 'Devices & Security'),
            textCol,
          ),
          Container(
            decoration: _cardBox(isDark, cardBg, cardBorder),
            child: Column(
              children: [
                _buildSettingsTile(
                  icon: Icons.devices_rounded,
                  title: AppTheme.tr('Quản lý thiết bị', 'Device Management'),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => Scaffold(
                          backgroundColor: AppTheme.dynamicBackground,
                          appBar: AppBar(
                            backgroundColor: AppTheme.dynamicBackground,
                            elevation: 0,
                            leading: IconButton(
                              icon: Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: AppTheme.dynamicTextPrimary,
                                size: 20,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            title: Text(
                              AppTheme.tr('Quản lý thiết bị', 'Device Management'),
                              style: TextStyle(
                                color: AppTheme.dynamicTextPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            centerTitle: true,
                          ),
                          body: const DeviceManagementCenterScreen(),
                        ),
                      ),
                    );
                  },
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.group_outlined,
                  title: AppTheme.tr('Phân quyền thành viên', 'Family Access Sharing'),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (context) => const FamilySharingScreen()),
                    );
                  },
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.roller_shades_closed_rounded,
                  title: AppTheme.tr('Đóng khẩn cấp toàn bộ cửa', 'Emergency Close All Doors'),
                  onTap: _isClosingAllDoors ? () {} : _triggerEmergencyCloseAllDoors,
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: AppTheme.amberWarning,
                  trailing: _isClosingAllDoors
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.amberWarning,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Nhóm 2: Giao diện & tùy chọn
          _buildGroupHeader(
            AppTheme.tr('Giao diện và tùy chọn', 'Appearance & Preferences'),
            textCol,
          ),
          Container(
            decoration: _cardBox(isDark, cardBg, cardBorder),
            child: Column(
              children: [
                // Chế độ Dark / Light
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      _buildIconBadge(
                        isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                        iconCol,
                        isDark,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AppTheme.tr('Giao diện tối (Dark Mode)', 'Dark Mode'),
                          style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Switch(
                        value: isDark,
                        activeThumbColor: Colors.white,
                        activeTrackColor: AppTheme.brandBlue,
                        onChanged: (_) {
                          widget.onThemeChanged();
                          setState(() {});
                        },
                      ),
                    ],
                  ),
                ),
                _buildDivider(cardBorder),

                // Ngôn ngữ (100% toàn app)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      _buildIconBadge(Icons.language_rounded, iconCol, isDark),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AppTheme.tr('Ngôn ngữ hệ thống', 'App Language'),
                          style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          widget.onLanguageChanged();
                          setState(() {});
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.14 : 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              Text(
                                AppTheme.currentLang == 'vi' ? '🇻🇳 Tiếng Việt' : '🇬🇧 English',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11.5,
                                  color: iconCol,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.swap_horiz, size: 14, color: iconCol),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                _buildDivider(cardBorder),

                // Sinh trắc học & FaceID
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      _buildIconBadge(Icons.fingerprint_rounded, iconCol, isDark),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AppTheme.tr('Khóa sinh trắc học & FaceID', 'Biometrics & FaceID Login'),
                          style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (_isTogglingBiometric)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Switch(
                          value: _biometricLock,
                          activeThumbColor: Colors.white,
                          activeTrackColor: AppTheme.brandBlue,
                          onChanged: _biometricSupported ? _toggleBiometricLock : null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Nhóm 3: Hỗ trợ, Pháp lý & Phiên bản
          _buildGroupHeader(
            AppTheme.tr('Hỗ trợ, Pháp lý & Phiên bản', 'Support, Legal & App Info'),
            textCol,
          ),
          Container(
            decoration: _cardBox(isDark, cardBg, cardBorder),
            child: Column(
              children: [
                _buildSettingsTile(
                  icon: Icons.assignment_outlined,
                  title: AppTheme.tr('Danh sách phiếu yêu cầu hỗ trợ', 'Support Tickets'),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => const CustomerSupportTicketsScreen(),
                      ),
                    );
                  },
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.menu_book_outlined,
                  title: AppTheme.tr('Hướng dẫn sử dụng & Ghép nối', 'User & Pairing Guide'),
                  onTap: _showUserGuideSheet,
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.headset_mic_outlined,
                  title: AppTheme.tr('Tổng đài hỗ trợ kỹ thuật', 'Technical Support Hotline'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatHotlineDisplay(ApiConfig.runtimeSupportHotline),
                        style: TextStyle(
                          color: AppTheme.emeraldSuccess,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.call_rounded, size: 15, color: AppTheme.emeraldSuccess),
                    ],
                  ),
                  onTap: _callHotline,
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.privacy_tip_outlined,
                  title: AppTheme.tr('Chính sách bảo mật', 'Privacy Policy'),
                  onTap: () => _openExternalUrl(ApiConfig.runtimePrivacyUrl),
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.description_outlined,
                  title: AppTheme.tr('Điều khoản sử dụng', 'Terms of Service'),
                  onTap: () => _openExternalUrl(ApiConfig.runtimeTermsUrl),
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: iconCol,
                ),
                _buildDivider(cardBorder),
                _buildSettingsTile(
                  icon: Icons.system_update_rounded,
                  title: AppTheme.tr('Kiểm tra bản cập nhật', 'Check for Updates'),
                  onTap: _isCheckingUpdate ? () {} : _handleCheckUpdate,
                  isDark: isDark,
                  textCol: textCol,
                  iconCol: AppTheme.brandBlue,
                  trailing: _isCheckingUpdate
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.brandBlue,
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _currentVersionText,
                              style: TextStyle(
                                color: isDark
                                    ? AppTheme.cyanAccent
                                    : AppTheme.lightTextSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 13,
                              color: AppTheme.brandBlue,
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Nút Đăng xuất
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.roseDanger,
                side: const BorderSide(color: AppTheme.roseDanger, width: 1.2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _isLoggingOut
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.roseDanger,
                      ),
                    )
                  : const Icon(Icons.logout_rounded, size: 20),
              label: Text(
                _isLoggingOut
                    ? AppTheme.tr('ĐANG ĐĂNG XUẤT...', 'SIGNING OUT...')
                    : AppTheme.tr('ĐĂNG XUẤT TÀI KHOẢN', 'SIGN OUT'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                  letterSpacing: 0.5,
                ),
              ),
              onPressed: _isLoggingOut ? null : _showLogoutDialog,
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  BoxDecoration _cardBox(bool isDark, Color cardBg, Color cardBorder) {
    return BoxDecoration(
      color: cardBg,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: cardBorder),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  Widget _buildGroupHeader(String title, Color textCol) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          color: textCol.withValues(alpha: 0.8),
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _buildIconBadge(IconData icon, Color iconCol, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: iconCol.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: iconCol, size: 18),
    );
  }

  Widget _buildSettingsTile({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    required bool isDark,
    required Color textCol,
    required Color iconCol,
    Widget? trailing,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            _buildIconBadge(icon, iconCol, isDark),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            trailing ??
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildDivider(Color cardBorder) {
    return Divider(color: cardBorder, height: 1, indent: 54);
  }
}
