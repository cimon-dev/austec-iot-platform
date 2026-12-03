import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import '../../../core/constants/app_theme.dart';
import '../models/chat_attachment.dart';
import '../services/chat_service.dart';

class AttachmentSelectionSheet extends StatefulWidget {
  final Function(ChatAttachment attachment) onAttachmentSelected;
  final VoidCallback? onAttachTelemetry;
  final bool showTelemetryOption;

  const AttachmentSelectionSheet({
    super.key,
    required this.onAttachmentSelected,
    this.onAttachTelemetry,
    this.showTelemetryOption = true,
  });

  @override
  State<AttachmentSelectionSheet> createState() => _AttachmentSelectionSheetState();
}

class _AttachmentSelectionSheetState extends State<AttachmentSelectionSheet> {
  final ImagePicker _imagePicker = ImagePicker();
  final ChatService _chatService = ChatService();

  bool _isUploading = false;
  String _uploadStatusText = "";
  String? _uploadError;

  Future<void> _uploadAndDispatch({
    required Uint8List bytes,
    required String filename,
    required String defaultMediaType,
  }) async {
    setState(() {
      _isUploading = true;
      _uploadStatusText = "Đang tải tệp lên...";
      _uploadError = null;
    });

    try {
      final attachment = await _chatService.uploadAttachment(bytes, filename);
      if (!mounted) return;

      if (attachment != null) {
        widget.onAttachmentSelected(attachment);
        Navigator.of(context).pop();
      } else {
        setState(() {
          _isUploading = false;
          _uploadError = "Không thể tải tệp lên. Vui lòng kiểm tra kết nối.";
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadError = "Lỗi tải tệp: $e";
      });
    }
  }

  Future<void> _pickImageFromGallery() async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (image == null) return;
      final bytes = await image.readAsBytes();
      await _uploadAndDispatch(
        bytes: bytes,
        filename: image.name,
        defaultMediaType: 'image',
      );
    } catch (e) {
      setState(() => _uploadError = "Lỗi mở kho ảnh: $e");
    }
  }

  Future<void> _takePhotoWithCamera() async {
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (photo == null) return;
      final bytes = await photo.readAsBytes();
      final filename = photo.name.isNotEmpty
          ? photo.name
          : 'camera_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await _uploadAndDispatch(
        bytes: bytes,
        filename: filename,
        defaultMediaType: 'image',
      );
    } catch (e) {
      setState(() => _uploadError = "Lỗi mở máy ảnh: $e");
    }
  }

  Future<void> _pickVideoFromGallery() async {
    try {
      final XFile? video = await _imagePicker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 5),
      );
      if (video == null) return;
      final bytes = await video.readAsBytes();
      await _uploadAndDispatch(
        bytes: bytes,
        filename: video.name,
        defaultMediaType: 'video',
      );
    } catch (e) {
      setState(() => _uploadError = "Lỗi mở thư viện video: $e");
    }
  }

  Future<void> _recordVideoWithCamera() async {
    try {
      final XFile? video = await _imagePicker.pickVideo(
        source: ImageSource.camera,
        maxDuration: const Duration(minutes: 5),
      );
      if (video == null) return;
      final bytes = await video.readAsBytes();
      final filename = video.name.isNotEmpty
          ? video.name
          : 'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      await _uploadAndDispatch(
        bytes: bytes,
        filename: filename,
        defaultMediaType: 'video',
      );
    } catch (e) {
      setState(() => _uploadError = "Lỗi quay video: $e");
    }
  }

  Future<void> _pickDocumentFile() async {
    try {
      final List<PlatformFile> files = await FilePicker.pickFiles(
        type: FileType.any,
      );
      if (files.isEmpty) return;

      final file = files.first;
      final bytes = await file.readAsBytes();

      await _uploadAndDispatch(
        bytes: bytes,
        filename: file.name,
        defaultMediaType: 'file',
      );
    } catch (e) {
      setState(() => _uploadError = "Lỗi mở trình chọn tệp: $e");
    }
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
        border: Border(top: BorderSide(color: borderCol, width: 1.2)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.attachment_rounded, color: AppTheme.cyanAccent, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      "ĐÍNH KÈM TỆP & ĐA PHƯƠNG TIỆN",
                      style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close, color: subCol, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),

            if (_isUploading) ...[
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(AppTheme.cyanAccent),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _uploadStatusText,
                            style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            "Đang tải lên hệ thống lưu trữ an toàn...",
                            style: TextStyle(color: AppTheme.textMuted, fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (_uploadError != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.roseDanger.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.roseDanger),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, color: AppTheme.roseDanger, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _uploadError!,
                        style: TextStyle(color: textCol, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (widget.showTelemetryOption && widget.onAttachTelemetry != null) ...[
              InkWell(
                onTap: _isUploading
                    ? null
                    : () {
                        widget.onAttachTelemetry!();
                        Navigator.of(context).pop();
                      },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppTheme.cyanAccent.withValues(alpha: 0.2),
                        AppTheme.purpleAccent.withValues(alpha: 0.15),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.sensors_rounded, color: AppTheme.cyanAccent, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Đính kèm thông số kỹ thuật thiết bị (Snapshot)",
                              style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              "Gửi kèm trạng thái thực tế của thiết bị cho kỹ thuật viên",
                              style: TextStyle(color: subCol, fontSize: 10.5),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.add_circle, color: AppTheme.cyanAccent, size: 20),
                    ],
                  ),
                ),
              ),
            ],

            Row(
              children: [
                _buildActionButton(
                  icon: Icons.photo_library_rounded,
                  label: "Kho ảnh",
                  subLabel: "Thư viện",
                  gradient: const [Color(0xFF06B6D4), Color(0xFF3B82F6)],
                  onTap: _isUploading ? null : _pickImageFromGallery,
                ),
                const SizedBox(width: 8),
                _buildActionButton(
                  icon: Icons.camera_alt_rounded,
                  label: "Chụp ảnh",
                  subLabel: "Camera",
                  gradient: const [Color(0xFF8B5CF6), Color(0xFFEC4899)],
                  onTap: _isUploading ? null : _takePhotoWithCamera,
                ),
                const SizedBox(width: 8),
                _buildActionButton(
                  icon: Icons.videocam_rounded,
                  label: "Video",
                  subLabel: "Quay/Chọn",
                  gradient: const [Color(0xFFF59E0B), Color(0xFFEF4444)],
                  onTap: _isUploading ? null : () => _showVideoSourceDialog(),
                ),
                const SizedBox(width: 8),
                _buildActionButton(
                  icon: Icons.folder_open_rounded,
                  label: "Tệp tin",
                  subLabel: "PDF/DOCX/ZIP",
                  gradient: const [Color(0xFF10B981), Color(0xFF059669)],
                  onTap: _isUploading ? null : _pickDocumentFile,
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required String subLabel,
    required List<Color> gradient,
    required VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                gradient[0].withValues(alpha: 0.22),
                gradient[1].withValues(alpha: 0.12),
              ],
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: gradient[0].withValues(alpha: 0.4), width: 1.2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: gradient[0].withValues(alpha: 0.25),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 20, color: gradient[0]),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 11, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                subLabel,
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 9.5),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showVideoSourceDialog() {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "CHỌN NGUỒN VIDEO ĐÍNH KÈM",
                style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.video_library_rounded, color: AppTheme.cyanAccent),
                title: Text("Chọn từ Kho video (Thư viện)", style: TextStyle(color: textCol, fontSize: 13)),
                subtitle: const Text("Lấy video có sẵn trong bộ nhớ thiết bị", style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickVideoFromGallery();
                },
              ),
              Divider(color: AppTheme.dynamicCardBorder, height: 1),
              ListTile(
                leading: const Icon(Icons.videocam_rounded, color: AppTheme.purpleAccent),
                title: Text("Quay video mới bằng Camera", style: TextStyle(color: textCol, fontSize: 13)),
                subtitle: const Text("Ghi lại hiện trường sự cố thực tế", style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _recordVideoWithCamera();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
