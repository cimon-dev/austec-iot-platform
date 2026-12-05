import 'package:flutter/material.dart';
import 'dart:async';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/iot_gateway_client.dart';
import 'category_device_list_sheet.dart';
import 'roller_door_control_screen.dart';
import 'bms_landscape_screen.dart';
import 'smartmetter_detail_screen.dart';
import 'device_detail_screen.dart';
import 'device_management_center_screen.dart';
import '../../shop/screens/native_shop_screen.dart';
import '../../cskh/cskh.dart';
import '../../chat/screens/chat_hub_screen.dart';
import '../../provisioning/screens/provisioning_screen.dart';
import '../../settings/screens/app_settings_screen.dart';
import '../../profile/screens/user_profile_screen.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/app_update_service.dart';
import '../../../core/utils/app_toast.dart';

class OrbitalHubScreen extends StatefulWidget {
  const OrbitalHubScreen({super.key});

  @override
  State<OrbitalHubScreen> createState() => _OrbitalHubScreenState();
}

class _OrbitalHubScreenState extends State<OrbitalHubScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _pulseController;
  final IoTGatewayClient _gateway = IoTGatewayClient();
  int _selectedBottomNavIndex = 0;

  ChatDeviceItem? _cskhPrefilledDevice;
  String? _cskhPrefilledPrompt;

  void _handleConsultProduct(ProductItem product) {
    final chatDev = ChatDeviceItem(
      isOwned: false,
      deviceName: product.name,
      modelName: product.name,
      categoryTag: product.categoryTag,
      price: product.price,
      imageUrl: product.imagePath,
      specs: product.specs,
    );
    setState(() {
      _cskhPrefilledDevice = chatDev;
      _cskhPrefilledPrompt = AppTheme.tr(
        "Xin chào CSKH Austec! Tôi cần tư vấn và báo giá chi tiết về sản phẩm ${product.name}.",
        "Hello Austec Support! I would like consultation and pricing details for ${product.name}.",
      );
      _selectedBottomNavIndex =
          2; // Chuyển sang Tab CSKH Chat (Navbar giữ nguyên)
    });
  }

  // Thời gian thực
  late Timer _clockTimer;
  String _timeString = "";
  String _dateString = "";

  // Trạng thái nút chat CSKH kéo thả & vuốt đóng
  Offset? _chatButtonOffset;
  bool _isDraggingChat = false;
  double _chatDragDistance = 0.0;
  bool _isChatButtonDismissed = false;

  StreamSubscription? _deviceUpdateSub;
  StreamSubscription? _devicesRefreshedSub;
  List<dynamic> _realNotifications = [];
  Timer? _notiTimer;

  Future<void> _fetchNotifications() async {
    try {
      final res = await ApiClient().get('/api/notifications');
      if (res.success &&
          res.data != null &&
          res.data['notifications'] is List) {
        if (mounted) {
          setState(() {
            _realNotifications = res.data['notifications'];
          });
        }
      }
    } catch (e) {
      debugPrint("[OrbitalHubScreen] Error fetching notifications: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: AppMotion.normal,
    );

    final now = DateTime.now();
    _timeString =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}";
    _dateString =
        "${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}";

    _clockTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _updateClock());

    // Nạp thông báo thật từ API và định kỳ kiểm tra thông báo mới
    _fetchNotifications();
    _notiTimer = Timer.periodic(
        const Duration(seconds: 15), (_) => _fetchNotifications());

    // Lắng nghe luồng cập nhật thiết bị thời gian thực & Local Cache
    _deviceUpdateSub = _gateway.onDeviceUpdated.listen((_) {
      if (mounted) setState(() {});
    });
    _devicesRefreshedSub = _gateway.onDevicesRefreshed.listen((_) {
      if (mounted) setState(() {});
    });

    // Mỗi khi vào màn hình chính (sau đăng nhập hoặc mở lại app) -> reload toàn bộ hồ sơ + danh sách thiết bị (bắt thiết bị mới được chia sẻ)
    _gateway.reloadAllDevicesForCurrentUser(token: AuthService().token, forceProbe: true).then((_) {
      if (mounted) setState(() {});
    });

    // Bật đồng bộ trạng thái thiết bị liên tục (WebSocket + Polling dự phòng)
    _gateway.startRealtimeStatusSync();

    // Tự động kiểm tra bản cập nhật mới và hiển thị popup tải OTA nếu có
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          AppUpdateService().checkForUpdatesAndPrompt(context);
        }
      });
    });
  }

  void _updateClock() {
    final now = DateTime.now();
    if (mounted) {
      setState(() {
        _timeString =
            "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}";
        _dateString =
            "${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}";
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && AuthService().isLoggedIn) {
      // Mỗi khi người dùng quay lại ứng dụng -> reload toàn bộ hồ sơ, danh sách thiết bị (kể cả thiết bị mới chia sẻ) và quét trạng thái trực tiếp
      _fetchNotifications();
      _gateway.reloadAllDevicesForCurrentUser(token: AuthService().token, forceProbe: true).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    _clockTimer.cancel();
    _notiTimer?.cancel();
    _deviceUpdateSub?.cancel();
    _devicesRefreshedSub?.cancel();
    _gateway.stopRealtimeStatusSync();
    super.dispose();
  }

  void _toggleTheme() {
    AppTheme.toggleTheme();
    setState(() {});
  }

  void _toggleLanguage() {
    AppTheme.toggleLanguage();
    setState(() {});
  }

  void _openDeviceFromSearch(DeviceItem device) {
    Widget targetScreen;
    final upperHw = device.hardwareId.toUpperCase();
    if (device.category == DeviceCategory.rollerDoor) {
      targetScreen = RollerDoorControlScreen(device: device);
    } else if (device.category == DeviceCategory.dataAnalytics ||
        device.modelCode.toUpperCase().contains('BMS') ||
        upperHw.contains('BMS')) {
      targetScreen = BmsLandscapeScreen(device: device);
    } else if (device.category == DeviceCategory.energyManage ||
        device.modelCode.contains('SmartMetter') ||
        device.hardwareId.contains('SmartMetter')) {
      targetScreen = SmartMetterDetailScreen(device: device);
    } else {
      targetScreen = DeviceDetailScreen(device: device);
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => targetScreen));
  }

  void _openSearchDialog() {
    final isDark = AppTheme.isDarkMode;
    final controller = TextEditingController();
    final bgCol = AppTheme.dynamicSurface;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final borderCol = AppTheme.dynamicCardBorder;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final q = controller.text.trim().toLowerCase();
          final allDevices = _gateway.devices;
          final filtered = q.isEmpty
              ? allDevices
              : allDevices
                  .where((d) =>
                      d.name.toLowerCase().contains(q) ||
                      d.hardwareId.toLowerCase().contains(q) ||
                      d.roomName.toLowerCase().contains(q) ||
                      d.modelName.toLowerCase().contains(q))
                  .toList();

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.78,
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: bgCol,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                border: Border(top: BorderSide(color: borderCol, width: 1.2)),
              ),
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
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        AppTheme.tr('Tìm kiếm thiết bị', 'Search Devices'),
                        style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: subCol, size: 20),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: (_) => setSheetState(() {}),
                    style: TextStyle(color: textCol, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: AppTheme.tr(
                        'Nhập tên, mã phần cứng hoặc phòng...',
                        'Search by name, hardware ID or room...',
                      ),
                      hintStyle: TextStyle(color: subCol, fontSize: 13),
                      prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.brandBlue),
                      suffixIcon: q.isNotEmpty
                          ? IconButton(
                              icon: Icon(Icons.clear_rounded, color: subCol, size: 18),
                              onPressed: () {
                                controller.clear();
                                setSheetState(() {});
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: AppTheme.dynamicSurfaceRaised,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: borderCol),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: borderCol),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.brandBlue, width: 1.4),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    AppTheme.tr(
                      '${filtered.length} thiết bị phù hợp',
                      '${filtered.length} matching device(s)',
                    ),
                    style: TextStyle(color: subCol, fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(Icons.devices_other_rounded, size: 36, color: subCol.withValues(alpha: 0.6)),
                            const SizedBox(height: 8),
                            Text(
                              allDevices.isEmpty
                                  ? AppTheme.tr(
                                      'Bạn chưa có thiết bị nào được ghép nối',
                                      'No paired devices yet',
                                    )
                                  : AppTheme.tr(
                                      'Không tìm thấy thiết bị phù hợp với "$q"',
                                      'No devices matched "$q"',
                                    ),
                              style: TextStyle(color: subCol, fontSize: 13),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final dev = filtered[idx];
                          return InkWell(
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _openDeviceFromSearch(dev);
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: borderCol),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: AppTheme.brandBlue.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _getCategoryFallbackIcon(dev.category),
                                      color: AppTheme.brandBlue,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          dev.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textCol,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${dev.hardwareId} • ${dev.roomName}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: subCol, fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: (dev.isOnline
                                              ? AppTheme.emeraldSuccess
                                              : AppTheme.textMuted)
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      dev.isOnline
                                          ? AppTheme.tr('Trực tuyến', 'Online')
                                          : AppTheme.tr('Ngoại tuyến', 'Offline'),
                                      style: TextStyle(
                                        color: dev.isOnline
                                            ? AppTheme.emeraldSuccess
                                            : subCol,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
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
          );
        },
      ),
    );
  }

  void _openCategoryDevices(CategoryMeta categoryMeta) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => CategoryDeviceListSheet(categoryMeta: categoryMeta),
    );
  }

  IconData _getNotiIcon(String? category) {
    switch (category) {
      case 'OTA_UPDATE':
        return Icons.system_update_rounded;
      case 'MAINTENANCE':
        return Icons.build_circle_rounded;
      case 'ALERT':
        return Icons.warning_amber_rounded;
      case 'PROMO':
        return Icons.card_giftcard_rounded;
      case 'AD_BANNER':
        return Icons.campaign_rounded;
      default:
        return Icons.notifications_active_rounded;
    }
  }

  Color _getNotiColor(String? category) {
    switch (category) {
      case 'OTA_UPDATE':
        return AppTheme.cyanAccent;
      case 'MAINTENANCE':
        return AppTheme.amberWarning;
      case 'ALERT':
        return Colors.redAccent;
      case 'PROMO':
        return AppTheme.emeraldSuccess;
      case 'AD_BANNER':
        return AppTheme.brandBlue;
      default:
        return AppTheme.brandBlue;
    }
  }

  String _resolveNotiMediaUrl(dynamic raw) {
    final s = raw?.toString().trim() ?? '';
    if (s.isEmpty) return '';
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    return '${ApiConfig.baseUrl}${s.startsWith('/') ? s : '/$s'}';
  }

  String _getNotiBadgeLabel(Map<String, dynamic> noti) {
    final meta = noti['metadata'];
    if (meta is Map && (meta['badgeText']?.toString().trim().isNotEmpty ?? false)) {
      return meta['badgeText'].toString().trim();
    }
    switch (noti['campaignType']?.toString()) {
      case 'NEW_DEVICE':
        return AppTheme.tr('Thiết bị mới', 'New Device');
      case 'PROMO_BANNER':
        return AppTheme.tr('Quảng cáo', 'Promo');
      case 'CAMPAIGN':
        return AppTheme.tr('Chiến dịch', 'Campaign');
      default:
        return '';
    }
  }

  Future<void> _handleNotiAction(Map<String, dynamic> noti) async {
    final actionType = noti['actionType']?.toString() ?? 'NONE';
    final actionValue = noti['actionValue']?.toString().trim() ?? '';
    final title = noti['title']?.toString() ?? 'chương trình ưu đãi';

    if (actionType == 'OPEN_SHOP') {
      if (mounted) {
        setState(() => _selectedBottomNavIndex = 1);
      }
      return;
    }

    if (actionType == 'OPEN_CHAT') {
      if (mounted) {
        setState(() {
          _cskhPrefilledDevice = null;
          _cskhPrefilledPrompt = actionValue.isNotEmpty
              ? actionValue
              : 'Xin chào CSKH Austec! Tôi cần tư vấn thêm về: $title.';
          _selectedBottomNavIndex = 2;
        });
      }
      return;
    }

    if (actionType == 'OPEN_URL' && actionValue.isNotEmpty) {
      final uri = Uri.tryParse(actionValue);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        AppToast.showWarning('Không thể mở liên kết này.');
      }
    }
  }

  void _openNotificationDetail(Map<String, dynamic> noti) {
    final isDark = AppTheme.isDarkMode;
    final title = noti['title']?.toString() ?? 'Thông báo hệ thống';
    final message = noti['message']?.toString() ?? '';
    final time = noti['sentAt']?.toString() ?? noti['createdAt']?.toString() ?? '';
    final bannerUrl = _resolveNotiMediaUrl(noti['bannerUrl']);
    final imageUrl = _resolveNotiMediaUrl(noti['imageUrl']);
    final mediaUrl = bannerUrl.isNotEmpty ? bannerUrl : imageUrl;
    final badgeLabel = _getNotiBadgeLabel(noti);
    final actionType = noti['actionType']?.toString() ?? 'NONE';
    final ctaLabel = (noti['ctaLabel']?.toString().trim().isNotEmpty ?? false)
        ? noti['ctaLabel'].toString().trim()
        : (actionType == 'OPEN_SHOP'
            ? 'Xem gian hàng'
            : actionType == 'OPEN_CHAT'
                ? 'Tư vấn ngay'
                : 'Tìm hiểu thêm');

    showDialog(
      context: context,
      builder: (dlgCtx) => Dialog(
        backgroundColor: isDark ? AppTheme.surface : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (mediaUrl.isNotEmpty)
                Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Image.network(
                        mediaUrl,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        errorBuilder: (_, __, ___) => Container(
                          color: AppTheme.dynamicSurfaceRaised,
                          child: const Center(
                            child: Icon(Icons.broken_image_outlined, color: AppTheme.textMuted, size: 36),
                          ),
                        ),
                      ),
                    ),
                    if (badgeLabel.isNotEmpty)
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
                            badgeLabel,
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: InkWell(
                        onTap: () => Navigator.of(dlgCtx).pop(),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close_rounded, color: Colors.white, size: 16),
                        ),
                      ),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: isDark ? Colors.white : AppTheme.lightTextPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (mediaUrl.isEmpty)
                          InkWell(
                            onTap: () => Navigator.of(dlgCtx).pop(),
                            child: Icon(Icons.close_rounded,
                                color: isDark ? AppTheme.textMuted : AppTheme.lightTextSecondary, size: 20),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      time,
                      style: TextStyle(
                        color: isDark ? AppTheme.textMuted : AppTheme.lightTextSecondary,
                        fontSize: 11,
                      ),
                    ),
                    if (message.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        message,
                        style: TextStyle(
                          color: isDark ? AppTheme.textSecondary : const Color(0xFF334155),
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(dlgCtx).pop(),
                          child: Text(
                            AppTheme.tr('Đóng', 'Close'),
                            style: TextStyle(color: isDark ? AppTheme.textMuted : AppTheme.lightTextSecondary),
                          ),
                        ),
                        if (actionType != 'NONE') ...[
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.brandBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () {
                              Navigator.of(dlgCtx).pop();
                              _handleNotiAction(noti);
                            },
                            icon: Icon(
                              actionType == 'OPEN_SHOP'
                                  ? Icons.storefront_rounded
                                  : actionType == 'OPEN_CHAT'
                                      ? Icons.support_agent_rounded
                                      : Icons.open_in_new_rounded,
                              size: 15,
                            ),
                            label: Text(ctaLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openNotificationCenter() {
    _fetchNotifications();
    final isDark = AppTheme.isDarkMode;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) => Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.80,
          ),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.surface : AppTheme.lightSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border(
                top: BorderSide(
                    color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder,
                    width: 1.2)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.textMuted : Colors.grey[400],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.notifications_active_rounded,
                          color: AppTheme.brandBlue, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        AppTheme.t("notifications"),
                        style: TextStyle(
                          color:
                              isDark ? Colors.white : AppTheme.lightTextPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (_realNotifications.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        AppTheme.tr(
                          "${_realNotifications.length} thông báo",
                          "${_realNotifications.length} items",
                        ),
                        style: TextStyle(
                          color: isDark ? const Color(0xFF60A5FA) : AppTheme.brandBlue,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // Danh sách thông báo thực từ API (hỗ trợ hình ảnh & banner quảng cáo)
              if (_realNotifications.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_none_rounded,
                          size: 40,
                          color: isDark ? AppTheme.textMuted : Colors.grey[400],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          AppTheme.tr("Không có thông báo mới", "No new notifications"),
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : AppTheme.lightTextPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _realNotifications.length,
                    itemBuilder: (context, index) {
                      final noti = Map<String, dynamic>.from(_realNotifications[index] as Map);
                      final title =
                          noti['title']?.toString() ?? 'Thông báo hệ thống';
                      final message = noti['message']?.toString() ?? '';
                      final time = noti['sentAt']?.toString() ??
                          noti['createdAt']?.toString() ??
                          '';
                      final category = noti['category']?.toString() ?? 'SYSTEM';
                      final isRead = noti['isRead'] == true;
                      final id = noti['id'];
                      final bannerUrl = _resolveNotiMediaUrl(noti['bannerUrl']);
                      final imageUrl = _resolveNotiMediaUrl(noti['imageUrl']);
                      final badgeLabel = _getNotiBadgeLabel(noti);
                      final actionType = noti['actionType']?.toString() ?? 'NONE';
                      final ctaLabel = (noti['ctaLabel']?.toString().trim().isNotEmpty ?? false)
                          ? noti['ctaLabel'].toString().trim()
                          : (actionType == 'OPEN_SHOP'
                              ? 'Xem gian hàng'
                              : actionType == 'OPEN_CHAT'
                                  ? 'Tư vấn ngay'
                                  : 'Xem thêm');

                      void markReadAndOpen() {
                        if (!isRead && id != null) {
                          ApiClient().put('/api/notifications/$id/read');
                          setSheetState(() {
                            _realNotifications[index]['isRead'] = true;
                          });
                          setState(() {
                            _realNotifications[index]['isRead'] = true;
                          });
                        }
                        Navigator.of(ctx).pop();
                        _openNotificationDetail(noti);
                      }

                      return InkWell(
                        onTap: markReadAndOpen,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppTheme.background
                                : AppTheme.lightBackground,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isRead
                                  ? (isDark
                                      ? AppTheme.cardBorder
                                      : AppTheme.lightBorder)
                                  : AppTheme.brandBlue.withValues(alpha: 0.45),
                              width: isRead ? 1.0 : 1.3,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Banner quảng cáo khổ ngang nếu có
                              if (bannerUrl.isNotEmpty)
                                Stack(
                                  children: [
                                    AspectRatio(
                                      aspectRatio: 16 / 7.5,
                                      child: Image.network(
                                        bannerUrl,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                      ),
                                    ),
                                    if (badgeLabel.isNotEmpty)
                                      Positioned(
                                        top: 8,
                                        left: 8,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: AppTheme.brandBlue,
                                            borderRadius: BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),

                              Padding(
                                padding: const EdgeInsets.all(11),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (bannerUrl.isEmpty && imageUrl.isNotEmpty) ...[
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          imageUrl,
                                          width: 52,
                                          height: 52,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Container(
                                            width: 52,
                                            height: 52,
                                            color: AppTheme.brandBlue.withValues(alpha: 0.1),
                                            child: Icon(_getNotiIcon(category), color: _getNotiColor(category), size: 22),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                    ] else if (bannerUrl.isEmpty) ...[
                                      Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: _getNotiColor(category)
                                              .withValues(alpha: 0.12),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          _getNotiIcon(category),
                                          color: _getNotiColor(category),
                                          size: 18,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              if (bannerUrl.isEmpty && badgeLabel.isNotEmpty) ...[
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                  margin: const EdgeInsets.only(right: 6),
                                                  decoration: BoxDecoration(
                                                    color: AppTheme.brandBlue.withValues(alpha: 0.14),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    badgeLabel,
                                                    style: TextStyle(
                                                      color: isDark ? const Color(0xFF60A5FA) : AppTheme.brandBlue,
                                                      fontSize: 9,
                                                      fontWeight: FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              Expanded(
                                                child: Text(
                                                  title,
                                                  style: TextStyle(
                                                    color: isDark
                                                        ? Colors.white
                                                        : AppTheme.lightTextPrimary,
                                                    fontSize: 12.5,
                                                    fontWeight: isRead
                                                        ? FontWeight.w600
                                                        : FontWeight.w700,
                                                  ),
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (!isRead)
                                                Container(
                                                  width: 7,
                                                  height: 7,
                                                  margin: const EdgeInsets.only(left: 6),
                                                  decoration: const BoxDecoration(
                                                    color: AppTheme.brandBlue,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                            ],
                                          ),
                                          if (message.isNotEmpty && message != title) ...[
                                            const SizedBox(height: 3),
                                            Text(
                                              message,
                                              style: TextStyle(
                                                color: isDark
                                                    ? AppTheme.textMuted
                                                    : AppTheme.lightTextSecondary,
                                                fontSize: 11.5,
                                                height: 1.3,
                                              ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                          const SizedBox(height: 6),
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                time,
                                                style: TextStyle(
                                                  color: isDark
                                                      ? AppTheme.textMuted.withValues(alpha: 0.7)
                                                      : Colors.grey[500],
                                                  fontSize: 10,
                                                ),
                                              ),
                                              if (actionType != 'NONE')
                                                InkWell(
                                                  onTap: () {
                                                    if (!isRead && id != null) {
                                                      ApiClient().put('/api/notifications/$id/read');
                                                      _realNotifications[index]['isRead'] = true;
                                                    }
                                                    Navigator.of(ctx).pop();
                                                    _handleNotiAction(noti);
                                                  },
                                                  borderRadius: BorderRadius.circular(6),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: AppTheme.brandBlue,
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      ctaLabel,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final screenSize = MediaQuery.of(context).size;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: bgCol,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                // NỘI DUNG CHÍNH (THEO TAB ĐƯỢC CHỌN)
                Expanded(
                  child: _selectedBottomNavIndex == 0
                      ? _buildControlPageWithBackground(isDark)
                      : _selectedBottomNavIndex == 1
                          ? NativeShopScreen(
                              onConsultProduct: _handleConsultProduct)
                          : _selectedBottomNavIndex == 2
                              ? ChatHubScreen(
                                  prefilledDevice: _cskhPrefilledDevice,
                                  prefilledPrompt: _cskhPrefilledPrompt,
                                  onConsultProduct: _handleConsultProduct,
                                )
                              : AppSettingsScreen(
                                  onThemeChanged: _toggleTheme,
                                  onLanguageChanged: _toggleLanguage,
                                ),
                ),

                // BOTTOM NAVIGATION BAR (Flush tràn viền, không khung pill bao quanh)
                _buildBottomNavBar(isDark),
              ],
            ),
          ),

          // NÚT CSKH CHAT NỔI KÉO THẢ & VÙNG VUỐT ĐÓNG (NẰM TRÊN THANH ĐIỀU HƯỚNG ĐÁY)
          if (_selectedBottomNavIndex == 0) ...[
            _buildDismissZone(screenSize, bottomInset),
            _buildFloatingChatBubble(screenSize, bottomInset, isDark),
          ],
        ],
      ),
    );
  }

  // Trang điều khiển chính: Khôi phục nền đặc trưng AUSTEC + lớp phủ đồng bộ Dark / Light Mode
  Widget _buildControlPageWithBackground(bool isDark) {
    return Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            "assets/austec_banner_new.png",
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) {
              return Container(color: AppTheme.dynamicBackground);
            },
          ),
        ),
        Positioned.fill(
          child: Container(
            color: Colors.black.withValues(alpha: isDark ? 0.65 : 0.45),
          ),
        ),
        Column(
          children: [
            _buildPureHeroBanner(isDark),
            _buildUserProfileAndControlCard(isDark),
            _buildHardwareExpiryAlertStrip(isDark),
            Expanded(
              child: _buildFixedHubLayout(isDark),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHardwareExpiryAlertStrip(bool isDark) {
    final devices = IoTGatewayClient().devices;
    final expiredCount = devices.where((d) => d.isExpired).length;
    final soonDevices = devices.where((d) => d.isExpiringSoon).toList();
    if (expiredCount == 0 && soonDevices.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDanger = expiredCount > 0;
    final minDays = soonDevices
        .map((d) => d.daysRemaining ?? 30)
        .fold<int>(30, (a, b) => a < b ? a : b);
    final label = isDanger
        ? AppTheme.tr(
            'Có $expiredCount thiết bị đã hết hạn phần cứng — chạm để xem & liên hệ CSKH',
            '$expiredCount device(s) hardware expired — tap to view & contact support',
          )
        : AppTheme.tr(
            'Có ${soonDevices.length} thiết bị sắp hết hạn (còn $minDays ngày) — chạm để xem',
            '${soonDevices.length} device(s) expiring soon ($minDays d left) — tap to view',
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 3, 14, 2),
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DeviceManagementCenterScreen()),
          );
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: (isDanger ? AppTheme.roseDanger : Colors.amber.shade700).withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                isDanger ? Icons.error_outline_rounded : Icons.schedule_rounded,
                color: Colors.white,
                size: 16,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 17),
            ],
          ),
        ),
      ),
    );
  }

  // 1. Ảnh quảng bá độc lập (Pure Hero Banner) ở trên cùng: Chiều cao bằng khoảng 3/4 so với trước, dạng cover full khung chứa không che khuất phía dưới
  Widget _buildPureHeroBanner(bool isDark) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF141417).withValues(alpha: 0.45)
            : Colors.white.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF27272A) : const Color(0xFFCBD5E1),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: AspectRatio(
          aspectRatio: 800 /
              (450 *
                  0.75), // Giảm chiều cao xuống khoảng 3/4 để thoáng không gian bên dưới
          child: Image.asset(
            "assets/header.png",
            width: double.infinity,
            fit: BoxFit.cover, // Full hình trong khung chứa tương ứng
            alignment: Alignment.center,
            errorBuilder: (context, error, stackTrace) {
              return Container(
                color:
                    isDark ? const Color(0xFF141417) : const Color(0xFFE2E8F0),
              );
            },
          ),
        ),
      ),
    );
  }

  // Khối thông tin người dùng, lời chào & thời gian dạng trong suốt trên nền app
  Widget _buildUserProfileAndControlCard(bool isDark) {
    final user = AuthService().currentUser;
    final userName = user?.fullName ?? AppTheme.tr("Chủ nhà", "Homeowner");
    final userProvince = user?.province ?? "Hà Nội";
    final cardBorder = Colors.white.withValues(alpha: isDark ? 0.16 : 0.26);
    final cardBg = isDark
        ? Colors.black.withValues(alpha: 0.28)
        : Colors.black.withValues(alpha: 0.20);
    const textCol = Colors.white;
    const subTextCol = Color(0xFFCBD5E1);
    final pillBg = Colors.black.withValues(alpha: 0.30);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder, width: 1.0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  InkWell(
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const UserProfileScreen()),
                      );
                      if (mounted) setState(() {});
                    },
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withValues(alpha: 0.35),
                        border: Border.all(
                            color: AppTheme.cyanAccent.withValues(alpha: 0.65),
                            width: 1.4),
                      ),
                      child: ClipOval(
                        child: (user?.avatarUrl != null &&
                                user!.avatarUrl!.isNotEmpty)
                            ? Image.network(
                                user.avatarUrl!.startsWith('http')
                                    ? user.avatarUrl!
                                    : '${ApiConfig.baseUrl}${user.avatarUrl!}',
                                width: 34,
                                height: 34,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                    Icons.person_rounded,
                                    color: textCol,
                                    size: 18),
                              )
                            : const Icon(Icons.person_rounded,
                                color: textCol, size: 18),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "${AppTheme.t("welcome")}, $userName",
                        style: const TextStyle(
                          color: textCol,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          shadows: [
                            Shadow(
                                color: Colors.black54,
                                blurRadius: 4,
                                offset: Offset(0, 1)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          const Icon(Icons.location_on_outlined,
                              color: AppTheme.cyanAccent, size: 12),
                          const SizedBox(width: 3),
                          Text(
                            "$userProvince · 30°C",
                            style: AppTheme.tabular(
                              const TextStyle(
                                color: subTextCol,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),

              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _timeString,
                      style: AppTheme.tabular(
                        const TextStyle(
                          color: textCol,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFamily: "monospace",
                        ),
                      ),
                    ),
                    Text(
                      _dateString,
                      style: AppTheme.tabular(
                        const TextStyle(
                          color: subTextCol,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 7),
          Divider(color: cardBorder, height: 1),
          const SizedBox(height: 6),

          Row(
            children: [
              InkWell(
                onTap: _toggleTheme,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                        size: 13,
                        color: isDark ? AppTheme.cyanAccent : Colors.amber[300],
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isDark
                            ? (AppTheme.currentLang == "vi" ? "Tối" : "Dark")
                            : (AppTheme.currentLang == "vi" ? "Sáng" : "Light"),
                        style: const TextStyle(
                            color: textCol,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 6),

              InkWell(
                onTap: _toggleLanguage,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.translate_rounded, size: 13, color: AppTheme.cyanAccent),
                      const SizedBox(width: 4),
                      Text(
                        AppTheme.currentLang == "vi" ? "VI" : "EN",
                        style: const TextStyle(
                            color: textCol,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 4),

              IconButton(
                icon: const Icon(Icons.search_rounded, size: 18, color: textCol),
                tooltip: AppTheme.t("search_device"),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: _openSearchDialog,
              ),

              IconButton(
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.notifications_none_rounded,
                        size: 18, color: textCol),
                    if (_realNotifications.any((n) => n['isRead'] != true))
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: AppTheme.cyanAccent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                tooltip: AppTheme.t("notifications"),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: _openNotificationCenter,
              ),

              const Spacer(),

              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  minimumSize: const Size(0, 28),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                icon: const Icon(Icons.add_rounded, size: 14),
                label: Text(
                  AppTheme.currentLang == "vi" ? "Thêm thiết bị" : "Add device",
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w600),
                ),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (context) => const ProvisioningScreen()),
                  );
                  await _gateway.fetchDevicesFromBackend();
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 3. Bố Cục Tâm & Các Khối Xung Quanh CỐ ĐỊNH (Tâm Nhà Của Tôi & 7 Danh Mục Xung Quanh)
  Widget _buildFixedHubLayout(bool isDark) {
    final categories = _gateway.categories;
    final textCol = Colors.white;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final center = Offset(w / 2, h / 2 - 8);

        return Stack(
          alignment: Alignment.center,
          children: [
            // 1. Tâm "NHÀ CỦA TÔI" & Các vòng đồng tâm phát sáng
            Positioned(
              left: center.dx - 120,
              top: center.dy - 120,
              width: 240,
              height: 240,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final pulseVal = _pulseController.value;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      // Vòng ngoài lớn (Subtle monochrome ring)
                      Container(
                        width: 220 + pulseVal * 8,
                        height: 220 + pulseVal * 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: (isDark ? Colors.white : Colors.black)
                                .withValues(alpha: 0.08 + pulseVal * 0.05),
                            width: 1.0,
                          ),
                        ),
                      ),
                      // Vòng nhỡ
                      Container(
                        width: 170,
                        height: 170,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: (isDark ? Colors.white : Colors.black)
                                .withValues(alpha: 0.12),
                            width: 1.0,
                          ),
                        ),
                      ),
                      // Lõi trung tâm Nhà Của Tôi (gọn hơn + điểm nhấn xanh Austec)
                      Container(
                        width: 112,
                        height: 112,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: isDark
                                ? const [Color(0xFF1E293B), Color(0xFF0F172A)]
                                : const [Color(0xFFFFFFFF), Color(0xFFEFF6FF)],
                          ),
                          border: Border.all(
                            color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.55 : 0.45),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.brandBlue
                                  .withValues(alpha: isDark ? 0.28 : 0.14),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.home_work_rounded,
                              color: isDark ? AppTheme.cyanAccent : AppTheme.brandBlue,
                              size: 32,
                            ),
                            const SizedBox(height: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF090A0C)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppTheme.brandBlue.withValues(alpha: 0.35),
                                  width: 1.0,
                                ),
                              ),
                              child: Text(
                                AppTheme.t("my_home"),
                                style: TextStyle(
                                  color: isDark ? Colors.white : AppTheme.brandBlue,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),

            // 2. Các Khối Danh Mục Xung Quanh CỐ ĐỊNH (Thon gọn, tự co giãn nhẹ trên màn hình nhỏ)
            ...categories.map((cat) {
              final catDevices = _gateway.getDevicesByCategory(cat.category);
              final double scaleX = (w / 375.0).clamp(0.84, 1.0);
              final posX = center.dx + (cat.offsetX * scaleX) - 41;
              final posY = center.dy + cat.offsetY - 36;

              return Positioned(
                left: posX,
                top: posY,
                child: _buildFixedCategorySphere(
                    cat, catDevices.length, isDark, textCol),
              );
            }),
          ],
        );
      },
    );
  }

  // Khối danh mục thon gọn hơn (82x66), icon xanh hài hòa
  Widget _buildFixedCategorySphere(
      CategoryMeta cat, int deviceCount, bool isDark, Color textCol) {
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : const Color(0xFFCBD5E1);

    return InkWell(
      onTap: () => _openCategoryDevices(cat),
      borderRadius: BorderRadius.circular(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 82,
            height: 66,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF141821).withValues(alpha: 0.90)
                  : Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor, width: 1.1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Image.asset(
                    cat.assetPath,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) {
                      return Icon(_getCategoryFallbackIcon(cat.category),
                          color: isDark ? AppTheme.cyanAccent : AppTheme.brandBlue,
                          size: 20);
                    },
                  ),
                ),
                const SizedBox(height: 3),
                Builder(
                  builder: (_) {
                    final label = cat.localizedTitle(multiline: true);
                    final lineCount = label.contains('\n') ? 2 : 1;
                    return SizedBox(
                      width: double.infinity,
                      height: 22,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.center,
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: lineCount,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                            height: 1.12,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 3),

          // Huy hiệu số lượng thiết bị
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: deviceCount > 0
                  ? (isDark
                      ? const Color(0xFF1E3A8A).withValues(alpha: 0.55)
                      : const Color(0xFFEFF6FF))
                  : (isDark
                      ? Colors.black.withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.85)),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: deviceCount > 0
                    ? AppTheme.brandBlue.withValues(alpha: 0.45)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : const Color(0xFFCBD5E1)),
                width: 1,
              ),
            ),
            child: Text(
              "$deviceCount ${AppTheme.t("devices")}",
              style: TextStyle(
                color: deviceCount > 0
                    ? (isDark ? const Color(0xFF93C5FD) : AppTheme.brandBlue)
                    : (isDark
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFF475569)),
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _getCategoryFallbackIcon(DeviceCategory category) {
    switch (category) {
      case DeviceCategory.rollerDoor:
        return Icons.roller_shades_closed_outlined;
      case DeviceCategory.energyManage:
        return Icons.electric_meter_rounded;
      case DeviceCategory.environment:
        return Icons.cloud_outlined;
      case DeviceCategory.othersControl:
        return Icons.developer_board_rounded;
      case DeviceCategory.dataAnalytics:
        return Icons.analytics_outlined;
      case DeviceCategory.lightSwitch:
        return Icons.lightbulb_outline_rounded;
      case DeviceCategory.camera:
        return Icons.videocam_outlined;
    }
  }

  // 1. Vùng nhả đáy màn hình để đóng nút chat CSKH (Nằm phía trên thanh điều hướng đáy)
  Widget _buildDismissZone(Size screenSize, double bottomInset) {
    if (!_isDraggingChat || _isChatButtonDismissed) {
      return const SizedBox.shrink();
    }

    final dismissBottom = 72.0 + bottomInset;
    final currentOffset = _chatButtonOffset ??
        Offset(
            screenSize.width - 68, screenSize.height - (dismissBottom + 100));
    final isOver = currentOffset.dy > screenSize.height - (dismissBottom + 64);

    return Positioned(
      bottom: dismissBottom,
      left: screenSize.width / 2 - 75,
      child: IgnorePointer(
        ignoring: true,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 150,
          height: 48,
          decoration: BoxDecoration(
            color: isOver
                ? const Color(0xFFDC2626).withValues(alpha: 0.95)
                : Colors.black.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isOver ? Colors.white : Colors.white24,
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: (isOver ? const Color(0xFFDC2626) : Colors.black)
                    .withValues(alpha: 0.5),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.close_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 6),
              Text(
                AppTheme.tr("Thả để đóng", "Drop to hide"),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 2. Nút Chat CSKH Nổi Kéo Thả Tự Do & Hút Mép Màn Hình
  Widget _buildFloatingChatBubble(
      Size screenSize, double bottomInset, bool isDark) {
    if (_isChatButtonDismissed) return const SizedBox.shrink();

    final dismissBottom = 72.0 + bottomInset;
    final defaultOffset = Offset(
        screenSize.width - 68, screenSize.height - (dismissBottom + 100));
    final currentOffset = _chatButtonOffset ?? defaultOffset;
    final isOverDismissZone = _isDraggingChat &&
        (currentOffset.dy > screenSize.height - (dismissBottom + 64));

    return Positioned(
      left: currentOffset.dx,
      top: currentOffset.dy,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          setState(() {
            _isDraggingChat = true;
            _chatDragDistance = 0.0;
          });
        },
        onPanUpdate: (details) {
          _chatDragDistance += details.delta.distance;
          setState(() {
            final newX = currentOffset.dx + details.delta.dx;
            final newY = currentOffset.dy + details.delta.dy;
            _chatButtonOffset = Offset(
              newX.clamp(12.0, screenSize.width - 64),
              newY.clamp(60.0, screenSize.height - (dismissBottom + 16)),
            );
          });
        },
        onPanEnd: (_) {
          if (isOverDismissZone) {
            setState(() {
              _isChatButtonDismissed = true;
              _isDraggingChat = false;
              _chatDragDistance = 0.0;
            });
            AppToast.showInfo(AppTheme.tr(
              "Đã ẩn nút CSKH. Bạn có thể mở lại tại tab Tin nhắn.",
              "Support shortcut hidden. You can reopen it in the Chat tab.",
            ));
          } else {
            // Snap to nearest side edge (left or right)
            final snapX = (currentOffset.dx + 26 < screenSize.width / 2)
                ? 16.0
                : (screenSize.width - 68);
            setState(() {
              _chatButtonOffset = Offset(
                  snapX,
                  currentOffset.dy
                      .clamp(80.0, screenSize.height - (dismissBottom + 70)));
              _isDraggingChat = false;
              _chatDragDistance = 0.0;
            });
          }
        },
        onTap: () {
          // Chỉ mở tab Tin nhắn CSKH nếu chạm nhẹ tại chỗ (không phải đang kéo thả)
          if (!_isDraggingChat && _chatDragDistance < 8.0) {
            setState(() {
              _selectedBottomNavIndex = 2; // Chuyển sang Tab CSKH Chat
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: AppTheme.brandBlue,
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.35),
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: AppTheme.brandBlue.withValues(alpha: 0.4),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Center(
            child: Icon(
              Icons.support_agent_rounded,
              color: Colors.white,
              size: 25,
            ),
          ),
        ),
      ),
    );
  }

  // 3. Bottom Navigation Bar (4 Tab: Điều khiển, Gian hàng, Tin nhắn, Cài đặt) - Gọn gàng, loại bỏ viền bao quanh
  Widget _buildBottomNavBar(bool isDark) {
    final bg = isDark ? const Color(0xFF141417) : Colors.white;
    final topBorder =
        isDark ? const Color(0xFF27272A) : const Color(0xFFE2E8F0);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: topBorder, width: 1.0)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildNavItem(
                  0, Icons.grid_view_rounded, AppTheme.t("control"), isDark),
              _buildNavItem(
                  1, Icons.storefront_rounded, AppTheme.t("shop"), isDark),
              _buildNavItem(2, Icons.forum_rounded, AppTheme.t("chat"), isDark),
              _buildNavItem(
                  3,
                  Icons.settings_rounded,
                  AppTheme.currentLang == 'vi' ? "Cài đặt" : "Settings",
                  isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, IconData icon, String label, bool isDark) {
    final isSelected = _selectedBottomNavIndex == index;
    final activeTextColor = AppTheme.dynamicAccent;
    final inactiveTextColor =
        isDark ? const Color(0xFF71717A) : const Color(0xFF94A3B8);

    return InkWell(
      onTap: () {
        setState(() {
          _selectedBottomNavIndex = index;
          if (index == 2) {
            _isChatButtonDismissed =
                false; // Phục hồi nút chat khi người dùng vào tab Chat
          }
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isSelected ? activeTextColor : inactiveTextColor,
              size: 22,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? activeTextColor : inactiveTextColor,
                fontSize: 10.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
