import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/api_config.dart';

/// Fire-and-forget BLE packet telemetry logger.
/// When the phone has internet access (Wi-Fi/4G) even though the MCU is offline,
/// every BLE RX write and TX notification is streamed to Backend so `/protocol`
/// can display real-time Phone <-> MCU BLE communication.
class BleDebugLogger {
  BleDebugLogger._();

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
    if (kIsWeb) return;
    final cleanPayload = payload.trim();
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

    // Non-blocking: never delay BLE control if phone is offline
    unawaited(
      http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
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

