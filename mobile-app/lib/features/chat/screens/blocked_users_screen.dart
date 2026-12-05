import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../services/moderation_service.dart';
import '../widgets/chat_avatar_widget.dart';

class BlockedUsersScreen extends StatefulWidget {
  const BlockedUsersScreen({super.key});

  @override
  State<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<BlockedUsersScreen> {
  final _service = ModerationService();
  List<BlockedUserItem> _items = [];
  bool _isLoading = true;
  final Set<String> _unblockingIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final list = await _service.getBlockedUsers();
    if (!mounted) return;
    setState(() {
      _items = list;
      _isLoading = false;
    });
  }

  Future<void> _unblock(BlockedUserItem item) async {
    setState(() => _unblockingIds.add(item.userId));
    final res = await _service.unblockUser(item.userId);
    if (!mounted) return;
    setState(() => _unblockingIds.remove(item.userId));
    if (res['success'] == true) {
      setState(() => _items.removeWhere((x) => x.userId == item.userId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppTheme.tr('Đã bỏ chặn ${item.fullName}', 'Unblocked ${item.fullName}')),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? AppTheme.tr('Không thể bỏ chặn', 'Failed to unblock')),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bg = isDark ? const Color(0xFF0C111C) : const Color(0xFFF3F6FA);
    final cardBg = isDark ? const Color(0xFF141B29) : Colors.white;
    final border = isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        foregroundColor: textCol,
        elevation: 0,
        title: Text(
          AppTheme.tr('Danh sách đã chặn', 'Blocked Users'),
          style: TextStyle(color: textCol, fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shield_outlined, size: 54, color: subCol.withValues(alpha: 0.5)),
                        const SizedBox(height: 12),
                        Text(
                          AppTheme.tr('Chưa chặn người dùng nào', 'No blocked users'),
                          style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          AppTheme.tr(
                            'Người dùng bạn chặn sẽ không thể nhắn tin riêng hoặc thêm bạn vào nhóm.',
                            'Blocked users cannot send you direct messages or add you to groups.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: subCol, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final item = _items[idx];
                      final busy = _unblockingIds.contains(item.userId);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: border),
                        ),
                        child: Row(
                          children: [
                            ChatUserAvatar(
                              name: item.fullName,
                              avatarUrl: item.avatarUrl,
                              size: 42,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.fullName,
                                    style: TextStyle(color: textCol, fontSize: 14, fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    AppTheme.tr('Đang bị chặn', 'Blocked'),
                                    style: const TextStyle(color: AppTheme.roseDanger, fontSize: 11.5),
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton(
                              onPressed: busy ? null : () => _unblock(item),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.brandBlue,
                                side: BorderSide(color: AppTheme.brandBlue.withValues(alpha: 0.45)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                minimumSize: const Size(0, 32),
                              ),
                              child: busy
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : Text(
                                      AppTheme.tr('Bỏ chặn', 'Unblock'),
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                    ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

