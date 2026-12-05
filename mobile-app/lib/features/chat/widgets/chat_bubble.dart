import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../models/chat_message_model.dart';
import '../models/chat_attachment.dart';
import '../models/chat_stickers.dart';
import 'chat_avatar_widget.dart';

class ChatBubble extends StatefulWidget {
  final ChatMessageModel message;
  final bool showAvatar;
  final bool showSenderName;
  final bool isFirstInGroup;
  final bool isLastInGroup;
  final bool isHighlighted;
  final VoidCallback? onReply;
  final Function(String emoji)? onReact;
  final VoidCallback? onTogglePin;
  final VoidCallback? onForward;
  final VoidCallback? onRecall;
  final VoidCallback? onReport;
  final Function(int replyToId)? onTapReplyQuote;
  final Function(ChatAttachment attachment)? onTapImage;

  const ChatBubble({
    super.key,
    required this.message,
    this.showAvatar = true,
    this.showSenderName = true,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.isHighlighted = false,
    this.onReply,
    this.onReact,
    this.onTogglePin,
    this.onForward,
    this.onRecall,
    this.onReport,
    this.onTapReplyQuote,
    this.onTapImage,
  });

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble> {
  double _dragDx = 0;
  bool _hapticTriggered = false;
  bool _showManualTime = false;
  bool _showHeartPulse = false;

  static const double _replyThreshold = 52;

  void _handleDoubleTapReact() {
    final msg = widget.message;
    if (msg.isSystem || msg.isRecalled || widget.onReact == null || msg.numericId == null) return;
    HapticFeedback.lightImpact();
    widget.onReact?.call('❤️');
    setState(() => _showHeartPulse = true);
    Future.delayed(const Duration(milliseconds: 520), () {
      if (mounted) setState(() => _showHeartPulse = false);
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (widget.message.isSystem || widget.message.isRecalled || widget.onReply == null) return;
    // Allow right swipe on received messages, left swipe on sent messages (or right swipe on both for easy 1-hand thumb!)
    final delta = details.delta.dx;
    setState(() {
      _dragDx = (_dragDx + delta).clamp(0.0, 74.0);
    });
    if (_dragDx >= _replyThreshold && !_hapticTriggered) {
      _hapticTriggered = true;
      HapticFeedback.lightImpact();
    } else if (_dragDx < _replyThreshold) {
      _hapticTriggered = false;
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_dragDx >= _replyThreshold) {
      widget.onReply?.call();
    }
    setState(() {
      _dragDx = 0;
      _hapticTriggered = false;
    });
  }

  void _showMessageActionSheet() {
    final msg = widget.message;
    if (msg.isSystem || msg.isRecalled) return;
    HapticFeedback.mediumImpact();

    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141B29) : Colors.white;
    final raised = isDark ? const Color(0xFF1E2738) : const Color(0xFFF1F5F9);
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final currentUserId = AuthService().currentUser?.id ?? '';

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: subCol.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),

                // Quick Reaction Bar
                if (widget.onReact != null && msg.numericId != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: raised,
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: kQuickReactionEmojis.map((emoji) {
                        final reacted = msg.reactions[emoji]?.contains(currentUserId) == true;
                        return InkWell(
                          onTap: () {
                            Navigator.of(ctx).pop();
                            widget.onReact?.call(emoji);
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                            decoration: BoxDecoration(
                              color: reacted
                                  ? const Color(0xFF0068FF).withValues(alpha: 0.18)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: reacted ? const Color(0xFF0068FF) : Colors.transparent,
                              ),
                            ),
                            child: Text(emoji, style: const TextStyle(fontSize: 22)),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Action grid (Wrap so 5-6 actions never overflow small iPhones)
                Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  spacing: 6,
                  runSpacing: 8,
                  children: [
                    if (widget.onReply != null)
                      _buildSheetAction(
                        icon: Icons.reply_rounded,
                        label: AppTheme.tr('Trả lời', 'Reply'),
                        color: const Color(0xFF0068FF),
                        textCol: textCol,
                        raised: raised,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onReply?.call();
                        },
                      ),
                    if (widget.onForward != null && msg.numericId != null)
                      _buildSheetAction(
                        icon: Icons.shortcut_rounded,
                        label: AppTheme.tr('Chuyển tiếp', 'Forward'),
                        color: const Color(0xFF0EA5E9),
                        textCol: textCol,
                        raised: raised,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onForward?.call();
                        },
                      ),
                    if (widget.onTogglePin != null && msg.numericId != null)
                      _buildSheetAction(
                        icon: msg.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                        label: msg.isPinned
                            ? AppTheme.tr('Bỏ ghim', 'Unpin')
                            : AppTheme.tr('Ghim', 'Pin'),
                        color: const Color(0xFFF59E0B),
                        textCol: textCol,
                        raised: raised,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onTogglePin?.call();
                        },
                      ),
                    if (msg.content.trim().isNotEmpty && !msg.isSticker)
                      _buildSheetAction(
                        icon: Icons.copy_rounded,
                        label: AppTheme.tr('Sao chép', 'Copy'),
                        color: const Color(0xFF10B981),
                        textCol: textCol,
                        raised: raised,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          Clipboard.setData(ClipboardData(text: msg.content));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              behavior: SnackBarBehavior.floating,
                              duration: const Duration(seconds: 2),
                              content: Text(AppTheme.tr('Đã sao chép tin nhắn.', 'Message copied.')),
                            ),
                          );
                        },
                      ),
                    if (msg.isMe && widget.onRecall != null && msg.numericId != null)
                      _buildSheetAction(
                        icon: Icons.undo_rounded,
                        label: AppTheme.tr('Thu hồi', 'Unsend'),
                        color: AppTheme.roseDanger,
                        textCol: AppTheme.roseDanger,
                        raised: AppTheme.roseDanger.withValues(alpha: 0.12),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onRecall?.call();
                        },
                      ),
                    if (!msg.isMe && widget.onReport != null && msg.numericId != null)
                      _buildSheetAction(
                        icon: Icons.flag_rounded,
                        label: AppTheme.tr('Báo cáo', 'Report'),
                        color: AppTheme.roseDanger,
                        textCol: AppTheme.roseDanger,
                        raised: AppTheme.roseDanger.withValues(alpha: 0.12),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onReport?.call();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetAction({
    required IconData icon,
    required String label,
    required Color color,
    required Color textCol,
    required Color raised,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: raised,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 21),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.message;
    if (msg.isSystem) {
      return _buildSystemMessage();
    }

    final isMe = msg.isMe;
    final isDark = AppTheme.isDarkMode;
    final bubbleColor = isMe
        ? (isDark ? const Color(0xFF1D4ED8) : const Color(0xFF0068FF))
        : (isDark ? const Color(0xFF1E2738) : Colors.white);
    final bubbleTextCol = isMe ? Colors.white : (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A));
    final timeCol = isMe
        ? Colors.white.withValues(alpha: 0.78)
        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));

    final hasReactions = msg.reactions.isNotEmpty;
    final imageAtts = msg.attachments.where((a) => a.mediaType == 'image').toList();
    final otherAtts = msg.attachments.where((a) => a.mediaType != 'image').toList();
    final isPureSticker = msg.isSticker && !msg.isRecalled;
    final showFooterTime = widget.isLastInGroup || msg.isPinned || msg.isSending || _showManualTime;

    // Clustered Messenger/Zalo bubble corners
    final topLeftR = isMe ? 19.0 : (widget.isFirstInGroup ? 19.0 : 6.0);
    final topRightR = isMe ? (widget.isFirstInGroup ? 19.0 : 6.0) : 19.0;
    final bottomLeftR = isMe
        ? 19.0
        : (widget.isLastInGroup ? (widget.isFirstInGroup ? 6.0 : 19.0) : 6.0);
    final bottomRightR = isMe
        ? (widget.isLastInGroup ? (widget.isFirstInGroup ? 6.0 : 19.0) : 6.0)
        : 19.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      color: widget.isHighlighted
          ? const Color(0xFF0068FF).withValues(alpha: isDark ? 0.22 : 0.14)
          : Colors.transparent,
      padding: EdgeInsets.only(
        top: widget.isFirstInGroup ? (widget.showSenderName ? 7 : 5) : 1.5,
        bottom: hasReactions ? 14 : (widget.isLastInGroup ? 4 : 1.5),
        left: 10,
        right: 10,
      ),
      child: GestureDetector(
        onHorizontalDragUpdate: _onHorizontalDragUpdate,
        onHorizontalDragEnd: _onHorizontalDragEnd,
        onLongPress: _showMessageActionSheet,
        onDoubleTap: _handleDoubleTapReact,
        onTap: () {
          if (!msg.isRecalled && !widget.isLastInGroup) {
            setState(() => _showManualTime = !_showManualTime);
          }
        },
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            // Swipe-to-reply visual indicator
            if (_dragDx > 6)
              Positioned(
                left: 4,
                child: Opacity(
                  opacity: (_dragDx / _replyThreshold).clamp(0.0, 1.0),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0068FF).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.reply_rounded, color: Color(0xFF0068FF), size: 17),
                  ),
                ),
              ),

            Transform.translate(
              offset: Offset(_dragDx, 0),
              child: Row(
                mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (!isMe) ...[
                    if (widget.showAvatar)
                      ChatUserAvatar(
                        name: msg.senderName,
                        avatarUrl: msg.senderAvatar,
                        size: 30,
                        isCskh: msg.senderRole == 'CSKH',
                      )
                    else
                      const SizedBox(width: 30),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Column(
                      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        if (!isMe && widget.showSenderName && msg.senderName.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 3),
                            child: Text(
                              msg.senderName,
                              style: TextStyle(
                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),

                        // Main Bubble + Overlapping Reactions
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            if (msg.isRecalled)
                              _buildRecalledBubble(isDark, isMe)
                            else if (isPureSticker)
                              _buildStickerContent(isDark, isMe, timeCol)
                            else
                              Container(
                                constraints: BoxConstraints(
                                  maxWidth: MediaQuery.of(context).size.width * 0.76,
                                ),
                                padding: EdgeInsets.fromLTRB(
                                  imageAtts.isNotEmpty && msg.content.isEmpty && msg.replySnapshot == null ? 4 : 13,
                                  imageAtts.isNotEmpty && msg.content.isEmpty && msg.replySnapshot == null ? 4 : 9,
                                  imageAtts.isNotEmpty && msg.content.isEmpty && msg.replySnapshot == null ? 4 : 13,
                                  showFooterTime ? 7 : 9,
                                ),
                                decoration: BoxDecoration(
                                  color: isMe ? null : bubbleColor,
                                  gradient: isMe
                                      ? LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: isDark
                                              ? const [Color(0xFF2563EB), Color(0xFF1D4ED8)]
                                              : const [Color(0xFF0084FF), Color(0xFF0068FF)],
                                        )
                                      : null,
                                  borderRadius: BorderRadius.only(
                                    topLeft: Radius.circular(topLeftR),
                                    topRight: Radius.circular(topRightR),
                                    bottomLeft: Radius.circular(bottomLeftR),
                                    bottomRight: Radius.circular(bottomRightR),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.05),
                                      blurRadius: 6,
                                      offset: const Offset(0, 1.5),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Forwarded tag
                                    if (msg.isForwarded)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 4),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.shortcut_rounded,
                                              size: 12,
                                              color: isMe ? Colors.white70 : const Color(0xFF0068FF),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              AppTheme.tr('Đã chuyển tiếp', 'Forwarded'),
                                              style: TextStyle(
                                                color: isMe ? Colors.white70 : const Color(0xFF0068FF),
                                                fontSize: 10.5,
                                                fontStyle: FontStyle.italic,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),

                                    // Quoted Reply Block
                                    if (msg.replySnapshot != null) ...[
                                      _buildReplyQuoteBlock(msg.replySnapshot!, isMe, isDark),
                                      const SizedBox(height: 6),
                                    ],

                                    // Image grid
                                    if (imageAtts.isNotEmpty) ...[
                                      _buildImageGrid(context, imageAtts),
                                      if (msg.content.isNotEmpty || otherAtts.isNotEmpty) const SizedBox(height: 7),
                                    ],

                                    // Text content
                                    if (msg.content.isNotEmpty)
                                      Text(
                                        msg.content,
                                        style: TextStyle(
                                          color: bubbleTextCol,
                                          fontSize: 14,
                                          height: 1.38,
                                        ),
                                      ),

                                    // Video / File attachments
                                    if (otherAtts.isNotEmpty) ...[
                                      if (msg.content.isNotEmpty) const SizedBox(height: 6),
                                      ...otherAtts.map((att) => _buildFileOrVideoCard(context, att, isMe, isDark)),
                                    ],

                                    // Device card
                                    if (msg.isDeviceSnapshot) ...[
                                      const SizedBox(height: 7),
                                      _buildDeviceInfoCard(isMe, isDark),
                                    ],

                                    // Footer: pinned indicator + time + status
                                    if (showFooterTime) ...[
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (msg.isPinned) ...[
                                            Icon(
                                              Icons.push_pin_rounded,
                                              size: 10.5,
                                              color: isMe ? Colors.amberAccent : const Color(0xFFF59E0B),
                                            ),
                                            const SizedBox(width: 3),
                                          ],
                                          Text(
                                            msg.timeFormatted,
                                            style: TextStyle(color: timeCol, fontSize: 10),
                                          ),
                                          if (isMe) ...[
                                            const SizedBox(width: 4),
                                            msg.isSending
                                                ? const SizedBox(
                                                    width: 10,
                                                    height: 10,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 1.5,
                                                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                                                    ),
                                                  )
                                                : const Icon(Icons.done_all_rounded, color: Colors.white70, size: 13),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),

                            // Double-tap heart pop pulse
                            if (_showHeartPulse)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Center(
                                    child: AnimatedScale(
                                      scale: _showHeartPulse ? 1.25 : 0.5,
                                      duration: const Duration(milliseconds: 220),
                                      child: const Text('❤️', style: TextStyle(fontSize: 30)),
                                    ),
                                  ),
                                ),
                              ),

                            // Reaction pills overlapping bottom edge
                            if (hasReactions)
                              Positioned(
                                bottom: -13,
                                right: isMe ? 8 : null,
                                left: isMe ? null : 8,
                                child: _buildReactionChips(isDark),
                              ),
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
      ),
    );
  }

  Widget _buildRecalledBubble(bool isDark, bool isMe) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFCBD5E1),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.block_rounded,
            size: 13,
            color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
          ),
          const SizedBox(width: 6),
          Text(
            AppTheme.tr('Tin nhắn đã được thu hồi', 'Message unsent'),
            style: TextStyle(
              color: isDark ? Colors.white54 : const Color(0xFF64748B),
              fontSize: 12.5,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStickerContent(bool isDark, bool isMe, Color timeCol) {
    final msg = widget.message;
    final sticker = ChatStickerCatalog.findById(msg.stickerId);

    return Column(
      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (msg.replySnapshot != null) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 210),
            child: _buildReplyQuoteBlock(msg.replySnapshot!, false, isDark),
          ),
          const SizedBox(height: 4),
        ],
        if (sticker != null)
          SvgPicture.asset(
            sticker.assetPath,
            width: 126,
            height: 126,
          )
        else
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Center(child: Text('✨', style: TextStyle(fontSize: 42))),
          ),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: isDark ? Colors.black.withValues(alpha: 0.35) : Colors.black.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (msg.isPinned) ...[
                const Icon(Icons.push_pin_rounded, size: 10, color: Color(0xFFF59E0B)),
                const SizedBox(width: 3),
              ],
              Text(
                msg.timeFormatted,
                style: TextStyle(
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                  fontSize: 9.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (isMe) ...[
                const SizedBox(width: 3),
                msg.isSending
                    ? const SizedBox(
                        width: 9,
                        height: 9,
                        child: CircularProgressIndicator(strokeWidth: 1.3),
                      )
                    : Icon(
                        Icons.done_all_rounded,
                        size: 12,
                        color: isDark ? Colors.white70 : const Color(0xFF0068FF),
                      ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReplyQuoteBlock(ChatReplySnapshot snap, bool isMe, bool isDark) {
    final bg = isMe
        ? Colors.white.withValues(alpha: 0.16)
        : (isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFF1F5F9));
    final barColor = isMe ? Colors.white : const Color(0xFF0068FF);
    final titleColor = isMe ? Colors.white : const Color(0xFF0068FF);
    final bodyColor = isMe ? Colors.white.withValues(alpha: 0.88) : (isDark ? Colors.white70 : const Color(0xFF475569));
    final thumbUrl = resolveChatMediaUrl(snap.attachmentUrl);

    return GestureDetector(
      onTap: () {
        if (snap.id > 0) widget.onTapReplyQuote?.call(snap.id);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: barColor, width: 3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (thumbUrl != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: Image.network(
                  thumbUrl,
                  width: 32,
                  height: 32,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              const SizedBox(width: 7),
            ] else if (snap.stickerId != null && ChatStickerCatalog.findById(snap.stickerId) != null) ...[
              SvgPicture.asset(
                ChatStickerCatalog.findById(snap.stickerId)!.assetPath,
                width: 28,
                height: 28,
              ),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    snap.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: titleColor, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    snap.content.isNotEmpty ? snap.content : AppTheme.tr('[Đính kèm]', '[Attachment]'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: bodyColor, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReactionChips(bool isDark) {
    final currentUserId = AuthService().currentUser?.id ?? '';
    final entries = widget.message.reactions.entries.where((e) => e.value.isNotEmpty).toList();
    if (entries.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF202A3B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: entries.map((e) {
          final isMine = e.value.contains(currentUserId);
          return GestureDetector(
            onTap: () => widget.onReact?.call(e.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(e.key, style: const TextStyle(fontSize: 12.5)),
                  if (e.value.length > 1) ...[
                    const SizedBox(width: 2),
                    Text(
                      '${e.value.length}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: isMine
                            ? const Color(0xFF0068FF)
                            : (isDark ? Colors.white70 : const Color(0xFF475569)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildImageGrid(BuildContext context, List<ChatAttachment> images) {
    if (images.length == 1) {
      final att = images.first;
      final url = resolveChatMediaUrl(att.url) ?? att.url;
      return GestureDetector(
        onTap: () => widget.onTapImage?.call(att),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 235, maxHeight: 240, minWidth: 140, minHeight: 110),
            child: Image.network(
              url,
              fit: BoxFit.cover,
              loadingBuilder: (ctx, child, progress) {
                if (progress == null) return child;
                return Container(
                  width: 210,
                  height: 150,
                  color: Colors.black12,
                  child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                );
              },
              errorBuilder: (_, __, ___) => Container(
                width: 210,
                height: 120,
                color: Colors.black26,
                child: const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white54)),
              ),
            ),
          ),
        ),
      );
    }

    // 2+ images: clean Zalo-style 2-column grid
    return SizedBox(
      width: 236,
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: images.length > 6 ? 6 : images.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 1.0,
        ),
        itemBuilder: (ctx, i) {
          final att = images[i];
          final url = resolveChatMediaUrl(att.url) ?? att.url;
          final showMoreBadge = i == 5 && images.length > 6;
          return GestureDetector(
            onTap: () => widget.onTapImage?.call(att),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      color: Colors.black26,
                      child: const Icon(Icons.broken_image_outlined, color: Colors.white54),
                    ),
                  ),
                  if (showMoreBadge)
                    Container(
                      color: Colors.black.withValues(alpha: 0.55),
                      child: Center(
                        child: Text(
                          '+${images.length - 5}',
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  (Color, String, IconData) _fileVisual(ChatAttachment att) {
    if (att.mediaType == 'video') {
      return (const Color(0xFF8B5CF6), 'VIDEO', Icons.play_arrow_rounded);
    }
    final ext = att.name.contains('.') ? att.name.split('.').last.toUpperCase() : 'FILE';
    switch (ext) {
      case 'PDF':
        return (const Color(0xFFEF4444), 'PDF', Icons.picture_as_pdf_rounded);
      case 'DOC':
      case 'DOCX':
        return (const Color(0xFF2563EB), 'DOC', Icons.description_rounded);
      case 'XLS':
      case 'XLSX':
      case 'CSV':
        return (const Color(0xFF10B981), 'XLS', Icons.table_chart_rounded);
      case 'PPT':
      case 'PPTX':
        return (const Color(0xFFF97316), 'PPT', Icons.slideshow_rounded);
      case 'ZIP':
      case 'RAR':
        return (const Color(0xFF7C3AED), 'ZIP', Icons.folder_zip_rounded);
      default:
        return (const Color(0xFF0EA5E9), ext.length > 4 ? 'FILE' : ext, Icons.insert_drive_file_rounded);
    }
  }

  Future<void> _openAttachmentExternal(BuildContext context, String rawUrl) async {
    final full = resolveChatMediaUrl(rawUrl) ?? rawUrl;
    final uri = Uri.tryParse(full);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể mở tệp đính kèm.', 'Could not open attachment.')),
          ),
        );
      }
    } catch (_) {}
  }

  Widget _buildFileOrVideoCard(BuildContext context, ChatAttachment att, bool isMe, bool isDark) {
    final (badgeColor, extLabel, icon) = _fileVisual(att);
    final bg = isMe
        ? Colors.white.withValues(alpha: 0.14)
        : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF8FAFC));
    final border = isMe
        ? Colors.white.withValues(alpha: 0.22)
        : (isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFE2E8F0));
    final titleCol = isMe ? Colors.white : (isDark ? Colors.white : const Color(0xFF0F172A));
    final subCol = isMe ? Colors.white70 : (isDark ? Colors.white60 : const Color(0xFF64748B));

    return InkWell(
      onTap: () => _openAttachmentExternal(context, att.url),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: isMe ? 0.9 : 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: isMe ? Colors.white : badgeColor, size: 21),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    att.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: titleCol, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    att.formattedSize.isNotEmpty ? '$extLabel • ${att.formattedSize}' : extLabel,
                    style: TextStyle(color: subCol, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.download_rounded, color: subCol, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceInfoCard(bool isMe, bool isDark) {
    final meta = widget.message.metadata;
    final dev = meta['selectedDevice'] is Map ? Map<String, dynamic>.from(meta['selectedDevice']) : meta;
    final hwId = (dev['hardwareId'] ?? '').toString();
    final name = (dev['deviceName'] ?? dev['name'] ?? dev['model'] ?? 'Thiết bị Austec').toString();
    final online = dev['isOnline'] == true || dev['status'] == 'ONLINE';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isMe
            ? Colors.white.withValues(alpha: 0.14)
            : (isDark ? const Color(0xFF141B29) : const Color(0xFFF1F5F9)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isMe
              ? Colors.white.withValues(alpha: 0.25)
              : (isDark ? const Color(0xFF2B3548) : const Color(0xFFDCE6F2)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isMe ? Colors.white.withValues(alpha: 0.2) : const Color(0xFF0068FF).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.memory_rounded,
              color: isMe ? Colors.white : const Color(0xFF0068FF),
              size: 19,
            ),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppTheme.tr('Thông tin thiết bị', 'Device Info'),
                  style: TextStyle(
                    color: isMe ? Colors.white70 : const Color(0xFF0068FF),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isMe ? Colors.white : (isDark ? Colors.white : const Color(0xFF0F172A)),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  hwId.isNotEmpty
                      ? '$hwId • ${online ? AppTheme.tr("Trực tuyến", "Online") : AppTheme.tr("Ngoại tuyến", "Offline")}'
                      : (online ? AppTheme.tr("Trực tuyến", "Online") : AppTheme.tr("Ngoại tuyến", "Offline")),
                  style: TextStyle(
                    color: isMe ? Colors.white70 : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSystemMessage() {
    final isDark = AppTheme.isDarkMode;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2ECF7),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          widget.message.content,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
            fontSize: 11.5,
          ),
        ),
      ),
    );
  }
}
