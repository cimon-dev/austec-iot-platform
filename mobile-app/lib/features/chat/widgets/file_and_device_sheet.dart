import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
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

  List<ChatDeviceItem> get _systemDevices {
    return IoTGatewayClient().devices.map((d) {
      return ChatDeviceItem(
        isOwned: true,
        hardwareId: d.hardwareId,
        deviceName: d.name,
        modelName: d.modelName,
        categoryTag: d.categoryDisplayName.toUpperCase(),
        specs: {
          AppTheme.tr('Mã thiết bị', 'Device ID'): d.hardwareId,
          AppTheme.tr('Trạng thái', 'Status'): d.isOnline
              ? AppTheme.tr('Trực tuyến', 'Online')
              : AppTheme.tr('Ngoại tuyến', 'Offline'),
          if (d.roomName.isNotEmpty) AppTheme.tr('Vị trí', 'Location'): d.roomName,
        },
        imageUrl: d.imageUrl,
      );
    }).toList();
  }

  Future<void> _pickFile() async {
    try {
      final List<PlatformFile> files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isEmpty) return;

      final file = files.first;
      final bytes = await file.readAsBytes();
      setState(() {
        _isUploading = true;
        _uploadStatus = AppTheme.tr('Đang đính kèm tệp...', 'Attaching file...');
      });

      final att = await _chatService.uploadAttachment(bytes, file.name);
      if (!mounted) return;
      setState(() => _isUploading = false);

      if (att != null) {
        widget.onAttachmentSelected(att);
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể đính kèm tệp. Vui lòng thử lại.', 'Unable to attach file. Please retry.')),
          ),
        );
      }
    } catch (e) {
      debugPrint('[FileAndDeviceSheet] _pickFile error: $e');
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _pickVideo() async {
    try {
      final picker = ImagePicker();
      final XFile? video = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 3),
      );
      if (video == null) return;
      final bytes = await video.readAsBytes();
      setState(() {
        _isUploading = true;
        _uploadStatus = AppTheme.tr('Đang đính kèm video...', 'Attaching video...');
      });
      final att = await _chatService.uploadAttachment(bytes, video.name);
      if (!mounted) return;
      setState(() => _isUploading = false);

      if (att != null) {
        widget.onAttachmentSelected(att);
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể đính kèm video. Vui lòng thử lại.', 'Unable to attach video.')),
          ),
        );
      }
    } catch (e) {
      debugPrint('[FileAndDeviceSheet] _pickVideo error: $e');
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showDeviceSelectionModal() {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.72,
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: borderCol)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.memory_rounded, color: Color(0xFF0068FF), size: 20),
                    const SizedBox(width: 8),
                    Text(
                      AppTheme.tr('Chọn thiết bị cần hỗ trợ', 'Select device'),
                      style: TextStyle(color: textCol, fontSize: 14.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: subCol),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _systemDevices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.devices_other_rounded, size: 42, color: subCol.withValues(alpha: 0.45)),
                          const SizedBox(height: 10),
                          Text(
                            AppTheme.tr('Bạn chưa có thiết bị nào', 'No devices available'),
                            style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w600),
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
                            Navigator.of(ctx).pop();
                            Navigator.of(context).pop();
                            widget.onDeviceSelected(dev);
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: borderCol),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0068FF).withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(Icons.door_sliding_rounded, color: Color(0xFF0068FF), size: 22),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        dev.deviceName,
                                        style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w700),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (dev.hardwareId != null)
                                        Text(
                                          dev.hardwareId!,
                                          style: TextStyle(color: subCol, fontSize: 11),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded, color: subCol, size: 18),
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
    final sheetBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: borderCol)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: subCol.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                AppTheme.tr('Đính kèm', 'Attach'),
                style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),

              if (_isUploading) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0068FF)),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _uploadStatus ?? AppTheme.tr('Đang đính kèm...', 'Attaching...'),
                        style: TextStyle(color: textCol, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],

              _buildOptionTile(
                icon: Icons.insert_drive_file_rounded,
                color: const Color(0xFF10B981),
                title: AppTheme.tr('Tài liệu / Tệp tin', 'Documents & Files'),
                subtitle: 'PDF, Word, Excel, ZIP...',
                cardBg: cardBg,
                borderCol: borderCol,
                textCol: textCol,
                subCol: subCol,
                onTap: _isUploading ? null : _pickFile,
              ),
              const SizedBox(height: 10),
              _buildOptionTile(
                icon: Icons.videocam_rounded,
                color: const Color(0xFFF59E0B),
                title: 'Video',
                subtitle: AppTheme.tr('Chọn video từ thư viện', 'Choose video from gallery'),
                cardBg: cardBg,
                borderCol: borderCol,
                textCol: textCol,
                subCol: subCol,
                onTap: _isUploading ? null : _pickVideo,
              ),
              const SizedBox(height: 10),
              _buildOptionTile(
                icon: Icons.memory_rounded,
                color: const Color(0xFF7C3AED),
                title: AppTheme.tr('Thông tin thiết bị', 'Share Device Info'),
                subtitle: AppTheme.tr('Gửi thẻ thiết bị để hỗ trợ nhanh', 'Send device card for quick support'),
                cardBg: cardBg,
                borderCol: borderCol,
                textCol: textCol,
                subCol: subCol,
                onTap: _isUploading ? null : _showDeviceSelectionModal,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required Color cardBg,
    required Color borderCol,
    required Color textCol,
    required Color subCol,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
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
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.14),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(color: subCol, fontSize: 11.5)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: subCol, size: 18),
          ],
        ),
      ),
    );
  }
}
