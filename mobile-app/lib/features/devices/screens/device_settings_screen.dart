import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/utils/app_toast.dart';
import '../../auth/auth.dart';
import '../../family_sharing/screens/family_sharing_screen.dart';
import '../widgets/rf_learning_dialog.dart';

class DeviceSettingsScreen extends StatefulWidget {
  final DeviceItem device;

  const DeviceSettingsScreen({super.key, required this.device});

  @override
  State<DeviceSettingsScreen> createState() => _DeviceSettingsScreenState();
}

class _DeviceSettingsScreenState extends State<DeviceSettingsScreen> {
  final IoTGatewayClient _gateway = IoTGatewayClient();
  late TextEditingController _nameController;

  late int _openTimeout;
  late int _closeTimeout;
  late bool _isReverseDirection;
  bool _isReversingMotor = false;
  late bool _isAutoSchedule;
  late bool _isAccessLimit;
  late String _accessStartTime;
  late String _accessEndTime;
  late List<bool> _accessDays;

  // Danh sách lịch trình thực tế lưu trong thuộc tính thiết bị
  final List<Map<String, dynamic>> _schedules = [];

  // Cấu hình & danh sách khung giờ bật đèn Flash cho Camera (mặc định 18:00 -> 06:00 hàng ngày)
  String _cameraFlashMode = 'AUTO'; // 'AUTO' | 'ON' | 'OFF'
  bool _flashScheduleEnabled = true;
  final List<Map<String, dynamic>> _flashSchedules = [];

  bool _isSaving = false;
  bool _isDeleting = false;
  bool _isResettingMeter = false;
  final Map<String, dynamic> _dynamicPropValues = {};

  double _meterNum(String key, double fallback) {
    final v = widget.device.currentProperties[key];
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim()) ?? fallback;
    return fallback;
  }

  Future<void> _showMeterThresholdsPopup() async {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;

    final maxVCtrl = TextEditingController(text: _meterNum('max_voltage', 250).toStringAsFixed(0));
    final minVCtrl = TextEditingController(text: _meterNum('min_voltage', 190).toStringAsFixed(0));
    final maxICtrl = TextEditingController(text: _meterNum('max_current', 63).toStringAsFixed(1));
    final maxPCtrl = TextEditingController(
      text: _meterNum('max_power', _meterNum('power_limit_w', 12000)).toStringAsFixed(0),
    );

    final defMaxV = _meterNum('default_max_voltage', 250);
    final defMinV = _meterNum('default_min_voltage', 190);
    final defMaxI = _meterNum('default_max_current', 63);
    final defMaxP = _meterNum('default_max_power', 12000);

    bool isSubmitting = false;
    String? errorMsg;

    await showDialog(
      context: context,
      barrierDismissible: !isSubmitting,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          Widget buildField(String label, String unit, TextEditingController ctrl) {
            return TextField(
              controller: ctrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.w700, fontFamily: "monospace"),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: TextStyle(color: subCol, fontSize: 12.5),
                suffixText: unit,
                suffixStyle: const TextStyle(color: AppTheme.brandBlue, fontWeight: FontWeight.bold, fontSize: 12),
                isDense: true,
                filled: true,
                fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.brandBlue, width: 1.5),
                ),
              ),
            );
          }

          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: AppTheme.brandBlue.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.tune_rounded, color: AppTheme.brandBlue, size: 19),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    AppTheme.tr("Chỉnh sửa thông số cài đặt", "Edit Protection Thresholds"),
                    style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppTheme.tr(
                      "Cài đặt ngưỡng bảo vệ điện áp, dòng tải và công suất tối đa cho công tơ.",
                      "Configure voltage, load current, and max power protection thresholds.",
                    ),
                    style: TextStyle(color: subCol, fontSize: 11.5, height: 1.35),
                  ),
                  const SizedBox(height: 14),
                  buildField(AppTheme.tr("Điện áp tối đa (Ngưỡng trên)", "Max Voltage (Upper Limit)"), "V", maxVCtrl),
                  const SizedBox(height: 10),
                  buildField(AppTheme.tr("Điện áp tối thiểu (Ngưỡng dưới)", "Min Voltage (Lower Limit)"), "V", minVCtrl),
                  const SizedBox(height: 10),
                  buildField(AppTheme.tr("Dòng tải tối đa", "Max Load Current"), "A", maxICtrl),
                  const SizedBox(height: 10),
                  buildField(AppTheme.tr("Công suất tối đa", "Max Power"), "W", maxPCtrl),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      "${AppTheme.tr("Mặc định ghép nối", "Pairing defaults")}: ${defMinV.toInt()}–${defMaxV.toInt()}V • ${defMaxI.toStringAsFixed(1)}A • ${defMaxP.toInt()}W",
                      style: TextStyle(color: subCol, fontSize: 10.5, fontFamily: "monospace"),
                    ),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMsg!,
                      style: const TextStyle(color: AppTheme.crimsonDanger, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.of(dlgCtx).pop(),
                child: Text(AppTheme.t("cancel")),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final maxV = double.tryParse(maxVCtrl.text.trim().replaceAll(',', '.'));
                        final minV = double.tryParse(minVCtrl.text.trim().replaceAll(',', '.'));
                        final maxI = double.tryParse(maxICtrl.text.trim().replaceAll(',', '.'));
                        final maxP = double.tryParse(maxPCtrl.text.trim().replaceAll(',', '.'));

                        if (maxV == null || minV == null || maxI == null || maxP == null) {
                          setDlgState(() => errorMsg = AppTheme.tr(
                            "Vui lòng nhập đầy đủ số hợp lệ cho cả 4 thông số.",
                            "Please enter valid numbers for all 4 thresholds.",
                          ));
                          return;
                        }
                        if (minV <= 0 || maxV <= 0 || maxI <= 0 || maxP <= 0) {
                          setDlgState(() => errorMsg = AppTheme.tr(
                            "Các giá trị ngưỡng bảo vệ phải lớn hơn 0.",
                            "All protection threshold values must be greater than 0.",
                          ));
                          return;
                        }
                        if (minV >= maxV) {
                          setDlgState(() => errorMsg = AppTheme.tr(
                            "Điện áp tối thiểu phải nhỏ hơn điện áp tối đa.",
                            "Minimum voltage must be less than maximum voltage.",
                          ));
                          return;
                        }

                        setDlgState(() {
                          errorMsg = null;
                          isSubmitting = true;
                        });

                        final res = await _gateway.sendCommand(
                          hardwareId: widget.device.hardwareId,
                          action: "CONFIG_METER_LIMITS",
                          parameters: {
                            'max_voltage': maxV,
                            'min_voltage': minV,
                            'max_current': maxI,
                            'max_power': maxP,
                          },
                        );

                        if (!ctx.mounted) return;
                        setDlgState(() => isSubmitting = false);

                        if (res.success) {
                          widget.device.currentProperties['max_voltage'] = maxV;
                          widget.device.currentProperties['min_voltage'] = minV;
                          widget.device.currentProperties['max_current'] = maxI;
                          widget.device.currentProperties['max_power'] = maxP;
                          widget.device.currentProperties['power_limit_w'] = maxP;
                          _dynamicPropValues['power_limit_w'] = maxP;
                          if (mounted) setState(() {});
                          Navigator.of(dlgCtx).pop();
                          AppToast.showSuccess(AppTheme.tr(
                            "Đã cập nhật 4 thông số bảo vệ công tơ thành công!",
                            "Updated all 4 meter protection thresholds!",
                          ));
                        } else {
                          setDlgState(() {
                            errorMsg = res.message.isNotEmpty
                                ? res.message
                                : AppTheme.tr(
                                    "Công tơ không phản hồi. Vui lòng kiểm tra kết nối.",
                                    "Meter did not respond. Please check connection.",
                                  );
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(AppTheme.tr("Lưu thông số", "Save Limits"), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );

    maxVCtrl.dispose();
    minVCtrl.dispose();
    maxICtrl.dispose();
    maxPCtrl.dispose();
  }

  Future<void> _handleResetSmartMeterWithOtp() async {
    if (_isResettingMeter) return;
    final isDark = AppTheme.isDarkMode;
    final defMaxV = _meterNum('default_max_voltage', 250);
    final defMinV = _meterNum('default_min_voltage', 190);
    final defMaxI = _meterNum('default_max_current', 63);
    final defMaxP = _meterNum('default_max_power', 12000);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.restart_alt_rounded, color: AppTheme.amberWarning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                AppTheme.tr("Đặt lại công tơ (Reset)", "Reset Smart Meter"),
                style: const TextStyle(color: AppTheme.amberWarning, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          AppTheme.tr(
            "Thao tác này yêu cầu xác thực OTP và sẽ đưa 4 thông số bảo vệ đang sử dụng về lại giá trị mặc định ban đầu khi ghép nối:\n\n"
            "• Điện áp: ${defMinV.toInt()} V – ${defMaxV.toInt()} V\n"
            "• Dòng tải tối đa: ${defMaxI.toStringAsFixed(1)} A\n"
            "• Công suất tối đa: ${defMaxP.toInt()} W",
            "This requires OTP verification and will restore the 4 protection thresholds to their pairing defaults:\n\n"
            "• Voltage: ${defMinV.toInt()} V – ${defMaxV.toInt()} V\n"
            "• Max Current: ${defMaxI.toStringAsFixed(1)} A\n"
            "• Max Power: ${defMaxP.toInt()} W",
          ),
          style: TextStyle(color: isDark ? AppTheme.textSecondary : Colors.grey[800], fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppTheme.t("cancel")),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.amberWarning, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppTheme.tr("Tiếp tục xác thực OTP", "Continue to OTP")),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final stepUpToken = await StepUpVerifySheet.show(
      context,
      purpose: 'RESET_SMART_METER',
      title: AppTheme.tr('Xác thực đặt lại Công tơ điện tử', 'Verify Smart Meter Reset'),
      warningDetail: AppTheme.tr(
        "Đặt lại Công tơ '${widget.device.name}' (${widget.device.hardwareId}) về 4 thông số cài đặt mặc định ban đầu.",
        "Reset meter '${widget.device.name}' (${widget.device.hardwareId}) to factory default limits.",
      ),
      isDanger: true,
    );
    if (stepUpToken == null || !mounted) return;

    setState(() => _isResettingMeter = true);
    final res = await _gateway.sendCommand(
      hardwareId: widget.device.hardwareId,
      action: "RESET",
      stepUpToken: stepUpToken,
    );

    if (!mounted) return;
    setState(() => _isResettingMeter = false);

    if (res.success) {
      setState(() {
        widget.device.currentProperties['max_voltage'] = defMaxV;
        widget.device.currentProperties['min_voltage'] = defMinV;
        widget.device.currentProperties['max_current'] = defMaxI;
        widget.device.currentProperties['max_power'] = defMaxP;
        widget.device.currentProperties['power_limit_w'] = defMaxP;
        _dynamicPropValues['power_limit_w'] = defMaxP;
      });
      AppToast.showSuccess(AppTheme.tr(
        "Đã đặt lại công tơ về 4 thông số mặc định thành công!",
        "Smart meter restored to default limits!",
      ));
    } else {
      AppToast.showError(
        res.message.isNotEmpty
            ? res.message
            : AppTheme.tr(
                "Không thể đặt lại công tơ. Vui lòng kiểm tra kết nối hoặc xác thực OTP.",
                "Failed to reset meter. Please check connection or OTP.",
              ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.device.canConfig) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppTheme.tr(
                "Bạn không có quyền cài đặt thiết bị này",
                "You do not have permission to configure this device",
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

    _nameController = TextEditingController(text: widget.device.name);
    _openTimeout = widget.device.openTimeoutSeconds;
    _closeTimeout = widget.device.closeTimeoutSeconds;
    _isReverseDirection = widget.device.isReverseDirection ||
        widget.device.currentProperties['is_reverse_direction'] == true;
    _isAutoSchedule = widget.device.isAutoScheduleActive;
    _isAccessLimit = widget.device.isAccessLimitActive;
    _accessStartTime = widget.device.accessStartTime;
    _accessEndTime = widget.device.accessEndTime;
    _accessDays = List<bool>.from(widget.device.accessDays);

    final rawSchedules = widget.device.currentProperties['schedules'];
    if (rawSchedules is List) {
      for (final s in rawSchedules) {
        if (s is Map) {
          _schedules.add(Map<String, dynamic>.from(s));
        }
      }
    }

    // Khởi tạo lịch đèn Flash Camera (mặc định mở đèn 18:00 tối -> 06:00 sáng hàng ngày)
    final rawFlashMode = (widget.device.currentProperties['flash_mode'] ?? 'AUTO').toString().toUpperCase();
    _cameraFlashMode = (rawFlashMode == 'ON' || rawFlashMode == 'OFF') ? rawFlashMode : 'AUTO';
    _flashScheduleEnabled = widget.device.currentProperties['flash_schedule_enabled'] != false;
    final rawFlashSchedules = widget.device.currentProperties['flash_schedules'];
    if (rawFlashSchedules is List && rawFlashSchedules.isNotEmpty) {
      for (final fs in rawFlashSchedules) {
        if (fs is Map) {
          _flashSchedules.add(Map<String, dynamic>.from(fs));
        }
      }
    } else {
      final defStart = (widget.device.currentProperties['flash_start_time'] ?? '18:00').toString();
      final defEnd = (widget.device.currentProperties['flash_end_time'] ?? '06:00').toString();
      _flashSchedules.add({
        'id': 'flash-default-night',
        'startTime': defStart,
        'endTime': defEnd,
        'days': 'Hàng ngày',
        'selectedDays': [true, true, true, true, true, true, true],
        'enabled': true,
      });
    }

    // Nạp giá trị ban đầu cho 2 thuộc tính Mẫu thương phẩm được giữ lại (Khóa chốt an toàn & Khóa phím trẻ em)
    for (final p in _filteredModelProperties()) {
      final key = (p['propertyKey'] ?? '').toString();
      if (key.isNotEmpty) {
        _dynamicPropValues[key] = widget.device.currentProperties[key];
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    if (!widget.device.canConfig) {
      AppToast.showWarning(AppTheme.tr(
        "Tài khoản của bạn là thành viên phụ và chưa được cấp quyền chỉnh sửa cấu hình.",
        "Your member account does not have permission to edit settings.",
      ));
      return;
    }
    if (_isSaving) return;
    setState(() => _isSaving = true);

    final newName = _nameController.text.trim();
    widget.device.name = newName;
    widget.device.openTimeoutSeconds = _openTimeout;
    widget.device.closeTimeoutSeconds = _closeTimeout;
    widget.device.isReverseDirection = _isReverseDirection;
    widget.device.isAutoScheduleActive = _isAutoSchedule;
    widget.device.isAccessLimitActive = _isAccessLimit;
    widget.device.accessStartTime = _accessStartTime;
    widget.device.accessEndTime = _accessEndTime;
    widget.device.accessDays = _accessDays;

    final isCamSave = widget.device.category == DeviceCategory.camera ||
        widget.device.hardwareId.toUpperCase().startsWith('CAM') ||
        widget.device.modelCode.toUpperCase().contains('CAMERA');
    final firstActiveFlash = _flashSchedules.firstWhere(
      (s) => s['enabled'] != false,
      orElse: () => _flashSchedules.isNotEmpty
          ? _flashSchedules.first
          : {'startTime': '18:00', 'endTime': '06:00'},
    );
    final flashProps = isCamSave
        ? <String, dynamic>{
            'flash_mode': _cameraFlashMode,
            'flash_schedule_enabled': _flashScheduleEnabled,
            'flash_schedules': _flashSchedules,
            'flash_start_time': (firstActiveFlash['startTime'] ?? '18:00').toString(),
            'flash_end_time': (firstActiveFlash['endTime'] ?? '06:00').toString(),
          }
        : const <String, dynamic>{};

    widget.device.currentProperties['schedules'] = _schedules;
    widget.device.currentProperties['is_reverse_direction'] = _isReverseDirection;
    if (isCamSave) {
      widget.device.currentProperties.addAll(flashProps);
    }
    final Map<String, dynamic> propsToSave = {
      'open_timeout': _openTimeout,
      'close_timeout': _closeTimeout,
      'is_reverse_direction': _isReverseDirection,
      'is_auto_schedule': _isAutoSchedule,
      'access_limit': _isAccessLimit,
      'access_start': _accessStartTime,
      'access_end': _accessEndTime,
      'access_days': _accessDays,
      'schedules': _schedules,
      ...flashProps,
      ..._dynamicPropValues,
    };

    // 1. Gọi API đổi tên
    final nameOk = await _gateway.updateDeviceName(widget.device.hardwareId, newName);
    // 2. Gọi API cập nhật thông số thuộc tính
    final propOk = await _gateway.updateDeviceProperties(widget.device.hardwareId, propsToSave);

    if (mounted) {
      setState(() => _isSaving = false);
      Navigator.of(context).pop(true);
      if (nameOk || propOk) {
        AppToast.showSuccess(AppTheme.tr("Đã lưu cài đặt thành công!", "Settings saved successfully!"));
      } else {
        AppToast.showInfo(AppTheme.tr("Đã lưu cài đặt (ngoại tuyến)!", "Settings saved (offline)!"));
      }
    }
  }

  void _showUnpairDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.isDarkMode ? AppTheme.surfaceDark : Colors.white,
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: AppTheme.crimsonDanger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.device.userRole == FamilyRole.owner
                    ? AppTheme.tr("Hủy ghép nối thiết bị", "Unpair Device")
                    : AppTheme.tr("Gỡ thiết bị khỏi danh sách", "Remove Device"),
                style: const TextStyle(color: AppTheme.crimsonDanger, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          widget.device.userRole == FamilyRole.owner
              ? AppTheme.tr(
                  "Bạn có chắc muốn xóa và hủy ghép nối thiết bị '${widget.device.name}' (${widget.device.hardwareId}) khỏi tài khoản?",
                  "Are you sure you want to delete and unpair '${widget.device.name}' (${widget.device.hardwareId}) from your account?",
                )
              : AppTheme.tr(
                  "Bạn có chắc muốn gỡ thiết bị '${widget.device.name}' (${widget.device.hardwareId}) khỏi danh sách của bạn?",
                  "Are you sure you want to remove '${widget.device.name}' (${widget.device.hardwareId}) from your list?",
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
            onPressed: () async {
              Navigator.of(ctx).pop();

              String? stepUpToken;
              // Chức năng #7: Nếu là Chủ sở hữu (OWNER) hủy ghép nối & Factory Reset -> bắt buộc Step-up OTP Gmail/Zalo
              if (widget.device.userRole == FamilyRole.owner) {
                stepUpToken = await StepUpVerifySheet.show(
                  context,
                  purpose: 'UNPAIR_DEVICE',
                  title: AppTheme.tr('Hủy ghép nối & Đặt lại thiết bị', 'Unpair & Factory Reset'),
                  warningDetail: AppTheme.tr(
                    "Thao tác này sẽ xóa toàn bộ thành viên gia đình và đặt lại thiết bị '${widget.device.name}' (${widget.device.hardwareId}) về trạng thái xuất xưởng.",
                    "This removes all family members and resets '${widget.device.name}' (${widget.device.hardwareId}) to factory settings.",
                  ),
                  isDanger: true,
                );
                if (stepUpToken == null || !mounted) return;
              }

              setState(() => _isDeleting = true);
              final ok = await _gateway.unpairDevice(
                widget.device.hardwareId,
                stepUpToken: stepUpToken,
              );
              if (mounted) {
                setState(() => _isDeleting = false);
                if (ok) {
                  Navigator.of(context).pop(true);
                  AppToast.showSuccess(AppTheme.tr(
                    "Đã xóa và hủy ghép nối thiết bị thành công!",
                    "Device unpaired and removed successfully!",
                  ));
                } else {
                  AppToast.showError(AppTheme.tr(
                    "Không thể hủy ghép nối thiết bị. Vui lòng kiểm tra mạng hoặc xác thực lại.",
                    "Failed to unpair device. Please check network or verify again.",
                  ));
                }
              }
            },
            child: Text(AppTheme.tr("Xác nhận Xóa", "Confirm Delete")),
          ),
        ],
      ),
    );
  }

  Future<void> _handleToggleReverseDirection(bool nextVal) async {
    if (_isReversingMotor) return;
    setState(() => _isReversingMotor = true);

    final res = await _gateway.sendCommand(
      hardwareId: widget.device.hardwareId,
      action: "REVERSE_DIRECTION",
    );

    if (!mounted) return;
    setState(() => _isReversingMotor = false);

    if (res.success) {
      setState(() {
        _isReverseDirection = nextVal;
        widget.device.isReverseDirection = nextVal;
        widget.device.currentProperties['is_reverse_direction'] = nextVal;
      });
      unawaited(_gateway.updateDeviceProperties(widget.device.hardwareId, {
        'is_reverse_direction': nextVal,
      }));
      AppToast.showSuccess(
        nextVal
            ? AppTheme.tr("Đã bật đảo chiều đóng/mở cửa cuốn!", "Motor reverse direction enabled!")
            : AppTheme.tr("Đã chuyển về chiều đóng/mở cửa mặc định!", "Restored default motor direction!"),
      );
    } else {
      AppToast.showError(
        res.message.isNotEmpty
            ? res.message
            : AppTheme.tr(
                "Không thể gửi lệnh đảo chiều tới bo mạch. Vui lòng kiểm tra kết nối.",
                "Failed to send reverse command to device. Please check connection.",
              ),
      );
    }
  }

  Future<void> _pickTime({required bool isStart}) async {
    final currentStr = isStart ? _accessStartTime : _accessEndTime;
    final parts = currentStr.split(":");
    final initialTime = TimeOfDay(
      hour: int.tryParse(parts[0]) ?? (isStart ? 8 : 17),
      minute: int.tryParse(parts.length > 1 ? parts[1] : "00") ?? 0,
    );

    final picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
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
      final formatted =
          "${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}";
      setState(() {
        if (isStart) {
          _accessStartTime = formatted;
        } else {
          _accessEndTime = formatted;
        }
      });
    }
  }

  void _openRfRemoteSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        bool isLearning = false;
        String? deletingRfId;

        List<Map<String, dynamic>> readRemotes() {
          final raw = widget.device.currentProperties['rf_remotes'];
          if (raw is List) {
            final out = <Map<String, dynamic>>[];
            for (int i = 0; i < raw.length; i++) {
              final item = raw[i];
              if (item is Map) {
                out.add({
                  'rfId': (item['rfId'] ?? item['id'] ?? 'RF-${i + 1}').toString().trim(),
                  'name': (item['name'] ?? 'Tay cầm ${i + 1}').toString().trim(),
                  if (item['createdAt'] != null) 'createdAt': item['createdAt'].toString(),
                });
              }
            }
            return out;
          }
          return [];
        }

        Future<void> saveRemotesList(
          List<Map<String, dynamic>> nextList,
          StateSetter setSheetState,
        ) async {
          widget.device.currentProperties['rf_remotes'] = nextList;
          widget.device.currentProperties['rf_remote_count'] = nextList.length;
          widget.device.rfRemoteCount = nextList.length;
          if (mounted) setState(() {});
          setSheetState(() {});
          await _gateway.updateDeviceProperties(widget.device.hardwareId, {
            'rf_remotes': nextList,
            'rf_remote_count': nextList.length,
          });
        }

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final isDark = AppTheme.isDarkMode;
            final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
            final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
            final remotes = readRemotes();

            Future<void> handleLearnNewRemote() async {
              if (isLearning || deletingRfId != null) return;
              setSheetState(() => isLearning = true);

              final res = await RfLearningDialog.show(
                ctx,
                hardwareId: widget.device.hardwareId,
                gateway: _gateway,
                timeoutSeconds: 10,
              );

              if (!ctx.mounted) return;
              setSheetState(() => isLearning = false);

              if (res != null && res.success) {
                if (mounted) setState(() {});
                setSheetState(() {});
                final latest = readRemotes();
                final lastRemote = latest.isNotEmpty ? latest.last : null;
                AppToast.showSuccess(
                  lastRemote != null
                      ? "Đã học thành công ${lastRemote['name']} (rfId: ${lastRemote['rfId']})!"
                      : res.message,
                );
              }
            }

            Future<void> handleDeleteRemote({String? rfId}) async {
              if (isLearning || deletingRfId != null) return;
              final bool isDeleteAll = rfId == null || rfId == '12';
              setSheetState(() => deletingRfId = isDeleteAll ? 'ALL' : rfId);

              final res = await _gateway.sendCommand(
                hardwareId: widget.device.hardwareId,
                action: isDeleteAll ? "RF_CLEAR_ALL" : "RF_CLEAR",
                parameters: {'rfId': isDeleteAll ? 12 : rfId},
              );

              if (!ctx.mounted) return;
              setSheetState(() => deletingRfId = null);

              if (res.success) {
                final current = readRemotes();
                final updated = isDeleteAll
                    ? <Map<String, dynamic>>[]
                    : current.where((r) => r['rfId']?.toString() != rfId).toList();
                await saveRemotesList(updated, setSheetState);
                AppToast.showSuccess(
                  isDeleteAll
                      ? "Đã xóa toàn bộ tay cầm RF trên mạch (rfId: 12)!"
                      : "Đã xóa tay cầm RF (rfId: $rfId)!",
                );
              } else {
                AppToast.showError(
                  res.message.isNotEmpty
                      ? res.message
                      : "Không thể xóa tay cầm RF. Vui lòng kiểm tra kết nối thiết bị.",
                );
              }
            }

            Future<void> showRenameRemoteDialog(Map<String, dynamic> remote) async {
              final targetRfId = (remote['rfId'] ?? '').toString();
              final currentName = (remote['name'] ?? 'Tay cầm').toString();
              final ctrl = TextEditingController(text: currentName);

              final newName = await showDialog<String>(
                context: ctx,
                builder: (dlgCtx) => AlertDialog(
                  backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  title: Text(
                    "Đổi tên tay cầm RF",
                    style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Mã định danh phần cứng: rfId = $targetRfId",
                        style: const TextStyle(
                          color: AppTheme.brandBlue,
                          fontSize: 11.5,
                          fontFamily: "monospace",
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: ctrl,
                        autofocus: true,
                        style: TextStyle(color: textCol, fontSize: 14),
                        decoration: InputDecoration(
                          labelText: "Tên tay cầm hiển thị",
                          labelStyle: TextStyle(color: subCol, fontSize: 12.5),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(),
                      child: const Text("Hủy"),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandBlue,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(dlgCtx).pop(ctrl.text.trim()),
                      child: const Text("Lưu tên"),
                    ),
                  ],
                ),
              );

              if (newName != null && newName.isNotEmpty) {
                final list = readRemotes();
                for (final r in list) {
                  if (r['rfId']?.toString() == targetRfId) {
                    r['name'] = newName;
                  }
                }
                await saveRemotesList(list, setSheetState);
                AppToast.showSuccess("Đã đổi tên thành '$newName' (rfId: $targetRfId)");
              }
            }

            final mq = MediaQuery.of(ctx);
            final double bottomInset = mq.viewInsets.bottom > mq.viewPadding.bottom
                ? mq.viewInsets.bottom
                : mq.viewPadding.bottom;

            return Container(
              constraints: BoxConstraints(
                maxHeight: mq.size.height * 0.84,
              ),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(
                    color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder,
                    width: 1.5,
                  ),
                ),
              ),
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                24 + bottomInset,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.settings_remote_rounded, color: AppTheme.brandBlue, size: 22),
                          const SizedBox(width: 8),
                          Text(
                            "Quản Lý Tay Cầm RF (${remotes.length})",
                            style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: Icon(Icons.close, color: textCol),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  Text(
                    "Khi bấm Học tay cầm mới (cmd: 11), hãy nhấn nút trên tay cầm RF thực tế để mạch gửi rfId về hệ thống.",
                    style: TextStyle(color: subCol, fontSize: 11.5, height: 1.35),
                  ),
                  const SizedBox(height: 14),
                  if (remotes.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                      decoration: BoxDecoration(
                        color: isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.sensors_off_rounded, color: subCol, size: 32),
                          const SizedBox(height: 8),
                          Text(
                            "Chưa có tay cầm RF nào được học",
                            style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "Nhấn nút 'Học lệnh tay cầm RF mới' bên dưới để thêm Tay cầm 1, Tay cầm 2...",
                            textAlign: TextAlign.center,
                            style: TextStyle(color: subCol, fontSize: 11.5),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: remotes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final item = remotes[idx];
                          final rfId = (item['rfId'] ?? '').toString();
                          final rName = (item['name'] ?? 'Tay cầm ${idx + 1}').toString();
                          final isDeletingThis = deletingRfId == rfId;

                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: AppTheme.brandBlue.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(Icons.radio_button_checked, color: AppTheme.brandBlue, size: 19),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        rName,
                                        style: TextStyle(color: textCol, fontWeight: FontWeight.bold, fontSize: 13.5),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        "rfId: $rfId",
                                        style: TextStyle(color: subCol, fontSize: 11, fontFamily: "monospace"),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: "Đổi tên tay cầm",
                                  icon: Icon(Icons.edit_outlined, size: 18, color: textCol),
                                  onPressed: () => showRenameRemoteDialog(item),
                                ),
                                isDeletingThis
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.roseDanger),
                                      )
                                    : IconButton(
                                        tooltip: "Xóa tay cầm này (cmd: 12, rfId: $rfId)",
                                        icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppTheme.roseDanger),
                                        onPressed: () => handleDeleteRemote(rfId: rfId),
                                      ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: isLearning ? null : handleLearnNewRemote,
                      icon: isLearning
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.add_circle_outline_rounded, color: Colors.white, size: 20),
                      label: Text(
                        isLearning
                            ? "ĐANG CHỜ NHẤN NÚT TRÊN TAY CẦM RF..."
                            : "Học lệnh tay cầm RF mới (cmd: 11)",
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandBlue,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  if (remotes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 42,
                      child: OutlinedButton.icon(
                        onPressed: (isLearning || deletingRfId != null)
                            ? null
                            : () => handleDeleteRemote(rfId: '12'),
                        icon: deletingRfId == 'ALL'
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.crimsonDanger),
                              )
                            : const Icon(Icons.delete_sweep_outlined, color: AppTheme.crimsonDanger, size: 19),
                        label: const Text(
                          "Xóa tất cả tay cầm RF (cmd: 12, rfId: 12)",
                          style: TextStyle(color: AppTheme.crimsonDanger, fontWeight: FontWeight.bold, fontSize: 12.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppTheme.crimsonDanger, width: 1.2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showAddScheduleDialog() async {
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 7, minute: 0),
    );
    if (pickedTime == null || !mounted) return;

    String formattedTime =
        "${pickedTime.hour.toString().padLeft(2, '0')}:${pickedTime.minute.toString().padLeft(2, '0')}";
    final isSwitch = widget.device.category == DeviceCategory.lightSwitch;
    String selectedAction = isSwitch ? "Bật công tắc" : "Mở 100%";
    String scheduleType = "weekly"; // "weekly" (Lặp lại hàng tuần) hoặc "this_week" (Chỉ tuần này)
    List<bool> selectedDays = [true, true, true, true, true, true, true]; // T2..CN
    final dayLabels = ["T2", "T3", "T4", "T5", "T6", "T7", "CN"];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isDark = AppTheme.isDarkMode;
          final isAllDays = selectedDays.every((d) => d);

          String getDaysSummary() {
            if (isAllDays) return "Hàng ngày";
            final activeDays = <String>[];
            for (int i = 0; i < 7; i++) {
              if (selectedDays[i]) activeDays.add(dayLabels[i]);
            }
            if (activeDays.isEmpty) return "Chưa chọn ngày";
            return activeDays.join(", ");
          }

          return AlertDialog(
            backgroundColor:
                isDark ? const Color(0xFF18181B) : Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text("Thêm lịch trình mới",
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                InkWell(
                  onTap: () async {
                    final newTime = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(
                        hour: int.tryParse(formattedTime.split(":")[0]) ?? 7,
                        minute: int.tryParse(formattedTime.split(":")[1]) ?? 0,
                      ),
                    );
                    if (newTime != null) {
                      setDialogState(() {
                        formattedTime =
                            "${newTime.hour.toString().padLeft(2, '0')}:${newTime.minute.toString().padLeft(2, '0')}";
                      });
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.brandBlue.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.access_time_filled, color: AppTheme.brandBlue, size: 14),
                        const SizedBox(width: 4),
                        Text(
                          formattedTime,
                          style: const TextStyle(
                            color: AppTheme.brandBlue,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Hành động thực hiện:",
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    initialValue: selectedAction,
                    isDense: true,
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    dropdownColor: isDark ? const Color(0xFF27272A) : Colors.white,
                    items: (isSwitch
                            ? ["Bật công tắc", "Tắt công tắc"]
                            : ["Mở 100%", "Mở 50%", "Mở 20%", "Đóng 0%"])
                        .map((act) => DropdownMenuItem(value: act, child: Text(act, style: const TextStyle(fontSize: 13))))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedAction = val);
                    },
                  ),
                  const SizedBox(height: 14),

                  const Text("Loại lịch trình:",
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => scheduleType = "weekly"),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: scheduleType == "weekly"
                                  ? AppTheme.brandBlue.withValues(alpha: 0.15)
                                  : (isDark ? const Color(0xFF27272A) : const Color(0xFFF1F5F9)),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: scheduleType == "weekly" ? AppTheme.brandBlue : Colors.transparent,
                                width: 1.2,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                "Lặp lại hàng tuần",
                                style: TextStyle(
                                  color: scheduleType == "weekly"
                                      ? AppTheme.brandBlue
                                      : (isDark ? Colors.white70 : Colors.black87),
                                  fontSize: 11,
                                  fontWeight: scheduleType == "weekly" ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => scheduleType = "this_week"),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: scheduleType == "this_week"
                                  ? AppTheme.brandBlue.withValues(alpha: 0.15)
                                  : (isDark ? const Color(0xFF27272A) : const Color(0xFFF1F5F9)),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: scheduleType == "this_week" ? AppTheme.brandBlue : Colors.transparent,
                                width: 1.2,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                "Chỉ tuần này",
                                style: TextStyle(
                                  color: scheduleType == "this_week"
                                      ? AppTheme.brandBlue
                                      : (isDark ? Colors.white70 : Colors.black87),
                                  fontSize: 11,
                                  fontWeight: scheduleType == "this_week" ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text("Ngày áp dụng:",
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
                      InkWell(
                        onTap: () {
                          setDialogState(() {
                            final makeAll = !isAllDays;
                            for (int i = 0; i < 7; i++) {
                              selectedDays[i] = makeAll;
                            }
                          });
                        },
                        child: Text(
                          isAllDays ? "Bỏ chọn tất cả" : "Tất cả các ngày",
                          style: const TextStyle(
                            color: AppTheme.cyanAccent,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(7, (i) {
                      final isSelected = selectedDays[i];
                      return InkWell(
                        onTap: () {
                          setDialogState(() {
                            selectedDays[i] = !selectedDays[i];
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.brandBlue
                                : (isDark ? const Color(0xFF27272A) : const Color(0xFFF1F5F9)),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.brandBlue
                                  : (isDark ? const Color(0xFF3F3F46) : const Color(0xFFCBD5E1)),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              dayLabels[i],
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : (isDark ? Colors.white70 : Colors.black87),
                                fontSize: 11,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text("Hủy")),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandBlue,
                    foregroundColor: Colors.white),
                onPressed: () {
                  final daysText = getDaysSummary();
                  final typeLabel = scheduleType == "weekly" ? "Lặp lại" : "Chỉ tuần này";
                  setState(() {
                    _schedules.add({
                      "title": "$selectedAction lúc $formattedTime",
                      "time": formattedTime,
                      "days": daysText,
                      "scheduleType": scheduleType,
                      "scheduleTypeLabel": typeLabel,
                      "selectedDays": List<bool>.from(selectedDays),
                      "action": selectedAction,
                      "enabled": true,
                    });
                  });
                  Navigator.of(ctx).pop();
                },
                child: const Text("Thêm"),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final daysOfWeek = AppTheme.currentLang == 'vi'
        ? ["T2", "T3", "T4", "T5", "T6", "T7", "CN"]
        : ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final iconCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final isRollerDoor = widget.device.category == DeviceCategory.rollerDoor;
    final hwLower = widget.device.hardwareId.toLowerCase();
    final modelLower = widget.device.modelCode.toLowerCase();
    final isWallDoor = isRollerDoor && (
      hwLower.contains('amtuong') ||
      hwLower.contains('eco') ||
      modelLower.contains('eco') ||
      modelLower.contains('inwall')
    );
    final isCentralDoor = isRollerDoor && !isWallDoor && (
      modelLower.contains('door_hub_wifrftt') ||
      hwLower.startsWith('wifirf') ||
      hwLower.startsWith('wifrf') ||
      hwLower.startsWith('cuacuon') ||
      hwLower.startsWith('vvcucuon') ||
      hwLower.startsWith('at-door')
    );
    final hasRfRemote = isCentralDoor;
    final bool isBms = hwLower.contains('bms') || modelLower.contains('bms');
    final isSmartMetter = !isBms &&
        (widget.device.category == DeviceCategory.energyManage ||
            modelLower.contains('meter') ||
            hwLower.contains('smartmetter') ||
            hwLower.contains('smartmeter') ||
            hwLower.contains('congto'));
    final isCamera = widget.device.category == DeviceCategory.camera ||
        hwLower.startsWith('cam') ||
        hwLower.startsWith('wificam') ||
        (hwLower.contains('cam') && !hwLower.contains('ocam')) ||
        modelLower.contains('camera');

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
        title: Text(
          "${AppTheme.t("settings")} ${widget.device.categoryDisplayName}",
          style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        actions: [
          _isSaving
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: textCol),
                    ),
                  ),
                )
              : TextButton(
                  onPressed: _saveSettings,
                  child: Text(
                    AppTheme.tr("Lưu", "Save"),
                    style: const TextStyle(color: AppTheme.brandBlue, fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.device.canConfig)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.amberWarning.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.amberWarning.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_clock_rounded, color: AppTheme.amberWarning, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        AppTheme.tr(
                          "Bạn đang xem ở chế độ thành viên (Chỉ đọc). Chỉ chủ sở hữu hoặc tài khoản được cấp quyền cấu hình mới có thể thay đổi tham số.",
                          "You are viewing in read-only member mode. Only the owner or authorized accounts can edit settings.",
                        ),
                        style: TextStyle(color: textCol, fontSize: 11.5, height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),

            // CARD 1: THÔNG TIN THIẾT BỊ
            _buildSectionHeader(AppTheme.tr("THÔNG TIN THIẾT BỊ", "DEVICE INFORMATION")),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _cardBox(isDark),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _nameController,
                    style: TextStyle(color: textCol, fontWeight: FontWeight.w600, fontSize: 14),
                    decoration: InputDecoration(
                      labelText: AppTheme.tr("Tên thiết bị hiển thị", "Display Name"),
                      labelStyle: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                      filled: true,
                      fillColor: isDark ? AppTheme.surface.withValues(alpha: 0.6) : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.brandBlue, width: 1.5),
                      ),
                      prefixIcon: Icon(Icons.door_sliding_outlined, color: iconCol, size: 20),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildMetaRow(AppTheme.tr("Mã thiết bị", "Hardware ID"), widget.device.hardwareId, isCode: true),
                  const SizedBox(height: 10),
                  _buildMetaRow(AppTheme.tr("Loại thiết bị", "Device Type"), widget.device.modelName.isNotEmpty ? widget.device.modelName : widget.device.categoryDisplayName),
                  const SizedBox(height: 10),
                  _buildMetaRow(AppTheme.tr("Chủ sở hữu thiết bị", "Owner"), widget.device.ownerName.isNotEmpty ? widget.device.ownerName : AppTheme.tr("Chủ sở hữu", "Owner")),
                  const SizedBox(height: 10),
                  _buildMetaRow(
                    AppTheme.tr("Trạng thái kết nối", "Connection Status"),
                    widget.device.isOnline
                        ? AppTheme.tr("Trực tuyến (Online)", "Online")
                        : AppTheme.tr("Ngoại tuyến (BLE khả dụng)", "Offline (BLE available)"),
                    isStatus: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // CARD 2: CÀI ĐẶT THỜI GIAN TIMEOUT & ĐẢO CHIỀU ĐỘNG CƠ (DÀNH CHO CẢ 2 LOẠI CỬA CUỐN)
            if (isRollerDoor) ...[
              _buildSectionHeader(AppTheme.tr("CHIỀU ĐỘNG CƠ & HIỆU CHUẨN HÀNH TRÌNH", "MOTOR DIRECTION & TRAVEL CALIBRATION")),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: _cardBox(isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Mục Toggle Đảo chiều đóng/mở cửa (Mã lệnh 6) cho cả Cửa cuốn trung tâm & Cửa cuốn âm tường
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: AppTheme.brandBlue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.swap_vert_circle_outlined,
                            color: AppTheme.brandBlue,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppTheme.tr("Đảo chiều đóng/mở cửa", "Reverse Open/Close Direction"),
                                style: TextStyle(
                                  color: textCol,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                AppTheme.tr(
                                  "Bật khi lắp ngược chiều động cơ (bấm Mở nhưng cửa đi xuống hoặc ngược lại)",
                                  "Enable if motor wiring is inverted (Open moves door down or vice versa)",
                                ),
                                style: TextStyle(
                                  color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                                  fontSize: 11,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _isReversingMotor
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: AppTheme.brandBlue,
                                ),
                              )
                            : Switch(
                                value: _isReverseDirection,
                                activeThumbColor: Colors.white,
                                activeTrackColor: AppTheme.brandBlue,
                                onChanged: _handleToggleReverseDirection,
                              ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
                    const SizedBox(height: 16),

                    // Timeout Mở
                    _buildTimeoutStepper(
                      title: AppTheme.tr("Thời gian MỞ CỬA (Giây)", "OPEN Travel Time (Seconds)"),
                      value: _openTimeout,
                      quickOptions: [15, 20, 23, 30],
                      color: AppTheme.brandBlue,
                      onChanged: (val) => setState(() => _openTimeout = val),
                    ),
                    const SizedBox(height: 16),
                    Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
                    const SizedBox(height: 16),

                    // Timeout Đóng
                    _buildTimeoutStepper(
                      title: AppTheme.tr("Thời gian ĐÓNG CỬA (Giây)", "CLOSE Travel Time (Seconds)"),
                      value: _closeTimeout,
                      quickOptions: [15, 20, 25, 30],
                      color: AppTheme.brandBlue,
                      onChanged: (val) => setState(() => _closeTimeout = val),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // CÀI ĐẶT RIÊNG CHO CÔNG TƠ ĐIỆN TỬ CHỐNG GIẬT
            if (isSmartMetter) ...[
              _buildSectionHeader(AppTheme.tr("THÔNG SỐ BẢO VỆ CÔNG TƠ", "METER PROTECTION THRESHOLDS")),
              Container(
                decoration: _cardBox(isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppTheme.brandBlue.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.tune_rounded, color: AppTheme.brandBlue, size: 21),
                      ),
                      title: Text(
                        AppTheme.tr("Chỉnh sửa thông số cài đặt", "Edit Protection Limits"),
                        style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        "${AppTheme.tr("Điện áp", "Voltage")} ${_meterNum('min_voltage', 190).toInt()}–${_meterNum('max_voltage', 250).toInt()}V • ${AppTheme.tr("Dòng", "Current")} ${_meterNum('max_current', 63).toStringAsFixed(1)}A • ${AppTheme.tr("Công suất", "Power")} ${_meterNum('max_power', _meterNum('power_limit_w', 12000)).toInt()}W",
                        style: TextStyle(
                          color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                      trailing: Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                      ),
                      onTap: _showMeterThresholdsPopup,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Column(
                        children: [
                          Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 14),
                          _buildMetaRow(AppTheme.tr("Điện áp tối đa", "Max Voltage"), "${_meterNum('max_voltage', 250).toStringAsFixed(0)} V", isCode: true),
                          const SizedBox(height: 7),
                          _buildMetaRow(AppTheme.tr("Điện áp tối thiểu", "Min Voltage"), "${_meterNum('min_voltage', 190).toStringAsFixed(0)} V", isCode: true),
                          const SizedBox(height: 7),
                          _buildMetaRow(AppTheme.tr("Dòng tải tối đa", "Max Current"), "${_meterNum('max_current', 63).toStringAsFixed(1)} A", isCode: true),
                          const SizedBox(height: 7),
                          _buildMetaRow(
                            AppTheme.tr("Công suất tối đa", "Max Power"),
                            "${_meterNum('max_power', _meterNum('power_limit_w', 12000)).toStringAsFixed(0)} W",
                            isCode: true,
                          ),
                        ],
                      ),
                    ),
                    Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppTheme.amberWarning.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: _isResettingMeter
                            ? const Padding(
                                padding: EdgeInsets.all(10),
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.amberWarning),
                              )
                            : const Icon(Icons.restart_alt_rounded, color: AppTheme.amberWarning, size: 22),
                      ),
                      title: Text(
                        AppTheme.tr("Đặt lại công tơ (Reset)", "Reset Smart Meter"),
                        style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        AppTheme.tr(
                          "Khôi phục 4 thông số cài đặt về mặc định ban đầu • Yêu cầu xác nhận OTP",
                          "Restore 4 protection limits to defaults • OTP verification required",
                        ),
                        style: TextStyle(
                          color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.amberWarning.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.amberWarning.withValues(alpha: 0.45)),
                        ),
                        child: const Text(
                          "OTP",
                          style: TextStyle(color: AppTheme.amberWarning, fontSize: 10, fontWeight: FontWeight.w800),
                        ),
                      ),
                      onTap: _isResettingMeter ? null : _handleResetSmartMeterWithOtp,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // CÀI ĐẶT ĐÈN FLASH KHI XEM DÀNH RIÊNG CHO CAMERA (flash_led: 0 | 1)
            if (isCamera) ...[
              _buildSectionHeader(AppTheme.tr("ĐÈN FLASH KHI XEM CAMERA", "CAMERA FLASH LED")),
              _buildCameraFlashSettingsCard(isDark, textCol, iconCol),
              const SizedBox(height: 20),
            ],

            // CARD 3: LỊCH TRÌNH TỰ ĐỘNG (Ẩn với Camera vì đã có lịch Đèn Flash riêng)
            if (!isCamera) ...[
            _buildSectionHeader(AppTheme.tr("LỊCH TRÌNH TỰ ĐỘNG", "AUTOMATION SCHEDULE")),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _cardBox(isDark),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        AppTheme.tr("Kích hoạt lịch trình tự động", "Enable Auto Schedule"),
                        style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      Switch(
                        value: _isAutoSchedule,
                        activeThumbColor: Colors.white,
                        activeTrackColor: AppTheme.brandBlue,
                        onChanged: (val) => setState(() => _isAutoSchedule = val),
                      ),
                    ],
                  ),
                  if (_isAutoSchedule) ...[
                    const SizedBox(height: 14),
                    if (_schedules.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        alignment: Alignment.center,
                        child: Column(
                          children: [
                            Icon(Icons.event_busy_outlined,
                                color: isDark ? AppTheme.textMuted : Colors.grey[500],
                                size: 28),
                            const SizedBox(height: 6),
                            Text(
                              AppTheme.tr(
                                "Chưa có lịch trình tự động nào được thêm",
                                "No schedules configured yet",
                              ),
                              style: TextStyle(
                                  color: isDark ? AppTheme.textMuted : Colors.grey[600],
                                  fontSize: 12),
                            ),
                          ],
                        ),
                      )
                    else
                      ..._schedules.map((s) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppTheme.surface.withValues(alpha: 0.5)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: isDark
                                      ? AppTheme.cardBorder
                                      : AppTheme.lightBorder),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.alarm, color: iconCol, size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(s["title"]?.toString() ?? "Lịch trình",
                                          style: TextStyle(
                                              color: textCol,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13)),
                                      Text(
                                          "${s["time"] ?? ''} • ${s["scheduleTypeLabel"] ?? 'Lặp lại'} • ${s["days"] ?? 'Hàng ngày'} • ${s["action"] ?? ''}",
                                          style: TextStyle(
                                              color: AppTheme.textMuted,
                                              fontSize: 11)),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 18, color: AppTheme.roseDanger),
                                  onPressed: () {
                                    setState(() {
                                      _schedules.remove(s);
                                    });
                                  },
                                ),
                                Switch(
                                  value: s["enabled"] == true,
                                  activeThumbColor: Colors.white,
                                  activeTrackColor: AppTheme.brandBlue,
                                  onChanged: (val) =>
                                      setState(() => s["enabled"] = val),
                                ),
                              ],
                            ),
                          )),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _showAddScheduleDialog,
                        icon: const Icon(Icons.add, size: 16, color: AppTheme.brandBlue),
                        label: Text(
                            AppTheme.tr("Thêm mốc lịch trình mới", "Add New Schedule"),
                            style: const TextStyle(
                                color: AppTheme.brandBlue,
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(
                              color: AppTheme.brandBlue.withValues(alpha: 0.4)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            ],

            // CARD 4: GIỚI HẠN THỜI GIAN SỬ DỤNG (ACCESS CONTROL)
            _buildSectionHeader(AppTheme.tr("KIỂM SOÁT THỜI GIAN TRUY CẬP", "ACCESS SCHEDULE CONTROL")),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _cardBox(isDark),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(AppTheme.tr("Giới hạn quyền người dùng phụ", "Restrict Member Access Hours"),
                          style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold)),
                      Switch(
                        value: _isAccessLimit,
                        activeThumbColor: Colors.white,
                        activeTrackColor: AppTheme.brandBlue,
                        onChanged: (val) => setState(() => _isAccessLimit = val),
                      ),
                    ],
                  ),
                  if (_isAccessLimit) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => _pickTime(isStart: true),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                color: isDark ? AppTheme.surface : Colors.white,
                                border: Border.all(color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFE4E4E7)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                children: [
                                  Text(AppTheme.tr("TỪ GIỜ", "FROM"), style: TextStyle(color: AppTheme.textMuted, fontSize: 10, fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 3),
                                  Text(_accessStartTime,
                                      style: TextStyle(color: textCol, fontSize: 18, fontWeight: FontWeight.bold, fontFamily: "monospace")),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Icon(Icons.arrow_forward, color: AppTheme.textMuted, size: 18),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () => _pickTime(isStart: false),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                color: isDark ? AppTheme.surface : Colors.white,
                                border: Border.all(color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFE4E4E7)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                children: [
                                  Text(AppTheme.tr("ĐẾN GIỜ", "TO"), style: TextStyle(color: AppTheme.textMuted, fontSize: 10, fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 3),
                                  Text(_accessEndTime,
                                      style: TextStyle(color: textCol, fontSize: 18, fontWeight: FontWeight.bold, fontFamily: "monospace")),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(daysOfWeek.length, (idx) {
                        final isSelected = _accessDays[idx];
                        return InkWell(
                          onTap: () => setState(() => _accessDays[idx] = !_accessDays[idx]),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 44,
                            height: 38,
                            decoration: BoxDecoration(
                              color: isSelected ? AppTheme.brandBlue : (isDark ? AppTheme.surface : const Color(0xFFF1F5F9)),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: isSelected ? AppTheme.brandBlue : (isDark ? AppTheme.cardBorder : AppTheme.lightBorder)),
                            ),
                            child: Center(
                              child: Text(
                                daysOfWeek[idx],
                                style: TextStyle(
                                  color: isSelected ? Colors.white : AppTheme.textMuted,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            // CARD 5: TAY CẦM RF (CHỈ CỬA CUỐN TRUNG TÂM) VÀ CHIA SẺ
            if (hasRfRemote || widget.device.userRole == FamilyRole.owner) ...[
              _buildSectionHeader(AppTheme.tr("KẾT NỐI VÀ CHIA SẺ", "CONNECTIVITY & SHARING")),
              Container(
                decoration: _cardBox(isDark),
                child: Column(
                  children: [
                    if (hasRfRemote) ...[
                      ListTile(
                        leading: Icon(Icons.radio_button_checked, color: iconCol, size: 22),
                        title: Text(AppTheme.tr("Tay cầm điều khiển RF", "RF Remote Controllers"), style: TextStyle(color: textCol, fontWeight: FontWeight.w600, fontSize: 14)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.brandBlue.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                "${(widget.device.currentProperties['rf_remotes'] is List ? (widget.device.currentProperties['rf_remotes'] as List).length : widget.device.rfRemoteCount)} ${AppTheme.tr("tay cầm", "remotes")}",
                                style: const TextStyle(color: AppTheme.brandBlue, fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(Icons.arrow_forward_ios, size: 14, color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
                          ],
                        ),
                        onTap: _openRfRemoteSheet,
                      ),
                      if (widget.device.userRole == FamilyRole.owner)
                        Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
                    ],
                    if (widget.device.userRole == FamilyRole.owner)
                      ListTile(
                        leading: Icon(Icons.group_outlined, color: iconCol, size: 22),
                        title: Text(AppTheme.tr("Phân quyền thành viên", "Family Member Permissions"), style: TextStyle(color: textCol, fontWeight: FontWeight.w600, fontSize: 14)),
                        trailing: Icon(Icons.arrow_forward_ios, size: 14, color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary),
                        onTap: () {
                          Navigator.of(context).push(MaterialPageRoute(
                            builder: (context) => FamilySharingScreen(
                              initialDevice: widget.device,
                              initialHardwareId: widget.device.hardwareId,
                            ),
                          ));
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // CARD 6: THUỘC TÍNH MẪU THƯƠNG PHẨM (DYNAMIC SCHEMA TỪ WEB ADMIN)
            _buildDynamicPropertiesCard(isDark, textCol),
            const SizedBox(height: 20),

            // NÚT LƯU CẤU HÌNH LỚN Ở CUỐI TRANG
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveSettings,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.check_circle_outline, color: Colors.white, size: 20),
                label: Text(
                  _isSaving
                      ? AppTheme.tr("ĐANG LƯU CẤU HÌNH...", "SAVING SETTINGS...")
                      : AppTheme.tr("LƯU TẤT CẢ CẤU HÌNH", "SAVE ALL SETTINGS"),
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  elevation: 2,
                ),
              ),
            ),
            const SizedBox(height: 12),

            // NÚT HỦY GHÉP NỐI & XÓA THIẾT BỊ
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: _isDeleting ? null : _showUnpairDialog,
                icon: _isDeleting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.crimsonDanger),
                      )
                    : const Icon(Icons.delete_outline_rounded, color: AppTheme.crimsonDanger, size: 20),
                label: Text(
                  _isDeleting
                      ? AppTheme.tr("ĐANG GỠ BỎ...", "REMOVING...")
                      : (widget.device.userRole == FamilyRole.owner
                          ? AppTheme.tr("HỦY GHÉP NỐI & XÓA THIẾT BỊ", "UNPAIR & DELETE DEVICE")
                          : AppTheme.tr("GỠ THIẾT BỊ KHỎI TÀI KHOẢN", "REMOVE FROM ACCOUNT")),
                  style: const TextStyle(color: AppTheme.crimsonDanger, fontSize: 13, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppTheme.crimsonDanger, width: 1.2),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            const SizedBox(height: 48),
          ],
        ),
      ),
    ),
  );
}

  // Chỉ giữ lại đúng 2 thuộc tính Mẫu thương phẩm: Khóa chốt an toàn (is_locked) & Khóa phím trẻ em (is_child_lock)
  // Riêng Ổ cắm/Công tắc (lightSwitch), Công tơ điện tử (energyManage / SmartMetter) và Camera: bỏ hoàn toàn cả 2 thuộc tính này
  List<Map<String, dynamic>> _filteredModelProperties() {
    final hwLower = widget.device.hardwareId.toLowerCase();
    final modelLower = widget.device.modelCode.toLowerCase();
    final isMeter = widget.device.category == DeviceCategory.energyManage ||
        modelLower.contains('meter') ||
        hwLower.contains('smartmetter') ||
        hwLower.contains('smartmeter') ||
        hwLower.contains('congto');
    final isCam = widget.device.category == DeviceCategory.camera ||
        hwLower.startsWith('cam') ||
        hwLower.startsWith('wificam') ||
        (hwLower.contains('cam') && !hwLower.contains('ocam')) ||
        modelLower.contains('camera');
    if (widget.device.category == DeviceCategory.lightSwitch || isMeter || isCam) {
      return const [];
    }
    return widget.device.assignedProperties.where((p) {
      final key = (p['propertyKey'] ?? '').toString().trim().toLowerCase();
      final name = (p['displayName'] ?? '').toString().trim().toLowerCase();
      return key == 'is_locked' ||
          key == 'is_child_lock' ||
          name.contains('khóa chốt an toàn') ||
          name.contains('khóa phím trẻ em');
    }).toList();
  }

  Widget _buildDynamicPropertiesCard(bool isDark, Color textCol) {
    final assigned = _filteredModelProperties();
    if (assigned.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader("THUỘC TÍNH MẪU THƯƠNG PHẨM (${widget.device.modelName})"),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _cardBox(isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...assigned.map((p) {
                final key = (p['propertyKey'] ?? '').toString();
                final name = (p['displayName'] ?? key).toString();
                final unit = (p['unit'] ?? '').toString();
                final widgetType = (p['uiWidgetType'] ?? '').toString().toLowerCase();
                final isCtrl = p['isControllable'] == true;
                final val = _dynamicPropValues[key] ?? widget.device.currentProperties[key];

                if (widgetType == 'toggle') {
                  final bool active = val == true || val == 'true' || val == 1 || val == '1';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark ? AppTheme.surface.withValues(alpha: 0.5) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(name, style: TextStyle(color: textCol, fontWeight: FontWeight.bold, fontSize: 13)),
                        ),
                        Switch(
                          value: active,
                          activeThumbColor: Colors.white,
                          activeTrackColor: AppTheme.brandBlue,
                          onChanged: isCtrl
                              ? (newVal) {
                                  setState(() => _dynamicPropValues[key] = newVal);
                                }
                              : null,
                        ),
                      ],
                    ),
                  );
                }

                if (widgetType == 'slider') {
                  final double min = (p['minVal'] as num?)?.toDouble() ?? 0.0;
                  final double max = (p['maxVal'] as num?)?.toDouble() ?? 100.0;
                  final double current = (val as num?)?.toDouble() ?? min;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? AppTheme.surface.withValues(alpha: 0.5) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(name, style: TextStyle(color: textCol, fontWeight: FontWeight.bold, fontSize: 13)),
                            Text("${current.toInt()} $unit", style: const TextStyle(color: AppTheme.brandBlue, fontWeight: FontWeight.bold, fontFamily: "monospace")),
                          ],
                        ),
                        Slider(
                          value: current.clamp(min, max),
                          min: min,
                          max: max,
                          divisions: (max - min).toInt() > 0 ? (max - min).toInt() : 10,
                          activeColor: AppTheme.brandBlue,
                          onChanged: isCtrl
                              ? (newVal) {
                                  setState(() => _dynamicPropValues[key] = newVal.toInt());
                                }
                              : null,
                        ),
                      ],
                    ),
                  );
                }

                // Default display (read-only status badge / telemetry)
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.surface.withValues(alpha: 0.4) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(name, style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.w500)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.brandBlue.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.2)),
                        ),
                        child: Text(
                          "${val ?? '--'} $unit".trim(),
                          style: const TextStyle(color: AppTheme.brandBlue, fontWeight: FontWeight.bold, fontSize: 12, fontFamily: "monospace"),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTimeoutStepper({
    required String title,
    required int value,
    required List<int> quickOptions,
    required Color color,
    required ValueChanged<int> onChanged,
  }) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.brandBlue.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.25)),
              ),
              child: Text(
                "$value ${AppTheme.tr("giây", "sec")}",
                style: const TextStyle(color: AppTheme.brandBlue, fontSize: 13, fontWeight: FontWeight.bold, fontFamily: "monospace"),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.remove_circle_outline),
              color: AppTheme.textMuted,
              onPressed: () {
                if (value > 5) onChanged(value - 1);
              },
            ),
            Expanded(
              child: Slider(
                value: value.toDouble().clamp(5.0, 60.0),
                min: 5.0,
                max: 60.0,
                divisions: 55,
                activeColor: AppTheme.brandBlue,
                inactiveColor: isDark ? AppTheme.cardBorder : Colors.grey[300],
                onChanged: (val) => onChanged(val.round()),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add_circle_outline),
              color: AppTheme.brandBlue,
              onPressed: () {
                if (value < 60) onChanged(value + 1);
              },
            ),
          ],
        ),
        Row(
          children: [
            Text("${AppTheme.tr("Chọn nhanh", "Quick set")}: ", style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
            ...quickOptions.map((opt) {
              final isChosen = opt == value;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InkWell(
                  onTap: () => onChanged(opt),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: isChosen ? AppTheme.brandBlue : (isDark ? AppTheme.surface : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: isChosen ? AppTheme.brandBlue : (isDark ? AppTheme.cardBorder : AppTheme.lightBorder)),
                    ),
                    child: Text(
                      "${opt}s",
                      style: TextStyle(
                        color: isChosen ? Colors.white : AppTheme.textMuted,
                        fontSize: 10.5,
                        fontWeight: isChosen ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ],
    );
  }

  BoxDecoration _cardBox(bool isDark) {
    return BoxDecoration(
      color: isDark ? const Color(0xFF141924) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: isDark ? const Color(0xFF26324A) : const Color(0xFFE2E8F0), width: 1.2),
    );
  }

  Widget _buildSectionHeader(String title) {
    final isDark = AppTheme.isDarkMode;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Future<void> _persistCameraFlashSettings() async {
    final firstActive = _flashSchedules.firstWhere(
      (s) => s['enabled'] != false,
      orElse: () => _flashSchedules.isNotEmpty
          ? _flashSchedules.first
          : {'startTime': '18:00', 'endTime': '06:00'},
    );
    final patch = <String, dynamic>{
      'flash_mode': _cameraFlashMode,
      'flash_schedule_enabled': _flashScheduleEnabled,
      'flash_schedules': _flashSchedules,
      'flash_start_time': (firstActive['startTime'] ?? '18:00').toString(),
      'flash_end_time': (firstActive['endTime'] ?? '06:00').toString(),
    };
    widget.device.currentProperties.addAll(patch);
    await _gateway.updateDeviceProperties(widget.device.hardwareId, patch);
  }

  Future<void> _showEditFlashScheduleDialog({int? editIndex}) async {
    final existing = (editIndex != null && editIndex >= 0 && editIndex < _flashSchedules.length)
        ? _flashSchedules[editIndex]
        : null;
    String startTime = (existing?['startTime'] ?? '18:00').toString();
    String endTime = (existing?['endTime'] ?? '06:00').toString();
    List<bool> selectedDays = [true, true, true, true, true, true, true];
    if (existing?['selectedDays'] is List && (existing!['selectedDays'] as List).length >= 7) {
      selectedDays = (existing['selectedDays'] as List).take(7).map((e) => e == true).toList();
    }
    final dayLabels = ["T2", "T3", "T4", "T5", "T6", "T7", "CN"];

    TimeOfDay parseTime(String raw, int fbH) {
      final parts = raw.split(':');
      final hh = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? fbH;
      final mm = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
      return TimeOfDay(hour: hh.clamp(0, 23), minute: mm.clamp(0, 59));
    }

    int toMinutes(String raw) {
      final t = parseTime(raw, 0);
      return t.hour * 60 + t.minute;
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final isDark = AppTheme.isDarkMode;
          final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
          final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
          final isAllDays = selectedDays.every((d) => d);
          final isOvernight = toMinutes(startTime) > toMinutes(endTime);

          String buildDaysSummary() {
            if (isAllDays) return "Hàng ngày";
            final list = <String>[];
            for (int i = 0; i < 7; i++) {
              if (selectedDays[i]) list.add(dayLabels[i]);
            }
            return list.isEmpty ? "Chưa chọn ngày" : list.join(", ");
          }

          Future<void> pickSlot({required bool isStart}) async {
            final cur = isStart ? startTime : endTime;
            final picked = await showTimePicker(
              context: ctx,
              initialTime: parseTime(cur, isStart ? 18 : 6),
            );
            if (picked != null) {
              final formatted =
                  "${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}";
              setDlgState(() {
                if (isStart) {
                  startTime = formatted;
                } else {
                  endTime = formatted;
                }
              });
            }
          }

          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF141924) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: AppTheme.amberWarning.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.highlight_rounded, color: AppTheme.amberWarning, size: 19),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    existing != null ? "Chỉnh sửa giờ bật đèn" : "Thêm khung giờ bật đèn",
                    style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Khi bạn mở xem Camera trong khung giờ này, hệ thống sẽ tự động gửi lệnh bật đèn Flash chiếu sáng.",
                    style: TextStyle(color: subCol, fontSize: 11.5, height: 1.35),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => pickSlot(isStart: true),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.amberWarning.withValues(alpha: 0.55),
                                width: 1.2,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  "BẮT ĐẦU MỞ ĐÈN",
                                  style: TextStyle(color: subCol, fontSize: 9.5, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  startTime,
                                  style: TextStyle(
                                    color: textCol,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    fontFamily: "monospace",
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.arrow_forward_rounded, color: subCol, size: 18),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () => pickSlot(isStart: false),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder,
                                width: 1.2,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  "TẮT ĐÈN LÚC",
                                  style: TextStyle(color: subCol, fontSize: 9.5, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  endTime,
                                  style: TextStyle(
                                    color: textCol,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    fontFamily: "monospace",
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isOvernight) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppTheme.amberWarning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.nights_stay_rounded, color: AppTheme.amberWarning, size: 15),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              "Khung giờ qua đêm: từ $startTime tối đến $endTime sáng hôm sau",
                              style: const TextStyle(
                                color: AppTheme.amberWarning,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "Ngày áp dụng:",
                        style: TextStyle(color: subCol, fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                      InkWell(
                        onTap: () {
                          setDlgState(() {
                            final makeAll = !isAllDays;
                            for (int i = 0; i < 7; i++) {
                              selectedDays[i] = makeAll;
                            }
                          });
                        },
                        child: Text(
                          isAllDays ? "Bỏ chọn tất cả" : "Hàng ngày",
                          style: const TextStyle(
                            color: AppTheme.brandBlue,
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(7, (i) {
                      final sel = selectedDays[i];
                      return InkWell(
                        onTap: () => setDlgState(() => selectedDays[i] = !selectedDays[i]),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: sel
                                ? AppTheme.brandBlue
                                : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: sel
                                  ? AppTheme.brandBlue
                                  : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              dayLabels[i],
                              style: TextStyle(
                                color: sel ? Colors.white : textCol,
                                fontSize: 11,
                                fontWeight: sel ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text("Hủy"),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  if (!selectedDays.any((d) => d)) {
                    AppToast.showWarning("Vui lòng chọn ít nhất 1 ngày trong tuần.");
                    return;
                  }
                  final entry = <String, dynamic>{
                    'id': existing?['id'] ?? 'flash-${DateTime.now().millisecondsSinceEpoch}',
                    'startTime': startTime,
                    'endTime': endTime,
                    'days': buildDaysSummary(),
                    'selectedDays': List<bool>.from(selectedDays),
                    'enabled': existing?['enabled'] != false,
                  };
                  setState(() {
                    if (editIndex != null && editIndex >= 0 && editIndex < _flashSchedules.length) {
                      _flashSchedules[editIndex] = entry;
                    } else {
                      _flashSchedules.add(entry);
                    }
                    _flashScheduleEnabled = true;
                  });
                  Navigator.of(ctx).pop();
                  await _persistCameraFlashSettings();
                  AppToast.showSuccess(
                    existing != null
                        ? "Đã cập nhật khung giờ bật đèn ($startTime – $endTime)!"
                        : "Đã thêm khung giờ bật đèn ($startTime – $endTime)!",
                  );
                },
                child: Text(existing != null ? "Lưu thay đổi" : "Thêm khung giờ"),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCameraFlashSettingsCard(bool isDark, Color textCol, Color iconCol) {
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final modes = [
      {'key': 'AUTO', 'label': AppTheme.tr('Theo khung giờ', 'Scheduled'), 'icon': Icons.schedule_rounded},
      {'key': 'ON', 'label': AppTheme.tr('Luôn bật', 'Always On'), 'icon': Icons.flash_on_rounded},
      {'key': 'OFF', 'label': AppTheme.tr('Luôn tắt', 'Always Off'), 'icon': Icons.flash_off_rounded},
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardBox(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppTheme.amberWarning.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.highlight_rounded, color: AppTheme.amberWarning, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppTheme.tr("Chế độ bật đèn Flash khi mở xem", "Flash LED Mode When Viewing"),
                      style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      AppTheme.tr(
                        "Mặc định tự động mở đèn từ 18:00 tối đến 06:00 sáng hàng ngày",
                        "Defaults to auto-on from 18:00 to 06:00 daily",
                      ),
                      style: TextStyle(color: subCol, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: modes.map((m) {
              final key = m['key'] as String;
              final isSelected = _cameraFlashMode == key;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: key == 'OFF' ? 0 : 6),
                  child: InkWell(
                    onTap: () async {
                      setState(() => _cameraFlashMode = key);
                      await _persistCameraFlashSettings();
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.brandBlue
                            : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.brandBlue
                              : (isDark ? const Color(0xFF26324A) : AppTheme.lightBorder),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            m['icon'] as IconData,
                            size: 14,
                            color: isSelected ? Colors.white : subCol,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              m['label'] as String,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected ? Colors.white : textCol,
                                fontSize: 11,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (_cameraFlashMode == 'AUTO') ...[
            const SizedBox(height: 14),
            Divider(color: isDark ? const Color(0xFF26324A) : AppTheme.lightBorder, height: 1),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  AppTheme.tr("Khung giờ tự động bật đèn", "Auto Flash Schedules"),
                  style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
                ),
                Switch(
                  value: _flashScheduleEnabled,
                  activeThumbColor: Colors.white,
                  activeTrackColor: AppTheme.brandBlue,
                  onChanged: (val) async {
                    setState(() => _flashScheduleEnabled = val);
                    await _persistCameraFlashSettings();
                  },
                ),
              ],
            ),
            if (_flashScheduleEnabled) ...[
              const SizedBox(height: 6),
              if (_flashSchedules.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                  ),
                  child: Column(
                    children: [
                      Text(
                        "Chưa có khung giờ bật đèn nào",
                        style: TextStyle(color: subCol, fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: () async {
                          setState(() {
                            _flashSchedules.add({
                              'id': 'flash-default-night',
                              'startTime': '18:00',
                              'endTime': '06:00',
                              'days': 'Hàng ngày',
                              'selectedDays': [true, true, true, true, true, true, true],
                              'enabled': true,
                            });
                          });
                          await _persistCameraFlashSettings();
                        },
                        icon: const Icon(Icons.restore_rounded, size: 16, color: AppTheme.brandBlue),
                        label: const Text(
                          "Khôi phục mặc định 18:00 – 06:00",
                          style: TextStyle(color: AppTheme.brandBlue, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                )
              else
                ...List.generate(_flashSchedules.length, (idx) {
                  final item = _flashSchedules[idx];
                  final st = (item['startTime'] ?? '18:00').toString();
                  final et = (item['endTime'] ?? '06:00').toString();
                  final daysStr = (item['days'] ?? 'Hàng ngày').toString();
                  final enabled = item['enabled'] != false;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? AppTheme.surface.withValues(alpha: 0.5) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: enabled
                            ? AppTheme.amberWarning.withValues(alpha: 0.4)
                            : (isDark ? AppTheme.cardBorder : AppTheme.lightBorder),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.nights_stay_rounded,
                          color: enabled ? AppTheme.amberWarning : iconCol,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: () => _showEditFlashScheduleDialog(editIndex: idx),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "$st  →  $et",
                                  style: TextStyle(
                                    color: textCol,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    fontFamily: "monospace",
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  "$daysStr • Chạm để sửa giờ",
                                  style: TextStyle(color: subCol, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: "Chỉnh sửa khung giờ",
                          icon: Icon(Icons.edit_outlined, size: 18, color: textCol),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _showEditFlashScheduleDialog(editIndex: idx),
                        ),
                        IconButton(
                          tooltip: "Xóa khung giờ",
                          icon: const Icon(Icons.delete_outline, size: 18, color: AppTheme.roseDanger),
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            setState(() => _flashSchedules.removeAt(idx));
                            await _persistCameraFlashSettings();
                          },
                        ),
                        Switch(
                          value: enabled,
                          activeThumbColor: Colors.white,
                          activeTrackColor: AppTheme.brandBlue,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onChanged: (val) async {
                            setState(() => item['enabled'] = val);
                            await _persistCameraFlashSettings();
                          },
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _showEditFlashScheduleDialog(),
                  icon: const Icon(Icons.add_alarm_rounded, size: 17, color: AppTheme.brandBlue),
                  label: Text(
                    AppTheme.tr("Thêm khung giờ bật đèn mới", "Add Flash Schedule"),
                    style: const TextStyle(color: AppTheme.brandBlue, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AppTheme.brandBlue.withValues(alpha: 0.45)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildMetaRow(String label, String value, {bool isStatus = false, bool isCode = false}) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
        Text(
          value,
          style: TextStyle(
            color: isStatus
                ? AppTheme.emeraldSuccess
                : textCol,
            fontSize: 12.5,
            fontWeight: isStatus ? FontWeight.bold : FontWeight.w600,
            fontFamily: isCode ? "monospace" : null,
          ),
        ),
      ],
    );
  }
}
