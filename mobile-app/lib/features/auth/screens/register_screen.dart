import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../../core/widgets/brand_auth_logos.dart';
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
  bool _agreeTerms = false;
  String? _loadingAction; // 'register' | 'google' | 'apple'
  bool _isSendingOtp = false;
  bool _stepOtp = false;
  String _otpChannel = 'EMAIL';
  String? _otpChallengeId;
  String? _otpInfoMsg;
  String? _errorMessage;

  bool get _isLoading => _loadingAction != null;
  bool get _showAppleSignIn => !kIsWeb && Platform.isIOS;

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
      return AppTheme.tr(
        'Vui lòng nhập đầy đủ Họ tên, Số điện thoại và Email',
        'Please fill in Full Name, Phone Number and Email',
      );
    }
    if (!email.contains('@')) {
      return AppTheme.tr('Địa chỉ Email không đúng định dạng', 'Invalid email address format');
    }
    if (phone.replaceAll(RegExp(r'\D'), '').length < 9) {
      return AppTheme.tr('Số điện thoại không hợp lệ', 'Invalid phone number');
    }
    if (password.length < 8) {
      return AppTheme.tr(
        'Mật khẩu phải có độ dài tối thiểu 8 ký tự',
        'Password must be at least 8 characters long',
      );
    }
    if (password != confirmPassword) {
      return AppTheme.tr('Mật khẩu xác nhận không trùng khớp', 'Passwords do not match');
    }
    if (!_agreeTerms) {
      return AppTheme.tr(
        'Vui lòng chấp thuận Điều khoản dịch vụ Austec Green Technology',
        'Please accept Austec Green Technology Terms & Privacy Policy',
      );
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
            AppTheme.tr(
              'Đã gửi mã OTP qua ${channel == 'EMAIL' ? 'Gmail' : 'Zalo'}!',
              'OTP code sent via ${channel == 'EMAIL' ? 'Gmail' : 'Zalo'}!',
            );
      });
      _startChannelCooldown(channel, (res['cooldownSeconds'] as num?)?.toInt() ?? 45);
      return true;
    } else {
      setState(() => _errorMessage = res['error']?.toString() ??
          AppTheme.tr('Không thể gửi mã OTP đăng ký.', 'Could not send registration OTP.'));
      return false;
    }
  }

  Future<void> _handleProceedToOtp() async {
    if (_isSendingOtp || _isLoading) return;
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
    if (_isLoading) return;
    final code = _otpController.text.trim();
    if (code.length != 6) {
      setState(() => _errorMessage = AppTheme.tr(
            'Vui lòng nhập đủ mã OTP gồm 6 chữ số',
            'Please enter the 6-digit OTP code',
          ));
      return;
    }

    setState(() {
      _loadingAction = 'register';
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
    if (res.success) {
      IoTGatewayClient().clearAllDevices();
      await IoTGatewayClient().reloadAllDevicesForCurrentUser(token: res.user?.token, forceProbe: true);
      if (!mounted) return;
      setState(() => _loadingAction = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message ??
              AppTheme.tr('Đăng ký tài khoản thành công', 'Account created successfully')),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OrbitalHubScreen()),
        (route) => false,
      );
    } else {
      setState(() {
        _loadingAction = null;
        _errorMessage = res.error ?? AppTheme.tr('Đăng ký thất bại', 'Registration failed');
      });
    }
  }

  Future<void> _handleSocialRegister(String provider) async {
    if (_isLoading || _isSendingOtp) return;
    setState(() {
      _loadingAction = provider;
      _errorMessage = null;
    });

    final res = provider == 'apple'
        ? await AuthService().signInWithApple()
        : await AuthService().signInWithGoogle();
    if (!mounted) return;

    if (res.success) {
      IoTGatewayClient().clearAllDevices();
      await IoTGatewayClient().reloadAllDevicesForCurrentUser(token: res.user?.token, forceProbe: true);
      if (!mounted) return;
      setState(() => _loadingAction = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.message ??
                AppTheme.tr(
                  'Đăng ký thành công!',
                  'Signed up successfully!',
                ),
          ),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OrbitalHubScreen()),
        (route) => false,
      );
    } else {
      setState(() {
        _loadingAction = null;
        _errorMessage = res.error ??
            AppTheme.tr('Đăng ký nhanh thất bại', 'Quick sign-up failed');
      });
    }
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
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
          _stepOtp
              ? AppTheme.tr('Xác thực OTP đăng ký', 'Verify Registration OTP')
              : AppTheme.tr('Đăng ký tài khoản', 'Create Account'),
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
                    _stepOtp
                        ? AppTheme.tr('Nhập mã xác thực 6 chữ số', 'Enter 6-digit verification code')
                        : AppTheme.tr('Tạo tài khoản khách hàng', 'Create your smart home account'),
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _stepOtp
                        ? AppTheme.tr(
                            'Xác nhận mã OTP gửi qua Gmail hoặc Zalo để kích hoạt tài khoản ngay',
                            'Verify the OTP sent via Gmail or Zalo to activate your account immediately',
                          )
                        : AppTheme.tr(
                            'Kích hoạt tài khoản để kết nối và điều khiển thiết bị từ xa',
                            'Activate your account to connect and remotely control your devices',
                          ),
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
                                label: AppTheme.tr('Họ và tên chủ hộ *', 'Full Name *'),
                                hint: AppTheme.tr('Nguyễn Văn An', 'John Doe'),
                                icon: Icons.person_outline_rounded,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildInputField(
                                controller: _phoneController,
                                label: AppTheme.tr('Số điện thoại *', 'Phone Number *'),
                                hint: '09xx xxx xxx',
                                icon: Icons.phone_android_rounded,
                                keyboardType: TextInputType.phone,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildInputField(
                                controller: _emailController,
                                label: AppTheme.tr('Email nhận mã OTP *', 'Email for OTP *'),
                                hint: 'example@gmail.com',
                                icon: Icons.mail_outline_rounded,
                                keyboardType: TextInputType.emailAddress,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    AppTheme.tr('Tỉnh / Thành phố lắp đặt', 'Province / City'),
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
                                label: AppTheme.tr('Địa chỉ lắp đặt', 'Installation Address'),
                                hint: AppTheme.tr('Số nhà, đường, phường/xã', 'Street, district, city'),
                                icon: Icons.location_on_outlined,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TextField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                style: TextStyle(color: textPrimary, fontSize: 14),
                                decoration: InputDecoration(
                                  labelText: AppTheme.tr(
                                    'Mật khẩu (tối thiểu 8 ký tự) *',
                                    'Password (min 8 characters) *',
                                  ),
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
                                  labelText: AppTheme.tr('Xác nhận mật khẩu *', 'Confirm Password *'),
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
                                    child: Wrap(
                                      children: [
                                        Text(
                                          AppTheme.tr('Tôi đồng ý với ', 'I agree to the '),
                                          style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4),
                                        ),
                                        GestureDetector(
                                          onTap: () => _openExternalUrl(ApiConfig.runtimeTermsUrl),
                                          child: Text(
                                            AppTheme.tr('Điều khoản sử dụng', 'Terms of Service'),
                                            style: TextStyle(
                                              color: accent,
                                              fontSize: 12,
                                              height: 1.4,
                                              fontWeight: FontWeight.w600,
                                              decoration: TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          AppTheme.tr(' và ', ' and '),
                                          style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4),
                                        ),
                                        GestureDetector(
                                          onTap: () => _openExternalUrl(ApiConfig.runtimePrivacyUrl),
                                          child: Text(
                                            AppTheme.tr('Chính sách bảo mật', 'Privacy Policy'),
                                            style: TextStyle(
                                              color: accent,
                                              fontSize: 12,
                                              height: 1.4,
                                              fontWeight: FontWeight.w600,
                                              decoration: TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                      ],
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
                                  onPressed: (_isSendingOtp || _isLoading) ? null : _handleProceedToOtp,
                                  child: _isSendingOtp
                                      ? Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              AppTheme.tr('Đang gửi mã OTP...', 'Sending OTP...'),
                                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                            ),
                                          ],
                                        )
                                      : Text(
                                          AppTheme.tr('Gửi mã OTP & Tiếp tục', 'Send OTP & Continue'),
                                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
                                  onPressed: (_isLoading || _isSendingOtp)
                                      ? null
                                      : () => _handleSocialRegister('google'),
                                  icon: _loadingAction == 'google'
                                      ? SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                                        )
                                      : const GoogleBrandLogo(size: 20),
                                  label: Text(
                                    _loadingAction == 'google'
                                        ? AppTheme.tr('Đang xử lý Google...', 'Signing up with Google...')
                                        : AppTheme.tr(
                                            'Đăng ký nhanh bằng Google (Gmail)',
                                            'Continue with Google',
                                          ),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              if (_showAppleSignIn) ...[
                                const SizedBox(height: AppSpacing.md),
                                SizedBox(
                                  width: double.infinity,
                                  height: 44,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: isDark ? Colors.white : Colors.black,
                                      foregroundColor: isDark ? Colors.black : Colors.white,
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(AppRadius.control),
                                      ),
                                    ),
                                    onPressed: (_isLoading || _isSendingOtp)
                                        ? null
                                        : () => _handleSocialRegister('apple'),
                                    icon: _loadingAction == 'apple'
                                        ? SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: isDark ? Colors.black : Colors.white,
                                            ),
                                          )
                                        : AppleBrandLogo(
                                            color: isDark ? Colors.black : Colors.white,
                                            size: 20,
                                          ),
                                    label: Text(
                                      _loadingAction == 'apple'
                                          ? AppTheme.tr('Đang xác thực Apple...', 'Signing up with Apple...')
                                          : AppTheme.tr('Tiếp tục với Apple', 'Sign in with Apple'),
                                      style: TextStyle(
                                        color: isDark ? Colors.black : Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Text(
                                AppTheme.tr(
                                  'Bằng việc tiếp tục bằng Google hoặc Apple, bạn đồng ý với Điều khoản sử dụng & Chính sách bảo mật của Austec Green Technology.',
                                  'By continuing with Google or Apple, you agree to Austec Green Technology Terms of Service & Privacy Policy.',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textMuted, fontSize: 11, height: 1.35),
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
                                      ? AppTheme.tr(
                                          'Gửi lại qua ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'} sau ${activeCooldown}s',
                                          'Resend via ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'} in ${activeCooldown}s',
                                        )
                                      : AppTheme.tr(
                                          'Gửi lại mã OTP qua ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'}',
                                          'Resend OTP via ${_otpChannel == 'EMAIL' ? 'Gmail' : 'Zalo'}',
                                        ),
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
                                      ? Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              AppTheme.tr('Đang tạo tài khoản...', 'Creating account...'),
                                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                            ),
                                          ],
                                        )
                                      : Text(
                                          AppTheme.tr('Xác nhận & Hoàn tất đăng ký', 'Verify & Complete Sign Up'),
                                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
                      Text(
                        AppTheme.tr('Đã có tài khoản? ', 'Already have an account? '),
                        style: TextStyle(color: textSecondary, fontSize: 13),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Text(
                          AppTheme.tr('Đăng nhập', 'Sign In'),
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
          AppTheme.tr('Kênh nhận mã OTP xác thực:', 'OTP delivery channel:'),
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
                        'Gmail OTP',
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
                          zaloEnabled
                              ? 'Zalo OTP'
                              : AppTheme.tr('Zalo (chưa bật)', 'Zalo (off)'),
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
