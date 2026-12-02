import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/austec_ui.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../chat/models/conversation_item.dart';
import '../../chat/screens/chat_room_screen.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../../../core/utils/app_toast.dart';
import 'device_history_screen.dart';
import 'device_settings_screen.dart';

class SmartMetterDetailScreen extends StatefulWidget {
  final DeviceItem device;
  final bool isAlreadyStreaming;

  const SmartMetterDetailScreen({
    super.key,
    required this.device,
    this.isAlreadyStreaming = false,
  });

  @override
  State<SmartMetterDetailScreen> createState() => _SmartMetterDetailScreenState();
}

class _SmartMetterDetailScreenState extends State<SmartMetterDetailScreen>
    with WidgetsBindingObserver {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  late DeviceItem _device;

  bool _isMeterOn = true;
  bool _isBusy = false;
  bool _isAckingFault = false;
  StreamSubscription<DeviceItem>? _deviceUpdateSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _device = widget.device;
    _syncProperties();

    _deviceUpdateSub = _gateway.onDeviceUpdated.listen((_) {
      final updated = _gateway.findByHardwareId(_device.hardwareId);
      if (updated != null && mounted) {
        setState(() {
          _device = updated;
          _syncProperties();
        });
      }
    });

    // Nếu vào trực tiếp màn chi tiết (chưa mở luồng từ danh sách preview) -> tự gửi cmd 7
    if (!widget.isAlreadyStreaming) {
      unawaited(_gateway.startSmartMeterTelemetry(_device.hardwareId));
    }

    // Lấy thống kê điện năng hôm nay từ BE để hiển thị ngay lập tức
    if (!_device.id.startsWith('mock_')) {
      unawaited(_gateway.fetchSmartMeterEnergyStats(_device.hardwareId));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deviceUpdateSub?.cancel();
    if (!widget.isAlreadyStreaming) {
      unawaited(_gateway.stopSmartMeterTelemetry(_device.hardwareId));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.isAlreadyStreaming) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_gateway.stopSmartMeterTelemetry(_device.hardwareId));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_gateway.startSmartMeterTelemetry(_device.hardwareId));
    }
  }

  double _numProp(List<String> keys, double fallback) {
    final p = _device.currentProperties;
    for (final k in keys) {
      final v = p[k];
      if (v is num) return v.toDouble();
      if (v is String) {
        final parsed = double.tryParse(v.trim());
        if (parsed != null) return parsed;
      }
    }
    return fallback;
  }

  void _syncProperties() {
    final p = _device.currentProperties;
    final relayStr = p['relay_status']?.toString().toUpperCase();
    if (relayStr == 'OFF') {
      _isMeterOn = false;
    } else if (relayStr == 'ON') {
      _isMeterOn = true;
    } else {
      _isMeterOn = p['is_meter_on'] != false;
    }
  }

  double get _nowVoltage => _numProp(['now_voltage', 'voltage', 'voltage_v'], 0.0);
  double get _nowCurrent => _numProp(['now_current', 'current', 'current_a'], 0.0);
  double get _nowPower {
    final w = _numProp(['now_power', 'power'], -1);
    if (w >= 0) return w;
    final kw = _numProp(['power_kw'], 0.0);
    return kw * 1000.0;
  }

  double get _totalKwh => _numProp(['total_kwh', 'kwh', 'energy'], 0.0);
  double get _dailyKwh => _numProp(['daily_kwh'], 0.0);

  double get _maxVoltage => _numProp(['max_voltage'], 250.0);
  double get _minVoltage => _numProp(['min_voltage'], 190.0);
  double get _maxCurrent => _numProp(['max_current'], 63.0);
  double get _maxPower => _numProp(['max_power', 'power_limit_w', 'p_warn_cfg'], 12000.0);

  Map<String, dynamic>? get _activeFault {
    final raw = _device.currentProperties['active_fault'];
    if (raw is Map && raw['acknowledged'] != true) {
      return Map<String, dynamic>.from(raw);
    }
    return null;
  }

  double get _errVoltage {
    final af = _activeFault;
    if (af != null && af['err_voltage'] is num) return (af['err_voltage'] as num).toDouble();
    return _numProp(['err_voltage'], -1);
  }

  double get _errCurrent {
    final af = _activeFault;
    if (af != null && af['err_current'] is num) return (af['err_current'] as num).toDouble();
    return _numProp(['err_current'], -1);
  }

  double get _errPower {
    final af = _activeFault;
    if (af != null && af['err_power'] is num) return (af['err_power'] as num).toDouble();
    return _numProp(['err_power'], -1);
  }

  bool get _hasLeakCurrent {
    final af = _activeFault;
    if (af != null && af['leak_current'] is num && (af['leak_current'] as num).toInt() == 1) {
      return true;
    }
    return _numProp(['leak_current'], 0).toInt() == 1;
  }

  bool get _hasActiveFault {
    return _activeFault != null ||
        _errVoltage >= 0 ||
        _errCurrent >= 0 ||
        _errPower >= 0 ||
        _hasLeakCurrent;
  }

  bool get _isStreaming => _device.currentProperties['telemetry_streaming'] == true || widget.isAlreadyStreaming;

  Future<void> _acknowledgeFault() async {
    if (_isAckingFault) return;
    if (!_device.canPerformControl) {
      AppToast.showWarning(!_device.canControl
          ? "Tài khoản của bạn chưa được cấp quyền thao tác"
          : "Ngoài khung giờ điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})");
      return;
    }

    setState(() => _isAckingFault = true);
    final res = await _gateway.sendCommand(
      hardwareId: _device.hardwareId,
      action: "ACK_FAULT",
    );
    if (!mounted) return;
    setState(() => _isAckingFault = false);
    if (!res.success) {
      AppToast.showError(res.message.isNotEmpty
          ? res.message
          : "Không thể xác nhận lỗi. Thiết bị không phản hồi.");
      return;
    }
    setState(() {
      _syncProperties();
    });
    AppToast.showSuccess("Đã xác nhận đã xem cảnh báo lỗi");
  }

  Future<void> _setMeterPower(bool turnOn) async {
    if (_isBusy) return;
    if (!_device.canPerformControl) {
      AppToast.showWarning(!_device.canControl
          ? "Tài khoản của bạn chưa được cấp quyền điều khiển"
          : "Ngoài khung giờ điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})");
      return;
    }

    setState(() => _isBusy = true);
    final res = await _gateway.sendCommand(
      hardwareId: _device.hardwareId,
      action: turnOn ? "METER_POWER_ON" : "METER_POWER_OFF",
    );
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (!res.success) {
      AppToast.showError(res.message.isNotEmpty
          ? res.message
          : (turnOn
              ? "Không thể bật nguồn công tơ. Thiết bị không phản hồi."
              : "Không thể ngắt nguồn công tơ. Thiết bị không phản hồi."));
      return;
    }

    setState(() {
      _isMeterOn = turnOn;
      _device.currentProperties['is_meter_on'] = turnOn;
      _device.currentProperties['relay_status'] = turnOn ? 'ON' : 'OFF';
    });
    if (turnOn) {
      AppToast.showSuccess("Đã bật nguồn công tơ điện");
    } else {
      AppToast.showInfo("Đã ngắt nguồn công tơ điện");
    }
  }

  Future<void> _openSettings() async {
    final deleted = await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => DeviceSettingsScreen(device: _device),
      ),
    );
    if (deleted == true && mounted) {
      final stillExists = _gateway.findByHardwareId(_device.hardwareId);
      if (stillExists == null) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _device = stillExists;
        _syncProperties();
      });
    } else if (mounted) {
      setState(() => _syncProperties());
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0A0F1A) : const Color(0xFFF3F6FA);
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: bgCol,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF0E1525) : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0xFF1E293B) : AppTheme.lightBorder,
            width: 1.0,
          ),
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
          if (_device.canViewHistory)
            IconButton(
              icon: const Icon(Icons.bar_chart_rounded, color: AppTheme.brandBlue, size: 22),
              tooltip: "Biểu đồ tiêu thụ điện",
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => DeviceHistoryScreen(device: _device, initialTabIndex: 0),
                  ),
                );
              },
            ),
          if (_device.canViewHistory)
            IconButton(
              icon: Icon(Icons.history_rounded, color: textCol, size: 21),
              tooltip: "Lịch sử sự cố",
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => DeviceHistoryScreen(device: _device, initialTabIndex: 1),
                  ),
                );
              },
            ),
          if (_device.canConfig)
            IconButton(
              icon: Icon(Icons.settings_outlined, color: textCol, size: 20),
              tooltip: "Cài đặt thông số",
              onPressed: _openSettings,
            ),
          IconButton(
            icon: const Icon(Icons.headset_mic_outlined, color: AppTheme.cyanAccent, size: 20),
            tooltip: "Hỗ trợ CSKH",
            onPressed: _openSupportChat,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppTheme.brandBlue,
          onRefresh: () async {
            await _gateway.fetchDevicesFromBackend(forceProbe: false);
            if (!_device.id.startsWith('mock_')) {
              await _gateway.fetchSmartMeterEnergyStats(_device.hardwareId);
            }
            if (mounted) {
              final updated = _gateway.findByHardwareId(_device.hardwareId);
              setState(() {
                if (updated != null) _device = updated;
                _syncProperties();
              });
            }
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. CẢNH BÁO SỰ CỐ KHẨN CẤP (cmd 5 -> cần xác nhận cmd 6)
                if (_hasActiveFault) ...[
                  _buildFaultAlertCard(isDark),
                  const SizedBox(height: 14),
                ],

                // 2. HERO CARD: TỔNG ĐIỆN NĂNG (kWh) + HÔM NAY + TRẠNG THÁI RÒ ĐIỆN
                _buildHeroEnergyCard(isDark),
                const SizedBox(height: 14),

                // 3. ĐIỀU KHIỂN NGUỒN CÔNG TƠ (cmd 1 / cmd 2)
                _buildPowerControlCard(isDark, textCol, subCol),
                const SizedBox(height: 14),

                // 4. LƯỚI THÔNG SỐ THỜI GIAN THỰC (ĐIỆN ÁP, DÒNG TẢI, CÔNG SUẤT)
                _buildLiveMetricsSection(isDark, textCol, subCol),
                const SizedBox(height: 14),

                // 5. NGƯỠNG BẢO VỆ ĐANG ÁP DỤNG (LIÊN KẾT ĐẾN CÀI ĐẶT)
                _buildThresholdsSummaryCard(isDark, textCol, subCol),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFaultAlertCard(bool isDark) {
    final List<String> faultChips = [];
    if (_hasLeakCurrent) {
      faultChips.add("Rò điện chống giật");
    }
    if (_errVoltage >= 0) {
      final tag = _errVoltage > _maxVoltage
          ? "Quá áp"
          : (_errVoltage < _minVoltage ? "Thấp áp" : "Lỗi điện áp");
      faultChips.add("$tag: ${_errVoltage.toStringAsFixed(1)} V");
    }
    if (_errCurrent >= 0) {
      faultChips.add("Quá dòng tải: ${_errCurrent.toStringAsFixed(2)} A");
    }
    if (_errPower >= 0) {
      faultChips.add("Quá công suất: ${_errPower.toStringAsFixed(0)} W");
    }
    if (faultChips.isEmpty) {
      faultChips.add("Sự cố bảo vệ điện");
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF3B0D14), Color(0xFF1F0910)]
              : const [Color(0xFFFEF2F2), Color(0xFFFEE2E2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.crimsonDanger.withValues(alpha: 0.75), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: AppTheme.crimsonDanger.withValues(alpha: isDark ? 0.22 : 0.12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.crimsonDanger.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.warning_amber_rounded, color: AppTheme.crimsonDanger, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "CẢNH BÁO SỰ CỐ AN TOÀN ĐIỆN",
                      style: TextStyle(
                        color: AppTheme.crimsonDanger,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Công tơ đã tự động ngắt nguồn điện để bảo vệ phụ tải.",
                      style: TextStyle(
                        color: isDark ? Colors.white70 : const Color(0xFF7F1D1D),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: faultChips.map((chip) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.crimsonDanger.withValues(alpha: isDark ? 0.24 : 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.crimsonDanger.withValues(alpha: 0.45)),
                ),
                child: Text(
                  chip,
                  style: TextStyle(
                    color: isDark ? const Color(0xFFFECACA) : const Color(0xFF991B1B),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.crimsonDanger,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isAckingFault ? null : _acknowledgeFault,
              icon: _isAckingFault
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.verified_outlined, size: 18),
              label: Text(
                _isAckingFault ? "ĐANG GỬI XÁC NHẬN..." : "XÁC NHẬN ĐÃ XEM LỖI",
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 0.4),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroEnergyCard(bool isDark) {
    final List<Color> gradColors = isDark
        ? (_isMeterOn
            ? const [Color(0xFF0E2138), Color(0xFF0B1526), Color(0xFF0A101E)]
            : const [Color(0xFF211219), Color(0xFF14111B), Color(0xFF0D111C)])
        : (_isMeterOn
            ? const [Color(0xFF0F2B4C), Color(0xFF163D6B)]
            : const [Color(0xFF3B1D26), Color(0xFF1F1B24)]);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradColors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _isMeterOn
              ? const Color(0xFF38BDF8).withValues(alpha: 0.35)
              : AppTheme.crimsonDanger.withValues(alpha: 0.45),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top badges: LIVE + Leakage safety
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (_device.isOnline && _isStreaming)
                            ? const Color(0xFF34D399)
                            : (_isStreaming ? AppTheme.amberWarning : const Color(0xFF94A3B8)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _device.isOnline
                          ? (_isStreaming ? "TRỰC TIẾP" : "TRỰC TUYẾN")
                          : "BLE NGOẠI TUYẾN",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: (_hasLeakCurrent ? AppTheme.crimsonDanger : AppTheme.emeraldSuccess)
                      .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: (_hasLeakCurrent ? AppTheme.crimsonDanger : AppTheme.emeraldSuccess)
                        .withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _hasLeakCurrent ? Icons.gpp_bad_rounded : Icons.verified_user_rounded,
                      size: 13,
                      color: _hasLeakCurrent ? const Color(0xFFFCA5A5) : const Color(0xFF6EE7B7),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _hasLeakCurrent ? "PHÁT HIỆN RÒ ĐIỆN" : "AN TOÀN CHỐNG GIẬT",
                      style: TextStyle(
                        color: _hasLeakCurrent ? const Color(0xFFFCA5A5) : const Color(0xFF6EE7B7),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),
          const Text(
            "TỔNG ĐIỆN NĂNG TIÊU THỤ",
            style: TextStyle(
              color: Color(0xFF93C5FD),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                _totalKwh.toStringAsFixed(2),
                style: AppTheme.tabular(
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 38,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                "kWh",
                style: TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.24),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Tiêu thụ hôm nay",
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        "${_dailyKwh.toStringAsFixed(2)} kWh",
                        style: AppTheme.tabular(
                          const TextStyle(
                            color: Color(0xFFA78BFA),
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 32, color: Colors.white.withValues(alpha: 0.12)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Trạng thái rơ-le",
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            _isMeterOn ? Icons.bolt_rounded : Icons.power_off_rounded,
                            size: 16,
                            color: _isMeterOn ? const Color(0xFF34D399) : const Color(0xFFF87171),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              _isMeterOn ? "ĐANG CẤP ĐIỆN" : "ĐÃ NGẮT NGUỒN",
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _isMeterOn ? const Color(0xFF34D399) : const Color(0xFFF87171),
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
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
    );
  }

  Widget _buildPowerControlCard(bool isDark, Color textCol, Color subCol) {
    final cardBg = isDark ? const Color(0xFF131B2B) : Colors.white;
    final accent = _isMeterOn ? AppTheme.emeraldSuccess : AppTheme.crimsonDanger;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.35 : 0.3),
          width: 1.2,
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: _device.canPerformControl
          ? Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.35)),
                  ),
                  child: Icon(
                    _isMeterOn ? Icons.power_settings_new_rounded : Icons.power_off_rounded,
                    color: accent,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Nguồn điện công tơ",
                        style: TextStyle(
                          color: textCol,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _isMeterOn
                            ? "Đang cấp điện ổn định cho phụ tải"
                            : "Rơ-le đã ngắt toàn bộ phụ tải an toàn",
                        style: TextStyle(color: subCol, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _isBusy
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: AppTheme.brandBlue),
                      )
                    : Switch(
                        value: _isMeterOn,
                        activeThumbColor: Colors.white,
                        activeTrackColor: AppTheme.emeraldSuccess,
                        inactiveThumbColor: Colors.white,
                        inactiveTrackColor: AppTheme.crimsonDanger.withValues(alpha: 0.65),
                        onChanged: (val) => _setMeterPower(val),
                      ),
              ],
            )
          : Row(
              children: [
                const Icon(Icons.lock_clock_rounded, color: AppTheme.amberWarning, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _device.isWithinAllowedSchedule
                        ? "Tài khoản của bạn không có quyền bật/tắt nguồn công tơ"
                        : "Ngoài khung giờ điều khiển (${_device.accessStartTime} - ${_device.accessEndTime})",
                    style: const TextStyle(
                      color: AppTheme.amberWarning,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildLiveMetricsSection(bool isDark, Color textCol, Color subCol) {
    final double vVal = _isMeterOn ? _nowVoltage : 0.0;
    final double iVal = _isMeterOn ? _nowCurrent : 0.0;
    final double pVal = _isMeterOn ? _nowPower : 0.0;

    final bool vOutOfRange = _isMeterOn && vVal > 0 && (vVal > _maxVoltage || vVal < _minVoltage);
    final double vRatio = _maxVoltage > 0 ? (vVal / _maxVoltage).clamp(0.0, 1.0) : 0.0;

    final double iRatio = _maxCurrent > 0 ? (iVal / _maxCurrent).clamp(0.0, 1.0) : 0.0;
    final double pRatio = _maxPower > 0 ? (pVal / _maxPower).clamp(0.0, 1.0) : 0.0;

    Color barColorFor(double ratio, Color normal, {bool forceDanger = false}) {
      if (forceDanger || ratio >= 0.95) return AppTheme.crimsonDanger;
      if (ratio >= 0.8) return AppTheme.amberWarning;
      return normal;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            "THÔNG SỐ ĐO THỜI GIAN THỰC",
            style: TextStyle(
              color: subCol,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: _buildMetricCard(
                isDark: isDark,
                title: "Điện áp",
                value: vVal.toStringAsFixed(1),
                unit: "V",
                subtitle: "${_minVoltage.toInt()} – ${_maxVoltage.toInt()} V",
                icon: Icons.electric_bolt_rounded,
                accentColor: barColorFor(vRatio, const Color(0xFF06B6D4), forceDanger: vOutOfRange),
                ratio: vRatio,
                textCol: textCol,
                subCol: subCol,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMetricCard(
                isDark: isDark,
                title: "Dòng tải",
                value: iVal.toStringAsFixed(2),
                unit: "A",
                subtitle: "Tối đa ${_maxCurrent.toStringAsFixed(1)} A",
                icon: Icons.speed_rounded,
                accentColor: barColorFor(iRatio, const Color(0xFFF59E0B)),
                ratio: iRatio,
                textCol: textCol,
                subCol: subCol,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildPowerMetricWideCard(
          isDark: isDark,
          powerW: pVal,
          maxPowerW: _maxPower,
          ratio: pRatio,
          accentColor: barColorFor(pRatio, const Color(0xFF6366F1)),
          textCol: textCol,
          subCol: subCol,
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required bool isDark,
    required String title,
    required String value,
    required String unit,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
    required double ratio,
    required Color textCol,
    required Color subCol,
  }) {
    final cardBg = isDark ? const Color(0xFF131B2B) : Colors.white;
    final borderCol = isDark ? const Color(0xFF22304A) : const Color(0xFFE2E8F0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol, width: 1.1),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: accentColor, size: 16),
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(color: subCol, fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: AppTheme.tabular(
                      TextStyle(
                        color: textCol,
                        fontSize: 25,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: TextStyle(
                  color: accentColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(accentColor),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(color: subCol, fontSize: 10.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildPowerMetricWideCard({
    required bool isDark,
    required double powerW,
    required double maxPowerW,
    required double ratio,
    required Color accentColor,
    required Color textCol,
    required Color subCol,
  }) {
    final cardBg = isDark ? const Color(0xFF131B2B) : Colors.white;
    final borderCol = isDark ? const Color(0xFF22304A) : const Color(0xFFE2E8F0);
    final pct = (ratio * 100).round();

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol, width: 1.1),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(Icons.flash_on_rounded, color: accentColor, size: 17),
                  ),
                  const SizedBox(width: 9),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Công suất tức thời",
                        style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        "Giới hạn bảo vệ: ${maxPowerW.toInt()} W",
                        style: TextStyle(color: subCol, fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        powerW.toStringAsFixed(1),
                        style: AppTheme.tabular(
                          TextStyle(color: textCol, fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        "W",
                        style: TextStyle(color: accentColor, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Text(
                    "${(powerW / 1000).toStringAsFixed(2)} kW • $pct% tải",
                    style: TextStyle(color: subCol, fontSize: 10.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6.5,
              backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(accentColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThresholdsSummaryCard(bool isDark, Color textCol, Color subCol) {
    final cardBg = isDark ? const Color(0xFF131B2B) : Colors.white;
    final borderCol = isDark ? const Color(0xFF22304A) : const Color(0xFFE2E8F0);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol, width: 1.1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.shield_outlined, color: AppTheme.brandBlue, size: 18),
                  const SizedBox(width: 7),
                  Text(
                    "Ngưỡng bảo vệ đang áp dụng",
                    style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              if (_device.canConfig)
                TextButton.icon(
                  onPressed: _openSettings,
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.brandBlue,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.tune_rounded, size: 15),
                  label: const Text("Cài đặt", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildLimitPill(
                  "Điện áp cao",
                  "${_maxVoltage.toStringAsFixed(0)} V",
                  isDark,
                  textCol,
                  subCol,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildLimitPill(
                  "Điện áp thấp",
                  "${_minVoltage.toStringAsFixed(0)} V",
                  isDark,
                  textCol,
                  subCol,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildLimitPill(
                  "Dòng tải tối đa",
                  "${_maxCurrent.toStringAsFixed(1)} A",
                  isDark,
                  textCol,
                  subCol,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildLimitPill(
                  "Công suất tối đa",
                  "${_maxPower.toStringAsFixed(0)} W",
                  isDark,
                  textCol,
                  subCol,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLimitPill(String label, String val, bool isDark, Color textCol, Color subCol) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0D1422) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: subCol, fontSize: 10.5)),
          const SizedBox(height: 2),
          Text(
            val,
            style: AppTheme.tabular(
              TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  void _openSupportChat() {
    final chatDev = ChatDeviceItem(
      isOwned: true,
      hardwareId: _device.hardwareId,
      deviceName: _device.name,
      modelName: _device.modelName,
      categoryTag: "CÔNG TƠ ĐIỆN",
    );
    final cskhConv = ConversationItem(
      id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
      type: 'CSKH',
      title: 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC 24/7',
      avatarUrl: 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?w=200&auto=format&fit=crop&q=80',
      lastMessage: 'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.',
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ChatRoomScreen(
          conversation: cskhConv,
          initialDevice: chatDev,
          initialPrompt:
              "Xin chào CSKH Austec! Tôi cần hỗ trợ kỹ thuật về Công tơ điện tử ${_device.name} (ID: ${_device.hardwareId}).",
        ),
      ),
    );
  }
}
