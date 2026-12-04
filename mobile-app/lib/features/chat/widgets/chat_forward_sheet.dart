import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/auth_service.dart';
import '../models/conversation_item.dart';
import '../services/chat_service.dart';
import 'chat_avatar_widget.dart';

/// Multi-select conversation sheet for forwarding a chat message.
class ChatForwardSheet extends StatefulWidget {
  final int messageId;
  final String previewText;

  const ChatForwardSheet({
    super.key,
    required this.messageId,
    required this.previewText,
  });

  @override
  State<ChatForwardSheet> createState() => _ChatForwardSheetState();
}

class _ChatForwardSheetState extends State<ChatForwardSheet> {
  final ChatService _chatService = ChatService();
  final TextEditingController _searchCtrl = TextEditingController();
  List<ConversationItem> _conversations = [];
  final Set<String> _selectedIds = {};
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await _chatService.fetchConversations();
    if (mounted) {
      setState(() {
        _conversations = list;
        _loading = false;
      });
    }
  }

  Future<void> _submitForward() async {
    if (_selectedIds.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await _chatService.forwardMessage(widget.messageId, _selectedIds.toList());
    if (!mounted) return;
    setState(() => _sending = false);
    Navigator.of(context).pop(ok);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final surface = isDark ? const Color(0xFF141923) : Colors.white;
    final raised = isDark ? const Color(0xFF1E2636) : const Color(0xFFF1F5F9);
    final border = isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);
    final currentUserId = AuthService().currentUser?.id;

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _conversations
        : _conversations.where((c) => c.displayTitle.toLowerCase().contains(q)).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.72,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: border)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: subCol.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
                child: Row(
                  children: [
                    Icon(Icons.shortcut_rounded, color: accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppTheme.tr('Chuyển tiếp tin nhắn', 'Forward Message'),
                            style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                          if (widget.previewText.isNotEmpty)
                            Text(
                              widget.previewText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: subCol, fontSize: 11.5),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: subCol),
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: raised,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(inputDecorationTheme: const InputDecorationTheme()),
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(color: textCol, fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: AppTheme.tr('Tìm cuộc trò chuyện...', 'Search conversations...'),
                        hintStyle: TextStyle(color: subCol, fontSize: 13),
                        icon: Icon(Icons.search_rounded, color: subCol, size: 18),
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
              ),
              const SizedBox(height: 4),
              Expanded(
                child: _loading
                    ? Center(child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                    : filtered.isEmpty
                        ? Center(
                            child: Text(
                              AppTheme.tr('Không có cuộc trò chuyện phù hợp', 'No conversations found'),
                              style: TextStyle(color: subCol, fontSize: 13),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final c = filtered[idx];
                              final checked = _selectedIds.contains(c.id);
                              return ListTile(
                                onTap: () {
                                  setState(() {
                                    if (checked) {
                                      _selectedIds.remove(c.id);
                                    } else {
                                      _selectedIds.add(c.id);
                                    }
                                  });
                                },
                                leading: ChatConversationAvatar(
                                  conversation: c,
                                  size: 42,
                                  currentUserId: currentUserId,
                                ),
                                title: Text(
                                  c.isCskh
                                      ? AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH')
                                      : c.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: textCol,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  c.isGroup
                                      ? AppTheme.tr('${c.memberCount} thành viên', '${c.memberCount} members')
                                      : (c.isCskh
                                          ? AppTheme.tr('Hỗ trợ 24/7', '24/7 Support')
                                          : AppTheme.tr('Trò chuyện cá nhân', 'Direct chat')),
                                  style: TextStyle(color: subCol, fontSize: 11.5),
                                ),
                                trailing: Icon(
                                  checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                  color: checked ? accent : subCol.withValues(alpha: 0.5),
                                  size: 23,
                                ),
                              );
                            },
                          ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0068FF),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: accent.withValues(alpha: 0.35),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: (_selectedIds.isEmpty || _sending) ? null : _submitForward,
                    icon: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.send_rounded, size: 17),
                    label: Text(
                      _selectedIds.isEmpty
                          ? AppTheme.tr('Chọn cuộc trò chuyện', 'Select chats')
                          : AppTheme.tr(
                              'Chuyển tiếp (${_selectedIds.length})',
                              'Forward (${_selectedIds.length})',
                            ),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

