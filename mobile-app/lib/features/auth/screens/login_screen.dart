import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/biometric_auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../devices/screens/orbital_hub_screen.dart';
import 'register_screen.dart';
import 'forgot_password_screen.dart';
import '../../../core/services/app_update_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _identifierController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _rememberMe = true;
  String? _loadingAction; // 'password' | 'google' | 'apple' | 'biometric'
  String? _loadingStage;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  String? _errorMessage;

  bool get _isLoading => _loadingAction != null;
  bool get _showAppleSignIn => !kIsWeb && Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _loadLastIdentifier();
    _loadBiometricStatus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          AppUpdateService().checkForUpdatesAndPrompt(context);
        }
      });
    });
  }

  Future<void> _loadBiometricStatus() async {
    final hw = await BiometricAuthService().isHardwareAvailable();
    final enabled = await BiometricAuthService().isEnabled();
    if (mounted) {
      setState(() {
        _biometricAvailable = hw;
        _biometricEnabled = enabled;
      });
    }
  }

  Future<void> _loadLastIdentifier() async {
    try {
      final last = await AuthService().getLastIdentifier();
      if (mounted && last != null && last.isNotEmpty) {
        setState(() {
          _identifierController.text = last;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _finishSuccessfulAuth(
    AuthResult res, {
    required String fallbackSuccessMsg,
    Color toastColor = AppTheme.emeraldSuccess,
  }) async {
    if (mounted) {
      setState(() {
        _loadingStage = AppTheme.tr('Đang đồng bộ thiết bị...', 'Syncing devices...');
      });
    }
    IoTGatewayClient().clearAllDevices();
    await IoTGatewayClient()
        .reloadAllDevicesForCurrentUser(token: res.user?.token, forceProbe: true);
    if (!mounted) return;

    setState(() {
      _loadingAction = null;
      _loadingStage = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message ?? fallbackSuccessMsg),
        backgroundColor: toastColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const OrbitalHubScreen()),
    );
  }

  Future<void> _handleLogin() async {
    if (_isLoading) return;
    final identifier = _identifierController.text.trim();
    final password = _passwordController.text;

    if (identifier.isEmpty) {
      setState(() => _errorMessage = AppTheme.tr(
            'Vui lòng nhập Email hoặc Số điện thoại',
            'Please enter your Email or Phone number',
          ));
      return;
    }

    setState(() {
      _loadingAction = 'password';
      _loadingStage = AppTheme.tr('Đang đăng nhập...', 'Signing in...');
      _errorMessage = null;
    });

    final res = await AuthService().login(
      identifier: identifier,
      password: password,
    );

    if (!mounted) return;
    if (res.success) {
      await _finishSuccessfulAuth(
        res,
        fallbackSuccessMsg: AppTheme.tr('Đăng nhập thành công!', 'Signed in successfully!'),
      );
    } else {
      setState(() {
        _loadingAction = null;
        _loadingStage = null;
        _errorMessage = res.error ?? AppTheme.tr('Đăng nhập thất bại', 'Sign in failed');
      });
    }
  }

  Future<void> _handleGoogleLogin() async {
    if (_isLoading) return;
    setState(() {
      _loadingAction = 'google';
      _loadingStage = AppTheme.tr('Đang xác thực Google...', 'Signing in with Google...');
      _errorMessage = null;
    });

    final res = await AuthService().signInWithGoogle();

    if (!mounted) return;
    if (res.success) {
      await _finishSuccessfulAuth(
        res,
        fallbackSuccessMsg: AppTheme.tr(
          'Đăng nhập bằng Google thành công!',
          'Signed in with Google successfully!',
        ),
      );
    } else {
      setState(() {
        _loadingAction = null;
        _loadingStage = null;
        _errorMessage = res.error ??
            AppTheme.tr('Đăng nhập bằng Google thất bại', 'Google sign-in failed');
      });
    }
  }

  Future<void> _handleAppleLogin() async {
    if (_isLoading) return;
    setState(() {
      _loadingAction = 'apple';
      _loadingStage = AppTheme.tr('Đang xác thực Apple...', 'Signing in with Apple...');
      _errorMessage = null;
    });

    final res = await AuthService().signInWithApple();

    if (!mounted) return;
    if (res.success) {
      await _finishSuccessfulAuth(
        res,
        fallbackSuccessMsg: AppTheme.tr(
          'Đăng nhập bằng Apple thành công!',
          'Signed in with Apple successfully!',
        ),
      );
    } else {
      setState(() {
        _loadingAction = null;
        _loadingStage = null;
        _errorMessage = res.error ??
            AppTheme.tr('Đăng nhập bằng Apple thất bại', 'Apple sign-in failed');
      });
    }
  }

  Future<void> _handleBiometricLogin() async {
    if (_isLoading) return;
    setState(() {
      _loadingAction = 'biometric';
      _loadingStage = AppTheme.tr('Đang xác thực sinh trắc học...', 'Authenticating...');
      _errorMessage = null;
    });

    final res = await AuthService().biometricLogin();

    if (!mounted) return;
    if (res.success) {
      await _finishSuccessfulAuth(
        res,
        fallbackSuccessMsg: AppTheme.tr(
          'Xác thực sinh trắc học thành công!',
          'Biometric sign-in successful!',
        ),
        toastColor: AppTheme.cyanAccent,
      );
    } else {
      setState(() {
        _loadingAction = null;
        _loadingStage = null;
        _errorMessage = res.error ??
            AppTheme.tr(
              'Xác thực sinh trắc học không thành công',
              'Biometric authentication failed',
            );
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

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xxl,
                  vertical: AppSpacing.xl,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 24),
                      Center(
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: hairline, width: 1.0),
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              'assets/logo-app.png',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Image.asset(
                                'assets/logo-app.webp',
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Icon(
                                  Icons.door_sliding_rounded,
                                  color: textPrimary,
                                  size: 32,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      Text(
                        'Austec Green Technology',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        AppTheme.tr(
                          'Điều khiển cửa cuốn, năng lượng và thiết bị IoT',
                          'Smart control for doors, energy and IoT devices',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),

                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.md,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.roseDanger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.control),
                            border: Border.all(
                              color: AppTheme.roseDanger.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline_rounded,
                                  color: AppTheme.roseDanger, size: 18),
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              AppTheme.tr('Đăng nhập', 'Sign In'),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.lg),

                            TextField(
                              controller: _identifierController,
                              enabled: !_isLoading,
                              style: TextStyle(color: textPrimary, fontSize: 14),
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: AppTheme.tr(
                                  'Email hoặc số điện thoại',
                                  'Email or phone number',
                                ),
                                labelStyle: TextStyle(color: textMuted, fontSize: 13),
                                prefixIcon: Icon(
                                  Icons.alternate_email_rounded,
                                  color: textMuted,
                                  size: 18,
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
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                  vertical: AppSpacing.md,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),

                            TextField(
                              controller: _passwordController,
                              enabled: !_isLoading,
                              obscureText: _obscurePassword,
                              style: TextStyle(color: textPrimary, fontSize: 14),
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _handleLogin(),
                              decoration: InputDecoration(
                                labelText: AppTheme.tr('Mật khẩu', 'Password'),
                                labelStyle: TextStyle(color: textMuted, fontSize: 13),
                                prefixIcon: Icon(
                                  Icons.lock_outline_rounded,
                                  color: textMuted,
                                  size: 18,
                                ),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                    color: textMuted,
                                    size: 18,
                                  ),
                                  onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  ),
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
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                  vertical: AppSpacing.md,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),

                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    SizedBox(
                                      height: 24,
                                      width: 24,
                                      child: Checkbox(
                                        value: _rememberMe,
                                        onChanged: _isLoading
                                            ? null
                                            : (v) => setState(() => _rememberMe = v ?? true),
                                        activeColor: accent,
                                        checkColor: Colors.white,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.sm),
                                    Text(
                                      AppTheme.tr('Ghi nhớ đăng nhập', 'Remember me'),
                                      style: TextStyle(color: textSecondary, fontSize: 12),
                                    ),
                                  ],
                                ),
                                TextButton(
                                  onPressed: _isLoading
                                      ? null
                                      : () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => ForgotPasswordScreen(
                                                initialIdentifier:
                                                    _identifierController.text.trim(),
                                              ),
                                            ),
                                          );
                                        },
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                  ),
                                  child: Text(
                                    AppTheme.tr('Quên mật khẩu?', 'Forgot password?'),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.xl),

                            SizedBox(
                              height: 48,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: accent,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                  ),
                                ),
                                onPressed: _isLoading ? null : _handleLogin,
                                child: _loadingAction == 'password'
                                    ? Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Text(
                                            _loadingStage ??
                                                AppTheme.tr('Đang xử lý...', 'Processing...'),
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      )
                                    : Text(
                                        AppTheme.tr('Đăng nhập', 'Sign In'),
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),

                            SizedBox(
                              height: 44,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: textPrimary,
                                  side: BorderSide(color: hairline),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.control),
                                  ),
                                ),
                                onPressed: _isLoading ? null : _handleGoogleLogin,
                                icon: _loadingAction == 'google'
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: accent,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.g_mobiledata_rounded,
                                        color: Color(0xFF4285F4),
                                        size: 26,
                                      ),
                                label: Text(
                                  _loadingAction == 'google'
                                      ? (_loadingStage ??
                                          AppTheme.tr('Đang xác thực...', 'Authenticating...'))
                                      : AppTheme.tr(
                                          'Tiếp tục với Google (Gmail)',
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
                                  onPressed: _isLoading ? null : _handleAppleLogin,
                                  icon: _loadingAction == 'apple'
                                      ? SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: isDark ? Colors.black : Colors.white,
                                          ),
                                        )
                                      : Icon(
                                          Icons.apple_rounded,
                                          color: isDark ? Colors.black : Colors.white,
                                          size: 22,
                                        ),
                                  label: Text(
                                    _loadingAction == 'apple'
                                        ? (_loadingStage ??
                                            AppTheme.tr('Đang xác thực...', 'Authenticating...'))
                                        : AppTheme.tr(
                                            'Tiếp tục với Apple',
                                            'Sign in with Apple',
                                          ),
                                    style: TextStyle(
                                      color: isDark ? Colors.black : Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],

                            if (_biometricAvailable) ...[
                              const SizedBox(height: AppSpacing.md),
                              SizedBox(
                                height: 44,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textPrimary,
                                    side: BorderSide(
                                      color: _biometricEnabled ? accent : hairline,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadius.control),
                                    ),
                                  ),
                                  onPressed: _isLoading ? null : _handleBiometricLogin,
                                  icon: _loadingAction == 'biometric'
                                      ? SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: accent,
                                          ),
                                        )
                                      : Icon(
                                          Icons.fingerprint_rounded,
                                          color: _biometricEnabled ? accent : textSecondary,
                                          size: 20,
                                        ),
                                  label: Text(
                                    _loadingAction == 'biometric'
                                        ? (_loadingStage ??
                                            AppTheme.tr('Đang xác thực...', 'Authenticating...'))
                                        : (_biometricEnabled
                                            ? AppTheme.tr(
                                                'Đăng nhập nhanh bằng Vân tay / FaceID',
                                                'Quick sign in with Biometrics / FaceID',
                                              )
                                            : AppTheme.tr(
                                                'Đăng nhập bằng sinh trắc học',
                                                'Sign in with Biometrics',
                                              )),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: AppSpacing.xl),

                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            AppTheme.tr('Chưa có tài khoản? ', "Don't have an account? "),
                            style: TextStyle(color: textSecondary, fontSize: 13),
                          ),
                          GestureDetector(
                            onTap: _isLoading
                                ? null
                                : () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => const RegisterScreen(),
                                      ),
                                    );
                                  },
                            child: Text(
                              AppTheme.tr('Đăng ký', 'Sign Up'),
                              style: TextStyle(
                                color: accent,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: AppSpacing.lg),

                      // Legal links required by App Store & Google Play
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          GestureDetector(
                            onTap: () => _openExternalUrl(ApiConfig.runtimePrivacyUrl),
                            child: Text(
                              AppTheme.tr('Chính sách bảo mật', 'Privacy Policy'),
                              style: TextStyle(
                                color: textMuted,
                                fontSize: 11.5,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                          Text('•', style: TextStyle(color: textMuted, fontSize: 11.5)),
                          GestureDetector(
                            onTap: () => _openExternalUrl(ApiConfig.runtimeTermsUrl),
                            child: Text(
                              AppTheme.tr('Điều khoản sử dụng', 'Terms of Service'),
                              style: TextStyle(
                                color: textMuted,
                                fontSize: 11.5,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Quick Language & Theme switchers at top-right
            Positioned(
              top: 8,
              right: 12,
              child: Row(
                children: [
                  InkWell(
                    onTap: () => setState(() => AppTheme.toggleLanguage()),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.language_rounded, size: 14, color: accent),
                          const SizedBox(width: 4),
                          Text(
                            AppTheme.currentLang.toUpperCase(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => setState(() => AppTheme.toggleTheme()),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: hairline),
                      ),
                      child: Icon(
                        isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                        size: 16,
                        color: isDark ? AppTheme.amberWarning : AppTheme.brandBlue,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
