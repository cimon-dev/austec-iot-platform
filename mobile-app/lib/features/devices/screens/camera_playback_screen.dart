import 'package:flutter/material.dart';
import '../../../core/models/device_model.dart';
import 'camera_history_screen.dart';

/// Tương thích ngược: chuyển trực tiếp sang màn Lịch Sử Camera 2 Tab (mặc định Tab 0 — Xem theo thời gian xoay ngang)
class CameraPlaybackScreen extends StatelessWidget {
  final DeviceItem device;

  const CameraPlaybackScreen({super.key, required this.device});

  @override
  Widget build(BuildContext context) {
    return CameraHistoryScreen(device: device, initialTabIndex: 0);
  }
}
