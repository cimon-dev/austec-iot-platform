import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../models/conversation_item.dart';
import '../services/chat_service.dart';
import '../widgets/chat_avatar_widget.dart';
import 'chat_room_screen.dart';

class ChatHubScreen extends StatefulWidget {
  final Function(ProductItem)? onConsultProduct;
  final ChatDeviceItem? prefilledDevice;
  final String? prefilledPrompt;

  const ChatHubScreen({
    super.key,
    this.onConsultProduct,
    this.prefilledDevice,
    this.prefilledPrompt,
  });

  @override
  State<ChatHubScreen> createState() => _ChatHubScreenState();
}

class _ChatHubScreenState extends State<ChatHubScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _filterCtrl = TextEditingController();

  List<ConversationItem> _conversations = [];
  bool _isLoading = true;
  String _filterQuery = '';

  @override
  void initState() {
    super.initState();
    _loadConversations();

    if (widget.prefilledDevice != null || (widget.prefilledPrompt != null && widget.prefilledPrompt!.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openCskhChat(initialDevice: widget.prefilledDevice, prompt: widget.prefilledPrompt);
      });
    }
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadConversations() async {
    final list = await _chatService.fetchConversations();
    if (!mounted) return;
    setState(() {
      _conversations = list;
      _isLoading = false;
    });
  }

  void _openChatRoom(ConversationItem conversation, {ChatDeviceItem? device, String? prompt}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatRoomScreen(
          conversation: conversation,
          initialDevice: device,
          initialPrompt: prompt,
        ),
      ),
    );
    _loadConversations();
  }

  void _openCskhChat({ChatDeviceItem? initialDevice, String? prompt}) {
    final cskh = _conversations.firstWhere(
      (c) => c.isCskh,
      orElse: () => ConversationItem(
        id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
        type: 'CSKH',
        title: AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH'),
        lastMessage: AppTheme.tr(
          'Kỹ thuật viên Austec luôn sẵn sàng hỗ trợ trực tuyến 24/7.',
          'Austec technical support is ready to help you 24/7.',
        ),
      ),
    );
    _openChatRoom(cskh, device: initialDevice, prompt: prompt);
  }

  void _openNewDirectChatDialog() {
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> searchResults = [];
    bool searching = false;

    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF283244) : AppTheme.lightBorder;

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
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: cardBorder),
            ),
            title: Row(
              children: [
                const Icon(Icons.person_search_rounded, color: Color(0xFF0068FF), size: 21),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppTheme.tr('Nhắn tin mới', 'New Direct Chat'),
                    style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: searchCtrl,
                    style: TextStyle(color: textCol, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: AppTheme.tr('Nhập SĐT, Email hoặc tên...', 'Phone, Email or name...'),
                      hintStyle: TextStyle(color: subTextCol, fontSize: 12.5),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search_rounded, color: Color(0xFF0068FF)),
                        onPressed: () => doSearch(searchCtrl.text),
                      ),
                    ),
                    onSubmitted: doSearch,
                  ),
                  const SizedBox(height: 10),
                  if (searching)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0068FF)),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: searchResults.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                AppTheme.tr('Tìm theo số điện thoại hoặc email để bắt đầu', 'Search by phone or email to start'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: subTextCol, fontSize: 12),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: searchResults.length,
                              itemBuilder: (c, i) {
                                final u = searchResults[i];
                                final name = (u['fullName'] ?? 'Người dùng').toString();
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: ChatUserAvatar(
                                    name: name,
                                    avatarUrl: u['avatarUrl']?.toString(),
                                    size: 38,
                                  ),
                                  title: Text(name, style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600)),
                                  subtitle: Text(
                                    (u['phoneNumber'] ?? u['email'] ?? '').toString(),
                                    style: TextStyle(color: subTextCol, fontSize: 11),
                                  ),
                                  trailing: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF0068FF),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      minimumSize: Size.zero,
                                    ),
                                    onPressed: () {
                                      Navigator.of(dlgCtx).pop();
                                      final draftConv = ConversationItem(
                                        id: 'draft_${u['id']}',
                                        type: 'DIRECT',
                                        title: name,
                                        avatarUrl: u['avatarUrl']?.toString(),
                                        isDraft: true,
                                        draftTargetUserId: u['id'].toString(),
                                      );
                                      _openChatRoom(draftConv);
                                    },
                                    child: Text(AppTheme.tr('Nhắn', 'Chat'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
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

  void _openCreateGroupDialog() {
    final titleCtrl = TextEditingController();
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> searchResults = [];
    final List<Map<String, dynamic>> selectedMembers = [];
    Uint8List? pickedAvatarBytes;
    String? pickedAvatarName;
    bool searching = false;
    bool creatingGroup = false;

    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF283244) : AppTheme.lightBorder;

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

          Future<void> pickGroupPhoto() async {
            final picker = ImagePicker();
            final picked = await picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: 800,
              maxHeight: 800,
              imageQuality: 85,
            );
            if (picked != null) {
              final bytes = await picked.readAsBytes();
              setDlgState(() {
                pickedAvatarBytes = bytes;
                pickedAvatarName = picked.name;
              });
            }
          }

          return AlertDialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: cardBorder),
            ),
            title: Row(
              children: [
                const Icon(Icons.group_add_rounded, color: Color(0xFF0068FF), size: 21),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppTheme.tr('Tạo nhóm mới', 'Create Group'),
                    style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Group avatar picker + Group title
                    Row(
                      children: [
                        GestureDetector(
                          onTap: creatingGroup ? null : pickGroupPhoto,
                          child: Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF0068FF).withValues(alpha: 0.12),
                              border: Border.all(color: const Color(0xFF0068FF).withValues(alpha: 0.35)),
                            ),
                            child: pickedAvatarBytes != null
                                ? ClipOval(child: Image.memory(pickedAvatarBytes!, fit: BoxFit.cover))
                                : const Icon(Icons.add_a_photo_outlined, color: Color(0xFF0068FF), size: 22),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: titleCtrl,
                            style: TextStyle(color: textCol, fontSize: 13),
                            decoration: InputDecoration(
                              hintText: AppTheme.tr('Đặt tên nhóm...', 'Group name...'),
                              hintStyle: TextStyle(color: subTextCol, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (selectedMembers.isNotEmpty) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: selectedMembers.map((m) {
                          return Chip(
                            backgroundColor: const Color(0xFF0068FF).withValues(alpha: 0.12),
                            side: BorderSide(color: const Color(0xFF0068FF).withValues(alpha: 0.3)),
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            label: Text(
                              (m['fullName'] ?? '').toString(),
                              style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                            deleteIcon: Icon(Icons.close_rounded, size: 14, color: subTextCol),
                            onDeleted: () => setDlgState(() => selectedMembers.remove(m)),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                    ],

                    TextField(
                      controller: searchCtrl,
                      style: TextStyle(color: textCol, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: AppTheme.tr('Tìm thành viên (SĐT/Email)...', 'Find members...'),
                        hintStyle: TextStyle(color: subTextCol, fontSize: 12),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.search_rounded, color: Color(0xFF0068FF)),
                          onPressed: () => doSearch(searchCtrl.text),
                        ),
                      ),
                      onSubmitted: doSearch,
                    ),
                    const SizedBox(height: 8),

                    if (searching)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0068FF)),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 150),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: searchResults.length,
                          itemBuilder: (c, i) {
                            final u = searchResults[i];
                            final isAdded = selectedMembers.any((m) => m['id'] == u['id']);
                            final name = (u['fullName'] ?? '').toString();
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: ChatUserAvatar(name: name, avatarUrl: u['avatarUrl']?.toString(), size: 34),
                              title: Text(name, style: TextStyle(color: textCol, fontSize: 12.5, fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                (u['phoneNumber'] ?? u['email'] ?? '').toString(),
                                style: TextStyle(color: subTextCol, fontSize: 10.5),
                              ),
                              trailing: IconButton(
                                icon: Icon(
                                  isAdded ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                                  color: isAdded ? const Color(0xFF0068FF) : subTextCol,
                                  size: 22,
                                ),
                                onPressed: () {
                                  setDlgState(() {
                                    if (isAdded) {
                                      selectedMembers.removeWhere((m) => m['id'] == u['id']);
                                    } else {
                                      selectedMembers.add(u);
                                    }
                                  });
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
            actions: [
              TextButton(
                onPressed: creatingGroup ? null : () => Navigator.of(dlgCtx).pop(),
                child: Text(AppTheme.tr('Hủy', 'Cancel'), style: TextStyle(color: subTextCol)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0068FF),
                  foregroundColor: Colors.white,
                  elevation: 0,
                ),
                onPressed: creatingGroup
                    ? null
                    : () async {
                        final title = titleCtrl.text.trim();
                        if (title.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(AppTheme.tr('Vui lòng nhập tên nhóm.', 'Please enter a group name.')),
                          ));
                          return;
                        }
                        if (selectedMembers.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(AppTheme.tr('Chọn ít nhất 1 thành viên.', 'Select at least 1 member.')),
                          ));
                          return;
                        }

                        setDlgState(() => creatingGroup = true);
                        try {
                          String? uploadedAvatar;
                          if (pickedAvatarBytes != null) {
                            uploadedAvatar = await _chatService.uploadGroupAvatar(
                              pickedAvatarBytes!,
                              pickedAvatarName ?? 'group_avatar.jpg',
                            );
                          }
                          final memberIds = selectedMembers.map((m) => m['id'].toString()).toList();
                          final convId = await _chatService.createGroupChat(
                            title,
                            memberIds,
                            avatarUrl: uploadedAvatar,
                          );
                          if (context.mounted && convId != null) {
                            Navigator.of(dlgCtx).pop();
                            final conv = await _chatService.fetchConversationById(convId);
                            if (conv != null && mounted) {
                              _openChatRoom(conv);
                            }
                          } else if (dlgCtx.mounted) {
                            setDlgState(() => creatingGroup = false);
                          }
                        } catch (_) {
                          if (dlgCtx.mounted) setDlgState(() => creatingGroup = false);
                        }
                      },
                child: creatingGroup
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(AppTheme.tr('Tạo nhóm', 'Create'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? const Color(0xFF0C111C) : const Color(0xFFF3F6FA);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);
    final currentUserId = AuthService().currentUser?.id;

    final cskhConv = _conversations.firstWhere(
      (c) => c.isCskh,
      orElse: () => ConversationItem(
        id: 'cskh-conv-${currentUserId ?? "usr-default"}',
        type: 'CSKH',
        title: AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH'),
        lastMessage: AppTheme.tr(
          'Kỹ thuật viên Austec sẵn sàng hỗ trợ trực tuyến 24/7.',
          'Austec support is ready to help you 24/7.',
        ),
      ),
    );

    final q = _filterQuery.trim().toLowerCase();
    final otherConversations = _conversations.where((c) {
      if (c.isCskh) return false;
      if (q.isEmpty) return true;
      return c.displayTitle.toLowerCase().contains(q) ||
          (c.originalTitle ?? '').toLowerCase().contains(q) ||
          (c.lastMessage ?? '').toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: bgCol,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadConversations,
          color: accent,
          backgroundColor: cardBg,
          child: CustomScrollView(
            slivers: [
              // 1. Header + Quick Actions + Search Filter
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              AppTheme.tr('Tin nhắn', 'Messages'),
                              style: TextStyle(color: textCol, fontSize: 22, fontWeight: FontWeight.w800),
                            ),
                          ),
                          _buildHeaderIconBtn(
                            icon: Icons.person_add_alt_1_rounded,
                            tooltip: AppTheme.tr('Nhắn tin mới', 'New chat'),
                            bg: accent.withValues(alpha: isDark ? 0.16 : 0.1),
                            color: accent,
                            onTap: _openNewDirectChatDialog,
                          ),
                          const SizedBox(width: 8),
                          _buildHeaderIconBtn(
                            icon: Icons.group_add_rounded,
                            tooltip: AppTheme.tr('Tạo nhóm mới', 'New group'),
                            bg: const Color(0xFF0068FF),
                            color: Colors.white,
                            onTap: _openCreateGroupDialog,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Clean Search Input
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: cardBorder),
                        ),
                        child: Theme(
                          data: Theme.of(context).copyWith(inputDecorationTheme: const InputDecorationTheme()),
                          child: TextField(
                            controller: _filterCtrl,
                            onChanged: (v) => setState(() => _filterQuery = v),
                            style: TextStyle(color: textCol, fontSize: 13.5),
                            decoration: InputDecoration(
                              hintText: AppTheme.tr('Tìm kiếm cuộc trò chuyện...', 'Search conversations...'),
                              hintStyle: TextStyle(color: subTextCol, fontSize: 13),
                              icon: Icon(Icons.search_rounded, color: subTextCol, size: 19),
                              suffixIcon: _filterQuery.isNotEmpty
                                  ? IconButton(
                                      icon: Icon(Icons.close_rounded, color: subTextCol, size: 17),
                                      onPressed: () {
                                        _filterCtrl.clear();
                                        setState(() => _filterQuery = '');
                                      },
                                    )
                                  : null,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 2. Pinned CSKH Support Banner
              if (q.isEmpty || 'hỗ trợ cskh austec support'.contains(q))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                    child: InkWell(
                      onTap: () => _openCskhChat(),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF152238) : const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFF0068FF).withValues(alpha: isDark ? 0.35 : 0.22),
                          ),
                        ),
                        child: Row(
                          children: [
                            ChatConversationAvatar(
                              conversation: cskhConv,
                              size: 48,
                              currentUserId: currentUserId,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0068FF),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          '24/7',
                                          style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    cskhConv.lastMessage ?? AppTheme.tr('Sẵn sàng hỗ trợ trực tuyến', 'Online support ready'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: subTextCol, fontSize: 12.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (cskhConv.timeFormatted.isNotEmpty)
                                  Text(cskhConv.timeFormatted, style: TextStyle(color: subTextCol, fontSize: 11)),
                                if (cskhConv.unreadCount > 0) ...[
                                  const SizedBox(height: 4),
                                  _buildUnreadBadge(cskhConv.unreadCount),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // 3. Section label
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Text(
                    AppTheme.tr('Cuộc trò chuyện gần đây', 'Recent Conversations'),
                    style: TextStyle(color: subTextCol, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),

              // 4. Conversations list
              if (_isLoading)
                SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: accent)),
                )
              else if (otherConversations.isEmpty)
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: cardBorder),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.forum_outlined, color: subTextCol.withValues(alpha: 0.45), size: 42),
                        const SizedBox(height: 10),
                        Text(
                          q.isNotEmpty
                              ? AppTheme.tr('Không tìm thấy cuộc trò chuyện nào', 'No matching conversations')
                              : AppTheme.tr('Chưa có cuộc trò chuyện riêng nào', 'No private conversations yet'),
                          style: TextStyle(color: textCol, fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          AppTheme.tr(
                            'Chạm biểu tượng ở góc trên để nhắn tin 1-1 hoặc tạo nhóm gia đình.',
                            'Tap the top buttons to start a direct chat or create a group.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: subTextCol, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _buildConversationTile(
                      otherConversations[index],
                      isDark,
                      cardBg,
                      cardBorder,
                      textCol,
                      subTextCol,
                      accent,
                      currentUserId,
                    ),
                    childCount: otherConversations.length,
                  ),
                ),

              const SliverToBoxAdapter(child: SizedBox(height: 84)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderIconBtn({
    required IconData icon,
    required String tooltip,
    required Color bg,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
      ),
    );
  }

  Widget _buildUnreadBadge(int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      constraints: const BoxConstraints(minWidth: 19, minHeight: 19),
      decoration: BoxDecoration(
        color: AppTheme.roseDanger,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: Text(
          count > 99 ? '99+' : '$count',
          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildConversationTile(
    ConversationItem item,
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textCol,
    Color subTextCol,
    Color accent,
    String? currentUserId,
  ) {
    final hasUnread = item.unreadCount > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3.5),
      child: Material(
        color: cardBg,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: () => _openChatRoom(item),
          borderRadius: BorderRadius.circular(15),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: cardBorder),
            ),
            child: Row(
              children: [
                ChatConversationAvatar(
                  conversation: item,
                  size: 48,
                  currentUserId: currentUserId,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textCol,
                                fontSize: 14,
                                fontWeight: hasUnread ? FontWeight.w800 : FontWeight.w600,
                              ),
                            ),
                          ),
                          if (item.isGroup) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${item.memberCount} TV',
                                style: TextStyle(color: accent, fontSize: 9.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.lastMessage?.isNotEmpty == true
                            ? item.lastMessage!
                            : AppTheme.tr('Bắt đầu cuộc trò chuyện...', 'Start chatting...'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: hasUnread ? textCol : subTextCol,
                          fontSize: 12.5,
                          fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      item.timeFormatted,
                      style: TextStyle(
                        color: hasUnread ? accent : subTextCol,
                        fontSize: 11,
                        fontWeight: hasUnread ? FontWeight.w700 : FontWeight.normal,
                      ),
                    ),
                    if (hasUnread) ...[
                      const SizedBox(height: 5),
                      _buildUnreadBadge(item.unreadCount),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
