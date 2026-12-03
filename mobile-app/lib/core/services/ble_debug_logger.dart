import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/api_config.dart';
import 'auth_service.dart';

/// Fire-and-forget BLE packet telemetry logger (chỉ hoạt động ở chế độ Debug/Dev, tự ẩn mật khẩu Wi-Fi).
class BleDebugLogger {
  BleDebugLogger._();

  static String _redactPayload(String raw) {
    if (raw.isEmpty) return raw;
    final lower = raw.toLowerCase();
    // Ẩn mật khẩu Wi-Fi trong chuỗi onboard/{ssid}/{pass}/{user}/{broker}/{port}
    if (lower.startsWith('onboard/')) {
      final parts = raw.split('/');
      if (parts.length >= 3) {
        parts[2] = '***';
        return parts.join('/');
      }
    }
    // Ẩn mật khẩu Wi-Fi trong chuỗi PAIR:ssid,pass,user,broker,port hoặc ssid,pass,...
    if (lower.startsWith('pair:')) {
      final body = raw.substring(5);
      final parts = body.split(',');
      if (parts.length >= 2) {
        parts[1] = '***';
        return 'PAIR:${parts.join(',')}';
      }
    }
    if (raw.contains(',') && raw.split(',').length >= 3 && !raw.startsWith('{')) {
      final parts = raw.split(',');
      parts[1] = '***';
      return parts.join(',');
    }
    return raw.replaceAllMapped(
      RegExp(r'("?(?:password|pass|pwd)"?\s*:\s*)"[^"]*"', caseSensitive: false),
      (m) => '${m.group(1)}"***"',
    );
  }

  static void log({
    required String direction, // OUTGOING | INCOMING | INFO
    required String hardwareId,
    String? deviceName,
    String phase = 'CONTROL', // CONTROL | ONBOARD | RAW
    String? charUuid,
    required String payload,
    String status = 'OK', // OK | ERROR | INFO
    int? latencyMs,
  }) {
    // Tuyệt đối không gửi BLE telemetry ra ngoài trong bản Production Release
    if (kIsWeb || kReleaseMode) return;
    final token = AuthService().token ?? '';
    if (token.isEmpty) return;

    final cleanPayload = _redactPayload(payload.trim());
    if (cleanPayload.isEmpty && status != 'ERROR') return;

    final ts = DateTime.now().millisecondsSinceEpoch;
    final uri = Uri.parse('${ApiConfig.baseUrl}/api/protocols/ble-logs');

    final body = jsonEncode({
      'direction': direction,
      'hardwareId': hardwareId,
      if (deviceName != null && deviceName.isNotEmpty) 'deviceName': deviceName,
      'phase': phase,
      if (charUuid != null && charUuid.isNotEmpty) 'charUuid': charUuid,
      'payload': cleanPayload,
      'status': status,
      if (latencyMs != null) 'latencyMs': latencyMs,
      'appPlatform': defaultTargetPlatform.name.toLowerCase(),
      'timestampMs': ts,
    });

    unawaited(
      http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: body,
          )
          .timeout(const Duration(milliseconds: 2500))
          .catchError((_) => http.Response('', 599)),
    );
  }

  static void logOutgoing({
    required String hardwareId,
    String? deviceName,
    String phase = 'CONTROL',
    String? charUuid,
    required String payload,
    int? latencyMs,
  }) =>
      log(
        direction: 'OUTGOING',
        hardwareId: hardwareId,
        deviceName: deviceName,
        phase: phase,
        charUuid: charUuid,
        payload: payload,
        status: 'OK',
        latencyMs: latencyMs,
      );

  static void logIncoming({
    required String hardwareId,
    String? deviceName,
    String phase = 'CONTROL',
    String? charUuid,
    required String payload,
  }) =>
      log(
        direction: 'INCOMING',
        hardwareId: hardwareId,
        deviceName: deviceName,
        phase: phase,
        charUuid: charUuid,
        payload: payload,
        status: 'OK',
      );

  static void logError({
    required String hardwareId,
    String? deviceName,
    String phase = 'CONTROL',
    String? charUuid,
    required String payload,
  }) =>
      log(
        direction: 'INFO',
        hardwareId: hardwareId,
        deviceName: deviceName,
        phase: phase,
        charUuid: charUuid,
        payload: payload,
        status: 'ERROR',
      );
}
