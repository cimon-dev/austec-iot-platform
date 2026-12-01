import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/iot_gateway_client.dart';

enum _RfLearnPhase { waiting, success, failed }

/// Popup hiển thị chính giữa màn hình khi thêm mới tay cầm RF (`cmd: 11`).
/// - Hướng dẫn người dùng nhấn nút LÊN (icon mũi tên hướng lên trên) ở tay cầm RF.
/// - Có hiệu ứng loading radar/sóng lan tỏa + vòng xoay liên tục ở giữa kèm đếm ngược 10 giây.
/// - Hết 10 giây không có phản hồi từ mạch -> báo "Thêm mới thất bại, vui lòng thử lại".
class RfLearningDialog extends StatefulWidget {
  final String hardwareId;
  final IoTGatewayClient gateway;
  final int timeoutSeconds;

  const RfLearningDialog({
    super.key,
    required this.hardwareId,
    required this.gateway,
    this.timeoutSeconds = 10,
  });

  static Future<CommandResult?> show(
    BuildContext context, {
    required String hardwareId,
    required IoTGatewayClient gateway,
    int timeoutSeconds = 10,
  }) {
    return showDialog<CommandResult?>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      builder: (_) => RfLearningDialog(
        hardwareId: hardwareId,
        gateway: gateway,
        timeoutSeconds: timeoutSeconds,
      ),
    );
  }

  @override
  State<RfLearningDialog> createState() => _RfLearningDialogState();
}

class _RfLearningDialogState extends State<RfLearningDialog>
    with TickerProviderStateMixin {
  late AnimationController _rippleController;
  late AnimationController _spinController;
  late AnimationController _arrowPulseController;

  _RfLearnPhase _phase = _RfLearnPhase.waiting;
  int _remainingSeconds = 10;
  Timer? _countdownTimer;
  Timer? _autoCloseTimer;
  CommandResult? _result;
  String _errorMessage = "Thêm mới thất bại, vui lòng thử lại.";
  int _attemptNonce = 0;

  @override
  void initState() {
    super.initState();
    _remainingSeconds = widget.timeoutSeconds;

    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();

    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();

    _arrowPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _startLearningAttempt();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _autoCloseTimer?.cancel();
    _rippleController.dispose();
    _spinController.dispose();
    _arrowPulseController.dispose();
    super.dispose();
  }

  void _startLearningAttempt() {
    _countdownTimer?.cancel();
    _autoCloseTimer?.cancel();
    final int currentAttempt = ++_attemptNonce;

    setState(() {
      _phase = _RfLearnPhase.waiting;
      _remainingSeconds = widget.timeoutSeconds;
      _result = null;
      _errorMessage = "Thêm mới thất bại, vui lòng thử lại.";
    });

    if (!_rippleController.isAnimating) _rippleController.repeat();
    if (!_spinController.isAnimating) _spinController.repeat();
    if (!_arrowPulseController.isAnimating) {
      _arrowPulseController.repeat(reverse: true);
    }

    // Đếm ngược chính xác 10 giây; hết 10s chưa có phản hồi -> báo thất bại ngay
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || currentAttempt != _attemptNonce || _phase != _RfLearnPhase.waiting) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        _finishAsFailed("Thêm mới thất bại, vui lòng thử lại.");
      } else {
        setState(() => _remainingSeconds--);
      }
    });

    // Gửi lệnh cmd: 11 xuống mạch & chờ xác nhận 2 chiều trong tối đa 10 giây
    widget.gateway
        .sendCommand(
          hardwareId: widget.hardwareId,
          action: "RF_SETUP",
        )
        .timeout(
          Duration(seconds: widget.timeoutSeconds),
          onTimeout: () => CommandResult(
            success: false,
            latencyMs: widget.timeoutSeconds * 1000,
            message: "Thêm mới thất bại, vui lòng thử lại.",
            cryptoSignature: "TIMEOUT",
          ),
        )
        .then((res) {
      if (!mounted || currentAttempt != _attemptNonce || _phase != _RfLearnPhase.waiting) {
        return;
      }
      _countdownTimer?.cancel();
      if (res.success) {
        _rippleController.stop();
        _spinController.stop();
        _arrowPulseController.stop();
        setState(() {
          _result = res;
          _phase = _RfLearnPhase.success;
        });
        _autoCloseTimer = Timer(const Duration(milliseconds: 1300), () {
          if (mounted && _phase == _RfLearnPhase.success) {
            Navigator.of(context).pop(_result);
          }
        });
      } else {
        _finishAsFailed("Thêm mới thất bại, vui lòng thử lại.");
      }
    }).catchError((_) {
      if (!mounted || currentAttempt != _attemptNonce || _phase != _RfLearnPhase.waiting) {
        return;
      }
      _countdownTimer?.cancel();
      _finishAsFailed("Thêm mới thất bại, vui lòng thử lại.");
    });
  }

  void _finishAsFailed(String msg) {
    _rippleController.stop();
    _spinController.stop();
    _arrowPulseController.stop();
    setState(() {
      _remainingSeconds = 0;
      _phase = _RfLearnPhase.failed;
      _errorMessage = msg;
    });
  }

  Widget _buildContinuousLoadingVisual(bool isDark) {
    return SizedBox(
      width: 136,
      height: 136,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 3 vòng sóng radar tỏa ra liên tục
          AnimatedBuilder(
            animation: _rippleController,
            builder: (_, __) {
              return CustomPaint(
                size: const Size(136, 136),
                painter: _RadarRipplePainter(
                  progress: _rippleController.value,
                  color: AppTheme.brandBlue,
                ),
              );
            },
          ),
          // Vòng xoay arc gradient mượt liên tục ở giữa
          AnimatedBuilder(
            animation: _spinController,
            builder: (_, __) {
              return Transform.rotate(
                angle: _spinController.value * 2 * math.pi,
                child: CustomPaint(
                  size: const Size(86, 86),
                  painter: _SpinArcPainter(
                    color: AppTheme.cyanAccent,
                    trackColor: isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : AppTheme.brandBlue.withValues(alpha: 0.15),
                  ),
                ),
              );
            },
          ),
          // Nút LÊN (mũi tên hướng lên trên) nhấp nháy ở tâm
          AnimatedBuilder(
            animation: _arrowPulseController,
            builder: (_, __) {
              final scale = 0.94 + (_arrowPulseController.value * 0.12);
              final dy = 2.0 - (_arrowPulseController.value * 5.0);
              return Transform.scale(
                scale: scale,
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF38BDF8), AppTheme.brandBlue],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.brandBlue.withValues(alpha: 0.45),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Transform.translate(
                    offset: Offset(0, dy),
                    child: const Icon(
                      Icons.arrow_upward_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStatusVisual(bool isDark) {
    if (_phase == _RfLearnPhase.waiting) {
      return _buildContinuousLoadingVisual(isDark);
    }
    if (_phase == _RfLearnPhase.success) {
      return Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppTheme.emeraldSuccess.withValues(alpha: 0.16),
          border: Border.all(color: AppTheme.emeraldSuccess, width: 2.2),
        ),
        child: const Icon(
          Icons.check_rounded,
          color: AppTheme.emeraldSuccess,
          size: 46,
        ),
      );
    }
    return Container(
      width: 84,
      height: 84,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.roseDanger.withValues(alpha: 0.15),
        border: Border.all(color: AppTheme.roseDanger, width: 2.2),
      ),
      child: const Icon(
        Icons.close_rounded,
        color: AppTheme.roseDanger,
        size: 44,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final borderCol = isDark ? const Color(0xFF26324A) : AppTheme.lightBorder;

    final String title = _phase == _RfLearnPhase.waiting
        ? "Đang chờ tín hiệu tay cầm RF"
        : _phase == _RfLearnPhase.success
            ? "Thêm tay cầm RF thành công!"
            : "Thêm mới thất bại";

    final String? learnedRfId = _result?.learnedRfId;
    final String? learnedName = (_result?.rfRemotes != null && _result!.rfRemotes!.isNotEmpty)
        ? _result!.rfRemotes!.last['name']?.toString()
        : null;

    return PopScope(
      canPop: _phase != _RfLearnPhase.waiting,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 26),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          decoration: BoxDecoration(
            color: bgCol,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: _phase == _RfLearnPhase.failed
                  ? AppTheme.roseDanger.withValues(alpha: 0.55)
                  : _phase == _RfLearnPhase.success
                      ? AppTheme.emeraldSuccess.withValues(alpha: 0.55)
                      : borderCol,
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.18),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _phase == _RfLearnPhase.failed
                      ? AppTheme.roseDanger
                      : _phase == _RfLearnPhase.success
                          ? AppTheme.emeraldSuccess
                          : textCol,
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              _buildStatusVisual(isDark),
              const SizedBox(height: 16),
              if (_phase == _RfLearnPhase.waiting) ...[
                // Dòng hướng dẫn người dùng ấn nút LÊN kèm icon mũi tên hướng lên trên
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.14 : 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppTheme.brandBlue.withValues(alpha: 0.30),
                    ),
                  ),
                  child: RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(
                      style: TextStyle(
                        color: textCol,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                      children: [
                        const TextSpan(text: "Vui lòng ấn nút "),
                        const TextSpan(
                          text: "LÊN ",
                          style: TextStyle(
                            color: AppTheme.brandBlue,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Container(
                            width: 22,
                            height: 22,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: const BoxDecoration(
                              color: AppTheme.brandBlue,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.arrow_upward_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ),
                        ),
                        const TextSpan(text: " ở trên tay cầm RF để thêm mới."),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.timer_outlined, size: 15, color: subCol),
                    const SizedBox(width: 5),
                    Text(
                      "Đang chờ phản hồi từ mạch... (${_remainingSeconds}s)",
                      style: TextStyle(
                        color: subCol,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ] else if (_phase == _RfLearnPhase.success) ...[
                Text(
                  learnedName != null && learnedRfId != null
                      ? "Đã thêm $learnedName (rfId: $learnedRfId) vào cửa cuốn."
                      : "Đã học tay cầm RF mới thành công.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: subCol, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 42,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.emeraldSuccess,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => Navigator.of(context).pop(_result),
                    child: const Text(
                      "Hoàn tất",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  _errorMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: textCol,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  "Không nhận được phản hồi từ mạch sau ${widget.timeoutSeconds} giây. Hãy đứng gần cửa cuốn và ấn nút LÊN trên tay cầm RF khi thử lại.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: subCol, fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: subCol,
                            side: BorderSide(color: borderCol),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => Navigator.of(context).pop(null),
                          child: const Text(
                            "Đóng",
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandBlue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: _startLearningAttempt,
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text(
                            "Thử lại",
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RadarRipplePainter extends CustomPainter {
  final double progress;
  final Color color;

  _RadarRipplePainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;

    for (int i = 0; i < 3; i++) {
      final p = (progress + i / 3.0) % 1.0;
      final radius = 28.0 + (maxRadius - 28.0) * p;
      final alpha = (1.0 - p).clamp(0.0, 1.0) * 0.42;
      final paint = Paint()
        ..color = color.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadarRipplePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

class _SpinArcPainter extends CustomPainter {
  final Color color;
  final Color trackColor;

  _SpinArcPainter({required this.color, required this.trackColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 3;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2;
    canvas.drawCircle(center, radius, trackPaint);

    final rect = Rect.fromCircle(center: center, radius: radius);
    final arcPaint = Paint()
      ..shader = SweepGradient(
        colors: [
          color.withValues(alpha: 0.0),
          color.withValues(alpha: 0.55),
          color,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, 0, math.pi * 1.45, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _SpinArcPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.trackColor != trackColor;
  }
}

