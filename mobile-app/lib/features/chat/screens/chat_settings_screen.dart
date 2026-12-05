import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../models/conversation_item.dart';
import '../models/chat_message_model.dart';
import '../models/chat_attachment.dart';
import '../services/chat_service.dart';
import '../services/moderation_service.dart';
import '../widgets/chat_avatar_widget.dart';
import '../widgets/report_content_sheet.dart';
import 'blocked_users_screen.dart';
import 'chat_media_viewer_screen.dart';

class ChatSettingsScreen extends StatefulWidget {
  final ConversationItem conversation;
  final List<ChatMessageModel> messages;
  final Function(ConversationItem updated)? onConversationUpdated;
  final Function(int messageId)? onJumpToMessage;

  const ChatSettingsScreen({
    super.key,
    required this.conversation,
    required this.messages,
    this.onConversationUpdated,
    this.onJumpToMessage,
  });

  @override
  State<ChatSettingsScreen> createState() => _ChatSettingsScreenState();
}

class _ChatSettingsScreenState extends State<ChatSettingsScreen> {
  final ChatService _chatService = ChatService();
  late ConversationItem _conversation;
  bool _isMuted = false;
  bool _isLoading = false;
  bool _isUploadingAvatar = false;

  @override
  void initState() {
    super.initState();
    _conversation = widget.conversation;
    _loadLocalPrefs();
    _refreshConversation();
  }

  Future<void> _loadLocalPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _isMuted = prefs.getBool('chat_muted_${_conversation.id}') ?? false;
        });
      }
    } catch (_) {}
  }

  Future<void> _toggleMuted() async {
    final next = !_isMuted;
    setState(() => _isMuted = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('chat_muted_${_conversation.id}', next);
    } catch (_) {}
  }

  Future<void> _refreshConversation() async {
    if (_conversation.isDraft) return;
    final updated = await _chatService.fetchConversationById(_conversation.id);
    if (updated != null && mounted) {
      setState(() => _conversation = updated);
      widget.onConversationUpdated?.call(updated);
    }
  }

  bool get _isCurrentUserAdmin {
    final currentUserId = AuthService().currentUser?.id;
    if (_conversation.creatorId == currentUserId) return true;
    final me = _conversation.participants.firstWhere(
      (p) => p.userId == currentUserId,
      orElse: () => ChatParticipant(userId: '', fullName: '', email: '', role: '', chatRole: 'MEMBER'),
    );
    return me.chatRole == 'ADMIN';
  }

  List<ChatMessageModel> get _pinnedMessages =>
      widget.messages.where((m) => m.isPinned && !m.isRecalled).toList().reversed.toList();

  List<ChatGalleryImageItem> get _imageGallery {
    final list = <ChatGalleryImageItem>[];
    for (final m in widget.messages) {
      if (m.isRecalled) continue;
      for (final att in m.attachments) {
        if (att.mediaType == 'image') {
          list.add(ChatGalleryImageItem(
            url: att.url,
            name: att.name,
            senderName: m.senderName,
            time: m.timeFormatted,
            messageId: m.numericId,
          ));
        }
      }
    }
    return list.reversed.toList();
  }

  List<ChatAttachment> get _fileAttachments {
    final list = <ChatAttachment>[];
    for (final m in widget.messages) {
      if (m.isRecalled) continue;
      for (final att in m.attachments) {
        if (att.mediaType != 'image') {
          list.add(att);
        }
      }
    }
    return list.reversed.toList();
  }

  // ==========================================
  // GROUP AVATAR, GROUP RENAME & PERSONAL ALIAS
  // ==========================================

  void _openGroupAvatarOptions() {
    if (!_conversation.isGroup) return;
    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141B29) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);

    showModalBottomSheet(
      context: context,
      backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0068FF)),
                title: Text(AppTheme.tr('Chọn ảnh từ thư viện', 'Choose from photo library'), style: TextStyle(color: textCol)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickAndUploadGroupAvatar(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF10B981)),
                title: Text(AppTheme.tr('Chụp ảnh mới', 'Take a photo'), style: TextStyle(color: textCol)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickAndUploadGroupAvatar(ImageSource.camera);
                },
              ),
              if (_conversation.cleanAvatarUrl != null)
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded, color: AppTheme.roseDanger),
                  title: Text(
                    AppTheme.tr('Gỡ ảnh nhóm (dùng ảnh ghép thành viên)', 'Remove group photo (use member cluster)'),
                    style: const TextStyle(color: AppTheme.roseDanger),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    setState(() => _isUploadingAvatar = true);
                    final updated = await _chatService.updateGroupConversation(_conversation.id, removeAvatar: true);
                    if (mounted) {
                      setState(() {
                        _isUploadingAvatar = false;
                        if (updated != null) _conversation = updated;
                      });
                      if (updated != null) widget.onConversationUpdated?.call(updated);
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUploadGroupAvatar(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 900,
        maxHeight: 900,
        imageQuality: 85,
      );
      if (picked == null) return;
      setState(() => _isUploadingAvatar = true);

      final bytes = await picked.readAsBytes();
      final url = await _chatService.uploadGroupAvatar(bytes, picked.name);
      if (url != null) {
        final updated = await _chatService.updateGroupConversation(_conversation.id, avatarUrl: url);
        if (mounted) {
          setState(() {
            _isUploadingAvatar = false;
            if (updated != null) _conversation = updated;
          });
          if (updated != null) {
            widget.onConversationUpdated?.call(updated);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                behavior: SnackBarBehavior.floating,
                backgroundColor: AppTheme.emeraldSuccess,
                content: Text(AppTheme.tr('Đã cập nhật ảnh nhóm.', 'Group photo updated.')),
              ),
            );
          }
        }
      } else if (mounted) {
        setState(() => _isUploadingAvatar = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppTheme.roseDanger,
            content: Text(AppTheme.tr('Không thể cập nhật ảnh nhóm.', 'Unable to update group photo.')),
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  Future<void> _openRenameGroupDialog() async {
    final ctrl = TextEditingController(text: _conversation.originalTitle ?? _conversation.title);
    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141B29) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(AppTheme.tr('Đổi tên nhóm', 'Rename Group'), style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: textCol, fontSize: 14),
          decoration: InputDecoration(
            hintText: AppTheme.tr('Nhập tên nhóm mới...', 'Enter new group name...'),
            hintStyle: TextStyle(color: subCol),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(AppTheme.tr('Hủy', 'Cancel'), style: TextStyle(color: subCol))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0068FF), foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(AppTheme.tr('Lưu', 'Save')),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty) {
      setState(() => _isLoading = true);
      final updated = await _chatService.updateGroupConversation(_conversation.id, title: newName);
      if (mounted) {
        setState(() {
          _isLoading = false;
          if (updated != null) _conversation = updated;
        });
        if (updated != null) {
          widget.onConversationUpdated?.call(updated);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(AppTheme.tr('Đã đổi tên nhóm.', 'Group renamed.')),
            ),
          );
        }
      }
    }
  }

  Future<void> _openEditAliasDialog() async {
    final ctrl = TextEditingController(text: _conversation.customAlias ?? '');
    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141B29) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final result = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppTheme.tr('Đặt tên gợi nhớ', 'Set Nickname'),
          style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppTheme.tr(
                'Tên gợi nhớ chỉ hiển thị với riêng bạn.',
                'This nickname is only visible to you.',
              ),
              style: TextStyle(color: subCol, fontSize: 12),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 80,
              style: TextStyle(color: textCol, fontSize: 14),
              decoration: InputDecoration(
                hintText: _conversation.originalTitle ?? _conversation.title,
                hintStyle: TextStyle(color: subCol),
              ),
            ),
          ],
        ),
        actions: [
          if (_conversation.customAlias != null && _conversation.customAlias!.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: Text(AppTheme.tr('Xóa tên gợi nhớ', 'Clear'), style: const TextStyle(color: AppTheme.roseDanger)),
            ),
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: Text(AppTheme.tr('Hủy', 'Cancel'), style: TextStyle(color: subCol))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0068FF), foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(AppTheme.tr('Lưu', 'Save')),
          ),
        ],
      ),
    );

    if (result == null) return;
    setState(() => _isLoading = true);
    final updated = await _chatService.updateConversationAlias(_conversation.id, result.isEmpty ? null : result);
    if (mounted) {
      setState(() {
        _isLoading = false;
        if (updated != null) _conversation = updated;
      });
      if (updated != null) {
        widget.onConversationUpdated?.call(updated);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              result.isEmpty
                  ? AppTheme.tr('Đã xóa tên gợi nhớ.', 'Nickname cleared.')
                  : AppTheme.tr('Đã lưu tên gợi nhớ.', 'Nickname saved.'),
            ),
          ),
        );
      }
    }
  }

  void _openSearchMessagesSheet() {
    final queryCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final q = queryCtrl.text.trim().toLowerCase();
          final matched = q.isEmpty
              ? <ChatMessageModel>[]
              : widget.messages
                  .where((m) => !m.isRecalled && m.content.toLowerCase().contains(q))
                  .toList()
                  .reversed
                  .toList();

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.78),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              decoration: BoxDecoration(
                color: AppTheme.dynamicSurface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.search_rounded, color: Color(0xFF0068FF), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppTheme.tr('Tìm kiếm tin nhắn', 'Search Messages'),
                          style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: AppTheme.dynamicTextSecondary),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: queryCtrl,
                    autofocus: true,
                    onChanged: (_) => setSheetState(() {}),
                    style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: AppTheme.tr('Nhập từ khóa...', 'Enter keyword...'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: q.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              AppTheme.tr('Nhập từ khóa để tìm tin nhắn', 'Type a keyword to search'),
                              style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 12.5),
                            ),
                          )
                        : matched.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  AppTheme.tr('Không tìm thấy kết quả phù hợp.', 'No matching messages.'),
                                  style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 12.5),
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: matched.length,
                                separatorBuilder: (_, __) => Divider(color: AppTheme.dynamicCardBorder, height: 1),
                                itemBuilder: (_, idx) {
                                  final m = matched[idx];
                                  return ListTile(
                                    dense: true,
                                    onTap: () {
                                      Navigator.of(sheetCtx).pop();
                                      if (m.numericId != null) widget.onJumpToMessage?.call(m.numericId!);
                                    },
                                    leading: ChatUserAvatar(name: m.senderName, avatarUrl: m.senderAvatar, size: 34),
                                    title: Text(m.senderName, style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                                    subtitle: Text(m.content, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 12)),
                                    trailing: Text(m.timeFormatted, style: TextStyle(color: AppTheme.dynamicTextMuted, fontSize: 10.5)),
                                  );
                                },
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

  void _openMediaViewer(int index) {
    final gallery = _imageGallery;
    if (gallery.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatMediaViewerScreen(images: gallery, initialIndex: index),
      ),
    );
  }

  void _showAllMediaGallery() {
    final gallery = _imageGallery;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.82,
        decoration: BoxDecoration(
          color: AppTheme.dynamicSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppTheme.tr('Ảnh đã chia sẻ (${gallery.length})', 'Shared Photos (${gallery.length})'),
                      style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: AppTheme.dynamicTextSecondary),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: gallery.isEmpty
                  ? Center(child: Text(AppTheme.tr('Chưa có ảnh nào', 'No shared photos'), style: TextStyle(color: AppTheme.dynamicTextSecondary)))
                  : GridView.builder(
                      padding: const EdgeInsets.all(10),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 6,
                        mainAxisSpacing: 6,
                      ),
                      itemCount: gallery.length,
                      itemBuilder: (c, i) {
                        final item = gallery[i];
                        return GestureDetector(
                          onTap: () => _openMediaViewer(i),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              resolveChatMediaUrl(item.url) ?? item.url,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: Colors.black12,
                                child: const Icon(Icons.broken_image_outlined),
                              ),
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

  void _showAllFilesGallery() {
    final files = _fileAttachments;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.78,
        decoration: BoxDecoration(
          color: AppTheme.dynamicSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppTheme.tr('Tệp & Tài liệu (${files.length})', 'Shared Files (${files.length})'),
                      style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: AppTheme.dynamicTextSecondary),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: files.isEmpty
                  ? Center(child: Text(AppTheme.tr('Chưa có tệp nào', 'No shared files'), style: TextStyle(color: AppTheme.dynamicTextSecondary)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: files.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (c, i) {
                        final att = files[i];
                        return InkWell(
                          onTap: () async {
                            final uri = Uri.tryParse(resolveChatMediaUrl(att.url) ?? att.url);
                            if (uri != null) {
                              await launchUrl(uri, mode: LaunchMode.externalApplication);
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.dynamicSurfaceRaised,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.dynamicCardBorder),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0068FF).withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    att.mediaType == 'video' ? Icons.videocam_rounded : Icons.insert_drive_file_rounded,
                                    color: const Color(0xFF0068FF),
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(att.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                                      if (att.formattedSize.isNotEmpty)
                                        Text(att.formattedSize, style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 11)),
                                    ],
                                  ),
                                ),
                                Icon(Icons.download_rounded, color: AppTheme.dynamicTextSecondary, size: 19),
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

  void _openAddMembersDialog() {
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> searchResults = [];
    bool searching = false;
    final surface = AppTheme.dynamicSurface;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (context, setDlgState) {
          void doSearch(String q) async {
            if (q.trim().isEmpty) return;
            setDlgState(() => searching = true);
            final res = await _chatService.searchUsers(q);
            if (dlgCtx.mounted) {
              setDlgState(() {
                searchResults = res;
                searching = false;
              });
            }
          }

          return AlertDialog(
            backgroundColor: surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(AppTheme.tr('Thêm thành viên', 'Add Members'), style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700)),
            content: SizedBox(
              width: 310,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: searchCtrl,
                    style: TextStyle(color: textCol, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: AppTheme.tr('Nhập SĐT, Email hoặc tên...', 'Phone, email or name...'),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search_rounded, color: Color(0xFF0068FF)),
                        onPressed: () => doSearch(searchCtrl.text),
                      ),
                    ),
                    onSubmitted: doSearch,
                  ),
                  const SizedBox(height: 10),
                  if (searching)
                    const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: searchResults.length,
                        itemBuilder: (c, i) {
                          final u = searchResults[i];
                          final name = (u['fullName'] ?? '').toString();
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: ChatUserAvatar(name: name, avatarUrl: u['avatarUrl']?.toString(), size: 34),
                            title: Text(name, style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            subtitle: Text((u['phoneNumber'] ?? u['email'] ?? '').toString(), style: TextStyle(color: subCol, fontSize: 11)),
                            trailing: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0068FF),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                              ),
                              onPressed: () async {
                                final ok = await _chatService.addGroupMembers(_conversation.id, [u['id'].toString()]);
                                if (context.mounted && ok) {
                                  Navigator.of(dlgCtx).pop();
                                  _refreshConversation();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(behavior: SnackBarBehavior.floating, content: Text(AppTheme.tr('Đã thêm $name vào nhóm.', 'Added $name to group.'))),
                                  );
                                }
                              },
                              child: Text(AppTheme.tr('Thêm', 'Add'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                            ),
                          );
                        },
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

  void _handleKickMember(ChatParticipant participant) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.dynamicSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(AppTheme.tr('Xóa thành viên', 'Remove Member'), style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
        content: Text(
          AppTheme.tr('Bạn muốn xóa ${participant.fullName} khỏi nhóm?', 'Remove ${participant.fullName} from this group?'),
          style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(AppTheme.tr('Hủy', 'Cancel'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.roseDanger, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _isLoading = true);
              final ok = await _chatService.removeGroupMember(_conversation.id, participant.userId);
              if (mounted) setState(() => _isLoading = false);
              if (ok) _refreshConversation();
            },
            child: Text(AppTheme.tr('Xóa', 'Remove')),
          ),
        ],
      ),
    );
  }

  void _handleToggleRole(ChatParticipant participant) async {
    final newRole = participant.chatRole == 'ADMIN' ? 'MEMBER' : 'ADMIN';
    setState(() => _isLoading = true);
    final ok = await _chatService.updateMemberRole(_conversation.id, participant.userId, newRole);
    if (mounted) setState(() => _isLoading = false);
    if (ok) _refreshConversation();
  }

  void _handleLeaveGroup() {
    final currentUserId = AuthService().currentUser?.id ?? '';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.dynamicSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(AppTheme.tr('Rời khỏi nhóm', 'Leave Group'), style: TextStyle(color: AppTheme.dynamicTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
        content: Text(
          AppTheme.tr('Bạn sẽ không thể xem hoặc nhắn tin trong nhóm này nữa.', 'You will no longer receive messages from this group.'),
          style: TextStyle(color: AppTheme.dynamicTextSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(AppTheme.tr('Ở lại', 'Stay'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.roseDanger, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _chatService.removeGroupMember(_conversation.id, currentUserId);
              if (mounted) Navigator.of(context).pop(true);
            },
            child: Text(AppTheme.tr('Rời nhóm', 'Leave')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0C111C) : const Color(0xFFF3F6FA);
    final surfaceCol = isDark ? const Color(0xFF141B29) : Colors.white;
    final borderCol = isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);
    final currentUserId = AuthService().currentUser?.id;

    final images = _imageGallery;
    final files = _fileAttachments;
    final pinned = _pinnedMessages;

    return Scaffold(
      backgroundColor: bgCol,
      appBar: AppBar(
        backgroundColor: surfaceCol,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: accent, size: 19),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          AppTheme.tr('Tùy chọn trò chuyện', 'Chat Settings'),
          style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
        centerTitle: true,
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.2))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  // 1. Header Profile (Avatar + Name + Edit controls)
                  Column(
                    children: [
                      GestureDetector(
                        onTap: _conversation.isGroup ? _openGroupAvatarOptions : null,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ChatConversationAvatar(
                              conversation: _conversation,
                              size: 80,
                              currentUserId: currentUserId,
                            ),
                            if (_isUploadingAvatar)
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.5),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Center(
                                    child: SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                            if (_conversation.isGroup && !_isUploadingAvatar)
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0068FF),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: bgCol, width: 2),
                                  ),
                                  child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 14),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              _conversation.isCskh
                                  ? AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH')
                                  : _conversation.displayTitle,
                              style: TextStyle(color: textCol, fontSize: 17.5, fontWeight: FontWeight.w800),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          if (_conversation.isGroup) ...[
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: _openRenameGroupDialog,
                              borderRadius: BorderRadius.circular(14),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(Icons.edit_rounded, color: accent, size: 17),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_conversation.customAlias != null &&
                          _conversation.customAlias!.isNotEmpty &&
                          _conversation.originalTitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          '(${_conversation.originalTitle})',
                          style: TextStyle(color: subTextCol, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 3),
                      Text(
                        _conversation.isGroup
                            ? AppTheme.tr('Nhóm · ${_conversation.memberCount} thành viên', 'Group · ${_conversation.memberCount} members')
                            : (_conversation.isCskh
                                ? AppTheme.tr('Hỗ trợ trực tuyến 24/7', '24/7 Live Support')
                                : AppTheme.tr('Cuộc trò chuyện cá nhân', 'Direct conversation')),
                        style: TextStyle(color: subTextCol, fontSize: 12.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // 2. Quick Actions Row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildActionButton(
                        icon: Icons.search_rounded,
                        label: AppTheme.tr('Tìm kiếm', 'Search'),
                        surfaceCol: surfaceCol,
                        borderCol: borderCol,
                        subTextCol: subTextCol,
                        color: accent,
                        onTap: _openSearchMessagesSheet,
                      ),
                      _buildActionButton(
                        icon: _isMuted ? Icons.notifications_off_rounded : Icons.notifications_none_rounded,
                        label: _isMuted ? AppTheme.tr('Đã tắt', 'Muted') : AppTheme.tr('Thông báo', 'Notify'),
                        surfaceCol: surfaceCol,
                        borderCol: borderCol,
                        subTextCol: subTextCol,
                        color: _isMuted ? AppTheme.amberWarning : accent,
                        onTap: _toggleMuted,
                      ),
                      if (_conversation.isGroup)
                        _buildActionButton(
                          icon: Icons.person_add_alt_1_rounded,
                          label: AppTheme.tr('Thêm người', 'Add'),
                          surfaceCol: surfaceCol,
                          borderCol: borderCol,
                          subTextCol: subTextCol,
                          color: accent,
                          onTap: _openAddMembersDialog,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // 3. Customization Card (Rename Group, Group Photo, Personal Nickname / Tên gợi nhớ)
                  if (!_conversation.isCskh) ...[
                    _buildSectionCard(
                      surfaceCol: surfaceCol,
                      borderCol: borderCol,
                      children: [
                        if (_conversation.isGroup) ...[
                          _buildSettingRow(
                            icon: Icons.drive_file_rename_outline_rounded,
                            color: accent,
                            title: AppTheme.tr('Đổi tên nhóm', 'Rename group'),
                            trailingText: _conversation.originalTitle ?? _conversation.title,
                            textCol: textCol,
                            subCol: subTextCol,
                            onTap: _openRenameGroupDialog,
                          ),
                          Divider(color: borderCol, height: 1),
                          _buildSettingRow(
                            icon: Icons.photo_camera_outlined,
                            color: const Color(0xFF10B981),
                            title: AppTheme.tr('Đổi ảnh đại diện nhóm', 'Change group photo'),
                            textCol: textCol,
                            subCol: subTextCol,
                            onTap: _openGroupAvatarOptions,
                          ),
                          Divider(color: borderCol, height: 1),
                        ],
                        _buildSettingRow(
                          icon: Icons.badge_outlined,
                          color: const Color(0xFF8B5CF6),
                          title: AppTheme.tr('Đặt tên gợi nhớ', 'Set nickname'),
                          trailingText: _conversation.customAlias ?? AppTheme.tr('Chưa đặt', 'Not set'),
                          textCol: textCol,
                          subCol: subTextCol,
                          onTap: _openEditAliasDialog,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],

                  // 4. Pinned Messages + Shared Media & Files
                  _buildSectionCard(
                    surfaceCol: surfaceCol,
                    borderCol: borderCol,
                    children: [
                      _buildSettingRow(
                        icon: Icons.push_pin_rounded,
                        color: const Color(0xFFF59E0B),
                        title: AppTheme.tr('Tin nhắn đã ghim', 'Pinned messages'),
                        trailingText: '${pinned.length}',
                        textCol: textCol,
                        subCol: subTextCol,
                        onTap: () {
                          if (pinned.isNotEmpty && pinned.first.numericId != null) {
                            widget.onJumpToMessage?.call(pinned.first.numericId!);
                          }
                        },
                      ),
                      Divider(color: borderCol, height: 1),
                      _buildSettingRow(
                        icon: Icons.photo_library_outlined,
                        color: accent,
                        title: AppTheme.tr('Ảnh đã gửi', 'Shared photos'),
                        trailingText: '${images.length}',
                        textCol: textCol,
                        subCol: subTextCol,
                        onTap: _showAllMediaGallery,
                      ),
                      if (images.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: SizedBox(
                            height: 66,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: images.length > 6 ? 6 : images.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 8),
                              itemBuilder: (_, i) => GestureDetector(
                                onTap: () => _openMediaViewer(i),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.network(
                                    resolveChatMediaUrl(images[i].url) ?? images[i].url,
                                    width: 66,
                                    height: 66,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      width: 66,
                                      height: 66,
                                      color: Colors.black12,
                                      child: const Icon(Icons.broken_image_outlined, size: 20),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Divider(color: borderCol, height: 1),
                      _buildSettingRow(
                        icon: Icons.folder_outlined,
                        color: const Color(0xFF10B981),
                        title: AppTheme.tr('Tệp & Tài liệu', 'Shared files'),
                        trailingText: '${files.length}',
                        textCol: textCol,
                        subCol: subTextCol,
                        onTap: _showAllFilesGallery,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 5. Group Members Section
                  if (_conversation.isGroup) ...[
                    _buildSectionCard(
                      surfaceCol: surfaceCol,
                      borderCol: borderCol,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  AppTheme.tr(
                                    'Thành viên nhóm (${_conversation.participants.length})',
                                    'Group Members (${_conversation.participants.length})',
                                  ),
                                  style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _openAddMembersDialog,
                                icon: Icon(Icons.person_add_alt_1_rounded, size: 16, color: accent),
                                label: Text(AppTheme.tr('Thêm', 'Add'), style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
                              ),
                            ],
                          ),
                        ),
                        Divider(color: borderCol, height: 1),
                        ..._conversation.participants.map((p) {
                          final isMe = p.userId == currentUserId;
                          return ListTile(
                            dense: true,
                            leading: ChatUserAvatar(name: p.fullName, avatarUrl: p.avatarUrl, size: 38),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    isMe ? '${p.fullName} (${AppTheme.tr("Bạn", "You")})' : p.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                if (p.chatRole == 'ADMIN') ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      AppTheme.tr('Trưởng nhóm', 'Admin'),
                                      style: TextStyle(color: accent, fontSize: 9.5, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Text(
                              p.phoneNumber?.isNotEmpty == true ? p.phoneNumber! : p.email,
                              style: TextStyle(color: subTextCol, fontSize: 11),
                            ),
                            trailing: (!isMe)
                                ? PopupMenuButton<String>(
                                    icon: Icon(Icons.more_vert_rounded, color: subTextCol, size: 18),
                                    onSelected: (val) async {
                                      if (val == 'role') _handleToggleRole(p);
                                      if (val == 'kick') _handleKickMember(p);
                                      if (val == 'report') {
                                        ReportContentSheet.show(
                                          context,
                                          targetType: 'USER',
                                          targetId: p.userId,
                                          targetUserId: p.userId,
                                          conversationId: _conversation.id,
                                          title: AppTheme.tr('Báo cáo thành viên', 'Report Member'),
                                          subtitle: p.fullName,
                                        );
                                      }
                                      if (val == 'block') {
                                        await _confirmBlockUser(p.userId, p.fullName);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      if (_isCurrentUserAdmin) ...[
                                        PopupMenuItem(
                                          value: 'role',
                                          child: Text(
                                            p.chatRole == 'ADMIN'
                                                ? AppTheme.tr('Gỡ quyền trưởng nhóm', 'Remove admin')
                                                : AppTheme.tr('Bổ nhiệm trưởng nhóm', 'Make admin'),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'kick',
                                          child: Text(
                                            AppTheme.tr('Xóa khỏi nhóm', 'Remove from group'),
                                            style: const TextStyle(color: AppTheme.roseDanger),
                                          ),
                                        ),
                                      ],
                                      if (p.role.toUpperCase() != 'ADMIN' && p.role.toUpperCase() != 'CSKH') ...[
                                        PopupMenuItem(
                                          value: 'block',
                                          child: Text(
                                            AppTheme.tr('Chặn người này', 'Block user'),
                                            style: const TextStyle(color: AppTheme.roseDanger),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'report',
                                          child: Text(
                                            AppTheme.tr('Báo cáo vi phạm', 'Report user'),
                                            style: const TextStyle(color: AppTheme.roseDanger),
                                          ),
                                        ),
                                      ],
                                    ],
                                  )
                                : null,
                          );
                        }),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Report Group button
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.amber.shade700,
                          side: BorderSide(color: Colors.amber.withValues(alpha: 0.5)),
                          backgroundColor: surfaceCol,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: () {
                          ReportContentSheet.show(
                            context,
                            targetType: 'CONVERSATION',
                            targetId: _conversation.id,
                            conversationId: _conversation.id,
                            title: AppTheme.tr('Báo cáo nhóm', 'Report Group'),
                            subtitle: _conversation.displayTitle,
                          );
                        },
                        icon: const Icon(Icons.flag_outlined, size: 18),
                        label: Text(AppTheme.tr('Báo cáo nhóm này', 'Report Group'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Leave group button
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.roseDanger,
                          side: BorderSide(color: AppTheme.roseDanger.withValues(alpha: 0.45)),
                          backgroundColor: surfaceCol,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: _handleLeaveGroup,
                        icon: const Icon(Icons.logout_rounded, size: 18),
                        label: Text(AppTheme.tr('Rời khỏi nhóm', 'Leave Group'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],

                  // 6. Privacy & Safety Section for Direct 1-1 chats (non-CSKH)
                  if (_conversation.isDirect && !_conversation.isCskh) ...[
                    _buildDirectSafetySection(surfaceCol, borderCol, textCol, subTextCol, currentUserId),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _buildDirectSafetySection(
    Color surfaceCol,
    Color borderCol,
    Color textCol,
    Color subTextCol,
    String? currentUserId,
  ) {
    final partner = _conversation.participants
        .where((p) => p.userId != currentUserId)
        .cast<ChatParticipant?>()
        .firstOrNull;
    final partnerId = partner?.userId ?? _conversation.draftTargetUserId;
    final partnerName = partner?.fullName ?? _conversation.displayTitle;
    if (partnerId == null || partnerId.isEmpty) return const SizedBox.shrink();

    return _buildSectionCard(
      surfaceCol: surfaceCol,
      borderCol: borderCol,
      children: [
        _buildSettingRow(
          icon: _conversation.blockedByMe ? Icons.lock_open_rounded : Icons.block_rounded,
          color: AppTheme.roseDanger,
          title: _conversation.blockedByMe
              ? AppTheme.tr('Bỏ chặn người dùng này', 'Unblock this user')
              : AppTheme.tr('Chặn người dùng này', 'Block this user'),
          textCol: AppTheme.roseDanger,
          subCol: subTextCol,
          onTap: () async {
            if (_conversation.blockedByMe) {
              final res = await ModerationService().unblockUser(partnerId);
              if (!mounted) return;
              if (res['success'] == true) {
                setState(() => _conversation = _conversation.copyWith(blockedByMe: false));
                widget.onConversationUpdated?.call(_conversation);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(AppTheme.tr('Đã bỏ chặn $partnerName', 'Unblocked $partnerName')),
                    backgroundColor: AppTheme.emeraldSuccess,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            } else {
              await _confirmBlockUser(partnerId, partnerName);
            }
          },
        ),
        Divider(color: borderCol, height: 1),
        _buildSettingRow(
          icon: Icons.flag_outlined,
          color: Colors.amber.shade700,
          title: AppTheme.tr('Báo cáo người dùng', 'Report user'),
          textCol: textCol,
          subCol: subTextCol,
          onTap: () {
            ReportContentSheet.show(
              context,
              targetType: 'USER',
              targetId: partnerId,
              targetUserId: partnerId,
              conversationId: _conversation.id,
              title: AppTheme.tr('Báo cáo người dùng', 'Report User'),
              subtitle: partnerName,
            );
          },
        ),
        Divider(color: borderCol, height: 1),
        _buildSettingRow(
          icon: Icons.shield_outlined,
          color: AppTheme.brandBlue,
          title: AppTheme.tr('Danh sách đã chặn', 'Blocked Users'),
          textCol: textCol,
          subCol: subTextCol,
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const BlockedUsersScreen()),
            );
            _refreshConversation();
          },
        ),
      ],
    );
  }

  Future<void> _confirmBlockUser(String targetUserId, String targetName) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppTheme.tr('Chặn $targetName?', 'Block $targetName?')),
        content: Text(
          AppTheme.tr(
            'Người này sẽ không thể nhắn tin riêng cho bạn, không thể thêm bạn vào nhóm và tin nhắn của họ trong nhóm chung sẽ bị ẩn.',
            'This user will not be able to message you, add you to groups, and their messages in shared groups will be hidden.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppTheme.tr('Hủy', 'Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.roseDanger, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppTheme.tr('Chặn', 'Block')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await ModerationService().blockUser(targetUserId);
    if (!mounted) return;
    if (res['success'] == true) {
      if (_conversation.isDirect) {
        setState(() => _conversation = _conversation.copyWith(blockedByMe: true));
        widget.onConversationUpdated?.call(_conversation);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr('Đã chặn $targetName', 'Blocked $targetName')),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? AppTheme.tr('Không thể chặn người dùng', 'Failed to block user')),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color surfaceCol,
    required Color borderCol,
    required Color subTextCol,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: surfaceCol,
                border: Border.all(color: borderCol),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(color: subTextCol, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard({
    required Color surfaceCol,
    required Color borderCol,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: surfaceCol,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
      ),
      child: Column(children: children),
    );
  }

  Widget _buildSettingRow({
    required IconData icon,
    required Color color,
    required String title,
    String? trailingText,
    required Color textCol,
    required Color subCol,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title, style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
            if (trailingText != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                  trailingText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: subCol, fontSize: 12),
                ),
              ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: subCol, size: 18),
          ],
        ),
      ),
    );
  }
}
