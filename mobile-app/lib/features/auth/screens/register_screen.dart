import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../devices/screens/orbital_hub_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final TextEditingController _fullNameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();

  String _selectedProvince = "Hà Nội";
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _agreeTerms = true;
  bool _isLoading = false;
  bool _isSendingOtp = false;
  bool _stepOtp = false;
  String _otpChannel = 'EMAIL';
  String? _otpChallengeId;
  String? _otpInfoMsg;
  String? _errorMessage;

  final Map<String, int> _cooldowns = {'EMAIL': 0, 'ZALO': 0};
  Timer? _cooldownTimer;

  final List<String> _provinces = [
    "Hà Nội",
    "TP. Hồ Chí Minh",
    "Đà Nẵng",
    "Hải Phòng",
    "Cần Thơ",
    "Bình Dương",
    "Đồng Nai",
    "Quảng Ninh",
    "Khác",
  ];

  @override
  void initState() {
    super.initState();
    AuthService().fetchPublicAuthConfig().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _fullNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _addressController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startChannelCooldown(String channel, int seconds) {
    setState(() => _cooldowns[channel] = seconds);
    _cooldownTimer ??= Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        _cooldownTimer = null;
        return;
      }
      final nextEmail = (_cooldowns['EMAIL'] ?? 0) > 0 ? (_cooldowns['EMAIL']! - 1) : 0;
      final nextZalo = (_cooldowns['ZALO'] ?? 0) > 0 ? (_cooldowns['ZALO']! - 1) : 0;
      setState(() {
        _cooldowns['EMAIL'] = nextEmail;
        _cooldowns['ZALO'] = nextZalo;
      });
      if (nextEmail == 0 && nextZalo == 0) {
        t.cancel();
        _cooldownTimer = null;
      }
    });
  }

  String? _validateForm() {
    final fullName = _fullNameController.text.trim();
    final phone = _phoneController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    if (fullName.isEmpty || phone.isEmpty || email.isEmpty) {
      return "Vui lòng nhập đầy đủ Họ tên, Số điện thoại và Email";
    }
    if (!email.contains('@')) {
      return "Địa chỉ Email không đúng định dạng";
    }
    if (phone.replaceAll(RegExp(r'\D'), '').length < 9) {
      return "Số điện thoại không hợp lệ";
    }
    if (password.length < 8) {
      return "Mật khẩu phải có độ dài tối thiểu 8 ký tự";
    }
    if (password != confirmPassword) {
      return "Mật khẩu xác nhận không trùng khớp";
    }
    if (!_agreeTerms) {
      return "Vui lòng chấp thuận Điều khoản dịch vụ Austec Green Technology";
    }
    return null;
  }

  Future<bool> _sendRegisterOtp(String channel, {bool ignoreCooldown = false}) async {
    if (!ignoreCooldown && (_cooldowns[channel] ?? 0) > 0) return false;
    setState(() {
      _isSendingOtp = true;
      _errorMessage = null;
    });

    final res = await AuthService().requestRegisterOtp(
      email: _emailController.text.trim(),
      phoneNumber: _phoneController.text.trim(),
      channel: channel,
    );

    if (!mounted) return false;
    setState(() => _isSendingOtp = false);

    if (res['success'] == true) {
      setState(() {
        _otpChannel = channel;
        _otpChallengeId = res['challengeId']?.toString();
        _otpInfoMsg = res['message']?.toString() ??
            'Đã gửi mã OTP qua ${channel == 'EMAIL' ? 'Gmail' : 'Zalo'}!';
      });
      _startChannelCooldown(channel, (res['cooldownSeconds'] as num?)?.toInt() ?? 45);
      return true;
    } else {
      setState(() => _errorMessage = res['error']?.toString() ?? 'Không thể gửi mã OTP đăng ký.');
      return false;
    }
  }

  Future<void> _handleProceedToOtp() async {
    final err = _validateForm();
    if (err != null) {
      setState(() => _errorMessage = err);
      return;
    }
    final ok = await _sendRegisterOtp(_otpChannel, ignoreCooldown: true);
    if (ok && mounted) {
      _otpController.clear();
      setState(() => _stepOtp = true);
    }
  }

  Future<void> _handleConfirmRegister() async {
    final code = _otpController.text.trim();
    if (code.length != 6) {
      setState(() => _errorMessage = "Vui lòng nhập đủ mã OTP gồm 6 chữ số");
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final res = await AuthService().register(
      fullName: _fullNameController.text.trim(),
      phoneNumber: _phoneController.text.trim(),
      email: _emailController.text.trim(),
      password: _passwordController.text,
      otpCode: code,
      otpChallengeId: _otpChallengeId,
      otpChannel: _otpChannel,
      address: _addressController.text.trim(),
      province: _selectedProvince,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (res.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message ?? "Đăng ký tài khoản thành công"),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OrbitalHubScreen()),
        (route) => false,
      );
    } else {
      setState(() => _errorMessage = res.error ?? "Đăng ký thất bại");
    }
  }

  Future<void> _handleGoogleRegister() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final res = await AuthService().signInWithGoogle();
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (res.success) {
      IoTGatewayClient().clearAllDevices();
      await IoTGatewayClient().fetchDevicesFromBackend(token: res.user?.token);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message ?? "Đăng ký bằng Google thành công!"),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OrbitalHubScreen()),
        (route) => false,
      );
    } else {
      setState(() => _errorMessage = res.error ?? "Đăng ký bằng Google thất bại");
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppTheme.dynamicBackground;
    final surface = AppTheme.dynamicSurface;
    final raised = AppTheme.dynamicSurfaceRaised;
    final hairline = AppTheme.dynamicHairline;
    final textPrimary = AppTheme.dynamicTextPrimary;
    final textSecondary = AppTheme.dynamicTextSecondary;
    final textMuted = AppTheme.dynamicTextMuted;
    final accent = AppTheme.dynamicAccent;
    final bool zaloEnabled = AuthService().publicConfig.zaloOtpEnabled;
    final int activeCooldown = _cooldowns[_otpChannel] ?? 0;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: textPrimary, size: 18),
          onPressed: () {
            if (_stepOtp) {
              setState(() {
                _stepOtp = false;
                _errorMessage = null;
              });
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
        title: Text(
          _stepOtp ? "Xác thực OTP đăng ký" : "Đăng ký tài khoản",
          style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl, vertical: AppSpacing.md),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _stepOtp ? "Nhập mã xác thực 6 chữ số" : "Tạo tài khoản khách hàng",
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _stepOtp
                        ? "Xác nhận mã OTP gửi qua Gmail hoặc Zalo để kích hoạt tài khoản ngay"
                        : "Kích hoạt tài khoản để kết nối và điều khiển thiết bị từ xa",
                    style: TextStyle(color: textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: AppSpacing.xl),

                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppTheme.roseDanger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        border: Border.all(color: AppTheme.roseDanger.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.roseDanger, size: 18),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(color: textPrimary, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                  ],

                  Container(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    decoration: AppTheme.glassBox(radius: AppRadius.card),
                    child: !_stepOtp
                        ? Column(
                            children: [
                              _buildInputField(
                                controller: _fullNameController,
                                label: "Họ và tên chủ hộ *",
                                hint: "Nguyễn Văn An",
                                icon: Icons.person_outline_rounded,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildInputField(
                                controller: _phoneController,
                                label: "Số điện thoại *",
                                hint: "0912 345 678",
                                icon: Icons.phone_android_rounded,
                                keyboardType: TextInputType.phone,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildInputField(
                                controller: _emailController,
                                label: "Email nhận mã OTP *",
                                hint: "nguyenvana@gmail.com",
                                icon: Icons.mail_outline_rounded,
                                keyboardType: TextInputType.emailAddress,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "Tỉnh / Thành phố lắp đặt",
                                    style: TextStyle(color: textMuted, fontSize: 12),
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                                    decoration: BoxDecoration(
                                      color: raised,
                                      borderRadius: BorderRadius.circular(AppRadius.control),
                                      border: Border.all(color: hairline),
                                    ),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<String>(
                                        value: _selectedProvince,
                                        isExpanded: true,
                                        dropdownColor: surface,
                                        style: TextStyle(color: textPrimary, fontSize: 14),
                                        items: _provinces
                                            .map((p) => DropdownMenuItem<String>(value: p, child: Text(p)))
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) setState(() => _selectedProvince = val);
                                        },
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildInputField(
                                controller: _addressController,
                                label: "Địa chỉ lắp đặt",
                                hint: "Số 45 Lê Duẩn, P. Bến Nghé",
                                icon: Icons.location_on_outlined,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TextField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                style: TextStyle(color: textPrimary, fontSize: 14),
                                decoration: InputDecoration(
                                  labelText: "Mật khẩu (tối thiểu 8 ký tự) *",
                                  labelStyle: TextStyle(color: textMuted, fontSize: 13),
                                  prefixIcon: Icon(Icons.lock_outline_rounded, color: textMuted, size: 18),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                      color: textMuted,
                                      size: 18,
                                    ),
                                    onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                                  ),
                                  filled: true,
                                  fillColor: raised,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: accent, width: 1.5),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TextField(
                                controller: _confirmPasswordController,
                                obscureText: _obscureConfirmPassword,
                                style: TextStyle(color: textPrimary, fontSize: 14),
                                decoration: InputDecoration(
                                  labelText: "Xác nhận mật khẩu *",
                                  labelStyle: TextStyle(color: textMuted, fontSize: 13),
                                  prefixIcon: Icon(Icons.lock_reset_rounded, color: textMuted, size: 18),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscureConfirmPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                      color: textMuted,
                                      size: 18,
                                    ),
                                    onPressed: () => setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
                                  ),
                                  filled: true,
                                  fillColor: raised,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: accent, width: 1.5),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildChannelSelector(zaloEnabled: zaloEnabled, autoSendOnSwitch: false),
                              const SizedBox(height: AppSpacing.md),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    height: 24,
                                    width: 24,
                                    child: Checkbox(
                                      value: _agreeTerms,
                                      onChanged: (v) => setState(() => _agreeTerms = v ?? true),
                                      activeColor: accent,
                                      checkColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      "Tôi đồng ý với Điều khoản sử dụng và Chính sách bảo mật dữ liệu Austec",
                                      style: TextStyle(color: textSecondary, fontSize: 12, height: 1.35),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.xl),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: accent,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.control)),
                                  ),
                                  onPressed: _isSendingOtp ? null : _handleProceedToOtp,
                                  child: _isSendingOtp
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Text(
                                          "Gửi mã OTP & Tiếp tục",
                                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                        ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              SizedBox(
                                width: double.infinity,
                                height: 44,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textPrimary,
                                    side: BorderSide(color: hairline),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.control)),
                                  ),
                                  onPressed: (_isLoading || _isSendingOtp) ? null : _handleGoogleRegister,
                                  icon: const Icon(Icons.g_mobiledata_rounded, color: Color(0xFF4285F4), size: 26),
                                  label: Text(
                                    "Đăng ký nhanh bằng Google (Gmail)",
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildChannelSelector(zaloEnabled: zaloEnabled, autoSendOnSwitch: true),
                              const SizedBox(height: AppSpacing.md),
                              if (_otpInfoMsg != null) ...[
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.emeraldSuccess.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _otpInfoMsg!,
                                    style: const TextStyle(color: AppTheme.emeraldSuccess, fontSize: 12),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.md),
                              ],
                              TextField(
                                controller: _otpController,
                                keyboardType: TextInputType.number,
                                maxLength: 6,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 10,
                                  fontFamily: 'monospace',
                                ),
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  hintText: '000000',
                                  counterText: '',
                                  filled: true,
                                  fillColor: raised,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                    borderSide: BorderSide(color: accent, width: 1.5),
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              OutlinedButton.icon(
                                onPressed: (_isSendingOtp || activeCooldown > 0)
                                    ? null
                                    : () => _sendRegisterOtp(_otpChannel),
                                icon: _isSendingOtp
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.refresh_rounded, size: 16),
                                label: Text(
                                  activeCooldown > 0
                                      ? 'Gửi lại qua ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'} sau ${activeCooldown}s'
                                      : 'Gửi lại mã OTP qua ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'}',
                                ),
                              ),
                              const SizedBox(height: AppSpacing.lg),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: accent,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.control)),
                                  ),
                                  onPressed: (_isLoading || _otpController.text.trim().length != 6)
                                      ? null
                                      : _handleConfirmRegister,
                                  child: _isLoading
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Text(
                                          "Xác nhận & Hoàn tất đăng ký",
                                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                        ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: AppSpacing.xl),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text("Đã có tài khoản? ", style: TextStyle(color: textSecondary, fontSize: 13)),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Text(
                          "Đăng nhập",
                          style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChannelSelector({required bool zaloEnabled, required bool autoSendOnSwitch}) {
    final raised = AppTheme.dynamicSurfaceRaised;
    final hairline = AppTheme.dynamicHairline;
    final textPrimary = AppTheme.dynamicTextPrimary;
    final textMuted = AppTheme.dynamicTextMuted;
    final accent = AppTheme.dynamicAccent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Kênh nhận mã OTP xác thực:",
          style: TextStyle(color: textMuted, fontSize: 12),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () {
                  setState(() => _otpChannel = 'EMAIL');
                  if (autoSendOnSwitch && (_cooldowns['EMAIL'] ?? 0) == 0 && !_isSendingOtp) {
                    _sendRegisterOtp('EMAIL');
                  }
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  decoration: BoxDecoration(
                    color: _otpChannel == 'EMAIL' ? accent.withValues(alpha: 0.14) : raised,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _otpChannel == 'EMAIL' ? accent : hairline),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.mail_outline_rounded, size: 16, color: accent),
                      const SizedBox(width: 6),
                      Text(
                        "Gmail OTP",
                        style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Opacity(
                opacity: zaloEnabled ? 1.0 : 0.45,
                child: InkWell(
                  onTap: zaloEnabled
                      ? () {
                          setState(() => _otpChannel = 'ZALO');
                          if (autoSendOnSwitch && (_cooldowns['ZALO'] ?? 0) == 0 && !_isSendingOtp) {
                            _sendRegisterOtp('ZALO');
                          }
                        }
                      : null,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                    decoration: BoxDecoration(
                      color: _otpChannel == 'ZALO' && zaloEnabled
                          ? AppTheme.brandBlue.withValues(alpha: 0.14)
                          : raised,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _otpChannel == 'ZALO' && zaloEnabled ? AppTheme.brandBlue : hairline,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: AppTheme.brandBlue),
                        const SizedBox(width: 6),
                        Text(
                          zaloEnabled ? "Zalo OTP" : "Zalo (chưa bật)",
                          style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
  }) {
    final raised = AppTheme.dynamicSurfaceRaised;
    final hairline = AppTheme.dynamicHairline;
    final textPrimary = AppTheme.dynamicTextPrimary;
    final textMuted = AppTheme.dynamicTextMuted;
    final accent = AppTheme.dynamicAccent;

    return TextField(
      controller: controller,
      style: TextStyle(color: textPrimary, fontSize: 14),
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: TextStyle(color: textMuted, fontSize: 13),
        labelStyle: TextStyle(color: textMuted, fontSize: 13),
        prefixIcon: Icon(icon, color: textMuted, size: 18),
        filled: true,
        fillColor: raised,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide(color: hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide(color: hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
      ),
    );
  }
}
