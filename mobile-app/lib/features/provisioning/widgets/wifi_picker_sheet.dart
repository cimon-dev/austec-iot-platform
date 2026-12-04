import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';

class WifiPickerSheet extends StatefulWidget {
  final List<String> availableNetworks;
  final String currentWifiSsid;
  final String selectedSsid;
  final bool isScanning;
  final Future<void> Function() onRefresh;
  final Function(String ssid) onSelectNetwork;
  final VoidCallback? onScanQr;

  const WifiPickerSheet({
    super.key,
    required this.availableNetworks,
    required this.currentWifiSsid,
    required this.selectedSsid,
    required this.isScanning,
    required this.onRefresh,
    required this.onSelectNetwork,
    this.onScanQr,
  });

  @override
  State<WifiPickerSheet> createState() => _WifiPickerSheetState();
}

class _WifiPickerSheetState extends State<WifiPickerSheet> {
  String _searchFilter = "";
  late bool _scanning;
  final TextEditingController _manualController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _scanning = widget.isScanning;
  }

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  void _showManualInputDialog() {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final fillCol = isDark ? AppTheme.surfaceDark : AppTheme.lightSurfaceRaised;
    _manualController.text = _searchFilter.trim();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppTheme.cyanAccent, width: 1.5),
        ),
        title: Row(
          children: [
            const Icon(Icons.wifi, color: AppTheme.cyanAccent, size: 22),
            const SizedBox(width: 8),
            Text(AppTheme.tr("Nhập Tên Mạng Wi-Fi", "Enter Wi-Fi Network Name"), style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppTheme.tr(
                "Nhập chính xác tên SSID của mạng Wi-Fi 2.4GHz gia đình bạn:",
                "Enter the exact SSID of your 2.4GHz home Wi-Fi network:",
              ),
              style: TextStyle(color: subCol, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _manualController,
              autofocus: true,
              style: TextStyle(color: textCol, fontSize: 14),
              decoration: InputDecoration(
                labelText: AppTheme.tr("Tên Wi-Fi (SSID)", "Wi-Fi Name (SSID)"),
                hintText: AppTheme.tr("ví dụ: MyHome_2.4G", "e.g., MyHome_2.4G"),
                hintStyle: const TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: fillCol,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppTheme.t("cancel"), style: const TextStyle(color: AppTheme.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.brandBlue,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              final text = _manualController.text.trim();
              if (text.isNotEmpty) {
                Navigator.pop(ctx);
                widget.onSelectNetwork(text);
                Navigator.of(context).pop();
              }
            },
            child: Text(AppTheme.tr("Xác Nhận", "Confirm"), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subCol = isDark ? Colors.white70 : AppTheme.lightTextSecondary;
    final fillCol = isDark ? AppTheme.surfaceDark : AppTheme.lightSurfaceRaised;

    final cleanFilter = _searchFilter.trim();
    final filtered = widget.availableNetworks
        .where((n) => n.toLowerCase().contains(cleanFilter.toLowerCase()))
        .toList();

    final bool hasExactMatch = cleanFilter.isNotEmpty &&
        widget.availableNetworks.any((n) => n.toLowerCase() == cleanFilter.toLowerCase());

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: const Border(top: BorderSide(color: AppTheme.cyanAccent, width: 1.5)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.wifi_find_rounded, color: AppTheme.cyanAccent, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    "${AppTheme.tr("Chọn Mạng Wi-Fi 2.4GHz", "Select 2.4GHz Wi-Fi")} (${widget.availableNetworks.length})",
                    style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Row(
                children: [
                  if (widget.onScanQr != null) ...[
                    InkWell(
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onScanQr!();
                      },
                      child: Row(
                        children: [
                          const Icon(Icons.qr_code_scanner_rounded, size: 16, color: AppTheme.cyanAccent),
                          const SizedBox(width: 4),
                          Text(
                            AppTheme.tr("Quét QR", "Scan QR"),
                            style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  InkWell(
                    onTap: () async {
                      setState(() => _scanning = true);
                      await widget.onRefresh();
                      if (mounted) setState(() => _scanning = false);
                    },
                    child: Row(
                      children: [
                        const Icon(Icons.refresh_rounded, size: 16, color: AppTheme.cyanAccent),
                        const SizedBox(width: 4),
                        Text(
                          _scanning
                              ? AppTheme.tr("Đang quét...", "Scanning...")
                              : AppTheme.tr("Quét lại", "Rescan"),
                          style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            onChanged: (val) => setState(() => _searchFilter = val),
            style: TextStyle(color: textCol, fontSize: 13),
            decoration: InputDecoration(
              hintText: AppTheme.tr("Tìm kiếm hoặc nhập tên Wi-Fi...", "Search or type Wi-Fi name..."),
              hintStyle: const TextStyle(color: AppTheme.textMuted),
              prefixIcon: const Icon(Icons.search, color: AppTheme.cyanAccent, size: 18),
              suffixIcon: cleanFilter.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, color: AppTheme.textMuted, size: 18),
                      onPressed: () => setState(() => _searchFilter = ""),
                    )
                  : null,
              filled: true,
              fillColor: fillCol,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 10),

          // Tùy chọn nhập thủ công nhanh nếu gõ từ khóa chưa có trong danh sách
          if (cleanFilter.isNotEmpty && !hasExactMatch)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: AppTheme.cyanAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.4)),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.add_circle_outline, color: AppTheme.cyanAccent, size: 20),
                title: Text(
                  "${AppTheme.tr("Sử dụng tên", "Use SSID")}: \"$cleanFilter\"",
                  style: TextStyle(color: textCol, fontWeight: FontWeight.bold, fontSize: 13),
                ),
                subtitle: Text(AppTheme.tr("Chọn tên mạng này cho bo mạch", "Use this network name for pairing"), style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 11)),
                trailing: const Icon(Icons.check_rounded, color: AppTheme.cyanAccent, size: 20),
                onTap: () {
                  widget.onSelectNetwork(cleanFilter);
                  Navigator.of(context).pop();
                },
              ),
            ),

          Expanded(
            child: filtered.isEmpty && cleanFilter.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.wifi_off_rounded, size: 40, color: AppTheme.textMuted),
                        const SizedBox(height: 12),
                        Text(
                          AppTheme.tr("Chưa phát hiện mạng Wi-Fi tự động nào.", "No Wi-Fi networks detected automatically."),
                          style: TextStyle(color: subCol, fontSize: 13),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          AppTheme.tr(
                            "Bạn có thể nhập trực tiếp tên Wi-Fi ở ô phía trên hoặc ấn nút bên dưới.",
                            "You can type the Wi-Fi name above or tap the button below.",
                          ),
                          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandBlue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _showManualInputDialog,
                          icon: const Icon(Icons.edit, size: 16),
                          label: Text(AppTheme.tr("Nhập Tên Wi-Fi Thủ Công", "Enter Wi-Fi Manually"), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => Divider(color: isDark ? Colors.white.withValues(alpha: 0.06) : AppTheme.lightBorder, height: 1),
                    itemBuilder: (context, idx) {
                      final net = filtered[idx];
                      final isCurrent = net == widget.currentWifiSsid;
                      final isSelected = net == widget.selectedSsid;

                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        leading: Icon(
                          Icons.wifi_rounded,
                          color: isCurrent
                              ? AppTheme.emeraldSuccess
                              : (isSelected ? AppTheme.cyanAccent : subCol),
                          size: 20,
                        ),
                        title: Text(
                          net,
                          style: TextStyle(
                            color: isCurrent || isSelected ? textCol : subCol,
                            fontWeight: isCurrent || isSelected ? FontWeight.bold : FontWeight.normal,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: isCurrent
                            ? Text(
                                AppTheme.tr("Mạng đang kết nối trên điện thoại • 2.4 GHz", "Phone's current Wi-Fi • 2.4 GHz"),
                                style: const TextStyle(color: AppTheme.emeraldSuccess, fontSize: 10),
                              )
                            : null,
                        trailing: isSelected
                            ? const Icon(Icons.check_circle_rounded, color: AppTheme.cyanAccent, size: 18)
                            : Icon(Icons.chevron_right_rounded, color: isDark ? Colors.white38 : Colors.black38, size: 16),
                        onTap: () {
                          widget.onSelectNetwork(net);
                          Navigator.of(context).pop();
                        },
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.cyanAccent.withValues(alpha: 0.5)),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _showManualInputDialog,
              icon: const Icon(Icons.edit_note_rounded, color: AppTheme.cyanAccent, size: 18),
              label: Text(AppTheme.tr("Nhập tên Wi-Fi khác thủ công", "Enter another Wi-Fi manually"), style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}
