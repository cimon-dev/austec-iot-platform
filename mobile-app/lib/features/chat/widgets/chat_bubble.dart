import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/gallery_saver_service.dart';
import '../models/chat_message_model.dart';
import '../models/chat_attachment.dart';

class ChatBubble extends StatelessWidget {
  final ChatMessageModel message;

  const ChatBubble({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    if (message.isSystem) {
      return _buildSystemMessage();
    }

    final isMe = message.isMe;

    final isDark = AppTheme.isDarkMode;
    // Phong cách Zalo xanh - trắng: Light mode gửi đi màu xanh dương, nhận về màu trắng
    final bubbleColor = isMe
        ? (isDark ? const Color(0xFF1D4ED8) : const Color(0xFF0068FF))
        : (isDark ? const Color(0xFF1A1F2B) : Colors.white);
    final bubbleTextCol = isMe ? Colors.white : (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A));
    final bubbleBorder = isMe
        ? Colors.transparent
        : (isDark ? const Color(0xFF283040) : const Color(0xFFDCE6F2));
    final timeCol = isMe
        ? Colors.white.withValues(alpha: 0.78)
        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
      child: Row(
        mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMe) ...[
            _buildAvatar(isDark, bubbleBorder),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (!isMe && message.senderName.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 2),
                    child: Text(
                      message.senderName,
                      style: TextStyle(
                        color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(16),
                      topRight: const Radius.circular(16),
                      bottomLeft: Radius.circular(isMe ? 16 : 4),
                      bottomRight: Radius.circular(isMe ? 4 : 16),
                    ),
                    border: Border.all(
                      color: bubbleBorder,
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Nội dung văn bản
                      if (message.content.isNotEmpty) ...[
                        Text(
                          message.content,
                          style: TextStyle(
                            color: bubbleTextCol,
                            fontSize: 13.5,
                            fontWeight: isMe ? FontWeight.w500 : FontWeight.normal,
                            height: 1.35,
                          ),
                        ),
                      ],

                      // Danh sách tệp/ảnh/video đính kèm
                      if (message.attachments.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        ...message.attachments.map((att) => _buildAttachmentItem(context, att)),
                      ],

                      // Snapshot viễn thám kỹ thuật nếu có
                      if (message.isDeviceSnapshot) ...[
                        const SizedBox(height: 8),
                        _buildTelemetrySnapshot(),
                      ],

                      // Thời gian & Trạng thái gửi
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            message.timeFormatted,
                            style: TextStyle(
                              color: timeCol,
                              fontSize: 9.5,
                            ),
                          ),
                          if (isMe) ...[
                            const SizedBox(width: 4),
                            message.isSending
                                ? const SizedBox(
                                    width: 10,
                                    height: 10,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                                    ),
                                  )
                                : const Icon(Icons.done_all, color: Colors.white70, size: 12),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openAttachmentExternal(BuildContext context, String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppTheme.tr('Không thể mở tệp đính kèm.', 'Could not open attachment.')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {}
  }

  void _openImageViewer(BuildContext context, String imageUrl, String imageName) {
    bool isSaving = false;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (viewerCtx, setViewerState) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black.withValues(alpha: 0.8),
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
                onPressed: () => Navigator.of(viewerCtx).pop(),
              ),
              title: Text(
                imageName,
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                IconButton(
                  icon: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
                        )
                      : const Icon(Icons.download_rounded, color: AppTheme.cyanAccent),
                  tooltip: AppTheme.tr('Lưu ảnh về máy', 'Save image to gallery'),
                  onPressed: isSaving
                      ? null
                      : () async {
                          setViewerState(() => isSaving = true);
                          try {
                            final res = await http.get(Uri.parse(imageUrl)).timeout(const Duration(seconds: 20));
                            if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
                              final safeName = imageName.endsWith('.jpg') || imageName.endsWith('.png')
                                  ? imageName
                                  : 'austec_chat_${DateTime.now().millisecondsSinceEpoch}.jpg';
                              final saveRes = await GallerySaverService.saveJpeg(
                                res.bodyBytes,
                                fileName: safeName,
                              );
                              if (viewerCtx.mounted) {
                                ScaffoldMessenger.of(viewerCtx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: saveRes.success ? AppTheme.emeraldSuccess : AppTheme.roseDanger,
                                    content: Text(
                                      saveRes.success
                                          ? AppTheme.tr('Đã lưu ảnh vào Thư viện ảnh!', 'Image saved to Gallery!')
                                          : (saveRes.error ?? AppTheme.tr('Không thể lưu ảnh.', 'Failed to save image.')),
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            } else if (viewerCtx.mounted) {
                              ScaffoldMessenger.of(viewerCtx).showSnackBar(
                                SnackBar(
                                  content: Text(AppTheme.tr('Không thể tải ảnh từ máy chủ.', 'Failed to download image.')),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } catch (_) {
                            if (viewerCtx.mounted) {
                              ScaffoldMessenger.of(viewerCtx).showSnackBar(
                                SnackBar(
                                  content: Text(AppTheme.tr('Lỗi khi tải ảnh.', 'Error downloading image.')),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } finally {
                            if (viewerCtx.mounted) setViewerState(() => isSaving = false);
                          }
                        },
                ),
              ],
            ),
            body: Center(
              child: InteractiveViewer(
                panEnabled: true,
                minScale: 0.8,
                maxScale: 4.0,
                child: Image.network(
                  imageUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (ctx, child, progress) {
                    if (progress == null) return child;
                    return Center(
                      child: CircularProgressIndicator(
                        value: progress.expectedTotalBytes != null
                            ? progress.cumulativeBytesLoaded / progress.expectedTotalBytes!
                            : null,
                        color: AppTheme.cyanAccent,
                      ),
                    );
                  },
                  errorBuilder: (_, __, ___) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.broken_image, color: Colors.white54, size: 48),
                      const SizedBox(height: 8),
                      Text(
                        AppTheme.tr('Không thể tải hình ảnh', 'Unable to load image'),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSystemMessage() {
    final isDark = AppTheme.isDarkMode;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2ECF7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          message.content,
          style: TextStyle(
            color: isDark ? AppTheme.textSecondary : const Color(0xFF475569),
            fontSize: 11,
          ),
        ),
      ),
    );
  }

  Widget _buildAvatar(bool isDark, Color bubbleBorder) {
    final isCSKH = message.senderRole == 'CSKH';
    final initial = message.senderName.isNotEmpty ? message.senderName[0].toUpperCase() : 'A';
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);

    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
        border: Border.all(
          color: accent.withValues(alpha: 0.35),
          width: 1.0,
        ),
      ),
      child: Center(
        child: isCSKH
            ? Icon(Icons.support_agent_rounded, color: accent, size: 17)
            : Text(
                initial,
                style: TextStyle(
                  color: accent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
      ),
    );
  }

  Widget _buildAttachmentItem(BuildContext context, ChatAttachment att) {
    if (att.mediaType == 'image') {
      return GestureDetector(
        onTap: () => _openImageViewer(context, att.url, att.name),
        child: Container(
          margin: const EdgeInsets.only(top: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              children: [
                Image.network(
                  att.url,
                  width: 220,
                  height: 150,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Container(
                    width: 220,
                    height: 100,
                    color: Colors.black38,
                    child: const Center(
                      child: Icon(Icons.broken_image, color: Colors.white54),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.zoom_in_rounded, size: 12, color: Colors.white70),
                        const SizedBox(width: 3),
                        Text(AppTheme.tr("Chạm xem to", "Tap to zoom"), style: const TextStyle(color: Colors.white70, fontSize: 8.5)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (att.mediaType == 'video') {
      return InkWell(
        onTap: () => _openAttachmentExternal(context, att.url),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppTheme.purpleAccent.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.play_arrow_rounded, color: AppTheme.purpleAccent, size: 24),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      att.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      "Video • ${att.formattedSize}",
                      style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 16),
            ],
          ),
        ),
      );
    }

    // Default: File document
    return InkWell(
      onTap: () => _openAttachmentExternal(context, att.url),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTheme.cyanAccent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.insert_drive_file_rounded, color: AppTheme.cyanAccent, size: 20),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    att.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    "${AppTheme.tr('Tài liệu', 'Document')} • ${att.formattedSize}",
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                  ),
                ],
              ),
            ),
            const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetrySnapshot() {
    final isDark = AppTheme.isDarkMode;
    final meta = message.metadata;
    final hwId = meta['hardwareId'] ?? '';
    final model = meta['model'] ?? 'Austec Device';
    final status = meta['isOnline'] == true || meta['status'] == 'ONLINE'
        ? AppTheme.tr('Trực tuyến', 'Online')
        : AppTheme.tr('Ngoại tuyến', 'Offline');
    final rssi = meta['rssi'];
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2024) : const Color(0xFFF4F4F5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sensors_rounded, color: isDark ? Colors.white : Colors.black87, size: 14),
              const SizedBox(width: 4),
              Text(
                AppTheme.tr("THÔNG SỐ THIẾT BỊ (SNAPSHOT)", "DEVICE TELEMETRY SNAPSHOT"),
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black87,
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            hwId.toString().isNotEmpty ? "$model ($hwId)" : "$model",
            style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 11, fontWeight: FontWeight.bold),
          ),
          Text(
            rssi != null
                ? "${AppTheme.tr('Trạng thái', 'Status')}: $status • RSSI: $rssi dBm"
                : "${AppTheme.tr('Trạng thái', 'Status')}: $status",
            style: TextStyle(color: isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary, fontSize: 10),
          ),
        ],
      ),
    );
  }
}
