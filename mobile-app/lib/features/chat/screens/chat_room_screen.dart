import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../models/conversation_item.dart';
import '../models/chat_message_model.dart';
import '../models/chat_attachment.dart';
import '../models/chat_stickers.dart';
import '../services/chat_service.dart';
import '../services/moderation_service.dart';
import '../widgets/chat_avatar_widget.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_emoji_sticker_panel.dart';
import '../widgets/chat_forward_sheet.dart';
import '../widgets/file_and_device_sheet.dart';
import '../widgets/report_content_sheet.dart';
import 'chat_media_viewer_screen.dart';
import 'chat_settings_screen.dart';

class _PendingMediaItem {
  final String localId;
  final String filename;
  final Uint8List? previewBytes;
  final bool isImage;
  bool isUploading;
  bool failed;
  ChatAttachment? uploaded;

  _PendingMediaItem({
    required this.localId,
    required this.filename,
    this.previewBytes,
    this.isImage = true,
    this.isUploading = false,
    this.uploaded,
  }) : failed = false;
}

class ChatRoomScreen extends StatefulWidget {
  final ConversationItem conversation;
  final ChatDeviceItem? initialDevice;
  final String? initialPrompt;

  const ChatRoomScreen({
    super.key,
    required this.conversation,
    this.initialDevice,
    this.initialPrompt,
  });

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final ChatService _chatService = ChatService();
  final Map<int, GlobalKey> _messageKeys = {};

  late ConversationItem _conversation;
  final List<ChatMessageModel> _messages = [];
  final List<_PendingMediaItem> _pendingItems = [];

  bool _isLoading = true;
  bool _isWsConnected = false;
  bool _showEmojiPanel = false;
  bool _showScrollToBottom = false;
  bool _hasText = false;
  bool _composerToolsExpanded = false;
  int? _highlightedMessageId;
  Timer? _highlightTimer;

  ChatDeviceItem? _selectedDevice;
  ChatMessageModel? _replyingTo;

  @override
  void initState() {
    super.initState();
    _conversation = widget.conversation;
    _selectedDevice = widget.initialDevice;

    if (widget.initialPrompt != null && widget.initialPrompt!.isNotEmpty) {
      _textController.text = widget.initialPrompt!;
      _hasText = true;
    }

    _textController.addListener(() {
      final nonEmpty = _textController.text.trim().isNotEmpty;
      if (nonEmpty != _hasText && mounted) {
        setState(() {
          _hasText = nonEmpty;
          if (nonEmpty) _composerToolsExpanded = false;
        });
      }
    });

    _inputFocusNode.addListener(() {
      if (_inputFocusNode.hasFocus && _showEmojiPanel && mounted) {
        setState(() => _showEmojiPanel = false);
      }
    });

    _scrollController.addListener(() {
      if (!_scrollController.hasClients) return;
      final distFromBottom =
          _scrollController.position.maxScrollExtent - _scrollController.position.pixels;
      final shouldShow = distFromBottom > 240;
      if (shouldShow != _showScrollToBottom && mounted) {
        setState(() => _showScrollToBottom = shouldShow);
      }
    });

    if (_conversation.isDraft) {
      _isLoading = false;
    } else {
      _loadRoomData();
      _initWebSocketRoom();
    }
  }

  Future<void> _loadRoomData() async {
    final results = await Future.wait([
      _chatService.fetchMessages(_conversation.id),
      _chatService.fetchConversationById(_conversation.id),
    ]);
    if (!mounted) return;
    final msgs = results[0] as List<ChatMessageModel>;
    final detail = results[1] as ConversationItem?;

    setState(() {
      if (detail != null) _conversation = detail;
      _messages.clear();
      for (final m in msgs) {
        _addOrUpdateMessage(m);
      }
      _isLoading = false;
    });
    _scrollToBottom(animate: false);
  }

  void _initWebSocketRoom() {
    _chatService.connectToConversation(
      _conversation.id,
      onMessageReceived: (incoming) {
        if (!mounted) return;
        setState(() => _addOrUpdateMessage(incoming));
        _scrollToBottom();
        _chatService.markConversationRead(_conversation.id);
      },
      onMessageAck: (ack) {
        if (!mounted) return;
        setState(() => _addOrUpdateMessage(ack));
      },
      onMessageUpdated: (updated) {
        if (!mounted) return;
        setState(() => _addOrUpdateMessage(updated));
      },
      onConversationUpdated: (updated) {
        if (!mounted) return;
        setState(() {
          // Preserve personal alias if server broadcast used another actor's view
          _conversation = updated.copyWith(
            customAlias: _conversation.customAlias,
          );
        });
      },
      onStatusChanged: (connected) {
        if (mounted) setState(() => _isWsConnected = connected);
      },
    );
  }

  void _addOrUpdateMessage(ChatMessageModel msg) {
    final idx = _messages.indexWhere((existing) {
      if (existing.id != null && msg.id != null && existing.id.toString() == msg.id.toString()) {
        return true;
      }
      if (existing.clientTempId != null &&
          msg.clientTempId != null &&
          existing.clientTempId == msg.clientTempId) {
        return true;
      }
      return false;
    });

    if (idx >= 0) {
      _messages[idx] = msg;
    } else {
      _messages.add(msg);
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _chatService.disconnect();
    _textController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  void _jumpToMessage(int targetMessageId) {
    final key = _messageKeys[targetMessageId];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.35,
      );
    } else {
      final idx = _messages.indexWhere((m) => m.numericId == targetMessageId);
      if (idx >= 0 && _scrollController.hasClients) {
        final ratio = idx / (_messages.length.clamp(1, 10000));
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent * ratio,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
    }
    _highlightTimer?.cancel();
    setState(() => _highlightedMessageId = targetMessageId);
    _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _highlightedMessageId = null);
    });
  }

  Future<bool> _ensureRealConversation() async {
    if (!_conversation.isDraft || _conversation.draftTargetUserId == null) return true;
    final realConvId = await _chatService.createDirectChat(_conversation.draftTargetUserId!);
    if (realConvId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr('Không thể bắt đầu cuộc trò chuyện. Vui lòng thử lại.', 'Unable to start chat.')),
          ),
        );
      }
      return false;
    }
    _conversation = _conversation.copyWith(id: realConvId, isDraft: false);
    _initWebSocketRoom();
    return true;
  }

  Future<void> _handleSendMessage({String? quickText}) async {
    final text = (quickText ?? _textController.text).trim();
    final stillUploading = _pendingItems.any((p) => p.isUploading);
    if (stillUploading) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(AppTheme.tr('Đang xử lý ảnh, vui lòng đợi giây lát...', 'Preparing photos, please wait...')),
        ),
      );
      return;
    }

    final readyAttachments = _pendingItems
        .where((p) => p.uploaded != null && !p.failed)
        .map((p) => p.uploaded!)
        .toList();

    if (text.isEmpty && readyAttachments.isEmpty) return;
    if (!await _ensureRealConversation()) return;

    final user = AuthService().currentUser;
    if (user == null || user.id.isEmpty) return;

    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}_${DateTime.now().microsecond % 9999}';
    final replyTarget = _replyingTo;
    ChatReplySnapshot? optimisticReply;
    if (replyTarget != null && replyTarget.numericId != null) {
      final firstImg = replyTarget.attachments.where((a) => a.mediaType == 'image').firstOrNull;
      optimisticReply = ChatReplySnapshot(
        id: replyTarget.numericId!,
        senderId: replyTarget.senderId,
        senderName: replyTarget.senderName,
        content: replyTarget.isSticker
            ? '[Sticker] ${replyTarget.stickerLabel ?? ''}'.trim()
            : (replyTarget.content.isNotEmpty
                ? replyTarget.content
                : (firstImg != null ? '[Hình ảnh]' : '[Đính kèm]')),
        messageType: replyTarget.messageType,
        attachmentUrl: firstImg?.url,
        stickerId: replyTarget.stickerId,
      );
    }

    final msgType = readyAttachments.isNotEmpty
        ? (readyAttachments.first.mediaType == 'video'
            ? 'VIDEO'
            : readyAttachments.first.mediaType == 'file'
                ? 'FILE'
                : 'IMAGE')
        : 'TEXT';

    final optimisticMsg = ChatMessageModel(
      id: tempId,
      conversationId: _conversation.id,
      senderId: user.id,
      senderRole: user.role,
      senderName: user.fullName.isNotEmpty ? user.fullName : 'Tôi',
      senderAvatar: user.avatarUrl,
      messageType: msgType,
      content: text,
      attachments: readyAttachments,
      clientTempId: tempId,
      metadata: _selectedDevice != null ? {'selectedDevice': _selectedDevice!.toJson()} : {},
      replyToId: replyTarget?.numericId,
      replySnapshot: optimisticReply,
      createdAt: DateTime.now().toIso8601String(),
      isSending: true,
      isMe: true,
    );

    setState(() {
      _messages.add(optimisticMsg);
      if (quickText == null) _textController.clear();
      _pendingItems.clear();
      _replyingTo = null;
      _selectedDevice = null;
    });
    _scrollToBottom();

    _chatService.sendChatMessage(
      conversationId: _conversation.id,
      content: text,
      clientTempId: tempId,
      messageType: msgType,
      attachments: readyAttachments,
      metadata: optimisticMsg.metadata,
      replyToId: replyTarget?.numericId,
    );
  }

  Future<void> _handleSendSticker(ChatStickerItem sticker) async {
    if (!await _ensureRealConversation()) return;
    final user = AuthService().currentUser;
    if (user == null || user.id.isEmpty) return;

    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}_stk';
    final replyTarget = _replyingTo;
    ChatReplySnapshot? optimisticReply;
    if (replyTarget != null && replyTarget.numericId != null) {
      optimisticReply = ChatReplySnapshot(
        id: replyTarget.numericId!,
        senderId: replyTarget.senderId,
        senderName: replyTarget.senderName,
        content: replyTarget.content.isNotEmpty ? replyTarget.content : '[Đính kèm]',
        messageType: replyTarget.messageType,
      );
    }

    final meta = {
      'stickerId': sticker.id,
      'stickerPack': sticker.packId,
      'stickerLabel': sticker.label,
    };

    final optimistic = ChatMessageModel(
      id: tempId,
      conversationId: _conversation.id,
      senderId: user.id,
      senderRole: user.role,
      senderName: user.fullName.isNotEmpty ? user.fullName : 'Tôi',
      senderAvatar: user.avatarUrl,
      messageType: 'STICKER',
      content: '[Sticker]',
      clientTempId: tempId,
      metadata: meta,
      replyToId: replyTarget?.numericId,
      replySnapshot: optimisticReply,
      createdAt: DateTime.now().toIso8601String(),
      isSending: true,
      isMe: true,
    );

    setState(() {
      _messages.add(optimistic);
      _replyingTo = null;
    });
    _scrollToBottom();

    _chatService.sendChatMessage(
      conversationId: _conversation.id,
      content: '[Sticker]',
      clientTempId: tempId,
      messageType: 'STICKER',
      metadata: meta,
      replyToId: replyTarget?.numericId,
    );
  }

  Future<void> _pickPhotos({required bool fromCamera}) async {
    try {
      final picker = ImagePicker();
      List<XFile> picked = [];
      if (fromCamera) {
        final shot = await picker.pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
          maxWidth: 2048,
          maxHeight: 2048,
        );
        if (shot != null) picked = [shot];
      } else {
        picked = await picker.pickMultiImage(
          imageQuality: 85,
          maxWidth: 2048,
          maxHeight: 2048,
        );
      }

      if (picked.isEmpty) return;

      // Immediately show local image thumbnails in preview bar above input!
      final newPending = <_PendingMediaItem>[];
      final bytesMap = <String, Uint8List>{};

      for (final file in picked) {
        final bytes = await file.readAsBytes();
        final id = 'p_${DateTime.now().microsecondsSinceEpoch}_${newPending.length}';
        bytesMap[id] = bytes;
        newPending.add(
          _PendingMediaItem(
            localId: id,
            filename: file.name.isNotEmpty ? file.name : 'photo_${DateTime.now().millisecondsSinceEpoch}.jpg',
            previewBytes: bytes,
            isImage: true,
            isUploading: true,
          ),
        );
      }

      if (mounted) {
        setState(() => _pendingItems.addAll(newPending));
      }

      int failedCount = 0;
      for (final item in newPending) {
        final bytes = bytesMap[item.localId]!;
        final att = await _chatService.uploadAttachment(bytes, item.filename);
        if (!mounted) return;
        setState(() {
          item.isUploading = false;
          if (att != null) {
            item.uploaded = att;
            item.failed = false;
          } else {
            item.failed = true;
            failedCount++;
          }
        });
      }

      if (failedCount > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.amberWarning,
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr(
              'Không thể tải $failedCount ảnh. Chạm vào ảnh lỗi để xóa hoặc chọn lại.',
              'Failed to upload $failedCount photo(s). Please retry.',
            )),
          ),
        );
      }
    } catch (e) {
      debugPrint('[ChatRoomScreen] _pickPhotos error: $e');
    }
  }

  void _openFileAndDeviceSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => FileAndDeviceSheet(
        onAttachmentSelected: (att) {
          setState(() {
            _pendingItems.add(
              _PendingMediaItem(
                localId: 'f_${DateTime.now().microsecondsSinceEpoch}',
                filename: att.name,
                isImage: att.mediaType == 'image',
                uploaded: att,
              ),
            );
          });
        },
        onDeviceSelected: (device) => _sendDeviceConsultationMessage(device),
      ),
    );
  }

  Future<void> _sendDeviceConsultationMessage(ChatDeviceItem dev) async {
    if (!await _ensureRealConversation()) return;
    final user = AuthService().currentUser;
    if (user == null || user.id.isEmpty) return;

    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}_dev';
    final content = dev.isOwned
        ? AppTheme.tr('Cần hỗ trợ thiết bị: ${dev.deviceName}', 'Need support for: ${dev.deviceName}')
        : AppTheme.tr('Tư vấn sản phẩm: ${dev.deviceName}', 'Inquiry about: ${dev.deviceName}');

    final meta = {
      'hardwareId': dev.hardwareId,
      'model': dev.modelName,
      'deviceName': dev.deviceName,
      'isOwned': dev.isOwned,
      'price': dev.price,
      'specs': dev.specs,
      'categoryTag': dev.categoryTag,
      'imageUrl': dev.imageUrl,
    };

    final devMsg = ChatMessageModel(
      id: tempId,
      conversationId: _conversation.id,
      senderId: user.id,
      senderRole: user.role,
      senderName: user.fullName.isNotEmpty ? user.fullName : 'Tôi',
      senderAvatar: user.avatarUrl,
      messageType: 'DEVICE_SNAPSHOT',
      content: content,
      clientTempId: tempId,
      metadata: meta,
      createdAt: DateTime.now().toIso8601String(),
      isSending: true,
      isMe: true,
    );

    setState(() => _messages.add(devMsg));
    _scrollToBottom();

    _chatService.sendChatMessage(
      conversationId: _conversation.id,
      content: content,
      clientTempId: tempId,
      messageType: 'DEVICE_SNAPSHOT',
      metadata: meta,
    );
  }

  Future<void> _handleToggleReaction(ChatMessageModel msg, String emoji) async {
    final msgId = msg.numericId;
    if (msgId == null) return;
    final updated = await _chatService.toggleReaction(msgId, emoji);
    if (updated != null && mounted) {
      setState(() => _addOrUpdateMessage(updated));
    }
  }

  Future<void> _handleTogglePin(ChatMessageModel msg) async {
    final msgId = msg.numericId;
    if (msgId == null) return;
    final nextPinned = !msg.isPinned;
    final updated = await _chatService.setMessagePinned(msgId, nextPinned);
    if (updated != null && mounted) {
      setState(() => _addOrUpdateMessage(updated));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(
            nextPinned
                ? AppTheme.tr('Đã ghim tin nhắn.', 'Message pinned.')
                : AppTheme.tr('Đã bỏ ghim tin nhắn.', 'Message unpinned.'),
          ),
        ),
      );
    }
  }

  Future<void> _handleRecall(ChatMessageModel msg) async {
    final msgId = msg.numericId;
    if (msgId == null) return;
    final updated = await _chatService.recallMessage(msgId);
    if (updated != null && mounted) {
      setState(() => _addOrUpdateMessage(updated));
    }
  }

  Future<void> _handleForwardById(int messageId, {String preview = ''}) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChatForwardSheet(messageId: messageId, previewText: preview),
    );
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppTheme.emeraldSuccess,
          content: Text(AppTheme.tr('Đã chuyển tiếp tin nhắn.', 'Message forwarded.')),
        ),
      );
    }
  }

  void _openImageLightbox(ChatAttachment tappedAttachment) {
    final gallery = <ChatGalleryImageItem>[];
    int initialIndex = 0;

    for (final m in _messages) {
      if (m.isRecalled) continue;
      for (final att in m.attachments) {
        if (att.mediaType == 'image') {
          if (att.url == tappedAttachment.url) {
            initialIndex = gallery.length;
          }
          gallery.add(
            ChatGalleryImageItem(
              url: att.url,
              name: att.name,
              senderName: m.senderName,
              time: m.timeFormatted,
              messageId: m.numericId,
            ),
          );
        }
      }
    }

    if (gallery.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatMediaViewerScreen(
          images: gallery,
          initialIndex: initialIndex,
          onForwardMessage: (msgId) => _handleForwardById(msgId, preview: '[Hình ảnh]'),
        ),
      ),
    );
  }

  void _showPinnedMessagesSheet(List<ChatMessageModel> pinned) {
    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141B29) : Colors.white;
    final border = isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: border)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
                child: Row(
                  children: [
                    const Icon(Icons.push_pin_rounded, color: Color(0xFFF59E0B), size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        AppTheme.tr('Tin nhắn đã ghim (${pinned.length})', 'Pinned messages (${pinned.length})'),
                        style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: subCol),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Divider(color: border, height: 1),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: pinned.length,
                  separatorBuilder: (_, __) => Divider(color: border, height: 1),
                  itemBuilder: (_, idx) {
                    final m = pinned[idx];
                    return ListTile(
                      onTap: () {
                        Navigator.of(ctx).pop();
                        if (m.numericId != null) _jumpToMessage(m.numericId!);
                      },
                      leading: ChatUserAvatar(name: m.senderName, avatarUrl: m.senderAvatar, size: 36),
                      title: Text(
                        m.senderName,
                        style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        m.isSticker
                            ? '[Sticker]'
                            : (m.content.isNotEmpty ? m.content : AppTheme.tr('[Đính kèm]', '[Attachment]')),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: subCol, fontSize: 12),
                      ),
                      trailing: IconButton(
                        icon: Icon(Icons.push_pin_outlined, color: subCol, size: 18),
                        tooltip: AppTheme.tr('Bỏ ghim', 'Unpin'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _handleTogglePin(m);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openChatSettings() async {
    final result = await Navigator.of(context).push<dynamic>(
      MaterialPageRoute(
        builder: (_) => ChatSettingsScreen(
          conversation: _conversation,
          messages: _messages,
          onConversationUpdated: (updated) {
            if (mounted) setState(() => _conversation = updated);
          },
          onJumpToMessage: (msgId) {
            Navigator.of(context).pop();
            Future.delayed(const Duration(milliseconds: 220), () {
              if (mounted) _jumpToMessage(msgId);
            });
          },
        ),
      ),
    );
    if (result == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  String _formatDateDivider(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(msgDay).inDays;
    if (diff == 0) return AppTheme.tr('Hôm nay', 'Today');
    if (diff == 1) return AppTheme.tr('Hôm qua', 'Yesterday');
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0B111C) : const Color(0xFFE8EFF7);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF243044) : const Color(0xFFDCE6F2);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);
    final currentUserId = AuthService().currentUser?.id;

    final pinnedMessages = _messages.where((m) => m.isPinned && !m.isRecalled).toList().reversed.toList();

    return PopScope(
      canPop: !_showEmojiPanel,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showEmojiPanel) {
          setState(() => _showEmojiPanel = false);
        }
      },
      child: Scaffold(
        backgroundColor: bgCol,
        appBar: AppBar(
          backgroundColor: cardBg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          titleSpacing: 0,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(0.8),
            child: Container(height: 0.8, color: cardBorder),
          ),
          leading: IconButton(
            icon: Icon(Icons.arrow_back_ios_new_rounded, color: accent, size: 19),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: InkWell(
            onTap: _openChatSettings,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  ChatConversationAvatar(
                    conversation: _conversation,
                    size: 38,
                    showOnlineDot: _isWsConnected && !_conversation.isGroup,
                    currentUserId: currentUserId,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _conversation.isCskh
                              ? AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH')
                              : _conversation.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        Row(
                          children: [
                            Container(
                              width: 6.5,
                              height: 6.5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isWsConnected ? const Color(0xFF10B981) : Colors.amber,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _isWsConnected
                                  ? (_conversation.isGroup
                                      ? AppTheme.tr(
                                          '${_conversation.memberCount} thành viên',
                                          '${_conversation.memberCount} members',
                                        )
                                      : AppTheme.tr('Đang hoạt động', 'Active now'))
                                  : AppTheme.tr('Đang kết nối...', 'Connecting...'),
                              style: TextStyle(
                                color: _isWsConnected ? const Color(0xFF10B981) : Colors.amber,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            IconButton(
              icon: Icon(Icons.settings_outlined, color: accent, size: 22),
              tooltip: AppTheme.tr('Cài đặt trò chuyện', 'Chat settings'),
              onPressed: _openChatSettings,
            ),
          ],
        ),
        body: Column(
          children: [
            // Pinned Message Banner
            if (pinnedMessages.isNotEmpty)
              _buildPinnedBanner(pinnedMessages, isDark, cardBg, cardBorder, textCol, subTextCol, accent),

            // Message Stream + Scroll-to-bottom button
            Expanded(
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      if (_showEmojiPanel) setState(() => _showEmojiPanel = false);
                    },
                    child: _isLoading
                        ? Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: accent))
                        : _messages.isEmpty
                            ? _buildEmptyState(subTextCol)
                            : ListView.builder(
                                controller: _scrollController,
                                padding: const EdgeInsets.only(top: 10, bottom: 14),
                                itemCount: _messages.length,
                                itemBuilder: (context, index) {
                                  final msg = _messages[index];
                                  final prev = index > 0 ? _messages[index - 1] : null;
                                  final next = index < _messages.length - 1 ? _messages[index + 1] : null;

                                  final showDateDivider = prev == null || prev.dateKey != msg.dateKey;
                                  final sameAsPrev = !showDateDivider &&
                                      !prev.isSystem &&
                                      !msg.isSystem &&
                                      prev.senderId == msg.senderId &&
                                      _withinMinutes(prev.createdDateTime, msg.createdDateTime, 3);
                                  final sameAsNext = next != null &&
                                      !next.isSystem &&
                                      !msg.isSystem &&
                                      next.senderId == msg.senderId &&
                                      next.dateKey == msg.dateKey &&
                                      _withinMinutes(msg.createdDateTime, next.createdDateTime, 3);

                                  final numId = msg.numericId;
                                  final itemKey = numId != null
                                      ? _messageKeys.putIfAbsent(numId, () => GlobalKey())
                                      : null;

                                  return Column(
                                    key: itemKey,
                                    children: [
                                      if (showDateDivider && msg.createdDateTime != null)
                                        _buildDateDivider(msg.createdDateTime!, isDark, subTextCol),
                                      ChatBubble(
                                        message: msg,
                                        showSenderName: !sameAsPrev && (_conversation.isGroup || !msg.isMe),
                                        showAvatar: !sameAsNext,
                                        isFirstInGroup: !sameAsPrev,
                                        isLastInGroup: !sameAsNext,
                                        isHighlighted: numId != null && _highlightedMessageId == numId,
                                        onReply: () {
                                          setState(() => _replyingTo = msg);
                                          _inputFocusNode.requestFocus();
                                        },
                                        onReact: (emoji) => _handleToggleReaction(msg, emoji),
                                        onTogglePin: () => _handleTogglePin(msg),
                                        onForward: numId != null
                                            ? () => _handleForwardById(
                                                  numId,
                                                  preview: msg.isSticker
                                                      ? '[Sticker]'
                                                      : (msg.content.isNotEmpty ? msg.content : '[Đính kèm]'),
                                                )
                                            : null,
                                        onRecall: msg.isMe ? () => _handleRecall(msg) : null,
                                        onReport: (!msg.isMe && !_conversation.isCskh && numId != null)
                                            ? () => ReportContentSheet.show(
                                                  context,
                                                  targetType: 'MESSAGE',
                                                  targetId: numId.toString(),
                                                  targetUserId: msg.senderId,
                                                  conversationId: _conversation.id,
                                                  title: AppTheme.tr('Báo cáo tin nhắn', 'Report Message'),
                                                  subtitle: msg.senderName,
                                                )
                                            : null,
                                        onTapReplyQuote: _jumpToMessage,
                                        onTapImage: _openImageLightbox,
                                      ),
                                    ],
                                  );
                                },
                              ),
                  ),

                  if (_showScrollToBottom)
                    Positioned(
                      right: 14,
                      bottom: 12,
                      child: Material(
                        color: cardBg,
                        elevation: 3,
                        shape: CircleBorder(side: BorderSide(color: cardBorder)),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _scrollToBottom(),
                          child: Padding(
                            padding: const EdgeInsets.all(9),
                            child: Icon(Icons.keyboard_arrow_down_rounded, color: accent, size: 22),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Reply Banner above Composer
            if (_replyingTo != null)
              _buildReplyPreviewBanner(isDark, cardBg, cardBorder, textCol, subTextCol, accent),

            // Pre-send Media & File Preview Strip above Composer (with thumbnail + X remove!)
            if (_pendingItems.isNotEmpty)
              _buildPendingMediaStrip(isDark, cardBg, cardBorder, textCol, subTextCol, accent),

            // Sleek Flat Non-Overlapping Input Bar or Direct Blocked Banner
            if (_conversation.isDirect && (_conversation.blockedByMe || _conversation.blockedMe))
              _buildBlockedComposerBanner(isDark, cardBg, cardBorder, textCol, subTextCol)
            else
              _buildComposerBar(isDark, cardBg, cardBorder, textCol, subTextCol, accent),

            // Emoji & Sticker Panel
            if (_showEmojiPanel)
              SafeArea(
                top: false,
                child: ChatEmojiStickerPanel(
                  textController: _textController,
                  onStickerSelected: _handleSendSticker,
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool _withinMinutes(DateTime? a, DateTime? b, int minutes) {
    if (a == null || b == null) return false;
    return b.difference(a).inMinutes.abs() <= minutes;
  }

  Widget _buildDateDivider(DateTime dt, bool isDark, Color subTextCol) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFDDE7F4),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            _formatDateDivider(dt),
            style: TextStyle(
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPinnedBanner(
    List<ChatMessageModel> pinned,
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subCol,
    Color accent,
  ) {
    final latest = pinned.first;
    final preview = latest.isSticker
        ? '[Sticker]'
        : (latest.content.isNotEmpty
            ? latest.content
            : AppTheme.tr('[Đính kèm]', '[Attachment]'));

    return InkWell(
      onTap: () {
        if (latest.numericId != null) _jumpToMessage(latest.numericId!);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: cardBg,
          border: Border(bottom: BorderSide(color: cardBorder, width: 0.9)),
        ),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.push_pin_rounded, color: Color(0xFFF59E0B), size: 15),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${AppTheme.tr("Tin nhắn đã ghim", "Pinned")} • ${latest.senderName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textCol, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (pinned.length > 1)
              InkWell(
                onTap: () => _showPinnedMessagesSheet(pinned),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '+${pinned.length - 1}',
                    style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              )
            else
              IconButton(
                icon: Icon(Icons.list_rounded, color: subCol, size: 19),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: () => _showPinnedMessagesSheet(pinned),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyPreviewBanner(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subCol,
    Color accent,
  ) {
    final target = _replyingTo!;
    final firstImg = target.attachments.where((a) => a.mediaType == 'image').firstOrNull;
    final preview = target.isSticker
        ? '[Sticker] ${target.stickerLabel ?? ''}'.trim()
        : (target.content.isNotEmpty
            ? target.content
            : (firstImg != null ? AppTheme.tr('[Hình ảnh]', '[Photo]') : AppTheme.tr('[Đính kèm]', '[Attachment]')));

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(top: BorderSide(color: cardBorder, width: 0.8)),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 34,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          if (firstImg != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.network(
                resolveChatMediaUrl(firstImg.url) ?? firstImg.url,
                width: 34,
                height: 34,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(width: 8),
          ] else if (target.isSticker && ChatStickerCatalog.findById(target.stickerId) != null) ...[
            SvgPicture.asset(
              ChatStickerCatalog.findById(target.stickerId)!.assetPath,
              width: 30,
              height: 30,
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${AppTheme.tr("Trả lời", "Replying to")} ${target.senderName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: subCol, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, color: subCol, size: 19),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            onPressed: () => setState(() => _replyingTo = null),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingMediaStrip(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subCol,
    Color accent,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(top: BorderSide(color: cardBorder, width: 0.8)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ..._pendingItems.map((item) {
              if (item.isImage) {
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: item.failed ? AppTheme.roseDanger : cardBorder,
                              width: item.failed ? 1.5 : 1,
                            ),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (item.previewBytes != null)
                                Image.memory(item.previewBytes!, fit: BoxFit.cover)
                              else if (item.uploaded != null)
                                Image.network(
                                  resolveChatMediaUrl(item.uploaded!.url) ?? item.uploaded!.url,
                                  fit: BoxFit.cover,
                                ),
                              if (item.isUploading)
                                Container(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  child: const Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              if (item.failed)
                                Container(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  child: const Center(
                                    child: Icon(Icons.error_outline_rounded, color: AppTheme.roseDanger, size: 24),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // Crisp X remove button
                      Positioned(
                        top: -6,
                        right: -6,
                        child: GestureDetector(
                          onTap: () => setState(() => _pendingItems.remove(item)),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.78),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: const Icon(Icons.close_rounded, color: Colors.white, size: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              // File/video preview pill
              return Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E2636) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.uploaded?.mediaType == 'video'
                          ? Icons.videocam_rounded
                          : Icons.insert_drive_file_rounded,
                      color: accent,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: Text(
                        item.filename,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () => setState(() => _pendingItems.remove(item)),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.close_rounded, color: subCol, size: 16),
                      ),
                    ),
                  ],
                ),
              );
            }),

            // Quick "+" button to add more photos
            InkWell(
              onTap: () => _pickPhotos(fromCamera: false),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder, style: BorderStyle.solid),
                ),
                child: Icon(Icons.add_photo_alternate_outlined, color: accent, size: 24),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockedComposerBanner(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subTextCol,
  ) {
    final currentUserId = AuthService().currentUser?.id;
    final partner = _conversation.participants
        .where((p) => p.userId != currentUserId)
        .cast<ChatParticipant?>()
        .firstOrNull;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(top: BorderSide(color: cardBorder, width: 0.9)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.block_rounded, color: AppTheme.roseDanger, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _conversation.blockedByMe
                      ? AppTheme.tr('Bạn đã chặn người dùng này.', 'You blocked this user.')
                      : AppTheme.tr('Bạn không thể nhắn tin cho người dùng này.', 'You cannot message this user.'),
                  style: TextStyle(color: subTextCol, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
              if (_conversation.blockedByMe && partner != null)
                TextButton(
                  onPressed: () async {
                    final res = await ModerationService().unblockUser(partner.userId);
                    if (!mounted) return;
                    if (res['success'] == true) {
                      setState(() {
                        _conversation = _conversation.copyWith(blockedByMe: false);
                      });
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(AppTheme.tr('Đã bỏ chặn người dùng.', 'User unblocked.')),
                          backgroundColor: AppTheme.emeraldSuccess,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  child: Text(
                    AppTheme.tr('Bỏ chặn', 'Unblock'),
                    style: const TextStyle(color: AppTheme.brandBlue, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComposerBar(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subTextCol,
    Color accent,
  ) {
    final pillBg = isDark ? const Color(0xFF1C2434) : const Color(0xFFF1F5F9);
    final canSend = _hasText || _pendingItems.any((p) => p.uploaded != null && !p.failed);
    final showCompactTools = _hasText && !_composerToolsExpanded;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(top: BorderSide(color: cardBorder, width: 0.9)),
      ),
      child: SafeArea(
        top: false,
        bottom: !_showEmojiPanel,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 7, 8, 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (showCompactTools)
                IconButton(
                  icon: Icon(Icons.chevron_right_rounded, color: accent, size: 26),
                  tooltip: AppTheme.tr('Mở rộng tiện ích', 'Show actions'),
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 38),
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => _composerToolsExpanded = true),
                )
              else ...[
                // Attach File / Video / Device (+)
                IconButton(
                  icon: Icon(Icons.add_circle_outline_rounded, color: accent, size: 24),
                  tooltip: AppTheme.tr('Đính kèm', 'Attach'),
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 38),
                  padding: EdgeInsets.zero,
                  onPressed: _openFileAndDeviceSheet,
                ),

                // Pick Photos
                IconButton(
                  icon: Icon(Icons.image_outlined, color: accent, size: 24),
                  tooltip: AppTheme.tr('Chọn ảnh', 'Photos'),
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 38),
                  padding: EdgeInsets.zero,
                  onPressed: () => _pickPhotos(fromCamera: false),
                ),

                // Quick Camera
                IconButton(
                  icon: Icon(Icons.camera_alt_outlined, color: accent, size: 22),
                  tooltip: AppTheme.tr('Chụp ảnh', 'Camera'),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 38),
                  padding: EdgeInsets.zero,
                  onPressed: () => _pickPhotos(fromCamera: true),
                ),
              ],

              const SizedBox(width: 4),

              // Clean Single-Surface Pill Input (NO nested double borders!)
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 38, maxHeight: 112),
                  padding: const EdgeInsets.only(left: 14, right: 4),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            inputDecorationTheme: const InputDecorationTheme(),
                          ),
                          child: TextField(
                            controller: _textController,
                            focusNode: _inputFocusNode,
                            minLines: 1,
                            maxLines: 5,
                            textCapitalization: TextCapitalization.sentences,
                            style: TextStyle(color: textCol, fontSize: 14.5, height: 1.3),
                            decoration: InputDecoration(
                              hintText: AppTheme.tr('Nhắn tin...', 'Message...'),
                              hintStyle: TextStyle(color: subTextCol, fontSize: 14),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 9),
                            ),
                          ),
                        ),
                      ),
                      // Emoji / Sticker toggle inside pill
                      IconButton(
                        icon: Icon(
                          _showEmojiPanel
                              ? Icons.keyboard_alt_outlined
                              : Icons.sentiment_satisfied_alt_outlined,
                          color: _showEmojiPanel ? accent : subTextCol,
                          size: 22,
                        ),
                        tooltip: AppTheme.tr('Biểu tượng & Sticker', 'Emoji & Stickers'),
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          if (_showEmojiPanel) {
                            setState(() => _showEmojiPanel = false);
                            _inputFocusNode.requestFocus();
                          } else {
                            FocusScope.of(context).unfocus();
                            setState(() => _showEmojiPanel = true);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 6),

              // Send or Quick Like button
              GestureDetector(
                onTap: () {
                  if (canSend) {
                    _handleSendMessage();
                  } else {
                    _handleSendMessage(quickText: '👍');
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: canSend ? const Color(0xFF0068FF) : accent.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: canSend
                        ? const Icon(Icons.send_rounded, color: Colors.white, size: 18)
                        : const Text('👍', style: TextStyle(fontSize: 18)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(Color subTextCol) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ChatConversationAvatar(
              conversation: _conversation,
              size: 68,
              currentUserId: AuthService().currentUser?.id,
            ),
            const SizedBox(height: 14),
            Text(
              _conversation.isCskh
                  ? AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH')
                  : _conversation.displayTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.dynamicTextPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _conversation.isCskh
                  ? AppTheme.tr(
                      'Gửi tin nhắn, ảnh hoặc thông tin thiết bị để được kỹ thuật viên hỗ trợ 24/7.',
                      'Send messages, photos or device info for 24/7 technical support.',
                    )
                  : AppTheme.tr(
                      'Hãy gửi lời chào hoặc một sticker dễ thương để bắt đầu!',
                      'Say hello or send a sticker to start the conversation!',
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(color: subTextCol, fontSize: 12.5, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}
