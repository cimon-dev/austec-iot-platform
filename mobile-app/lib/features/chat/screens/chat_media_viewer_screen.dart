import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/app_theme.dart';
import '../../../core/services/gallery_saver_service.dart';
import '../widgets/chat_avatar_widget.dart';

class ChatGalleryImageItem {
  final String url;
  final String name;
  final String? senderName;
  final String? time;
  final int? messageId;

  const ChatGalleryImageItem({
    required this.url,
    required this.name,
    this.senderName,
    this.time,
    this.messageId,
  });
}

/// Full-screen Zalo-grade swipeable image gallery lightbox with pinch-to-zoom, save & forward.
class ChatMediaViewerScreen extends StatefulWidget {
  final List<ChatGalleryImageItem> images;
  final int initialIndex;
  final Function(int messageId)? onForwardMessage;

  const ChatMediaViewerScreen({
    super.key,
    required this.images,
    this.initialIndex = 0,
    this.onForwardMessage,
  });

  @override
  State<ChatMediaViewerScreen> createState() => _ChatMediaViewerScreenState();
}

class _ChatMediaViewerScreenState extends State<ChatMediaViewerScreen> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _isSaving = false;
  bool _showOverlay = true;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.images.isEmpty ? 0 : widget.images.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _saveCurrentImage() async {
    if (_isSaving || widget.images.isEmpty) return;
    final current = widget.images[_currentIndex];
    final fullUrl = resolveChatMediaUrl(current.url) ?? current.url;
    setState(() => _isSaving = true);

    try {
      final res = await http.get(Uri.parse(fullUrl)).timeout(const Duration(seconds: 25));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final safeName = (current.name.endsWith('.jpg') ||
                current.name.endsWith('.jpeg') ||
                current.name.endsWith('.png'))
            ? current.name
            : 'austec_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final saveRes = await GallerySaverService.saveJpeg(
          res.bodyBytes,
          fileName: safeName,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: saveRes.success ? AppTheme.emeraldSuccess : AppTheme.roseDanger,
              behavior: SnackBarBehavior.floating,
              content: Text(
                saveRes.success
                    ? AppTheme.tr('Đã lưu ảnh vào thư viện.', 'Saved to photo library.')
                    : AppTheme.tr('Không thể lưu ảnh.', 'Unable to save photo.'),
              ),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể tải ảnh về máy.', 'Unable to download photo.')),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể lưu ảnh. Vui lòng thử lại.', 'Unable to save photo.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) {
      return const Scaffold(backgroundColor: Colors.black);
    }

    final current = widget.images[_currentIndex];

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _showOverlay = !_showOverlay),
            child: PageView.builder(
              controller: _pageController,
              itemCount: widget.images.length,
              onPageChanged: (i) => setState(() => _currentIndex = i),
              itemBuilder: (context, index) {
                final item = widget.images[index];
                final fullUrl = resolveChatMediaUrl(item.url) ?? item.url;
                return InteractiveViewer(
                  minScale: 0.85,
                  maxScale: 4.5,
                  child: Center(
                    child: Image.network(
                      fullUrl,
                      fit: BoxFit.contain,
                      loadingBuilder: (ctx, child, progress) {
                        if (progress == null) return child;
                        return Center(
                          child: CircularProgressIndicator(
                            value: progress.expectedTotalBytes != null
                                ? progress.cumulativeBytesLoaded / progress.expectedTotalBytes!
                                : null,
                            color: Colors.white,
                            strokeWidth: 2.2,
                          ),
                        );
                      },
                      errorBuilder: (_, __, ___) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 52),
                          const SizedBox(height: 8),
                          Text(
                            AppTheme.tr('Không thể hiển thị ảnh', 'Unable to load image'),
                            style: const TextStyle(color: Colors.white60, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          // Top bar
          if (_showOverlay)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 6,
                  left: 8,
                  right: 12,
                  bottom: 10,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.78), Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            current.senderName?.isNotEmpty == true ? current.senderName! : current.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (current.time != null && current.time!.isNotEmpty)
                            Text(
                              current.time!,
                              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                            ),
                        ],
                      ),
                    ),
                    if (widget.images.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          '${_currentIndex + 1} / ${widget.images.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

          // Bottom action bar
          if (_showOverlay)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom + 14,
                  top: 14,
                  left: 20,
                  right: 20,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black.withValues(alpha: 0.8), Colors.transparent],
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildBottomAction(
                      icon: _isSaving ? null : Icons.download_rounded,
                      isLoading: _isSaving,
                      label: AppTheme.tr('Lưu ảnh', 'Save'),
                      onTap: _saveCurrentImage,
                    ),
                    if (widget.onForwardMessage != null && current.messageId != null)
                      _buildBottomAction(
                        icon: Icons.shortcut_rounded,
                        label: AppTheme.tr('Chuyển tiếp', 'Forward'),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onForwardMessage!(current.messageId!);
                        },
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomAction({
    IconData? icon,
    bool isLoading = false,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: isLoading ? null : onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Icon(icon, color: Colors.white, size: 21),
              ),
            ),
            const SizedBox(height: 5),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5)),
          ],
        ),
      ),
    );
  }
}

