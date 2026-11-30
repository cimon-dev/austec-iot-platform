import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/ble_provisioning_service.dart';

class PairingProgressDialog extends StatelessWidget {
  final bool isProvisioning;
  final double provisioningProgress;
  final String provisioningStep;
  final PairingResult? pairingResult;
  final String wifiSsid;
  final VoidCallback onCancel;
  final VoidCallback? onDone;
  final Function(String hardwareId)? onControlDevice;
  final Function(String hardwareId)? onControlDoor;

  const PairingProgressDialog({
    super.key,
    required this.isProvisioning,
    required this.provisioningProgress,
    required this.provisioningStep,
    required this.pairingResult,
    required this.wifiSsid,
    required this.onCancel,
    this.onDone,
    this.onControlDevice,
    this.onControlDoor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final innerBoxBg = isDark ? Colors.black.withValues(alpha: 0.45) : AppTheme.lightSurfaceRaised;
    final innerBoxBorder = isDark ? Colors.white.withValues(alpha: 0.08) : AppTheme.lightBorder;
    final isCompleted = pairingResult != null && pairingResult!.success;
    final isError = pairingResult != null && !pairingResult!.success;
    final pctInt = (provisioningProgress * 100).toInt();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? const [Color(0xFF0F172A), Color(0xFF1E293B)]
                : const [Colors.white, Color(0xFFF8FAFC)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isError
                ? AppTheme.roseDanger
                : isCompleted
                    ? AppTheme.emeraldSuccess
                    : AppTheme.cyanAccent,
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: (isError
                      ? AppTheme.roseDanger
                      : isCompleted
                          ? AppTheme.emeraldSuccess
                          : AppTheme.cyanAccent)
                  .withValues(alpha: isDark ? 0.25 : 0.14),
              blurRadius: 30,
              spreadRadius: 4,
            ),
          ],
        ),
        child: isCompleted
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (pairingResult!.isOnlineWifi ? AppTheme.emeraldSuccess : AppTheme.amberWarning).withValues(alpha: 0.15),
                      border: Border.all(color: pairingResult!.isOnlineWifi ? AppTheme.emeraldSuccess : AppTheme.amberWarning, width: 2.5),
                    ),
                    child: Center(
                      child: Icon(
                        pairingResult!.isOnlineWifi ? Icons.verified_rounded : Icons.bluetooth_connected,
                        color: pairingResult!.isOnlineWifi ? AppTheme.emeraldSuccess : AppTheme.amberWarning,
                        size: 40,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    "KÍCH HOẠT THÀNH CÔNG!",
                    style: TextStyle(
                      color: AppTheme.emeraldSuccess,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    pairingResult!.isOnlineWifi
                        ? "Bo mạch đã kết nối Wi-Fi [$wifiSsid], đồng bộ MQTT trực tuyến và kích hoạt bảo hành."
                        : "Đã nạp thông số Wi-Fi sang bo mạch & kích hoạt bảo hành thành công (Sẵn sàng điều khiển qua BLE).",
                    style: TextStyle(color: subCol, fontSize: 11),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: innerBoxBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: innerBoxBorder),
                    ),
                    child: Column(
                      children: [
                        _buildInfoRow("Tên thiết bị:", pairingResult!.modelName, textColor: textCol, isBold: true),
                        const SizedBox(height: 8),
                        _buildInfoRow("Mã phần cứng (ID):", pairingResult!.hardwareId, textColor: AppTheme.cyanAccent, isMonospace: true),
                        const SizedBox(height: 8),
                        _buildInfoRow(
                          "Trạng thái:",
                          pairingResult!.isOnlineWifi
                              ? "🟢 ON (Wi-Fi Trực tuyến)"
                              : "🔵 BLE (Sẵn sàng / Chờ mạng)",
                          textColor: pairingResult!.isOnlineWifi
                              ? AppTheme.emeraldSuccess
                              : AppTheme.cyanAccent,
                          isBold: true,
                        ),
                        const SizedBox(height: 8),
                        _buildInfoRow("Chủ sở hữu:", pairingResult!.ownerName, textColor: textCol, isBold: true),
                        const SizedBox(height: 8),
                        _buildInfoRow("Hạn dịch vụ / BH:", "${pairingResult!.warrantyUntil} (24 tháng)", textColor: AppTheme.amberWarning, isBold: true),
                        const SizedBox(height: 8),
                        _buildInfoRow("Mã E-Warranty:", pairingResult!.warrantyCode, textColor: AppTheme.purpleAccent, isMonospace: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: AppTheme.cyanAccent.withValues(alpha: 0.6)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onDone?.call();
                          },
                          child: const Text("Quay lại", style: TextStyle(color: AppTheme.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.emeraldSuccess,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            final handler = onControlDevice ?? onControlDoor;
                            handler?.call(pairingResult!.hardwareId);
                          },
                          child: const Text(
                            "Điều khiển thiết bị",
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              )
            : isError
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.roseDanger.withValues(alpha: 0.15),
                          border: Border.all(color: AppTheme.roseDanger, width: 2.5),
                        ),
                        child: const Center(
                          child: Icon(Icons.error_outline_rounded, color: AppTheme.roseDanger, size: 40),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        "GHÉP NỐI THẤT BẠI!",
                        style: TextStyle(
                          color: AppTheme.roseDanger,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: innerBoxBg,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.roseDanger.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          pairingResult?.errorMessage.isNotEmpty == true
                              ? pairingResult!.errorMessage
                              : provisioningStep,
                          style: TextStyle(color: textCol, fontSize: 12, height: 1.4),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.roseDanger,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onCancel();
                          },
                          child: const Text("Đóng & Thử Lại", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const SizedBox(width: 24),
                          const Row(
                            children: [
                              Icon(Icons.wifi_tethering_rounded, color: AppTheme.cyanAccent, size: 18),
                              SizedBox(width: 8),
                              Text(
                                "TIẾN TRÌNH GHÉP NỐI THỰC TẾ",
                                style: TextStyle(
                                  color: AppTheme.cyanAccent,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded, color: subCol, size: 20),
                            onPressed: onCancel,
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: 140,
                        height: 140,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 140,
                              height: 140,
                              child: CircularProgressIndicator(
                                value: provisioningProgress,
                                strokeWidth: 8,
                                backgroundColor: isDark ? Colors.white10 : Colors.black12,
                                valueColor: const AlwaysStoppedAnimation(AppTheme.cyanAccent),
                              ),
                            ),
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  "$pctInt%",
                                  style: TextStyle(color: textCol, fontSize: 24, fontWeight: FontWeight.bold),
                                ),
                                const Text("Hoàn thành", style: TextStyle(color: AppTheme.textMuted, fontSize: 10)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        provisioningStep,
                        style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 12, fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: onCancel,
                        child: const Text("Hủy tiến trình", style: TextStyle(color: AppTheme.roseDanger, fontSize: 11)),
                      ),
                    ],
                  ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {Color? textColor, bool isBold = false, bool isMonospace = false}) {
    final isDark = AppTheme.isDarkMode;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 11)),
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              color: textColor ?? AppTheme.dynamicTextPrimary,
              fontSize: 11,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              fontFamily: isMonospace ? 'monospace' : null,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
