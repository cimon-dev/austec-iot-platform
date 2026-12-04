import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../cskh/domain/entities/chat_device_item.dart';
import '../models/conversation_item.dart';
import '../services/chat_service.dart';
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
  final TextEditingController _searchController = TextEditingController();

  List<ConversationItem> _conversations = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadConversations();

    // Nếu có prefilledDevice hoặc prompt từ gian hàng / thiết bị, tự động mở phòng CSKH
    if (widget.prefilledDevice != null || (widget.prefilledPrompt != null && widget.prefilledPrompt!.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openCskhChat(initialDevice: widget.prefilledDevice, prompt: widget.prefilledPrompt);
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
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
    // Khi quay lại danh sách, reload lại danh sách cuộc trò chuyện
    _loadConversations();
  }

  void _openCskhChat({ChatDeviceItem? initialDevice, String? prompt}) {
    final cskh = _conversations.firstWhere(
      (c) => c.isCskh,
      orElse: () => ConversationItem(
        id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
        type: 'CSKH',
        title: AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC 24/7', 'AUSTEC 24/7 TECHNICAL SUPPORT'),
        avatarUrl: '',
        lastMessage: AppTheme.tr(
          'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.',
          'Hello! Austec technical support is ready to help you 24/7.',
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
    final cardBg = isDark ? AppTheme.surfaceDark : Colors.white;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (context, setDlgState) {
          void doSearch(String q) async {
            if (q.trim().isEmpty) return;
            setDlgState(() => searching = true);
            final res = await _chatService.searchUsers(q);
            setDlgState(() {
              searchResults = res;
              searching = false;
            });
          }

          return AlertDialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cardBorder),
            ),
            title: Row(
              children: [
                Icon(Icons.person_search_rounded, color: textCol, size: 20),
                const SizedBox(width: 8),
                Text(AppTheme.tr("Tìm người dùng để nhắn tin", "Find user to message"), style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: searchCtrl,
                    style: TextStyle(color: textCol, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: AppTheme.tr("Nhập Số điện thoại hoặc Email...", "Enter Phone or Email..."),
                      hintStyle: TextStyle(color: subTextCol, fontSize: 11.5),
                      suffixIcon: IconButton(
                        icon: Icon(Icons.search, color: textCol),
                        onPressed: () => doSearch(searchCtrl.text),
                      ),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF1E2024) : const Color(0xFFF4F4F5),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                    ),
                    onSubmitted: doSearch,
                  ),
                  const SizedBox(height: 10),
                  if (searching)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: CircularProgressIndicator(strokeWidth: 2, color: textCol),
                    )
                  else ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: searchResults.length,
                        itemBuilder: (c, i) {
                          final u = searchResults[i];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(u['fullName'] ?? '', style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold)),
                            subtitle: Text(u['phoneNumber'] ?? u['email'] ?? '', style: TextStyle(color: subTextCol, fontSize: 10.5)),
                            trailing: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.brandBlue,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              ),
                              onPressed: () {
                                Navigator.of(dlgCtx).pop();
                                final draftConv = ConversationItem(
                                  id: 'draft_${u['id']}',
                                  type: 'DIRECT',
                                  title: u['fullName'] ?? 'Người dùng Austec',
                                  avatarUrl: u['avatarUrl'],
                                  isDraft: true,
                                  draftTargetUserId: u['id'].toString(),
                                );
                                _openChatRoom(draftConv);
                              },
                              child: Text(AppTheme.tr("Nhắn tin", "Chat"), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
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
    bool searching = false;
    bool creatingGroup = false;

    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceDark : Colors.white;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (context, setDlgState) {
          void doSearch(String q) async {
            if (q.trim().isEmpty) return;
            setDlgState(() => searching = true);
            final res = await _chatService.searchUsers(q);
            setDlgState(() {
              searchResults = res;
              searching = false;
            });
          }

          return AlertDialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cardBorder),
            ),
            title: Row(
              children: [
                Icon(Icons.group_add_rounded, color: textCol, size: 20),
                const SizedBox(width: 8),
                Text(AppTheme.tr("Tạo nhóm trò chuyện mới", "Create New Group Chat"), style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      style: TextStyle(color: textCol, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: AppTheme.tr(
                          "Đặt tên nhóm (VD: Gia đình, Kỹ thuật công trình...)",
                          "Group name (e.g., Family, Technicians...)",
                        ),
                        hintStyle: TextStyle(color: subTextCol, fontSize: 11),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF1E2024) : const Color(0xFFF4F4F5),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Thành viên đã chọn
                    if (selectedMembers.isNotEmpty) ...[
                      Text("Đã chọn:", style: TextStyle(color: subTextCol, fontSize: 10.5, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: selectedMembers.map((m) {
                          return Chip(
                            backgroundColor: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
                            side: BorderSide(color: cardBorder),
                            padding: EdgeInsets.zero,
                            label: Text(m['fullName'] ?? '', style: TextStyle(color: textCol, fontSize: 10)),
                            deleteIcon: Icon(Icons.close, size: 12, color: subTextCol),
                            onDeleted: () {
                              setDlgState(() => selectedMembers.remove(m));
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // Tìm kiếm để thêm thành viên
                    TextField(
                      controller: searchCtrl,
                      style: TextStyle(color: textCol, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: AppTheme.tr("Tìm thành viên theo SĐT hoặc Email...", "Search member by phone or email..."),
                        hintStyle: TextStyle(color: subTextCol, fontSize: 11),
                        suffixIcon: IconButton(
                          icon: Icon(Icons.search, color: textCol),
                          onPressed: () => doSearch(searchCtrl.text),
                        ),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF1E2024) : const Color(0xFFF4F4F5),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      ),
                      onSubmitted: doSearch,
                    ),
                    const SizedBox(height: 8),

                    if (searching)
                      Center(child: Padding(padding: const EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2, color: textCol)))
                    else ...[
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 140),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: searchResults.length,
                          itemBuilder: (c, i) {
                            final u = searchResults[i];
                            final isAdded = selectedMembers.any((m) => m['id'] == u['id']);
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(u['fullName'] ?? '', style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold)),
                              subtitle: Text(u['phoneNumber'] ?? u['email'] ?? '', style: TextStyle(color: subTextCol, fontSize: 10)),
                              trailing: IconButton(
                                icon: Icon(
                                  isAdded ? Icons.check_circle : Icons.add_circle_outline,
                                  color: isAdded ? AppTheme.brandBlue : textCol,
                                  size: 20,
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
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: creatingGroup ? null : () => Navigator.of(dlgCtx).pop(),
                child: Text(AppTheme.tr("Hủy", "Cancel"), style: TextStyle(color: subTextCol)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: creatingGroup
                    ? null
                    : () async {
                        final title = titleCtrl.text.trim();
                        if (title.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(AppTheme.tr("Vui lòng đặt tên cho nhóm!", "Please enter a group name!")),
                          ));
                          return;
                        }
                        if (selectedMembers.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(AppTheme.tr("Vui lòng chọn ít nhất 1 thành viên!", "Please select at least 1 member!")),
                          ));
                          return;
                        }

                        setDlgState(() => creatingGroup = true);
                        try {
                          final memberIds = selectedMembers.map((m) => m['id'].toString()).toList();
                          final convId = await _chatService.createGroupChat(title, memberIds);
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
                    : Text(AppTheme.tr("Tạo nhóm", "Create Group"), style: const TextStyle(fontWeight: FontWeight.bold)),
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
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    // Tách riêng CSKH conversation và danh sách các cuộc trò chuyện khác
    final cskhConv = _conversations.firstWhere(
      (c) => c.isCskh,
      orElse: () => ConversationItem(
        id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
        type: 'CSKH',
        title: AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC 24/7', 'AUSTEC 24/7 TECHNICAL SUPPORT'),
        avatarUrl: '',
        lastMessage: AppTheme.tr(
          'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.',
          'Hello! Austec technical support is ready to help you 24/7.',
        ),
      ),
    );

    final otherConversations = _conversations.where((c) => !c.isCskh).toList();

    return Scaffold(
      backgroundColor: bgCol,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadConversations,
          color: textCol,
          backgroundColor: cardBg,
          child: CustomScrollView(
            slivers: [
              // 1. TOP HEADER & CÔNG CỤ TÌM KIẾM
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0068FF).withValues(alpha: isDark ? 0.18 : 0.12),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  Icons.forum_rounded,
                                  color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF),
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 9),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    AppTheme.tr("Tin nhắn", "Messages"),
                                    style: TextStyle(color: textCol, fontSize: 16.5, fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    AppTheme.tr(
                                      "Hỗ trợ kỹ thuật & nhóm trò chuyện",
                                      "Technical support & group chats",
                                    ),
                                    style: TextStyle(color: subTextCol, fontSize: 11),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // NÚT TẠO NHÓM MỚI VÀ NHẮN TIN 1-1 (Thon gọn, đồng bộ xanh Zalo)
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: _openNewDirectChatDialog,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                height: 36,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0068FF),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.person_add_rounded, color: Colors.white, size: 16),
                                    const SizedBox(width: 6),
                                    Text(AppTheme.tr("Nhắn tin mới", "New Chat"), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              onTap: _openCreateGroupDialog,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                height: 36,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0068FF).withValues(alpha: isDark ? 0.16 : 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF0068FF).withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.group_add_rounded, color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF), size: 16),
                                    const SizedBox(width: 6),
                                    Text(AppTheme.tr("Tạo nhóm mới", "New Group"), style: TextStyle(color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF), fontSize: 12, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // 2. KHỐI CSKH GHIM ĐẦU (Zalo-blue accent, gọn gàng)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: InkWell(
                    onTap: () => _openCskhChat(),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF152033)
                            : const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFF0068FF).withValues(alpha: isDark ? 0.35 : 0.25),
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF0068FF),
                            ),
                            child: const Icon(Icons.support_agent_rounded, color: Colors.white, size: 22),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        AppTheme.tr("Hỗ trợ kỹ thuật & CSKH Austec", "Austec Technical Support"),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0068FF).withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        "24/7",
                                        style: TextStyle(
                                          color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF),
                                          fontSize: 9,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  cskhConv.lastMessage ?? "Kỹ thuật viên Austec sẵn sàng hỗ trợ trực tuyến",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: subTextCol, fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.arrow_forward_ios_rounded, color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF), size: 13),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 3. TIÊU ĐỀ DANH SÁCH CUỘC HỘI THOẠI
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                  child: Text(
                    AppTheme.tr("Cuộc trò chuyện gần đây", "Recent Conversations"),
                    style: TextStyle(
                      color: subTextCol,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

              // 4. DANH SÁCH CÁC CUỘC TRÒ CHUYỆN
              if (_isLoading)
                SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: textCol)),
                )
              else if (otherConversations.isEmpty)
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.all(24),
                    padding: const EdgeInsets.all(20),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: cardBorder),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.chat_bubble_outline_rounded, color: subTextCol, size: 40),
                        const SizedBox(height: 10),
                        Text(
                          AppTheme.tr("Chưa có cuộc trò chuyện riêng nào", "No private conversations yet"),
                          style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppTheme.tr(
                            "Nhấn 'Nhắn tin mới' hoặc 'Tạo nhóm mới' ở trên để kết nối bạn bè & đồng nghiệp!",
                            "Tap 'New Chat' or 'New Group' above to message friends & family!",
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: subTextCol, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final item = otherConversations[index];
                      return _buildConversationTile(item);
                    },
                    childCount: otherConversations.length,
                  ),
                ),

              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConversationTile(ConversationItem item) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);

    final isGroup = item.isGroup;
    final title = item.title;
    final initial = title.isNotEmpty ? title[0].toUpperCase() : 'U';

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder),
      ),
      child: ListTile(
        dense: true,
        onTap: () => _openChatRoom(item),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
            border: Border.all(color: accent.withValues(alpha: 0.3)),
          ),
          child: Center(
            child: isGroup
                ? Icon(Icons.group_rounded, color: accent, size: 19)
                : Text(
                    initial,
                    style: TextStyle(color: accent, fontSize: 14.5, fontWeight: FontWeight.bold),
                  ),
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            if (isGroup) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  "${item.memberCount} TV",
                  style: TextStyle(color: accent, fontSize: 9.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          item.lastMessage ?? "Bắt đầu cuộc trò chuyện...",
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: subTextCol, fontSize: 11.5),
        ),
        trailing: Text(
          item.timeFormatted,
          style: TextStyle(color: subTextCol, fontSize: 10.5),
        ),
      ),
    );
  }
}
