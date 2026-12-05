import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import '../models/user_model.dart';
import '../constants/api_config.dart';
import '../network/api_client.dart';
import 'iot_gateway_client.dart';

class AuthResult {
  final bool success;
  final String? message;
  final String? error;
  final UserModel? user;

  AuthResult({required this.success, this.message, this.error, this.user});
}

class PublicAuthConfig {
  final String googleWebClientId;
  final String googleIosClientId;
  final bool googleAuthEnabled;
  final bool emailOtpEnabled;
  final bool zaloOtpEnabled;
  final bool devConsoleOtpMode;
  final bool loadedFromServer;

  const PublicAuthConfig({
    this.googleWebClientId = '',
    this.googleIosClientId = '',
    this.googleAuthEnabled = false,
    this.emailOtpEnabled = true,
    this.zaloOtpEnabled = false,
    this.devConsoleOtpMode = false,
    this.loadedFromServer = false,
  });

  factory PublicAuthConfig.fromJson(Map<String, dynamic> json, {bool loadedFromServer = true}) {
    return PublicAuthConfig(
      googleWebClientId: json['googleWebClientId']?.toString() ?? '',
      googleIosClientId: json['googleIosClientId']?.toString() ?? '',
      googleAuthEnabled: json['googleAuthEnabled'] == true,
      emailOtpEnabled: json['emailOtpEnabled'] != false,
      zaloOtpEnabled: json['zaloOtpEnabled'] == true,
      devConsoleOtpMode: json['devConsoleOtpMode'] == true,
      loadedFromServer: loadedFromServer,
    );
  }

  Map<String, dynamic> toJson() => {
        'googleWebClientId': googleWebClientId,
        'googleIosClientId': googleIosClientId,
        'googleAuthEnabled': googleAuthEnabled,
        'emailOtpEnabled': emailOtpEnabled,
        'zaloOtpEnabled': zaloOtpEnabled,
        'devConsoleOtpMode': devConsoleOtpMode,
      };
}

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  static const String _tokenKey = 'austec_auth_token';
  static const String _userKey = 'austec_user_profile';
  static const String _publicConfigCacheKey = 'austec_public_auth_config';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static String get _baseUrl => ApiConfig.baseUrl;

  UserModel? _currentUser;
  String? _token;
  PublicAuthConfig _publicConfig = const PublicAuthConfig();

  UserModel? get currentUser => _currentUser;
  String? get token => _token;
  PublicAuthConfig get publicConfig => _publicConfig;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty && _currentUser != null;

  /// Khởi tạo và đọc phiên đăng nhập đã lưu từ FlutterSecureStorage (tự động migrate từ SharedPreferences cũ nếu có)
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!kIsWeb) {
        _token = await _secureStorage.read(key: _tokenKey);
        if (_token == null || _token!.isEmpty) {
          final legacyToken = prefs.getString(_tokenKey);
          if (legacyToken != null && legacyToken.isNotEmpty) {
            _token = legacyToken;
            await _secureStorage.write(key: _tokenKey, value: legacyToken);
            await prefs.remove(_tokenKey);
          }
        } else if (prefs.containsKey(_tokenKey)) {
          await prefs.remove(_tokenKey);
        }
      } else {
        _token = prefs.getString(_tokenKey);
      }

      final userJsonStr = prefs.getString(_userKey);
      if (_token != null && _token!.isNotEmpty && userJsonStr != null) {
        final Map<String, dynamic> userMap = jsonDecode(userJsonStr);
        _currentUser = UserModel.fromJson(userMap, token: _token);
      }
      final cachedCfgStr = prefs.getString(_publicConfigCacheKey);
      if (cachedCfgStr != null && cachedCfgStr.isNotEmpty) {
        try {
          final cfgMap = jsonDecode(cachedCfgStr);
          if (cfgMap is Map<String, dynamic>) {
            _publicConfig = PublicAuthConfig.fromJson(cfgMap, loadedFromServer: false);
          }
        } catch (_) {}
      }
      unawaited(fetchPublicAuthConfig());
      unawaited(ApiConfig.fetchRuntimeConfig());
      if (_token != null && _token!.isNotEmpty) {
        unawaited(refreshProfile());
      }
    } catch (e) {
      debugPrint('[AuthService] Lưu ý khi nạp session: $e');
    }
  }

  /// Lấy cấu hình xác thực công khai từ Backend (GOOGLE_WEB_CLIENT_ID, GOOGLE_IOS_CLIENT_ID, trạng thái Zalo ZNS)
  Future<PublicAuthConfig> fetchPublicAuthConfig({Duration timeout = const Duration(seconds: 20)}) async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/api/auth/public-config'))
          .timeout(timeout);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic> && data['success'] == true) {
          _publicConfig = PublicAuthConfig.fromJson(data, loadedFromServer: true);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_publicConfigCacheKey, jsonEncode(_publicConfig.toJson()));
          } catch (_) {}
        }
      }
    } catch (_) {}
    return _publicConfig;
  }

  /// Làm mới thông tin người dùng từ máy chủ (nếu 401 -> tự đăng xuất xóa phiên cũ)
  Future<bool> refreshProfile() async {
    if (_token == null || _token!.isEmpty) return false;
    try {
      final res = await http.get(
        Uri.parse('$_baseUrl/api/auth/me'),
        headers: {'Authorization': 'Bearer $_token'},
      ).timeout(const Duration(seconds: 10));

      if (res.statusCode == 401 || res.statusCode == 403) {
        await logout();
        return false;
      }

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['user'] is Map) {
          final updated = UserModel.fromJson(
            Map<String, dynamic>.from(data['user'] as Map),
            token: _token,
          );
          _currentUser = updated;
          await _saveSession(_token!, updated);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Đăng nhập bằng Email/SĐT và Mật khẩu (xác thực thực tế với Backend)
  Future<AuthResult> login({
    required String identifier,
    required String password,
  }) async {
    final cleanInput = identifier.trim();
    if (cleanInput.isEmpty || password.isEmpty) {
      return AuthResult(success: false, error: 'Vui lòng nhập đầy đủ tài khoản và mật khẩu.');
    }

    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'identifier': cleanInput,
          'password': password,
          'portal': 'mobile',
        }),
      ).timeout(const Duration(seconds: 30));

      if (res.body.isEmpty) {
        return AuthResult(success: false, error: 'Không nhận được phản hồi. Vui lòng thử lại.');
      }

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true && data['token'] != null) {
        final tokenStr = data['token'].toString();
        final userObj = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: tokenStr,
        );
        IoTGatewayClient().clearAllDevices();
        await _saveSession(tokenStr, userObj);
        return AuthResult(
          success: true,
          message: data['message']?.toString() ?? 'Đăng nhập thành công!',
          user: userObj,
        );
      } else {
        return AuthResult(
          success: false,
          error: data['error']?.toString() ?? 'Thông tin đăng nhập không hợp lệ.',
        );
      }
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('TimeoutException')) {
        return AuthResult(
          success: false,
          error: 'Kết nối chậm. Vui lòng thử lại sau giây lát.',
        );
      }
      return AuthResult(
        success: false,
        error: 'Không có kết nối mạng. Vui lòng kiểm tra Wi-Fi/4G và thử lại.',
      );
    }
  }

  static const String _defaultGoogleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '387788814857-dkrc07feq7btlpr5974460tchbc4imqp.apps.googleusercontent.com',
  );

  static const String _defaultGoogleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '387788814857-psep0h4dd6e65j4tf3kq8b44rporr35n.apps.googleusercontent.com',
  );

  String _resolveGoogleWebClientId(PublicAuthConfig cfg) {
    if (cfg.googleWebClientId.trim().isNotEmpty) {
      return cfg.googleWebClientId.trim();
    }
    return _defaultGoogleWebClientId;
  }

  GoogleSignIn _buildGoogleSignIn(PublicAuthConfig cfg) {
    final bool isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final String? iosClientId = isIos
        ? (cfg.googleIosClientId.isNotEmpty ? cfg.googleIosClientId : _defaultGoogleIosClientId)
        : null;
    return GoogleSignIn(
      scopes: const ['email', 'profile'],
      clientId: iosClientId,
      serverClientId: _resolveGoogleWebClientId(cfg),
    );
  }

  /// Đăng nhập / Đăng ký nhanh bằng Google (Gmail OAuth)
  Future<AuthResult> signInWithGoogle() async {
    try {
      // Nếu đã có cấu hình từ server hoặc mới cài app (Render đang cold-start):
      // Thử tải nhanh 6s; nếu server chưa kịp dậy thì vẫn dùng Client ID công khai mặc định để mở hộp thoại Google ngay,
      // trong lúc người dùng chọn tài khoản thì server kịp thức dậy và xử lý POST /api/auth/google mượt mà.
      final cfg = _publicConfig.loadedFromServer
          ? _publicConfig
          : await fetchPublicAuthConfig(timeout: const Duration(seconds: 6));
      if (cfg.loadedFromServer && !cfg.googleAuthEnabled) {
        return AuthResult(
          success: false,
          error:
              'Đăng nhập Google tạm thời chưa khả dụng. Vui lòng thử lại sau hoặc dùng mật khẩu.',
        );
      }

      final webClientId = _resolveGoogleWebClientId(cfg);
      if (webClientId.isEmpty) {
        return AuthResult(
          success: false,
          error: 'Đăng nhập Google tạm thời chưa khả dụng.',
        );
      }

      final googleSignIn = _buildGoogleSignIn(cfg);

      await googleSignIn.signOut();
      final account = await googleSignIn.signIn();
      if (account == null) {
        return AuthResult(success: false, error: 'Bạn đã hủy đăng nhập bằng Google.');
      }

      final auth = await account.authentication;
      final idToken = auth.idToken;
      if (idToken == null || idToken.isEmpty) {
        return AuthResult(
          success: false,
          error: 'Không thể xác thực tài khoản Google. Vui lòng thử lại.',
        );
      }

      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/google'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'idToken': idToken,
          'portal': 'mobile',
          'mode': 'login',
        }),
      ).timeout(const Duration(seconds: 30));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true && data['token'] != null) {
        final tokenStr = data['token'].toString();
        final userObj = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: tokenStr,
        );
        IoTGatewayClient().clearAllDevices();
        await _saveSession(tokenStr, userObj);
        return AuthResult(
          success: true,
          message: data['isNewUser'] == true
              ? 'Đăng ký & đăng nhập bằng Google thành công!'
              : (data['message']?.toString() ?? 'Đăng nhập bằng Google thành công!'),
          user: userObj,
        );
      }
      return AuthResult(
        success: false,
        error: data['error']?.toString() ?? 'Xác thực Google thất bại.',
      );
    } catch (e) {
      debugPrint('[AuthService] Google login error: $e');
      return AuthResult(success: false, error: 'Không thể đăng nhập bằng Google. Vui lòng thử lại.');
    }
  }

  String _generateRandomNonce([int length = 32]) {
    const charset = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(length, (_) => charset[random.nextInt(charset.length)]).join();
  }

  /// Đăng nhập / Đăng ký bằng Apple ID (Bắt buộc trên iOS theo Apple App Store Guideline 4.8)
  Future<AuthResult> signInWithApple() async {
    try {
      final isAvailable = await SignInWithApple.isAvailable();
      if (!isAvailable) {
        return AuthResult(
          success: false,
          error: 'Thiết bị này không hỗ trợ Đăng nhập bằng Apple.',
        );
      }

      final rawNonce = _generateRandomNonce();
      final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();

      final credential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );

      final identityToken = credential.identityToken;
      if (identityToken == null || identityToken.isEmpty) {
        return AuthResult(
          success: false,
          error: 'Không thể xác thực tài khoản Apple. Vui lòng thử lại.',
        );
      }

      final fullNameParts = [
        credential.givenName?.trim() ?? '',
        credential.familyName?.trim() ?? '',
      ].where((p) => p.isNotEmpty).toList();
      final fullName = fullNameParts.join(' ');

      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/apple'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'identityToken': identityToken,
          if (credential.authorizationCode.isNotEmpty)
            'authorizationCode': credential.authorizationCode,
          'rawNonce': rawNonce,
          if (fullName.isNotEmpty) 'fullName': fullName,
          if (credential.email != null && credential.email!.isNotEmpty)
            'email': credential.email,
        }),
      ).timeout(const Duration(seconds: 30));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true && data['token'] != null) {
        final tokenStr = data['token'].toString();
        final userObj = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: tokenStr,
        );
        IoTGatewayClient().clearAllDevices();
        await _saveSession(tokenStr, userObj);
        return AuthResult(
          success: true,
          message: data['isNewUser'] == true
              ? 'Đăng ký & đăng nhập bằng Apple thành công!'
              : (data['message']?.toString() ?? 'Đăng nhập bằng Apple thành công!'),
          user: userObj,
        );
      }
      return AuthResult(
        success: false,
        error: data['error']?.toString() ?? 'Xác thực Apple thất bại.',
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return AuthResult(success: false, error: 'Bạn đã hủy đăng nhập bằng Apple.');
      }
      return AuthResult(success: false, error: 'Không thể đăng nhập bằng Apple. Vui lòng thử lại.');
    } catch (e) {
      debugPrint('[AuthService] Apple login error: $e');
      return AuthResult(success: false, error: 'Không thể đăng nhập bằng Apple. Vui lòng thử lại.');
    }
  }

  /// Yêu cầu gửi mã OTP xác thực trước khi đăng ký tài khoản mới (Gmail / Zalo)
  Future<Map<String, dynamic>> requestRegisterOtp({
    required String email,
    required String phoneNumber,
    required String channel,
  }) async {
    final cleanPhone = phoneNumber.trim().replaceAll(RegExp(r'[\s.-]'), '');
    final cleanEmail = email.trim().toLowerCase();
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/register/request-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': cleanEmail,
          'phoneNumber': cleanPhone,
          'channel': channel,
          'portal': 'mobile',
        }),
      ).timeout(const Duration(seconds: 20));
      if (res.body.isEmpty) {
        return {'success': false, 'error': 'Không nhận được phản hồi. Vui lòng thử lại.'};
      }
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      debugPrint('[AuthService] requestRegisterOtp error: $e');
      return {'success': false, 'error': 'Không thể gửi mã OTP. Vui lòng thử lại.'};
    }
  }

  /// Đăng ký tài khoản mới từ Mobile App (CUSTOMER — bắt buộc OTP Gmail/Zalo)
  Future<AuthResult> register({
    required String fullName,
    required String phoneNumber,
    required String email,
    required String password,
    required String otpCode,
    String? otpChallengeId,
    String? otpChannel,
    String address = '',
    String province = 'Hà Nội',
  }) async {
    final cleanPhone = phoneNumber.trim().replaceAll(RegExp(r'[\s.-]'), '');
    final cleanEmail = email.trim().toLowerCase();
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'fullName': fullName.trim(),
          'phoneNumber': cleanPhone,
          'email': cleanEmail,
          'password': password,
          'address': address.trim(),
          'province': province,
          'portal': 'mobile',
          'otpCode': otpCode.trim(),
          if (otpChallengeId != null && otpChallengeId.isNotEmpty)
            'otpChallengeId': otpChallengeId,
          if (otpChannel != null && otpChannel.isNotEmpty)
            'otpChannel': otpChannel,
        }),
      ).timeout(const Duration(seconds: 30));

      if (res.body.isEmpty) {
        return AuthResult(success: false, error: 'Không nhận được phản hồi. Vui lòng thử lại.');
      }

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true && data['token'] != null) {
        final tokenStr = data['token'].toString();
        final userObj = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: tokenStr,
        );
        await _saveSession(tokenStr, userObj);
        return AuthResult(
          success: true,
          message: data['message']?.toString() ?? 'Đăng ký thành công!',
          user: userObj,
        );
      } else {
        return AuthResult(
          success: false,
          error: data['error']?.toString() ?? 'Không thể đăng ký tài khoản.',
        );
      }
    } catch (e) {
      debugPrint('[AuthService] register error: $e');
      if (e.toString().contains('TimeoutException')) {
        return AuthResult(
          success: false,
          error: 'Kết nối chậm. Vui lòng thử lại sau giây lát.',
        );
      }
      return AuthResult(
        success: false,
        error: 'Không có kết nối mạng. Vui lòng thử lại.',
      );
    }
  }

  /// Lấy định danh đã đăng nhập thành công gần nhất
  Future<String?> getLastIdentifier() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('austec_last_identifier');
    } catch (_) {
      return null;
    }
  }

  // ==========================================
  // STEP-UP OTP (2 KÊNH: GMAIL MẶC ĐỊNH + ZALO TÙY CHỌN)
  // ==========================================
  Future<Map<String, dynamic>?> getVerifyChannels() async {
    try {
      final res = await http.get(
        Uri.parse('$_baseUrl/api/auth/verify/channels'),
        headers: {'Authorization': 'Bearer ${_token ?? ""}'},
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['channels'] is Map) {
          return Map<String, dynamic>.from(data['channels'] as Map);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> requestStepUpOtp({
    required String purpose,
    required String channel,
    String? targetOverride,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/verify/request'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
        },
        body: jsonEncode({
          'purpose': purpose,
          'channel': channel,
          if (targetOverride != null && targetOverride.isNotEmpty) 'targetOverride': targetOverride,
        }),
      ).timeout(const Duration(seconds: 20));
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      return {'success': false, 'error': 'Lỗi kết nối gửi mã OTP: $e'};
    }
  }

  Future<Map<String, dynamic>> confirmStepUpOtp({
    required String purpose,
    required String code,
    String? challengeId,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/verify/confirm'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
        },
        body: jsonEncode({
          'purpose': purpose,
          'code': code.trim(),
          if (challengeId != null) 'challengeId': challengeId,
        }),
      ).timeout(const Duration(seconds: 15));
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      return {'success': false, 'error': 'Lỗi xác minh mã OTP: $e'};
    }
  }

  // ==========================================
  // FORGOT PASSWORD (CHỨC NĂNG #3)
  // ==========================================
  Future<Map<String, dynamic>> forgotPasswordOptions(String identifier) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/forgot-password/options'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'identifier': identifier.trim()}),
      ).timeout(const Duration(seconds: 15));
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      debugPrint('[AuthService] forgotPasswordOptions error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> requestForgotPasswordOtp({
    required String identifier,
    required String channel,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/forgot-password/request'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'identifier': identifier.trim(),
          'channel': channel,
        }),
      ).timeout(const Duration(seconds: 20));
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      return {'success': false, 'error': 'Lỗi gửi mã OTP khôi phục: $e'};
    }
  }

  Future<Map<String, dynamic>> confirmForgotPassword({
    required String identifier,
    required String code,
    required String newPassword,
    required String confirmPassword,
    String? challengeId,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/forgot-password/confirm'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'identifier': identifier.trim(),
          'code': code.trim(),
          'newPassword': newPassword,
          'confirmPassword': confirmPassword,
          if (challengeId != null) 'challengeId': challengeId,
        }),
      ).timeout(const Duration(seconds: 15));
      return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (e) {
      return {'success': false, 'error': 'Lỗi đặt lại mật khẩu: $e'};
    }
  }

  // ==========================================
  // ACCOUNT SECURITY (#2, #4, #5)
  // ==========================================
  Future<Map<String, dynamic>> changePassword({
    String? currentPassword,
    required String newPassword,
    required String confirmPassword,
    required String stepUpToken,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/change-password'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
          'X-StepUp-Token': stepUpToken,
        },
        body: jsonEncode({
          if (currentPassword != null && currentPassword.isNotEmpty)
            'currentPassword': currentPassword,
          'newPassword': newPassword,
          'confirmPassword': confirmPassword,
        }),
      ).timeout(const Duration(seconds: 15));

      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      if (res.statusCode == 200 && data['success'] == true) {
        if (_currentUser != null) {
          _currentUser = _currentUser!.copyWith(hasPassword: true);
          await _saveSession(_token!, _currentUser!);
        }
        return {'success': true, 'message': data['message'] ?? 'Đổi mật khẩu thành công!'};
      }
      return {'success': false, 'error': data['error'] ?? 'Đổi mật khẩu thất bại!'};
    } catch (e) {
      debugPrint('[AuthService] changePassword error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> updateProfile({
    String? fullName,
    String? address,
    String? province,
    String? avatarUrl,
  }) async {
    try {
      final res = await http.put(
        Uri.parse('$_baseUrl/api/auth/profile'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
        },
        body: jsonEncode({
          if (fullName != null) 'fullName': fullName,
          if (address != null) 'address': address,
          if (province != null) 'province': province,
          if (avatarUrl != null) 'avatarUrl': avatarUrl,
        }),
      ).timeout(const Duration(seconds: 10));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        if (_currentUser != null) {
          _currentUser = _currentUser!.copyWith(
            fullName: fullName,
            address: address,
            province: province,
            avatarUrl: avatarUrl,
          );
          await _saveSession(_token!, _currentUser!);
        }
        return {'success': true, 'message': data['message'] ?? 'Cập nhật thành công!', 'user': _currentUser};
      } else {
        return {'success': false, 'error': data['error'] ?? 'Cập nhật thất bại!'};
      }
    } catch (e) {
      debugPrint('[AuthService] updateProfile error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> updateContact({
    String? email,
    String? phoneNumber,
    required String stepUpToken,
  }) async {
    try {
      final res = await http.put(
        Uri.parse('$_baseUrl/api/auth/contact'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
          'X-StepUp-Token': stepUpToken,
        },
        body: jsonEncode({
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (phoneNumber != null && phoneNumber.trim().isNotEmpty) 'phoneNumber': phoneNumber.trim(),
        }),
      ).timeout(const Duration(seconds: 15));

      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      if (res.statusCode == 200 && data['success'] == true && data['user'] is Map) {
        final updated = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: _token,
        );
        await _saveSession(_token!, updated);
        return {'success': true, 'message': data['message'] ?? 'Cập nhật thành công!', 'user': updated};
      }
      return {'success': false, 'error': data['error'] ?? 'Không thể cập nhật liên hệ.'};
    } catch (e) {
      debugPrint('[AuthService] updateContact error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> linkGoogleAccount() async {
    try {
      final cfg = _publicConfig.loadedFromServer
          ? _publicConfig
          : await fetchPublicAuthConfig(timeout: const Duration(seconds: 6));
      if (cfg.loadedFromServer && !cfg.googleAuthEnabled) {
        return {
          'success': false,
          'error': 'Liên kết Google tạm thời chưa khả dụng.',
        };
      }
      final googleSignIn = _buildGoogleSignIn(cfg);
      await googleSignIn.signOut();
      final account = await googleSignIn.signIn();
      if (account == null) {
        return {'success': false, 'error': 'Đã hủy liên kết tài khoản Google.'};
      }
      final auth = await account.authentication;
      if (auth.idToken == null || auth.idToken!.isEmpty) {
        return {'success': false, 'error': 'Không thể xác thực tài khoản Google.'};
      }

      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/google/link'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
        },
        body: jsonEncode({'idToken': auth.idToken}),
      ).timeout(const Duration(seconds: 20));

      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      if (res.statusCode == 200 && data['success'] == true && data['user'] is Map) {
        final updated = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: _token,
        );
        await _saveSession(_token!, updated);
        return {'success': true, 'message': data['message'] ?? 'Đã liên kết Google thành công!'};
      }
      return {'success': false, 'error': data['error'] ?? 'Liên kết Google thất bại.'};
    } catch (e) {
      return {'success': false, 'error': 'Lỗi liên kết Google: $e'};
    }
  }

  Future<Map<String, dynamic>> unlinkGoogleAccount({required String stepUpToken}) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/google/unlink'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
          'X-StepUp-Token': stepUpToken,
        },
        body: jsonEncode({}),
      ).timeout(const Duration(seconds: 15));

      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      if (res.statusCode == 200 && data['success'] == true && data['user'] is Map) {
        final updated = UserModel.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
          token: _token,
        );
        await _saveSession(_token!, updated);
        return {'success': true, 'message': data['message'] ?? 'Đã hủy liên kết Google!'};
      }
      return {'success': false, 'error': data['error'] ?? 'Không thể hủy liên kết Google.'};
    } catch (e) {
      debugPrint('[AuthService] unlinkGoogle error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<String?> uploadAvatar(List<int> fileBytes, String filename) async {
    try {
      final res = await ApiClient().uploadMultipart(
        '/api/upload/image',
        fileBytes: fileBytes,
        filename: filename,
        fields: {'folder': 'avatars'},
      );
      if (res.success && res.data is Map && res.data['url'] != null) {
        final newAvatarUrl = res.data['url'].toString();
        await updateProfile(avatarUrl: newAvatarUrl);
        return newAvatarUrl;
      }
    } catch (e) {
      debugPrint('[AuthService] Lỗi upload avatar: $e');
    }
    return null;
  }

  /// Lấy danh sách thiết bị đang sở hữu sẽ bị gỡ tự động khi xóa tài khoản
  Future<Map<String, dynamic>> getAccountDeletionPreview() async {
    try {
      final res = await http
          .get(
            Uri.parse('$_baseUrl/api/auth/account/deletion-preview'),
            headers: {'Authorization': 'Bearer ${_token ?? ""}'},
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final data = jsonDecode(res.body);
        if (data['success'] == true) {
          return Map<String, dynamic>.from(data as Map);
        }
      }
    } catch (e) {
      debugPrint('[AuthService] getAccountDeletionPreview error: $e');
    }
    return {
      'success': false,
      'ownedDevices': <dynamic>[],
      'hasPassword': currentUser?.hasPassword != false,
      'authProvider': 'local',
    };
  }

  /// Xác thực bằng mật khẩu hiện tại để nhận Step-Up Token xóa tài khoản
  Future<Map<String, dynamic>> confirmPasswordStepUpForDelete(String password) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/api/auth/step-up/password'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${_token ?? ""}',
            },
            body: jsonEncode({
              'password': password,
              'purpose': 'DELETE_ACCOUNT',
            }),
          )
          .timeout(const Duration(seconds: 15));
      final data = res.body.isNotEmpty ? jsonDecode(res.body) : {};
      if (res.statusCode == 200 && data['success'] == true && data['stepUpToken'] != null) {
        return {
          'success': true,
          'stepUpToken': data['stepUpToken'].toString(),
        };
      }
      return {
        'success': false,
        'error': data['error']?.toString() ?? 'Mật khẩu không chính xác.',
      };
    } catch (e) {
      debugPrint('[AuthService] confirmPasswordStepUpForDelete error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  /// Xóa tài khoản vĩnh viễn (hỗ trợ Step-up bằng Mật khẩu hoặc OTP Gmail / Zalo)
  Future<Map<String, dynamic>> deleteAccount({
    required String stepUpToken,
    String? reason,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/auth/delete-account'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${_token ?? ""}',
          'X-StepUp-Token': stepUpToken,
        },
        body: jsonEncode({
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        }),
      ).timeout(const Duration(seconds: 20));

      if (res.body.isEmpty) {
        return {'success': false, 'error': 'Không nhận được phản hồi. Vui lòng thử lại.'};
      }

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        await logout();
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('austec_last_identifier');
        } catch (_) {}
        return {
          'success': true,
          'message': data['message'] ?? 'Tài khoản đã được xóa vĩnh viễn.',
        };
      } else {
        return {
          'success': false,
          'error': data['error'] ?? 'Không thể xóa tài khoản. Vui lòng thử lại.',
        };
      }
    } catch (e) {
      debugPrint('[AuthService] deleteAccount error: $e');
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  /// Đăng xuất tài khoản & thu hồi JWT trên máy chủ
  Future<void> logout() async {
    final activeToken = _token;
    _currentUser = null;
    _token = null;
    IoTGatewayClient().stopRealtimeStatusSync();

    if (activeToken != null && activeToken.isNotEmpty) {
      unawaited(
        http
            .post(
              Uri.parse('$_baseUrl/api/auth/logout'),
              headers: {'Authorization': 'Bearer $activeToken'},
            )
            .timeout(const Duration(seconds: 5))
            .catchError((_) => http.Response('', 599)),
      );
    }

    try {
      if (!kIsWeb) {
        await _secureStorage.delete(key: _tokenKey);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
      await prefs.remove(_userKey);
      final keys = prefs.getKeys().where((k) => k.startsWith('austec_cached_user_devices')).toList();
      for (final k in keys) {
        await prefs.remove(k);
      }
      await prefs.remove('austec_cached_user_devices');
    } catch (e) {
      debugPrint('[AuthService] Lưu ý khi xóa session: $e');
    }
    IoTGatewayClient().clearAllDevices();
  }

  Future<void> _saveSession(String token, UserModel user) async {
    _token = token;
    _currentUser = user;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!kIsWeb) {
        await _secureStorage.write(key: _tokenKey, value: token);
        await prefs.remove(_tokenKey);
      } else {
        await prefs.setString(_tokenKey, token);
      }
      await prefs.setString(_userKey, jsonEncode(user.toJson()));
      await prefs.setString(
        'austec_last_identifier',
        user.email.isNotEmpty ? user.email : user.phoneNumber,
      );
    } catch (e) {
      debugPrint('[AuthService] Lưu ý khi lưu session: $e');
    }
  }
}
