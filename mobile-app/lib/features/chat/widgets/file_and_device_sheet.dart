import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../models/chat_attachment.dart';
import '../services/chat_service.dart';

class FileAndDeviceSheet extends StatefulWidget {
  final Function(ChatAttachment attachment) onAttachmentSelected;
  final Function(ChatDeviceItem device) onDeviceSelected;

  const FileAndDeviceSheet({
    super.key,
    required this.onAttachmentSelected,
    required this.onDeviceSelected,
  });

  @override
  State<FileAndDeviceSheet> createState() => _FileAndDeviceSheetState();
}

class _FileAndDeviceSheetState extends State<FileAndDeviceSheet> {
  final ChatService _chatService = ChatService();
  bool _isUploading = false;
  String? _uploadStatus;

  // Danh sách thiết bị thực tế thuộc tài khoản người dùng (không dùng dữ liệu mẫu)
  List<ChatDeviceItem> get _systemDevices {
    return IoTGatewayClient().devices.map((d) {
      return ChatDeviceItem(
        isOwned: true,
        hardwareId: d.hardwareId,
        deviceName: d.name,
        modelName: d.modelName,
        categoryTag: d.categoryDisplayName.toUpperCase(),
        specs: {
          'Mã thiết bị': d.hardwareId,
          'Trạng thái': d.isOnline ? 'Trực tuyến' : 'Ngoại tuyến',
          if (d.roomName.isNotEmpty) 'Vị trí': d.roomName,
          if (d.warrantyUntil.isNotEmpty) 'Bảo hành': d.warrantyUntil,
        },
        imageUrl: d.imageUrl,
      );
    }).toList();
  }

  Future<void> _pickFile() async {
    try {
      final List<PlatformFile> files = await FilePicker.pickFiles(
        type: FileType.any,
      );

      if (files.isNotEmpty) {
        final file = files.first;
        final bytes = await file.readAsBytes();
        setState(() {
          _isUploading = true;
          _uploadStatus = "Đang tải tệp lên...";
        });

        final att = await _chatService.uploadAttachment(bytes, file.name);

        setState(() => _isUploading = false);

        if (att != null && mounted) {
          widget.onAttachmentSelected(att);
          Navigator.of(context).pop();
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Tải tệp lên máy chủ thất bại, vui lòng thử lại!")),
          );
        }
      }
    } catch (e) {
      debugPrint('[FileAndDeviceSheet] _pickFile error: $e');
      setState(() => _isUploading = false);
    }
  }

  void _showDeviceSelectionModal() {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.75,
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: borderCol)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.precision_manufacturing_rounded, color: AppTheme.cyanAccent, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      AppTheme.tr("Chọn thiết bị cần tư vấn / hỗ trợ", "Select device for support"),
                      style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close, color: subCol),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _systemDevices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.devices_other_rounded, size: 42, color: subCol.withValues(alpha: 0.5)),
                          const SizedBox(height: 10),
                          Text(
                            AppTheme.tr(
                              'Bạn chưa có thiết bị nào được ghép nối',
                              'No paired devices found on your account',
                            ),
                            style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w600),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                itemCount: _systemDevices.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (c, i) {
                  final dev = _systemDevices[i];
                  return InkWell(
                    onTap: () {
                      Navigator.of(ctx).pop(); // Đóng modal thiết bị
                      Navigator.of(context).pop(); // Đóng sheet chính
                      widget.onDeviceSelected(dev);
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: dev.isOwned
                              ? AppTheme.cyanAccent.withValues(alpha: 0.5)
                              : borderCol,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: isDark ? Colors.black38 : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              dev.isOwned ? Icons.door_sliding_rounded : Icons.sensors_rounded,
                              color: dev.isOwned ? AppTheme.cyanAccent : Colors.orange,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: dev.isOwned
                                            ? AppTheme.cyanAccent.withValues(alpha: 0.2)
                                            : Colors.orange.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        dev.categoryTag,
                                        style: TextStyle(
                                          color: dev.isOwned ? AppTheme.cyanAccent : Colors.orange,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    if (dev.hardwareId != null) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        dev.hardwareId!,
                                        style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  dev.deviceName,
                                  style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (dev.specs != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    dev.specs!.entries.map((e) => "${e.key}: ${e.value}").join(" • "),
                                    style: TextStyle(color: subCol, fontSize: 10),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Icon(Icons.arrow_forward_ios_rounded, color: subCol, size: 14),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: borderCol)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            AppTheme.tr("TÙY CHỌN ĐÍNH KÈM", "ATTACHMENT OPTIONS"),
            style: TextStyle(color: subCol, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0),
          ),
          const SizedBox(height: 14),

          if (_isUploading) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
                  ),
                  const SizedBox(width: 12),
                  Text(_uploadStatus ?? AppTheme.tr("Đang tải lên...", "Uploading..."), style: TextStyle(color: textCol, fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Mục 1: Chọn File / Tệp tài liệu
          InkWell(
            onTap: _isUploading ? null : _pickFile,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.cyanAccent.withValues(alpha: 0.14),
                    ),
                    child: const Icon(Icons.insert_drive_file_rounded, color: AppTheme.cyanAccent, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppTheme.tr("Tài liệu / Tệp tin", "Documents & Files"), style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 2),
                        const Text("PDF, Word, Excel, ZIP...", style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios_rounded, color: subCol, size: 14),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Mục 2: Gửi thông tin thiết bị để tư vấn
          InkWell(
            onTap: _isUploading ? null : _showDeviceSelectionModal,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.purpleAccent.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.purpleAccent.withValues(alpha: 0.14),
                    ),
                    child: const Icon(Icons.precision_manufacturing_rounded, color: AppTheme.purpleAccent, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppTheme.tr("Thông tin thiết bị tư vấn", "Share Device Info"), style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 2),
                        Text(AppTheme.tr("Chia sẻ thông số kỹ thuật thiết bị", "Send device technical specs"), style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios_rounded, color: subCol, size: 14),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
