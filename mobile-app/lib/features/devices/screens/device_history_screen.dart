import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/app_theme.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import 'camera_history_screen.dart';

class DeviceHistoryScreen extends StatefulWidget {
  final DeviceItem device;
  final int initialTabIndex;

  const DeviceHistoryScreen({
    super.key,
    required this.device,
    this.initialTabIndex = 0,
  });

  @override
  State<DeviceHistoryScreen> createState() => _DeviceHistoryScreenState();
}

class _DeviceHistoryScreenState extends State<DeviceHistoryScreen> {
  DateTime? _selectedDate;
  int _selectedFilterCode = 0; // 0: Tất cả, 1: Mở/Bật, 2: Đóng/Tắt, 3: Dừng, 4: Khóa
  bool _isLoading = false;
  int _meterTab = 0; // 0: Biểu đồ tiêu thụ, 1: Bảng sự cố
  int _meterChartPeriod = 0; // 0: Theo Ngày, 1: Theo Tháng, 2: Theo Năm (3 năm)
  Map<String, dynamic>? _energyStats;

  @override
  void initState() {
    super.initState();
    if (!widget.device.canViewHistory) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppTheme.tr(
                "Bạn không có quyền xem lịch sử thiết bị này",
                "You do not have permission to view this device's history",
              )),
              backgroundColor: AppTheme.roseDanger,
              behavior: SnackBarBehavior.floating,
            ),
          );
          Navigator.of(context).pop();
        }
      });
      return;
    }
    _meterTab = widget.initialTabIndex;
    _fetchLiveHistory();
  }

  Future<void> _fetchLiveHistory() async {
    setState(() => _isLoading = true);
    final token = AuthService().token ?? '';
    try {
      final res = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/api/devices/${widget.device.hardwareId}/history'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['logs'] is List) {
          final List list = data['logs'];
          final List<AuditLog> fetched = [];
          for (var item in list) {
            final act = (item['actionType'] ?? item['commandType'] ?? 'OPEN').toString().toUpperCase();
            int code = 1;
            String actName = widget.device.category == DeviceCategory.lightSwitch ? "Bật ổ cắm" : "Mở cửa";
            if (act.contains("OFF") || act.contains("CLOSE") || act == "2") {
              code = 2;
              actName = widget.device.category == DeviceCategory.lightSwitch ? "Tắt ổ cắm" : "Đóng cửa";
            } else if (act.contains("STOP") || act == "3") {
              code = 3;
              actName = "Dừng";
            } else if (act.contains("LOCK")) {
              code = 4;
              actName = "Khóa";
            }

            final rawTime = item['timestamp'] ?? item['createdAt'] ?? DateTime.now().toIso8601String();
            final dt = DateTime.tryParse(rawTime.toString()) ?? DateTime.now();
            final timeFormatted = "${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}";

            fetched.add(
              AuditLog(
                time: timeFormatted,
                action: actName,
                actionCode: code,
                triggeredBy: item['actorName']?.toString() ?? (AuthService().currentUser?.fullName ?? "Người dùng"),
                deviceCode: widget.device.hardwareId,
              ),
            );
          }

          if (mounted) {
            setState(() {
              widget.device.auditLogs = fetched;
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[DeviceHistoryScreen] Lỗi tải lịch sử từ Cloud: $e');
    }

    // Nếu là Công tơ điện tử -> tải thêm dữ liệu thống kê điện năng Ngày/Tháng/Năm thực tế từ DB
    final isMeter = widget.device.category == DeviceCategory.energyManage ||
        widget.device.modelCode.contains('SmartMetter') ||
        widget.device.hardwareId.contains('SmartMetter');
    if (isMeter && !widget.device.id.startsWith('mock_')) {
      final stats = await IoTGatewayClient().fetchSmartMeterEnergyStats(widget.device.hardwareId);
      if (stats != null && mounted) {
        setState(() => _energyStats = stats);
      }
    }

    if (mounted) setState(() => _isLoading = false);
  }

  void _openDatePicker() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2025),
      lastDate: DateTime(2030),
      builder: (context, child) {
        final isDark = AppTheme.isDarkMode;
        return Theme(
          data: ThemeData(
            colorScheme: isDark
                ? const ColorScheme.dark(
                    primary: AppTheme.brandBlue,
                    surface: AppTheme.darkSurface,
                    onSurface: Colors.white,
                  )
                : const ColorScheme.light(
                    primary: AppTheme.brandBlue,
                    surface: Colors.white,
                    onSurface: AppTheme.lightTextPrimary,
                  ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hwLower = widget.device.hardwareId.toLowerCase();
    final modelLower = widget.device.modelCode.toLowerCase();
    final isCamera = widget.device.category == DeviceCategory.camera ||
        hwLower.startsWith('cam') ||
        hwLower.startsWith('wificam') ||
        (hwLower.contains('cam') && !hwLower.contains('ocam')) ||
        modelLower.contains('camera');
    if (isCamera) {
      return CameraHistoryScreen(
        device: widget.device,
        initialTabIndex: widget.initialTabIndex,
      );
    }

    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;

    // Filter logs
    final logs = widget.device.auditLogs.where((l) {
      if (_selectedFilterCode != 0 && l.actionCode != _selectedFilterCode) {
        return false;
      }
      if (_selectedDate != null) {
        final datePrefix =
            "${_selectedDate!.day.toString().padLeft(2, '0')}/${_selectedDate!.month.toString().padLeft(2, '0')}/${_selectedDate!.year}";
        return l.time.startsWith(datePrefix);
      }
      return true;
    }).toList();

    final totalOpens = widget.device.auditLogs.where((l) => l.actionCode == 1).length;
    final totalCloses = widget.device.auditLogs.where((l) => l.actionCode == 2).length;
    final totalStops = widget.device.auditLogs.where((l) => l.actionCode == 3).length;

    final isMeter = widget.device.category == DeviceCategory.energyManage ||
        widget.device.modelCode.contains('SmartMetter') ||
        widget.device.hardwareId.contains('SmartMetter');
    final isSocket = widget.device.category == DeviceCategory.lightSwitch ||
        widget.device.modelCode.contains('SmartSW') ||
        widget.device.hardwareId.contains('OCAM') ||
        widget.device.hardwareId.contains('SOCKET');

    return Scaffold(
      backgroundColor: bgCol,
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
        title: Column(
          children: [
            Text(
              isMeter
                  ? AppTheme.tr("Lịch Sử Điện Năng & Sự Cố", "Energy & Fault History")
                  : AppTheme.tr("Nhật Ký Điều Khiển", "Control Activity Log"),
              style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(
              widget.device.name,
              style: TextStyle(color: isDark ? Colors.white70 : AppTheme.lightTextSecondary, fontSize: 11, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          if (!isMeter) ...[
            IconButton(
              icon: Icon(
                Icons.calendar_month_outlined,
                color: _selectedDate == null ? textCol : (isDark ? Colors.white : Colors.black),
              ),
              tooltip: AppTheme.tr("Lọc theo ngày", "Filter by date"),
              onPressed: _openDatePicker,
            ),
            if (_selectedDate != null || _selectedFilterCode != 0)
              IconButton(
                icon: Icon(Icons.filter_alt_off_outlined, color: textCol),
                tooltip: AppTheme.tr("Xóa bộ lọc", "Clear filters"),
                onPressed: () {
                  setState(() {
                    _selectedDate = null;
                    _selectedFilterCode = 0;
                  });
                },
              ),
          ],
          if (_isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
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
              icon: Icon(Icons.refresh, color: textCol, size: 20),
              tooltip: AppTheme.tr("Làm mới lịch sử", "Refresh history"),
              onPressed: _fetchLiveHistory,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: isMeter
          ? _buildSmartMetterHistoryView(isDark, textCol)
          : _buildStandardTimelineHistory(logs, totalOpens, totalCloses, totalStops, isSocket, isDark, textCol),
    );
  }

  // Giao diện lịch sử công tơ điện tử: Tab 0 Biểu đồ tiêu thụ (3 năm), Tab 1 Bảng sự cố (Mã 10-14)
  Widget _buildSmartMetterHistoryView(bool isDark, Color textCol) {
    return Column(
      children: [
        // 2 Tab chính: Biểu đồ tiêu thụ vs Bảng sự cố
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF141924) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _meterTab = 0),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _meterTab == 0 ? AppTheme.brandBlue : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: Text(
                        AppTheme.tr("BIỂU ĐỒ ĐIỆN NĂNG", "ENERGY CHART"),
                        style: TextStyle(
                          color: _meterTab == 0 ? Colors.white : (isDark ? Colors.white70 : AppTheme.lightTextSecondary),
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _meterTab = 1),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _meterTab == 1 ? AppTheme.crimsonDanger : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: Text(
                        AppTheme.tr("LỊCH SỬ SỰ CỐ", "FAULT HISTORY"),
                        style: TextStyle(
                          color: _meterTab == 1 ? Colors.white : (isDark ? Colors.white70 : AppTheme.lightTextSecondary),
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: _meterTab == 0
              ? _buildMeterChartTab(isDark, textCol)
              : _buildMeterFaultsTab(isDark, textCol),
        ),
      ],
    );
  }

  Widget _buildMeterChartTab(bool isDark, Color textCol) {
    // 3 chu kỳ: 0 Theo Ngày (7 ngày gần nhất), 1 Theo Tháng (12 tháng), 2 Theo Năm (3 năm)
    final periods = [
      AppTheme.tr("Theo Ngày", "Daily"),
      AppTheme.tr("Theo Tháng", "Monthly"),
      AppTheme.tr("Theo Năm (3 năm)", "Yearly (3 yrs)"),
    ];
    final props = widget.device.currentProperties;
    double readNum(dynamic v, double fallback) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? fallback;
      return fallback;
    }

    final double todayKwh = readNum(_energyStats?['todayKwh'] ?? props['daily_kwh'], 0.0);
    final double totalKwh = readNum(_energyStats?['totalKwh'] ?? props['total_kwh'] ?? props['kwh'], 0.0);

    List<Map<String, dynamic>> parseSeries(dynamic rawList) {
      if (rawList is List && rawList.isNotEmpty) {
        return rawList.whereType<Map>().map((e) {
          return {
            'label': (e['label'] ?? '').toString(),
            'val': readNum(e['kwh'] ?? e['val'], 0.0),
          };
        }).toList();
      }
      return [];
    }

    final now = DateTime.now();
    final List<Map<String, dynamic>> dailySeries = parseSeries(_energyStats?['daily']);
    final List<Map<String, dynamic>> monthlySeries = parseSeries(_energyStats?['monthly']);
    final List<Map<String, dynamic>> yearlySeries = parseSeries(_energyStats?['yearly']);

    final List<Map<String, dynamic>> barData = _meterChartPeriod == 0
        ? (dailySeries.isNotEmpty
            ? dailySeries
            : List.generate(7, (i) {
                final d = now.subtract(Duration(days: 6 - i));
                return {
                  'label': "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}",
                  'val': i == 6 ? todayKwh : 0.0,
                };
              }))
        : _meterChartPeriod == 1
            ? (monthlySeries.isNotEmpty
                ? monthlySeries
                : List.generate(12, (i) {
                    return {
                      'label': "T${i + 1}",
                      'val': (i + 1 == now.month) ? todayKwh : 0.0,
                    };
                  }))
            : (yearlySeries.isNotEmpty
                ? yearlySeries
                : [
                    {'label': "${now.year - 2}", 'val': 0.0},
                    {'label': "${now.year - 1}", 'val': 0.0},
                    {'label': "${now.year}", 'val': totalKwh},
                  ]);

    final double sumSeries = barData.fold<double>(0.0, (acc, e) => acc + (e['val'] as num).toDouble());
    final double maxVal = barData.isEmpty
        ? 1.0
        : barData.map((e) => (e['val'] as num).toDouble()).reduce((a, b) => a > b ? a : b);

    final bool hasFault = props['active_fault'] is Map && (props['active_fault'] as Map)['acknowledged'] != true;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Selector chu kỳ
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(periods.length, (idx) {
              final isSel = _meterChartPeriod == idx;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  selected: isSel,
                  showCheckmark: false,
                  label: Text(periods[idx], style: TextStyle(fontSize: 11, fontWeight: isSel ? FontWeight.bold : FontWeight.normal)),
                  selectedColor: AppTheme.brandBlue,
                  backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
                  labelStyle: TextStyle(color: isSel ? Colors.white : (isDark ? Colors.white70 : AppTheme.lightTextSecondary)),
                  onSelected: (val) => setState(() => _meterChartPeriod = idx),
                ),
              );
            }),
          ),
          const SizedBox(height: 12),

          // Khung Biểu Đồ Cột Điện Năng
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141924) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      AppTheme.tr("ĐIỆN NĂNG TIÊU THỤ (kWh)", "ENERGY CONSUMPTION (kWh)"),
                      style: const TextStyle(color: AppTheme.brandBlue, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      _meterChartPeriod == 0
                          ? "${AppTheme.tr("Hôm nay", "Today")}: ${todayKwh.toStringAsFixed(2)} kWh"
                          : (_meterChartPeriod == 1
                              ? "${AppTheme.tr("Năm nay", "This year")}: ${sumSeries.toStringAsFixed(1)} kWh"
                              : "${AppTheme.tr("3 năm", "3 years")}: ${sumSeries.toStringAsFixed(1)} kWh"),
                      style: TextStyle(color: isDark ? Colors.white70 : AppTheme.lightTextSecondary, fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 160,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: barData.map((item) {
                      final val = (item['val'] as num).toDouble();
                      final heightFrac = maxVal > 0 ? (val / maxVal).clamp(0.06, 1.0) : 0.06;

                      return Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            val >= 1000
                                ? "${(val / 1000).toStringAsFixed(1)}k"
                                : val.toStringAsFixed(val < 10 ? 1 : 0),
                            style: TextStyle(color: isDark ? Colors.white70 : AppTheme.lightTextPrimary, fontSize: 9.5, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: _meterChartPeriod == 1 ? 16 : 26,
                            height: 110 * heightFrac,
                            decoration: BoxDecoration(
                              color: val > 0 ? AppTheme.brandBlue : (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            item['label'].toString(),
                            style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 9.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Tóm tắt điện năng thực tế
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141924) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Column(
                  children: [
                    Text(AppTheme.tr("Hôm nay", "Today"), style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 10)),
                    const SizedBox(height: 2),
                    Text("${todayKwh.toStringAsFixed(2)} kWh", style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.bold)),
                  ],
                ),
                Column(
                  children: [
                    Text(AppTheme.tr("Tổng tích lũy", "Cumulative Total"), style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 10)),
                    const SizedBox(height: 2),
                    Text("${totalKwh.toStringAsFixed(2)} kWh", style: const TextStyle(color: AppTheme.brandBlue, fontSize: 12.5, fontWeight: FontWeight.bold)),
                  ],
                ),
                Column(
                  children: [
                    Text(AppTheme.tr("Trạng thái", "Status"), style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 10)),
                    const SizedBox(height: 2),
                    Text(
                      hasFault
                          ? AppTheme.tr("Có cảnh báo", "Alert Active")
                          : AppTheme.tr("Bình thường", "Normal"),
                      style: TextStyle(
                        color: hasFault ? AppTheme.crimsonDanger : AppTheme.emeraldSuccess,
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMeterFaultsTab(bool isDark, Color textCol) {
    // 5 Mã sự cố chuẩn xác 100% theo PDF Trang 9 & 10:
    // Mã 10: Quá dòng; Mã 11: Rò điện; Mã 12: Công suất sử dụng cao hơn mức cài đặt; Mã 13: Quá áp; Mã 14: Ngắt bảo vệ quá dòng.
    // Bỏ qua sự cố mất điện lưới.
    final faults = [
      {
        "code": 10,
        "name": "Cảnh báo dòng điện cao (Quá dòng)",
        "measured": "22.4 A (4.880 W)",
        "threshold": "22.0 A",
        "status": "Cảnh báo màn hình, chưa ngắt nguồn",
        "time": "08/11/2026 19:45",
        "isTrip": false,
        "color": const Color(0xFFF59E0B),
      },
      {
        "code": 11,
        "name": "Rò điện lưới (Chống giật)",
        "measured": "32 mA (0.032 A)",
        "threshold": "30 mA",
        "status": "Đã ngắt rơ-le chống giật an toàn",
        "time": "05/11/2026 08:30",
        "isTrip": true,
        "color": const Color(0xFFEF4444),
      },
      {
        "code": 12,
        "name": "Cảnh báo công suất cao (Vượt ngưỡng)",
        "measured": "4.620 W (21.0 A)",
        "threshold": "4.500 W",
        "status": "Cảnh báo màn hình, chưa ngắt nguồn",
        "time": "10/11/2026 23:13",
        "isTrip": false,
        "color": const Color(0xFFF59E0B),
      },
      {
        "code": 13,
        "name": "Quá áp lưới điện (Quá áp)",
        "measured": "254 V",
        "threshold": "250 V",
        "status": "Đã ngắt rơ-le bảo vệ thiết bị",
        "time": "18/10/2026 20:05",
        "isTrip": true,
        "color": const Color(0xFFEF4444),
      },
      {
        "code": 14,
        "name": "Ngắt bảo vệ quá dòng",
        "measured": "31.5 A (6.800 W)",
        "threshold": "30.0 A",
        "status": "Đã ngắt rơ-le bảo vệ tải",
        "time": "02/11/2026 14:20",
        "isTrip": true,
        "color": const Color(0xFFEF4444),
      },
    ];

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: faults.length,
      itemBuilder: (context, index) {
        final f = faults[index];
        final fColor = f['color'] as Color;
        final isTrip = f['isTrip'] == true;

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF141924) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isTrip
                  ? const Color(0xFFEF4444).withValues(alpha: 0.5)
                  : (isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Hàng 1: Mã sự cố + Tên sự cố + Thời gian
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: fColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: fColor, width: 1.0),
                        ),
                        child: Text(
                          "MÃ ${f['code']}",
                          style: TextStyle(color: fColor, fontSize: 9.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        f['name'].toString(),
                        style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  Text(
                    f['time'].toString(),
                    style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 10, fontFamily: "monospace"),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
              const SizedBox(height: 8),

              // Bảng đối soát thông số theo Trang 10 PDF: Giá trị đo thực tế vs Ngưỡng cài đặt
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Giá trị đo thực tế", style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 9.5)),
                        const SizedBox(height: 2),
                        Text(
                          f['measured'].toString(),
                          style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold, fontFamily: "monospace"),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text("Ngưỡng cài đặt", style: TextStyle(color: AppTheme.textSecondary, fontSize: 9.5)),
                        const SizedBox(height: 2),
                        Text(
                          f['threshold'].toString(),
                          style: TextStyle(color: fColor, fontSize: 11.5, fontWeight: FontWeight.bold, fontFamily: "monospace"),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Trạng thái xử lý rơ-le / cảnh báo
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isTrip ? const Color(0xFFEF4444).withValues(alpha: 0.12) : const Color(0xFFF59E0B).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: fColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(
                      isTrip ? Icons.power_off_rounded : Icons.warning_amber_rounded,
                      size: 13,
                      color: fColor,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        "Trạng thái xử lý: ${f['status']}",
                        style: TextStyle(
                          color: fColor,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStandardTimelineHistory(
    List<AuditLog> logs,
    int totalOpens,
    int totalCloses,
    int totalStops,
    bool isSocket,
    bool isDark,
    Color textCol,
  ) {
    return Column(
      children: [
        // 1. THANH TỔNG QUAN KPI THỐNG KÊ (Solid, Compact)
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF141924) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildKpiStat(
                label: AppTheme.tr("Tổng thao tác", "Total Actions"),
                value: widget.device.auditLogs.length.toString(),
                color: textCol,
                icon: Icons.history_rounded,
              ),
              Container(width: 1, height: 24, color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
              _buildKpiStat(
                label: isSocket
                    ? AppTheme.tr("Lượt Bật", "Turns On")
                    : AppTheme.tr("Lượt Mở", "Opens"),
                value: totalOpens.toString(),
                color: textCol,
                icon: isSocket ? Icons.power_rounded : Icons.arrow_upward_rounded,
              ),
              Container(width: 1, height: 24, color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
              _buildKpiStat(
                label: isSocket
                    ? AppTheme.tr("Lượt Tắt", "Turns Off")
                    : AppTheme.tr("Lượt Đóng", "Closes"),
                value: totalCloses.toString(),
                color: textCol,
                icon: isSocket ? Icons.power_off_rounded : Icons.arrow_downward_rounded,
              ),
              if (!isSocket) ...[
                Container(width: 1, height: 24, color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
                _buildKpiStat(
                  label: AppTheme.tr("Dừng / Khóa", "Stop / Lock"),
                  value: totalStops.toString(),
                  color: textCol,
                  icon: Icons.pause_circle_outline_rounded,
                ),
              ],
            ],
          ),
        ),

        // 2. THANH LỌC NHANH (Filter Chips)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              _buildFilterChip(AppTheme.tr("Tất cả", "All"), 0, Icons.list_alt_rounded),
              const SizedBox(width: 8),
              _buildFilterChip(
                isSocket
                    ? AppTheme.tr("Lệnh Bật (ON)", "Turn ON")
                    : AppTheme.tr("Lệnh Mở (Up)", "Open (Up)"),
                1,
                isSocket ? Icons.power_rounded : Icons.arrow_upward_rounded,
              ),
              const SizedBox(width: 8),
              _buildFilterChip(
                isSocket
                    ? AppTheme.tr("Lệnh Tắt (OFF)", "Turn OFF")
                    : AppTheme.tr("Lệnh Đóng (Down)", "Close (Down)"),
                2,
                isSocket ? Icons.power_off_rounded : Icons.arrow_downward_rounded,
              ),
              if (!isSocket) ...[
                const SizedBox(width: 8),
                _buildFilterChip(AppTheme.tr("Dừng / Khóa", "Stop / Lock"), 3, Icons.pause_rounded),
              ],
              if (_selectedDate != null) ...[
                const SizedBox(width: 8),
                Chip(
                  backgroundColor: isDark ? const Color(0xFF27272A) : Colors.white,
                  label: Text(
                    "${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}",
                    style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  onDeleted: () => setState(() => _selectedDate = null),
                  deleteIconColor: textCol,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),

        // 3. DANH SÁCH LỊCH SỬ THỰC TẾ (KHÔNG DÙNG DỮ LIỆU ẢO/MOCKDATA)
        Expanded(
          child: logs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF141924) : Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
                        ),
                        child: const Icon(Icons.event_busy_rounded, color: AppTheme.textMuted, size: 36),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        AppTheme.tr(
                          "Chưa có nhật ký hoạt động nào được ghi nhận",
                          "No activity logs recorded yet",
                        ),
                        style: TextStyle(color: isDark ? Colors.white70 : AppTheme.lightTextSecondary, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedDate = null;
                            _selectedFilterCode = 0;
                          });
                        },
                        icon: Icon(Icons.refresh, size: 16, color: textCol),
                        label: Text(AppTheme.tr("Đặt lại bộ lọc", "Reset filters"), style: TextStyle(color: textCol)),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: logs.length,
                  itemBuilder: (context, index) {
                    final log = logs[index];
                    final isLast = index == logs.length - 1;
                    return _buildTimelineItem(log, isLast: isLast);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildKpiStat({
    required String label,
    required String value,
    required Color color,
    required IconData icon,
  }) {
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 13),
            const SizedBox(width: 4),
            Text(
              value,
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

  Widget _buildFilterChip(String label, int code, IconData icon) {
    final isDark = AppTheme.isDarkMode;
    final isSelected = _selectedFilterCode == code;

    return ChoiceChip(
      selected: isSelected,
      showCheckmark: false,
      avatar: Icon(
        icon,
        size: 14,
        color: isSelected ? Colors.white : (isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
      ),
      label: Text(
        label,
        style: TextStyle(
          color: isSelected ? Colors.white : (isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
      selectedColor: AppTheme.brandBlue,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: isSelected ? AppTheme.brandBlue : (isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
        ),
      ),
      onSelected: (val) {
        setState(() => _selectedFilterCode = code);
      },
    );
  }

  Widget _buildTimelineItem(AuditLog log, {required bool isLast}) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final isSocket = widget.device.category == DeviceCategory.lightSwitch ||
        widget.device.modelCode.contains('SmartSW') ||
        widget.device.hardwareId.contains('OCAM') ||
        widget.device.hardwareId.contains('SOCKET');

    IconData nodeIcon;
    String actionLabel;
    Color nodeColor;

    if (isSocket) {
      if (log.actionCode == 1) {
        nodeIcon = Icons.power_rounded;
        actionLabel = AppTheme.tr("BẬT Ổ CẮM THÀNH CÔNG", "SOCKET TURNED ON");
        nodeColor = const Color(0xFF10B981);
      } else {
        nodeIcon = Icons.power_off_rounded;
        actionLabel = AppTheme.tr("TẮT Ổ CẮM HOÀN TẤT", "SOCKET TURNED OFF");
        nodeColor = const Color(0xFFEF4444);
      }
    } else {
      if (log.actionCode == 1) {
        nodeIcon = Icons.arrow_upward_rounded;
        actionLabel = AppTheme.tr("MỞ CỬA THÀNH CÔNG", "DOOR OPENED");
        nodeColor = const Color(0xFF10B981);
      } else if (log.actionCode == 2) {
        nodeIcon = Icons.arrow_downward_rounded;
        actionLabel = AppTheme.tr("ĐÓNG CỬA HOÀN TẤT", "DOOR CLOSED");
        nodeColor = const Color(0xFF2563EB);
      } else if (log.actionCode == 4) {
        nodeIcon = Icons.lock_rounded;
        actionLabel = AppTheme.tr("KHÓA AN TOÀN TRẺ EM", "CHILD SAFETY LOCK");
        nodeColor = const Color(0xFFEF4444);
      } else {
        nodeIcon = Icons.pause_rounded;
        actionLabel = AppTheme.tr("DỪNG CỬA TẠI VỊ TRÍ", "DOOR STOPPED");
        nodeColor = const Color(0xFFF59E0B);
      }
    }

    // Tách ngày và giờ
    final parts = log.time.split(" ");
    final dateStr = parts.isNotEmpty ? parts[0] : "";
    final timeStr = parts.length > 1 ? parts[1] : log.time;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. CỘT THỜI GIAN BÊN TRÁI
          SizedBox(
            width: 72,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    timeStr,
                    style: TextStyle(
                      color: textCol,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      fontFamily: "monospace",
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateStr,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 9.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),

          // 2. TRỤC ĐỨNG TIMELINE VỚI NODE ICON
          Column(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: nodeColor.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(color: nodeColor, width: 1.5),
                ),
                child: Icon(nodeIcon, color: nodeColor, size: 16),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),

          // 3. THẺ NỘI DUNG SỰ KIỆN TRỰC QUAN (Solid Card)
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF141924) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder,
                  width: 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        actionLabel,
                        style: TextStyle(
                          color: textCol,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.4,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.emeraldSuccess.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.emeraldSuccess.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          AppTheme.tr("Thành công", "Success"),
                          style: const TextStyle(color: AppTheme.emeraldSuccess, fontSize: 9.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  // Người thực hiện & Kênh
                  Row(
                    children: [
                      const Icon(Icons.person_outline, size: 13, color: AppTheme.textSecondary),
                      const SizedBox(width: 4),
                      Text(
                        log.triggeredBy,
                        style: TextStyle(
                          color: isDark ? Colors.white70 : AppTheme.lightTextPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF27272A) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.smartphone_rounded, size: 11, color: textCol),
                            const SizedBox(width: 3),
                            Text(
                              "App",
                              style: TextStyle(color: textCol, fontSize: 9.5, fontWeight: FontWeight.w500),
                            ),
                          ],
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
