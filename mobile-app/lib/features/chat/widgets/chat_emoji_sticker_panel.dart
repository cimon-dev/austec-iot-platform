import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../core/constants/app_theme.dart';
import '../models/chat_stickers.dart';

/// Unified Zalo/Messenger-grade Emoji + Sticker bottom panel optimized for both Android & iOS.
class ChatEmojiStickerPanel extends StatefulWidget {
  final TextEditingController textController;
  final Function(ChatStickerItem sticker) onStickerSelected;
  final double height;

  const ChatEmojiStickerPanel({
    super.key,
    required this.textController,
    required this.onStickerSelected,
    this.height = 290,
  });

  @override
  State<ChatEmojiStickerPanel> createState() => _ChatEmojiStickerPanelState();
}

class _ChatEmojiStickerPanelState extends State<ChatEmojiStickerPanel> {
  int _activeTab = 0; // 0 = Sticker, 1 = Emoji
  int _selectedPackIndex = 0;

  bool get _isApple => !kIsWeb && Platform.isIOS;

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bg = isDark ? const Color(0xFF111622) : const Color(0xFFF8FAFC);
    final surface = isDark ? const Color(0xFF1A2232) : Colors.white;
    final border = isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF0068FF);

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: border, width: 1)),
      ),
      child: Column(
        children: [
          // Top Mode Switcher: Sticker | Emoji
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: surface,
              border: Border(bottom: BorderSide(color: border, width: 0.8)),
            ),
            child: Row(
              children: [
                _buildTabButton(
                  index: 0,
                  icon: Icons.auto_awesome_rounded,
                  label: 'Sticker',
                  accent: accent,
                  subCol: subCol,
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _buildTabButton(
                  index: 1,
                  icon: Icons.emoji_emotions_outlined,
                  label: 'Emoji',
                  accent: accent,
                  subCol: subCol,
                  isDark: isDark,
                ),
                const Spacer(),
                if (_activeTab == 0)
                  Row(
                    children: List.generate(ChatStickerCatalog.packs.length, (i) {
                      final pack = ChatStickerCatalog.packs[i];
                      final selected = i == _selectedPackIndex;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedPackIndex = i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: selected ? accent.withValues(alpha: 0.16) : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: selected ? accent : Colors.transparent,
                              width: 1.2,
                            ),
                          ),
                          child: SvgPicture.asset(
                            'assets/stickers/${pack.coverStickerId}.svg',
                            width: 24,
                            height: 24,
                          ),
                        ),
                      );
                    }),
                  ),
              ],
            ),
          ),

          // Panel Content
          Expanded(
            child: _activeTab == 0
                ? _buildStickerGrid(textCol, subCol, isDark, accent)
                : _buildEmojiPicker(bg, surface, accent, subCol, textCol, isDark),
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton({
    required int index,
    required IconData icon,
    required String label,
    required Color accent,
    required Color subCol,
    required bool isDark,
  }) {
    final active = _activeTab == index;
    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? accent.withValues(alpha: isDark ? 0.2 : 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? accent : subCol),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? accent : subCol,
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStickerGrid(Color textCol, Color subCol, bool isDark, Color accent) {
    final pack = ChatStickerCatalog.packs[_selectedPackIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Text(
            pack.name,
            style: TextStyle(color: subCol, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.85,
            ),
            itemCount: pack.stickers.length,
            itemBuilder: (context, index) {
              final sticker = pack.stickers[index];
              return InkWell(
                onTap: () => widget.onStickerSelected(sticker),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFE8EEF5),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Expanded(
                        child: SvgPicture.asset(
                          sticker.assetPath,
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sticker.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: subCol,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEmojiPicker(
    Color bg,
    Color surface,
    Color accent,
    Color subCol,
    Color textCol,
    bool isDark,
  ) {
    return EmojiPicker(
      textEditingController: widget.textController,
      config: Config(
        height: widget.height - 44,
        checkPlatformCompatibility: true,
        emojiViewConfig: EmojiViewConfig(
          backgroundColor: bg,
          columns: 8,
          emojiSizeMax: 27 * (_isApple ? 1.18 : 1.0),
          verticalSpacing: 4,
          horizontalSpacing: 4,
          recentsLimit: 24,
          noRecents: Text(
            AppTheme.tr('Chưa có biểu tượng gần đây', 'No recent emojis'),
            style: TextStyle(color: subCol, fontSize: 13),
          ),
        ),
        categoryViewConfig: CategoryViewConfig(
          backgroundColor: surface,
          indicatorColor: accent,
          iconColor: subCol,
          iconColorSelected: accent,
          backspaceColor: accent,
          dividerColor: isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0),
        ),
        bottomActionBarConfig: BottomActionBarConfig(
          enabled: true,
          backgroundColor: surface,
          buttonColor: surface,
          buttonIconColor: subCol,
          showSearchViewButton: true,
          showBackspaceButton: true,
        ),
        searchViewConfig: SearchViewConfig(
          backgroundColor: bg,
          buttonIconColor: subCol,
          hintText: AppTheme.tr('Tìm biểu tượng...', 'Search emoji...'),
          hintTextStyle: TextStyle(color: subCol, fontSize: 13),
          inputTextStyle: TextStyle(color: textCol, fontSize: 13.5),
        ),
      ),
    );
  }
}

