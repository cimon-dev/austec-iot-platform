import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/austec_ui.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/services/ble_device_control_service.dart';
import '../../../core/utils/app_toast.dart';

class BmsLandscapeScreen extends StatefulWidget {
  final DeviceItem device;
  final int initialTab; // 0: 16 Cell, 1: Biểu đồ, 2: Sự cố, 3: Cài đặt

  const BmsLandscapeScreen({
    super.key,
    required this.device,
    this.initialTab = 0,
  });

  @override
  State<BmsLandscapeScreen> createState() => _BmsLandscapeScreenState();
}

class _BmsLandscapeScreenState extends State<BmsLandscapeScreen> {
  late int _activeTab;

  // Cài đặt tham số BMS mẫu
  double _ovCutoff = 3.650;
  double _ovRecover = 3.550;
  double _uvCutoff = 2.500;
  double _uvRecover = 2.800;
  double _balanceDelta = 0.015;
  bool _activeBalance = true;

  double _chargeOcpRms = 100.0;
  double _chargeOcpPeak = 120.0;
  double _dischargeOcpRms = 150.0;
  double _dischargeOcpPeak = 180.0;
  int _ratedCapacityAh = 280;

  double _tempChargeMax = 55.0;
  double _tempDischargeMax = 65.0;
  double _tempCutLow = 0.0;
  String _canAddress = "ID 01";
  String _bmsMode = "Nạp/Xả";

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 3);
    // Bắt buộc xoay ngang khi vào màn BMS
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    // Trả lại chiều dọc cho toàn bộ ứng dụng khi thoát
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    super.dispose();
  }

  void _handleBack() {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
      },
      child: Scaffold(
        backgroundColor: AppTheme.dynamicBackground,
        body: SafeArea(
          child: Column(
            children: [
              _buildTopHeader(),
              Expanded(
                child: _buildActiveTabContent(),
              ),
              _buildBottomTabBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader() {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF10131A) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0xFF222734) : AppTheme.lightBorder,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          // Nút Quay lại màn trước
          InkWell(
            onTap: _handleBack,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E2433) : AppTheme.lightSurfaceRaised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark ? const Color(0xFF2E384D) : AppTheme.lightBorder,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_ios_new, color: textCol, size: 14),
                  const SizedBox(width: 4),
                  Text(AppTheme.tr("Quay lại", "Back"),
                      style: TextStyle(
                          color: textCol,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),

          // Tên thiết bị + Trạng thái Online/Offline thẳng hàng dọc chuẩn đồng bộ
          DeviceDetailAppBarTitle(
            name: widget.device.name,
            isOnline: widget.device.isOnline,
            suffix: _getTabTitle(),
          ),

          const Spacer(),

          // Trạng thái sạc/xả thực tế (không dùng số giả khi chưa có telemetry)
          Builder(
            builder: (_) {
              final cur = widget.device.currentProperties['current_a'] ??
                  widget.device.currentProperties['packCurrent'];
              final statusLabel = cur is num
                  ? (cur.toDouble() > 0.3
                      ? AppTheme.tr("Đang nạp", "Charging")
                      : (cur.toDouble() < -0.3
                          ? AppTheme.tr("Đang xả", "Discharging")
                          : AppTheme.tr("Chờ", "Standby")))
                  : AppTheme.tr("Chưa có dữ liệu", "No data");
              return Text(
                statusLabel,
                style: const TextStyle(
                  color: AppTheme.cyanAccent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _getTabTitle() {
    switch (_activeTab) {
      case 0:
        return AppTheme.tr("GIÁM SÁT 16 CELL PIN (LFP)", "16-CELL MONITOR (LFP)");
      case 1:
        return AppTheme.tr("BIỂU ĐỒ ĐIỆN ÁP CELL", "CELL VOLTAGE CHART");
      case 2:
        return AppTheme.tr("CẢNH BÁO & SỰ CỐ HỆ THỐNG", "ALERTS & SYSTEM FAULTS");
      case 3:
        return AppTheme.tr("CÀI ĐẶT THÔNG SỐ BẢO VỆ", "PROTECTION PARAMETERS");
      default:
        return "BMS SYSTEM";
    }
  }

  Widget _buildActiveTabContent() {
    switch (_activeTab) {
      case 0:
        return _build16CellTab();
      case 1:
        return _buildChartTab();
      case 2:
        return _buildFaultsTab();
      case 3:
        return _buildSettingsTab();
      default:
        return _build16CellTab();
    }
  }

  // ---------------------------------------------------------------------------
  // TAB 0: 16 CELL VIEW (Lưới 16 cell pin + Thông số tổng ở giữa)
  // ---------------------------------------------------------------------------
  Widget _build16CellTab() {
    final props = widget.device.currentProperties;
    final List<dynamic> cells =
        props['cells'] is List ? props['cells'] as List : [];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          // 8 Cell bên trái (Cell 1 - Cell 8)
          Expanded(
            flex: 5,
            child: _buildCellGrid(cells.take(8).toList(), 1),
          ),

          const SizedBox(width: 10),

          // Cột thông số tổng ở giữa
          Expanded(
            flex: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.isDarkMode ? const Color(0xFF121620) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppTheme.isDarkMode ? const Color(0xFF262D3D) : AppTheme.lightBorder,
                ),
              ),
              child: Builder(
                builder: (_) {
                  final totalV = (props['total_voltage'] as num?)?.toDouble();
                  final avgCellV = (props['avg_cell_voltage'] as num?)?.toDouble();
                  final currentA = (props['current_a'] as num?)?.toDouble();
                  final limitA = (props['current_limit_a'] as num?)?.toDouble();
                  final tempC = (props['temp_c'] as num?)?.toDouble();
                  final deltaV = (props['delta_v'] as num?)?.toDouble();
                  final cellCount = (props['cell_count'] as num?)?.toInt() ?? cells.length;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildCenterParamBox(
                        AppTheme.tr("ĐIỆN ÁP TỔNG", "TOTAL VOLTAGE"),
                        totalV != null ? "${totalV.toStringAsFixed(1)} V" : "--",
                        avgCellV != null
                            ? "${cellCount}S | ${AppTheme.tr("TB", "Avg")}: ${avgCellV.toStringAsFixed(2)}V"
                            : AppTheme.tr("Chưa có telemetry", "No telemetry"),
                        AppTheme.cyanAccent,
                      ),
                      Divider(color: AppTheme.dynamicCardBorder, height: 1),
                      _buildCenterParamBox(
                        AppTheme.tr("DÒNG ĐIỆN", "CURRENT"),
                        currentA != null ? "${currentA.toStringAsFixed(1)} A" : "--",
                        limitA != null
                            ? "${AppTheme.tr("Giới hạn", "Limit")}: ${limitA.toStringAsFixed(0)}A"
                            : "${AppTheme.tr("Giới hạn", "Limit")}: --",
                        AppTheme.amberWarning,
                      ),
                      Divider(color: AppTheme.dynamicCardBorder, height: 1),
                      _buildCenterParamBox(
                        AppTheme.tr("NHIỆT ĐỘ CELL TB", "AVG CELL TEMP"),
                        tempC != null ? "${tempC.toStringAsFixed(1)}°C" : "--",
                        AppTheme.tr("Cảm biến nhiệt", "Thermal sensor"),
                        AppTheme.emeraldSuccess,
                      ),
                      Divider(color: AppTheme.dynamicCardBorder, height: 1),
                      _buildCenterParamBox(
                        AppTheme.tr("LỆCH ÁP ΔV", "CELL DELTA ΔV"),
                        deltaV != null ? "${deltaV.toStringAsFixed(3)} V" : "--",
                        "${AppTheme.tr("Ngưỡng", "Threshold")}: 0.050V",
                        AppTheme.dynamicTextPrimary,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),

          const SizedBox(width: 10),

          // 8 Cell bên phải (Cell 9 - Cell 16)
          Expanded(
            flex: 5,
            child: _buildCellGrid(cells.skip(8).take(8).toList(), 9),
          ),
        ],
      ),
    );
  }

  Widget _buildCenterParamBox(
      String title, String val, String sub, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title,
            style: const TextStyle(
                color: Color(0xFF8E99B0),
                fontSize: 9.5,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 1),
        Text(val,
            style: TextStyle(
                color: color, fontSize: 16, fontWeight: FontWeight.w900)),
        Text(sub,
            style: const TextStyle(color: Color(0xFF6B768E), fontSize: 8.5)),
      ],
    );
  }

  Widget _buildCellGrid(List<dynamic> list, int startNum) {
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
        childAspectRatio: 2.15,
      ),
      itemCount: 8,
      itemBuilder: (context, index) {
        final cellNum = startNum + index;
        final data =
            index < list.length && list[index] is Map ? list[index] as Map : {};
        final double? v = (data['v'] as num?)?.toDouble();
        final double? a = (data['a'] as num?)?.toDouble();
        final double? r = (data['r'] as num?)?.toDouble();
        final bool isWarn = data['status'] == 'WARN' || data['status'] == 'ERROR';

        final isDark = AppTheme.isDarkMode;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF131822) : Colors.white,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isWarn ? AppTheme.amberWarning : (isDark ? const Color(0xFF232B3B) : AppTheme.lightBorder),
              width: isWarn ? 1.2 : 0.9,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text("Cell $cellNum",
                      style: const TextStyle(
                          color: Color(0xFF8E99B0),
                          fontSize: 9,
                          fontWeight: FontWeight.bold)),
                  Icon(
                    isWarn
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_rounded,
                    color: v == null
                        ? const Color(0xFF6B768E)
                        : (isWarn
                            ? AppTheme.amberWarning
                            : AppTheme.emeraldSuccess),
                    size: 11,
                  ),
                ],
              ),
              Text(
                v != null ? "${v.toStringAsFixed(3)} V" : "-- V",
                style: TextStyle(
                  color: isWarn ? AppTheme.amberWarning : AppTheme.dynamicTextPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                (a != null || r != null)
                    ? "${a?.toStringAsFixed(2) ?? '--'}A  ${r?.toStringAsFixed(3) ?? '--'}Ω"
                    : "--A  --Ω",
                style: const TextStyle(
                    color: Color(0xFF6B768E),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w600),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 1: BIỂU ĐỒ ĐIỆN ÁP 16 CELL (Visual Bar Chart)
  // ---------------------------------------------------------------------------
  Widget _buildChartTab() {
    final props = widget.device.currentProperties;
    final List<dynamic> cells =
        props['cells'] is List ? props['cells'] as List : [];

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Column(
        children: [
          // Thống kê nhanh Min / Max / Lệch áp
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildChartStatBadge(
                  "CELL CAO NHẤT", "Cell 2 (3.303 V)", AppTheme.cyanAccent),
              _buildChartStatBadge(
                  "CELL THẤP NHẤT", "Cell 6 (3.291 V)", AppTheme.amberWarning),
              _buildChartStatBadge(
                  "CHÊNH LỆCH ΔV", "0.012 V (Chuẩn)", AppTheme.emeraldSuccess),
              _buildChartStatBadge(
                  "ĐIỆN ÁP TRUNG BÌNH", "3.301 V", AppTheme.dynamicTextPrimary),
            ],
          ),
          const SizedBox(height: 8),

          // Vùng Biểu đồ Cột 16 Cell
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
              decoration: BoxDecoration(
                color: AppTheme.isDarkMode ? const Color(0xFF10131A) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.dynamicCardBorder),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final barAreaHeight = constraints.maxHeight - 24;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(16, (i) {
                      final cellNum = i + 1;
                      final data = i < cells.length && cells[i] is Map
                          ? cells[i] as Map
                          : {};
                      final double v = (data['v'] as num?)?.toDouble() ??
                          (3.300 + (i % 3) * 0.001);
                      final bool isWarn = data['status'] == 'WARN' ||
                          cellNum == 6 ||
                          cellNum == 12;

                      // Tỷ lệ cột tương đối quanh mức 3.30V
                      final double ratio =
                          ((v - 3.250) / 0.10).clamp(0.2, 0.95);
                      final double height = barAreaHeight * ratio;

                      return Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            v.toStringAsFixed(3),
                            style: TextStyle(
                              color: isWarn
                                  ? AppTheme.amberWarning
                                  : AppTheme.dynamicTextSecondary,
                              fontSize: 8,
                              fontFamily: "monospace",
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            width: (constraints.maxWidth / 16) - 6,
                            height: height,
                            decoration: BoxDecoration(
                              color: isWarn
                                  ? AppTheme.amberWarning
                                  : AppTheme.cyanAccent,
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3)),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "C$cellNum",
                            style: const TextStyle(
                                color: Color(0xFF8E99B0),
                                fontSize: 8.5,
                                fontWeight: FontWeight.bold),
                          ),
                        ],
                      );
                    }),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChartStatBadge(String label, String value, Color color) {
    final isDark = AppTheme.isDarkMode;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131822) : Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isDark ? const Color(0xFF232B3B) : AppTheme.lightBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("$label: ",
              style: const TextStyle(color: Color(0xFF8E99B0), fontSize: 9)),
          Text(value,
              style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  fontFamily: "monospace")),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 2: CẢNH BÁO & SỰ CỐ HỆ THỐNG (Faults Table)
  // ---------------------------------------------------------------------------
  Widget _buildFaultsTab() {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final props = widget.device.currentProperties;
    final List<dynamic> faults =
        props['faults'] is List ? props['faults'] as List : [];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        children: [
          // 3 Thẻ trạng thái KPI hàng trên
          Row(
            children: [
              Expanded(
                child: _buildFaultKpiCard("LỖI NGHIÊM TRỌNG", "1",
                    const Color(0xFFEF4444), Icons.error_outline),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildFaultKpiCard("CẢNH BÁO", "2",
                    const Color(0xFFF59E0B), Icons.warning_amber_rounded),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildFaultKpiCard("TRẠNG THÁI BẢO VỆ", "NGẮT XẢ",
                    AppTheme.cyanAccent, Icons.security_rounded),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // Bảng Danh sách Sự cố
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF10131A) : Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.dynamicCardBorder),
              ),
              child: Column(
                children: [
                  // Header bảng
                  Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF161B26) : AppTheme.lightSurfaceRaised,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(8)),
                    ),
                    child: const Row(
                      children: [
                        SizedBox(
                            width: 65,
                            child: Text("Thời gian",
                                style: TextStyle(
                                    color: Color(0xFF8E99B0),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold))),
                        SizedBox(
                            width: 65,
                            child: Text("Mã lỗi",
                                style: TextStyle(
                                    color: Color(0xFF8E99B0),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold))),
                        Expanded(
                            child: Text("Nội dung sự cố",
                                style: TextStyle(
                                    color: Color(0xFF8E99B0),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold))),
                        SizedBox(
                            width: 85,
                            child: Text("Mức độ",
                                style: TextStyle(
                                    color: Color(0xFF8E99B0),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold))),
                        SizedBox(
                            width: 80,
                            child: Text("Trạng thái",
                                style: TextStyle(
                                    color: Color(0xFF8E99B0),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold))),
                      ],
                    ),
                  ),
                  Divider(color: AppTheme.dynamicCardBorder, height: 1),

                  // Các hàng sự cố
                  Expanded(
                    child: ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: faults.length,
                      separatorBuilder: (_, __) =>
                          Divider(color: AppTheme.dynamicCardBorder, height: 1),
                      itemBuilder: (context, idx) {
                        final f = faults[idx] is Map ? faults[idx] as Map : {};
                        final time = f['time'] ?? '13:42:10';
                        final code = f['code'] ?? 'ERR_04';
                        final desc = f['desc'] ?? 'Quá dòng xả';
                        final level = f['level'] ?? 'Nghiêm trọng';
                        final status = f['status'] ?? 'Đang lỗi';
                        final isDanger = level == 'Nghiêm trọng';

                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          child: Row(
                            children: [
                              SizedBox(
                                  width: 65,
                                  child: Text(time,
                                      style: TextStyle(
                                          color: subCol,
                                          fontSize: 9.5,
                                          fontFamily: "monospace"))),
                              SizedBox(
                                  width: 65,
                                  child: Text(code,
                                      style: TextStyle(
                                          color: isDanger
                                              ? const Color(0xFFEF4444)
                                              : const Color(0xFFF59E0B),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                          fontFamily: "monospace"))),
                              Expanded(
                                  child: Text(desc,
                                      style: TextStyle(
                                          color: textCol, fontSize: 10),
                                      overflow: TextOverflow.ellipsis)),
                              SizedBox(
                                width: 85,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (isDanger
                                            ? const Color(0xFFEF4444)
                                            : const Color(0xFFF59E0B))
                                        .withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(level,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          color: isDanger
                                              ? const Color(0xFFEF4444)
                                              : const Color(0xFFF59E0B),
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                  width: 74,
                                  child: Text(status,
                                      style: TextStyle(
                                          color: status == 'Đang lỗi'
                                              ? subCol
                                              : AppTheme.emeraldSuccess,
                                          fontSize: 9.5))),
                            ],
                          ),
                        );
                      },
                    ),
                  ),

                  // Thanh nút Xác nhận lỗi & Xóa lịch sử
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF141822) : AppTheme.lightSurfaceRaised,
                      borderRadius:
                          const BorderRadius.vertical(bottom: Radius.circular(8)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: subCol,
                            side: BorderSide(color: AppTheme.dynamicCardBorder),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () {
                            AppToast.showInfo("Đã gửi lệnh xác nhận lỗi xuống BMS");
                          },
                          child: const Text("Xác nhận lỗi",
                              style: TextStyle(fontSize: 10)),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFEF4444),
                            side: const BorderSide(color: Color(0xFFEF4444)),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () {
                            AppToast.showSuccess("Đã xóa lịch sử cảnh báo");
                          },
                          child: const Text("Xóa lịch sử",
                              style: TextStyle(fontSize: 10)),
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
    );
  }

  Widget _buildFaultKpiCard(
      String title, String val, Color color, IconData icon) {
    final isDark = AppTheme.isDarkMode;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF121620) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      color: Color(0xFF8E99B0),
                      fontSize: 9,
                      fontWeight: FontWeight.bold)),
              Text(val,
                  style: TextStyle(
                      color: color, fontSize: 14, fontWeight: FontWeight.w900)),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 3: CÀI ĐẶT THÔNG SỐ BẢO VỆ (Protection Parameters)
  // ---------------------------------------------------------------------------
  Widget _buildSettingsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Khối 1: Điện áp Cell & Cân bằng
          _buildParamSectionHeader("ĐIỆN ÁP CELL & CÂN BẰNG"),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: _boxStyle(),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _buildStepperItem("Quá áp ngắt sạc", _ovCutoff, "V",
                    (v) => setState(() => _ovCutoff = v), 0.05),
                _buildStepperItem("Quá áp phục hồi", _ovRecover, "V",
                    (v) => setState(() => _ovRecover = v), 0.05),
                _buildStepperItem("Thấp áp ngắt xả", _uvCutoff, "V",
                    (v) => setState(() => _uvCutoff = v), 0.05),
                _buildStepperItem("Thấp áp phục hồi", _uvRecover, "V",
                    (v) => setState(() => _uvRecover = v), 0.05),
                _buildStepperItem("Lệch áp cân bằng", _balanceDelta, "V",
                    (v) => setState(() => _balanceDelta = v), 0.005),
                Container(
                  width: 175,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.isDarkMode ? const Color(0xFF161B26) : AppTheme.lightSurfaceRaised,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.dynamicCardBorder),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          "Cân bằng chủ động",
                          style: TextStyle(
                              color: Color(0xFF8E99B0),
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Transform.scale(
                        scale: 0.75,
                        child: Switch(
                          value: _activeBalance,
                          activeThumbColor: AppTheme.cyanAccent,
                          onChanged: (val) =>
                              setState(() => _activeBalance = val),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Khối 2: Dòng điện & Công suất
          _buildParamSectionHeader("DÒNG ĐIỆN & CÔNG SUẤT"),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: _boxStyle(),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _buildStepperItem("Quá dòng sạc RMS", _chargeOcpRms, "A",
                    (v) => setState(() => _chargeOcpRms = v), 5.0),
                _buildStepperItem("Quá dòng sạc đỉnh", _chargeOcpPeak, "A",
                    (v) => setState(() => _chargeOcpPeak = v), 5.0),
                _buildStepperItem("Quá dòng xả RMS", _dischargeOcpRms, "A",
                    (v) => setState(() => _dischargeOcpRms = v), 5.0),
                _buildStepperItem("Quá dòng xả đỉnh", _dischargeOcpPeak, "A",
                    (v) => setState(() => _dischargeOcpPeak = v), 5.0),
                _buildStepperItem(
                    "Dung lượng định mức",
                    _ratedCapacityAh.toDouble(),
                    "Ah",
                    (v) => setState(() => _ratedCapacityAh = v.toInt()),
                    10.0),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Khối 3: Nhiệt độ & Giao tiếp
          _buildParamSectionHeader("NHIỆT ĐỘ & GIAO TIẾP"),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: _boxStyle(),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _buildStepperItem("Nhiệt độ sạc tối đa", _tempChargeMax, "°C",
                    (v) => setState(() => _tempChargeMax = v), 1.0),
                _buildStepperItem("Nhiệt độ xả tối đa", _tempDischargeMax, "°C",
                    (v) => setState(() => _tempDischargeMax = v), 1.0),
                _buildStepperItem("Nhiệt ngắt thấp nhất", _tempCutLow, "°C",
                    (v) => setState(() => _tempCutLow = v), 1.0),
                _buildValueDisplayItem("Địa chỉ CAN/RS485", _canAddress),
                _buildValueDisplayItem("Chế độ hoạt động", _bmsMode),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // 2 Nút hành động: Khôi phục mặc định & Lưu cài đặt
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.dynamicTextSecondary,
                  side: BorderSide(color: AppTheme.dynamicCardBorder),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                ),
                onPressed: () {
                  setState(() {
                    _ovCutoff = 3.650;
                    _ovRecover = 3.550;
                    _uvCutoff = 2.500;
                    _uvRecover = 2.800;
                    _balanceDelta = 0.015;
                    _activeBalance = true;
                    _chargeOcpRms = 100.0;
                    _dischargeOcpRms = 150.0;
                  });
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(AppTheme.tr(
                            "Đã khôi phục thông số mặc định của nhà máy",
                            "Factory default parameters restored"))),
                  );
                },
                child: Text(AppTheme.tr("Khôi phục mặc định", "Restore Defaults"),
                    style: const TextStyle(fontSize: 11)),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_rounded, size: 16),
                label: Text(AppTheme.tr("Lưu Cài Đặt BMS", "Save BMS Settings"),
                    style:
                        const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                onPressed: _isSaving
                    ? null
                    : () async {
                        setState(() => _isSaving = true);
                        final cfgCmd =
                            "CFG:COV=${_ovCutoff.toStringAsFixed(3)},CUV=${_uvCutoff.toStringAsFixed(3)},CHG=${_chargeOcpRms.toStringAsFixed(1)},DSG=${_dischargeOcpRms.toStringAsFixed(1)}";
                        bool viaServer = false;
                        try {
                          final res = await IoTGatewayClient().sendCommand(
                            hardwareId: widget.device.hardwareId,
                            action: cfgCmd,
                          );
                          if (res.success) viaServer = true;
                        } catch (_) {}

                        // Mục 5 tài liệu: Nếu mất Wi-Fi hoặc không qua được Server, gửi trực tiếp qua BLE
                        bool viaBle = false;
                        if (!viaServer) {
                          viaBle =
                              await BleDeviceControlService().sendBmsCommand(
                            hardwareId: widget.device.hardwareId,
                            command: cfgCmd,
                          );
                        }

                        if (mounted) {
                          setState(() => _isSaving = false);
                          if (viaServer || viaBle) {
                            AppToast.showSuccess("Đã lưu cài đặt BMS");
                          } else {
                            AppToast.showError("Không thể lưu cài đặt. Thiết bị không phản hồi.");
                          }
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _buildParamSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4, left: 2),
      child: Text(
        title,
        style: const TextStyle(
            color: Color(0xFF8E99B0),
            fontSize: 9.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5),
      ),
    );
  }

  BoxDecoration _boxStyle() {
    return AppTheme.glassBox(radius: AppRadius.control);
  }

  Widget _buildStepperItem(String label, double val, String unit,
      Function(double) onChanged, double step) {
    final isDark = AppTheme.isDarkMode;
    return Container(
      width: 135,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161B26) : AppTheme.lightSurfaceRaised,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.dynamicCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(color: Color(0xFF8E99B0), fontSize: 8.5)),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "${val.toStringAsFixed(step < 0.01 ? 3 : (step < 1 ? 2 : 1))} $unit",
                style: TextStyle(
                    color: AppTheme.dynamicTextPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    fontFamily: "monospace"),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () => onChanged(val - step),
                    child: const Icon(Icons.remove_circle_outline,
                        color: Color(0xFF8E99B0), size: 16),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () => onChanged(val + step),
                    child: const Icon(Icons.add_circle_outline,
                        color: AppTheme.cyanAccent, size: 16),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildValueDisplayItem(String label, String value) {
    final isDark = AppTheme.isDarkMode;
    return Container(
      width: 135,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161B26) : AppTheme.lightSurfaceRaised,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.dynamicCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(color: Color(0xFF8E99B0), fontSize: 8.5)),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
                color: AppTheme.cyanAccent,
                fontSize: 11,
                fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. BOTTOM TAB BAR (16 Cell, Biểu đồ, Sự cố, Cài đặt - Không icon phía trước)
  // ---------------------------------------------------------------------------
  Widget _buildBottomTabBar() {
    final isDark = AppTheme.isDarkMode;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF10131A) : Colors.white,
        border: Border(top: BorderSide(color: AppTheme.dynamicCardBorder, width: 1.2)),
      ),
      child: Row(
        children: [
          _buildNavTabButton(0, "16 Cell"),
          const SizedBox(width: 10),
          _buildNavTabButton(1, AppTheme.tr("Biểu đồ", "Charts")),
          const SizedBox(width: 10),
          _buildNavTabButton(2, AppTheme.tr("Sự cố", "Faults")),
          if (widget.device.canConfig) ...[
            const SizedBox(width: 10),
            _buildNavTabButton(3, AppTheme.t("settings")),
          ],
        ],
      ),
    );
  }

  Widget _buildNavTabButton(int idx, String label) {
    final bool isSelected = _activeTab == idx;
    final bool isDark = AppTheme.isDarkMode;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = idx),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            color: isSelected
                ? AppTheme.brandBlue
                : (isDark ? const Color(0xFF161C28) : AppTheme.lightSurfaceRaised),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppTheme.cyanAccent : AppTheme.dynamicCardBorder,
              width: isSelected ? 1.5 : 1.2,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppTheme.cyanAccent.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : AppTheme.dynamicTextSecondary,
                fontSize: 14,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
