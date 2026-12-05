import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/austec_ui.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/services/auth_service.dart';
import '../../family_sharing/screens/family_sharing_screen.dart';
import 'device_settings_screen.dart';
import 'roller_door_control_screen.dart';
import 'smartmetter_detail_screen.dart';
import 'bms_landscape_screen.dart';
import 'device_detail_screen.dart';

class DeviceManagementCenterScreen extends StatefulWidget {
  const DeviceManagementCenterScreen({super.key});

  @override
  State<DeviceManagementCenterScreen> createState() => _DeviceManagementCenterScreenState();
}

class _DeviceManagementCenterScreenState extends State<DeviceManagementCenterScreen> {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  String _selectedCategoryFilter = "ALL";
  bool _isClosingAllDoors = false;
  bool _isRefreshing = false;
  StreamSubscription<DeviceItem>? _deviceUpdateSub;

  @override
  void initState() {
    super.initState();
    _deviceUpdateSub = _gateway.onDeviceUpdated.listen((_) {
      if (mounted) setState(() {});
    });
    _refreshDevices();
  }

  Future<void> _refreshDevices() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await _gateway.fetchDevicesFromBackend();
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  @override
  void dispose() {
    _deviceUpdateSub?.cancel();
    super.dispose();
  }

  void _showRenameDialog(DeviceItem device) {
    final controller = TextEditingController(text: device.name);
    final isDark = AppTheme.isDarkMode;
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => AlertDialog(
          backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
          title: Text(
            AppTheme.tr("Đổi tên thiết bị", "Rename Device"),
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "${AppTheme.tr('Mã phần cứng', 'Hardware ID')}: ${device.hardwareId}",
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.black87,
                  fontSize: 11,
                  fontFamily: "monospace",
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                enabled: !isSaving,
                autofocus: true,
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
                decoration: InputDecoration(
                  labelText: AppTheme.tr("Tên hiển thị mới", "New display name"),
                  labelStyle: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: isDark ? AppTheme.cardBorder : Colors.grey[300]!),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: isDark ? Colors.white : Colors.black),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.of(dlgCtx).pop(),
              child: Text(AppTheme.tr("Hủy", "Cancel")),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.brandBlue,
                foregroundColor: Colors.white,
              ),
              onPressed: isSaving
                  ? null
                  : () async {
                      final newName = controller.text.trim();
                      if (newName.isEmpty) return;
                      setDlgState(() => isSaving = true);
                      final ok = await _gateway.updateDeviceName(device.hardwareId, newName);
                      if (dlgCtx.mounted) Navigator.of(dlgCtx).pop();
                      if (mounted) {
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok
                                  ? AppTheme.tr("Đã đổi tên thiết bị thành công!", "Device renamed successfully!")
                                  : AppTheme.tr("Đã cập nhật tên thiết bị.", "Device name updated."),
                            ),
                            backgroundColor: ok ? AppTheme.emeraldSuccess : AppTheme.brandBlue,
                          ),
                        );
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(AppTheme.tr("Lưu thay đổi", "Save")),
            ),
          ],
        ),
      ),
    );
  }

  void _showAssignRoomDialog(DeviceItem device) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : Colors.black;
    final rooms = [
      AppTheme.tr("Mặt tiền nhà phố", "Front Entrance"),
      AppTheme.tr("Gara tầng 1", "Ground Garage"),
      AppTheme.tr("Phòng khách", "Living Room"),
      AppTheme.tr("Sân thượng", "Rooftop"),
      AppTheme.tr("Kho hàng", "Warehouse"),
    ];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
        title: Text(
          AppTheme.tr("Gán Khu Vực / Vị Trí", "Assign Area / Room"),
          style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: rooms.map((room) {
            final isCurrent = device.roomName == room;
            return ListTile(
              title: Text(room, style: TextStyle(color: textCol, fontSize: 13)),
              trailing: isCurrent ? Icon(Icons.check, color: AppTheme.brandBlue) : null,
              onTap: () async {
                setState(() => device.roomName = room);
                Navigator.of(ctx).pop();
                await IoTGatewayClient().updateDeviceLocation(device.hardwareId, room);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(AppTheme.tr(
                        "Đã lưu khu vực '$room'",
                        "Saved location '$room'",
                      )),
                    ),
                  );
                }
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  List<DeviceItem> _getControllableDoors() {
    return _gateway.devices.where((d) {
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
    final doors = _getControllableDoors();
    if (doors.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr(
            "Chưa có thiết bị cửa cuốn hoặc âm tường nào để đóng.",
            "No controllable roller or wall-mounted doors found.",
          )),
          backgroundColor: AppTheme.amberWarning,
        ),
      );
      return;
    }

    final isDark = AppTheme.isDarkMode;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: AppTheme.crimsonDanger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                AppTheme.tr("ĐÓNG KHẨN CẤP TOÀN BỘ CỬA", "EMERGENCY CLOSE ALL DOORS"),
                style: const TextStyle(color: AppTheme.crimsonDanger, fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          AppTheme.tr(
            "Hệ thống sẽ gửi lệnh ĐÓNG đồng loạt đến toàn bộ ${doors.length} thiết bị cửa cuốn & âm tường của bạn. Bạn có chắc chắn?",
            "This will send a CLOSE command to all ${doors.length} roller & wall-mounted doors. Continue?",
          ),
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppTheme.tr("Hủy", "Cancel")),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.crimsonDanger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppTheme.tr("Xác nhận Đóng tất cả", "Confirm Close All")),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isClosingAllDoors = true);
    int okCount = 0;
    try {
      final results = await Future.wait(
        doors.map((dev) async {
          try {
            final res = await _gateway.sendCommand(
              hardwareId: dev.hardwareId,
              action: "CLOSE_DOOR",
            );
            return res.success;
          } catch (_) {
            return false;
          }
        }),
      );
      okCount = results.where((ok) => ok).length;
    } finally {
      if (mounted) setState(() => _isClosingAllDoors = false);
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppTheme.tr(
          "Đã gửi lệnh ĐÓNG khẩn cấp tới $okCount/${doors.length} cửa!",
          "Sent emergency CLOSE to $okCount/${doors.length} door(s)!",
        )),
        backgroundColor: okCount == doors.length ? AppTheme.emeraldSuccess : AppTheme.amberWarning,
      ),
    );
  }

  void _openDeviceControl(DeviceItem dev) {
    final upperHw = dev.hardwareId.toUpperCase();
    Widget target;
    if (dev.category == DeviceCategory.rollerDoor) {
      target = RollerDoorControlScreen(device: dev);
    } else if (dev.category == DeviceCategory.dataAnalytics ||
        dev.modelCode.toUpperCase().contains('BMS') ||
        upperHw.contains('BMS')) {
      target = BmsLandscapeScreen(device: dev);
    } else if (dev.category == DeviceCategory.energyManage ||
        dev.modelCode.contains('SmartMetter') ||
        dev.hardwareId.contains('SmartMetter')) {
      target = SmartMetterDetailScreen(device: dev);
    } else {
      target = DeviceDetailScreen(device: dev);
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => target));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    final allDevices = _gateway.devices;
    final onlineCount = allDevices.where((d) => d.isOnline).length;
    final doorCount = _getControllableDoors().length;
    final activeSubCount = allDevices.where((d) => !d.isExpired).length;

    final devices = _selectedCategoryFilter == "ALL"
        ? allDevices
        : allDevices.where((d) => d.category.name == _selectedCategoryFilter).toList();

    return RefreshIndicator(
      onRefresh: _refreshDevices,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Thẻ Người Quản Trị Hệ Thống
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF18181B) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cardBorder),
              ),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? const Color(0xFF27272A) : const Color(0xFFF4F4F5),
                      border: Border.all(color: cardBorder),
                    ),
                    child: Center(
                      child: Icon(Icons.shield_rounded, color: textCol, size: 24),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Builder(builder: (context) {
                      final currentUser = AuthService().currentUser;
                      final currentUserName = (currentUser != null && currentUser.fullName.isNotEmpty)
                          ? currentUser.fullName
                          : (currentUser?.email.isNotEmpty == true
                              ? currentUser!.email
                              : AppTheme.tr('Khách hàng Austec', 'Austec User'));
                      final currentUserContact =
                          (currentUser != null && currentUser.phoneNumber.isNotEmpty)
                              ? currentUser.phoneNumber
                              : (currentUser?.email ?? '');

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  currentUserName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: textCol,
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFF27272A) : const Color(0xFFF4F4F5),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: cardBorder),
                                ),
                                child: Text(
                                  AppTheme.tr("CHỦ SỞ HỮU", "OWNER"),
                                  style: TextStyle(
                                    color: isDark ? Colors.white70 : AppTheme.lightTextSecondary,
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            currentUserContact,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Thống kê KPI thực tế từ thiết bị người dùng
            Row(
              children: [
                Expanded(
                  child: _buildKpiBox(
                    title: AppTheme.tr("Tổng thiết bị", "Total Devices"),
                    value: "${allDevices.length}",
                    sub: AppTheme.tr("$onlineCount trực tuyến", "$onlineCount online"),
                    icon: Icons.devices_rounded,
                    color: textCol,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildKpiBox(
                    title: AppTheme.tr("Cửa điều khiển", "Smart Doors"),
                    value: "$doorCount",
                    sub: AppTheme.tr("Cuốn & âm tường", "Roller & wall"),
                    icon: Icons.roller_shades_closed_outlined,
                    color: textCol,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildKpiBox(
                    title: AppTheme.tr("Hạn phần cứng", "Hardware Valid"),
                    value: "$activeSubCount/${allDevices.length}",
                    sub: allDevices.any((d) => d.isExpired || d.isExpiringSoon)
                        ? AppTheme.tr("Có thiết bị cần chú ý", "Needs attention")
                        : AppTheme.tr("Đang hiệu lực", "In service"),
                    icon: Icons.verified_user_rounded,
                    color: allDevices.any((d) => d.isExpired)
                        ? AppTheme.roseDanger
                        : allDevices.any((d) => d.isExpiringSoon)
                            ? Colors.amber
                            : textCol,
                    isDark: isDark,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 3. Nút Tác Vụ Quản Trị Nhanh (Đóng khẩn cấp / Chuyển giao thật qua FamilySharingScreen)
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _isClosingAllDoors ? null : _triggerEmergencyCloseAllDoors,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF18181B) : const Color(0xFFF4F4F5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cardBorder),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_isClosingAllDoors)
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.amberWarning),
                            )
                          else
                            const Icon(Icons.roller_shades_closed_rounded, color: AppTheme.amberWarning, size: 16),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _isClosingAllDoors
                                  ? AppTheme.tr("Đang gửi lệnh đóng...", "Closing doors...")
                                  : AppTheme.tr("Đóng khẩn cấp toàn bộ cửa", "Close All Doors"),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const FamilySharingScreen()),
                    );
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF18181B) : const Color(0xFFF4F4F5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cardBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.qr_code_2_rounded, color: textCol, size: 16),
                        const SizedBox(width: 4),
                        Text(
                          AppTheme.tr("Chuyển nhượng", "Transfer"),
                          style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 4. Bộ lọc danh mục thiết bị
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip(
                    AppTheme.tr("Tất cả (${allDevices.length})", "All (${allDevices.length})"),
                    "ALL",
                    isDark,
                  ),
                  _buildFilterChip(AppTheme.tr("Cửa cuốn", "Doors"), "rollerDoor", isDark),
                  _buildFilterChip(AppTheme.tr("Ổ cắm & đèn", "Switches"), "lightSwitch", isDark),
                  _buildFilterChip("Camera", "camera", isDark),
                  _buildFilterChip(AppTheme.tr("Môi trường", "Climate"), "environment", isDark),
                  _buildFilterChip(AppTheme.tr("Năng lượng", "Energy"), "energyManage", isDark),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 5. Danh Sách Quản Trị Từng Thiết Bị
            if (devices.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    AppTheme.tr("Không có thiết bị nào trong mục này", "No devices in this category"),
                    style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 13),
                  ),
                ),
              )
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: devices.length,
                itemBuilder: (context, index) {
                  final dev = devices[index];
                  return _buildManagedDeviceCard(dev, isDark, textCol, cardBg, cardBorder);
                },
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiBox({
    required String title,
    required String value,
    required String sub,
    required IconData icon,
    required Color color,
    required bool isDark,
  }) {
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181B) : AppTheme.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? const Color(0xFF27272A) : AppTheme.lightBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                    fontSize: 10,
                  ),
                ),
              ),
              Icon(icon, color: textCol, size: 14),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
          ),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isDark ? AppTheme.textMuted : AppTheme.lightTextSecondary,
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String value, bool isDark) {
    final isSelected = _selectedCategoryFilter == value;
    final cardBorder = isDark ? const Color(0xFF27272A) : AppTheme.lightBorder;
    return GestureDetector(
      onTap: () => setState(() => _selectedCategoryFilter = value),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? Colors.white : Colors.black)
              : (isDark ? const Color(0xFF18181B) : AppTheme.lightSurface),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? (isDark ? Colors.white : Colors.black) : cardBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected
                ? (isDark ? Colors.black : Colors.white)
                : (isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildManagedDeviceCard(
    DeviceItem dev,
    bool isDark,
    Color textCol,
    Color cardBg,
    Color cardBorder,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF27272A) : const Color(0xFFF4F4F5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cardBorder),
                ),
                child: Icon(
                  dev.category == DeviceCategory.rollerDoor
                      ? Icons.roller_shades_closed_outlined
                      : dev.category == DeviceCategory.camera
                          ? Icons.videocam_rounded
                          : Icons.device_hub_rounded,
                  color: textCol,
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
                      style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 2),
                    DeviceOnlineStatusRow(
                      isOnline: dev.isOnline,
                      suffix: dev.roomName.isNotEmpty ? dev.roomName : null,
                      fontSize: 11,
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, size: 18),
                onSelected: (val) {
                  if (val == 'rename') _showRenameDialog(dev);
                  if (val == 'room') _showAssignRoomDialog(dev);
                  if (val == 'settings') {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (context) => DeviceSettingsScreen(device: dev)),
                    );
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(AppTheme.tr("Đổi tên hiển thị", "Rename device")),
                  ),
                  PopupMenuItem(
                    value: 'room',
                    child: Text(AppTheme.tr("Gán khu vực / phòng", "Assign room")),
                  ),
                  PopupMenuItem(
                    value: 'settings',
                    child: Text(AppTheme.tr("Cài đặt thiết bị", "Device settings")),
                  ),
                ],
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 8, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isDark ? AppTheme.surface.withValues(alpha: 0.5) : AppTheme.lightBackground,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dev.isOnline ? AppTheme.emeraldSuccess : Colors.grey,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      dev.isOnline ? "ON" : "OFF",
                      style: TextStyle(
                        color: dev.isOnline ? AppTheme.emeraldSuccess : Colors.grey,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Icon(Icons.person_outline_rounded, size: 12, color: textCol),
                    const SizedBox(width: 3),
                    Text(
                      dev.ownerName,
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black87,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Icon(
                      Icons.calendar_month_rounded,
                      size: 11,
                      color: dev.isExpired
                          ? AppTheme.roseDanger
                          : dev.isExpiringSoon
                              ? Colors.amber.shade700
                              : textCol,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      "${AppTheme.tr('Hạn', 'Exp')}: ${dev.expiryDateDisplay}",
                      style: TextStyle(
                        color: dev.isExpired
                            ? AppTheme.roseDanger
                            : dev.isExpiringSoon
                                ? Colors.amber.shade700
                                : (isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
                        fontSize: 9.5,
                        fontWeight: (dev.isExpired || dev.isExpiringSoon) ? FontWeight.w700 : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: dev.isExpired
                        ? AppTheme.roseDanger.withValues(alpha: 0.14)
                        : dev.isExpiringSoon
                            ? Colors.amber.withValues(alpha: 0.18)
                            : AppTheme.emeraldSuccess.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    dev.isPerpetual
                        ? AppTheme.tr("Phần cứng: Trọn đời", "Hardware: Lifetime")
                        : dev.isExpired
                            ? AppTheme.tr(
                                "Đã hết hạn phần cứng • Cần gia hạn",
                                "Hardware expired • Renewal needed",
                              )
                            : dev.isExpiringSoon
                                ? AppTheme.tr(
                                    "Sắp hết hạn (còn ${dev.daysRemaining ?? 0} ngày)",
                                    "Expiring soon (${dev.daysRemaining ?? 0}d left)",
                                  )
                                : AppTheme.tr("Phần cứng: Đang hiệu lực", "Hardware: Active"),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: dev.isExpired
                          ? AppTheme.roseDanger
                          : dev.isExpiringSoon
                              ? (isDark ? Colors.amber : Colors.amber.shade900)
                              : AppTheme.emeraldSuccess,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Row(
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFE4E4E7)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 28),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: Icon(Icons.tune_rounded, size: 13, color: textCol),
                    label: Text(
                      AppTheme.tr("Cài đặt", "Settings"),
                      style: TextStyle(color: textCol, fontSize: 10.5),
                    ),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (context) => DeviceSettingsScreen(device: dev)),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 28),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.settings_remote_rounded, size: 13),
                    label: Text(
                      AppTheme.tr("Điều khiển", "Control"),
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => _openDeviceControl(dev),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
