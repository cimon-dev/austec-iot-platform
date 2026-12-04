import 'dart:async';
import 'package:flutter/material.dart';
import 'package:austec_iot_mobile/core/constants/api_config.dart';
import 'package:austec_iot_mobile/core/constants/app_theme.dart';
import 'package:austec_iot_mobile/core/services/auth_service.dart';
import 'package:austec_iot_mobile/core/services/iot_gateway_client.dart';
import 'package:austec_iot_mobile/core/utils/app_toast.dart';
import 'package:austec_iot_mobile/features/devices/devices.dart';
import 'package:austec_iot_mobile/features/auth/auth.dart';
import 'package:austec_iot_mobile/features/splash/splash.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AustecIoTApp());
}

class AustecIoTApp extends StatefulWidget {
  const AustecIoTApp({super.key});

  @override
  State<AustecIoTApp> createState() => _AustecIoTAppState();
}

class _AustecIoTAppState extends State<AustecIoTApp> {
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final startTime = DateTime.now();
    try {
      await Future.wait([
        AppTheme.loadPreferences(),
        ApiConfig.loadCustomHost(),
        AuthService().init(),
        IoTGatewayClient().loadDevicesFromLocalCache(),
      ]);
      unawaited(ApiConfig.fetchRuntimeConfig());
      // Mỗi lần mở lại app khi đã đăng nhập -> nạp mới hồ sơ & toàn bộ danh sách thiết bị (bắt luôn thiết bị vừa được chia sẻ)
      if (AuthService().isLoggedIn) {
        unawaited(IoTGatewayClient().reloadAllDevicesForCurrentUser(forceProbe: true));
      }
    } catch (_) {}

    final elapsed = DateTime.now().difference(startTime);
    final remainingDelay = const Duration(milliseconds: 1000) - elapsed;
    if (remainingDelay > Duration.zero) {
      await Future.delayed(remainingDelay);
    }

    if (mounted) {
      setState(() => _initialized = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([AppTheme.themeNotifier, AppTheme.langNotifier]),
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: AppToast.navigatorKey,
          scaffoldMessengerKey: AppToast.messengerKey,
          title: 'Austec Green Technology',
          locale: Locale(AppTheme.currentLang),
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildLightTheme(),
          darkTheme: AppTheme.buildDarkTheme(),
          themeMode: AppTheme.themeNotifier.value,
          home: AnimatedSwitcher(
            duration: AppMotion.normal,
            switchInCurve: AppMotion.curve,
            switchOutCurve: AppMotion.curve,
            child: !_initialized
                ? const AustecSplashScreen(key: ValueKey('splash'))
                : (AuthService().isLoggedIn
                    ? const OrbitalHubScreen(key: ValueKey('hub'))
                    : const LoginScreen(key: ValueKey('login'))),
          ),
        );
      },
    );
  }
}
