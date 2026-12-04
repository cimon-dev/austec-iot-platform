import 'package:flutter/material.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/constants/app_theme.dart';
import '../models/conversation_item.dart';

String? resolveChatMediaUrl(String? rawUrl) {
  if (rawUrl == null) return null;
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) return trimmed;
  final base = ApiConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
  return '$base${trimmed.startsWith('/') ? '' : '/'}$trimmed';
}

/// Deterministic vibrant gradient palette for user initials
List<Color> _gradientForSeed(String seed) {
  const palettes = [
    [Color(0xFF0068FF), Color(0xFF38BDF8)],
    [Color(0xFF7C3AED), Color(0xFFA78BFA)],
    [Color(0xFF059669), Color(0xFF34D399)],
    [Color(0xFFEA580C), Color(0xFFFB923C)],
    [Color(0xFFDB2777), Color(0xFFF472B6)],
    [Color(0xFF0284C7), Color(0xFF2DD4BF)],
    [Color(0xFFD97706), Color(0xFFFBBF24)],
    [Color(0xFF4F46E5), Color(0xFF818CF8)],
  ];
  var hash = 0;
  for (final code in seed.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  return palettes[hash % palettes.length];
}

String _extractInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  if (parts.isEmpty) return 'A';
  if (parts.length == 1) return parts[0].substring(0, 1).toUpperCase();
  return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
}

/// Single circular user avatar with real photo or vibrant gradient initials fallback
class ChatUserAvatar extends StatelessWidget {
  final String name;
  final String? avatarUrl;
  final double size;
  final double borderWidth;
  final Color? borderColor;
  final bool isCskh;

  const ChatUserAvatar({
    super.key,
    required this.name,
    this.avatarUrl,
    this.size = 40,
    this.borderWidth = 0,
    this.borderColor,
    this.isCskh = false,
  });

  @override
  Widget build(BuildContext context) {
    if (isCskh) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0068FF), Color(0xFF0EA5E9)],
          ),
          border: borderWidth > 0
              ? Border.all(color: borderColor ?? Colors.white, width: borderWidth)
              : null,
        ),
        child: Icon(Icons.support_agent_rounded, color: Colors.white, size: size * 0.54),
      );
    }

    final resolved = resolveChatMediaUrl(avatarUrl);
    final colors = _gradientForSeed(name.isNotEmpty ? name : 'A');
    final initials = _extractInitials(name);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        border: borderWidth > 0
            ? Border.all(color: borderColor ?? Colors.white, width: borderWidth)
            : null,
      ),
      child: ClipOval(
        child: resolved != null
            ? Image.network(
                resolved,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _buildInitials(initials),
              )
            : _buildInitials(initials),
      ),
    );
  }

  Widget _buildInitials(String initials) {
    return Center(
      child: Text(
        initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: (size * 0.36).clamp(8.5, 28.0),
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
    );
  }
}

/// Smart Zalo/Messenger-style Conversation Avatar:
/// - CSKH: Branded Austec support avatar + verified badge
/// - 1-1 Direct: Partner's real avatar (or gradient initials)
/// - Group with custom avatar: Custom uploaded group photo
/// - Group without custom avatar: Zalo-style multi-circle cluster of 2–4 members
class ChatConversationAvatar extends StatelessWidget {
  final ConversationItem conversation;
  final double size;
  final bool showOnlineDot;
  final String? currentUserId;

  const ChatConversationAvatar({
    super.key,
    required this.conversation,
    this.size = 46,
    this.showOnlineDot = false,
    this.currentUserId,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final ringColor = isDark ? AppTheme.surface : Colors.white;

    Widget core;
    if (conversation.isCskh) {
      core = Stack(
        clipBehavior: Clip.none,
        children: [
          ChatUserAvatar(name: 'Austec CSKH', size: size, isCskh: true),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: size * 0.34,
              height: size * 0.34,
              decoration: BoxDecoration(
                color: const Color(0xFF10B981),
                shape: BoxShape.circle,
                border: Border.all(color: ringColor, width: 1.8),
              ),
              child: Icon(Icons.verified_rounded, color: Colors.white, size: size * 0.2),
            ),
          ),
        ],
      );
    } else if (conversation.isGroup) {
      final customAvatar = conversation.cleanAvatarUrl;
      if (customAvatar != null) {
        core = ChatUserAvatar(
          name: conversation.displayTitle,
          avatarUrl: customAvatar,
          size: size,
        );
      } else {
        core = _buildZaloGroupCluster(ringColor, isDark);
      }
    } else {
      // Direct 1-1: prefer partner's real avatar
      ChatParticipant? partner;
      if (conversation.participants.isNotEmpty) {
        partner = conversation.participants.firstWhere(
          (p) => currentUserId == null || p.userId != currentUserId,
          orElse: () => conversation.participants.first,
        );
      }
      final partnerAvatar = partner?.avatarUrl ?? conversation.cleanAvatarUrl;
      final partnerName = partner?.fullName ?? conversation.originalTitle ?? conversation.title;
      core = ChatUserAvatar(
        name: partnerName,
        avatarUrl: partnerAvatar,
        size: size,
      );
    }

    if (!showOnlineDot || conversation.isCskh) {
      return SizedBox(width: size, height: size, child: core);
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          core,
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: (size * 0.27).clamp(9.0, 14.0),
              height: (size * 0.27).clamp(9.0, 14.0),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981),
                shape: BoxShape.circle,
                border: Border.all(color: ringColor, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildZaloGroupCluster(Color ringColor, bool isDark) {
    final members = conversation.participants;
    if (members.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0068FF), Color(0xFF6366F1)],
          ),
        ),
        child: Icon(Icons.groups_rounded, color: Colors.white, size: size * 0.52),
      );
    }

    // Prioritize showing other members first
    final ordered = [...members];
    if (currentUserId != null) {
      ordered.sort((a, b) {
        if (a.userId == currentUserId && b.userId != currentUserId) return 1;
        if (b.userId == currentUserId && a.userId != currentUserId) return -1;
        return 0;
      });
    }

    final totalCount = conversation.memberCount > ordered.length ? conversation.memberCount : ordered.length;

    if (ordered.length == 1) {
      return ChatUserAvatar(
        name: ordered[0].fullName,
        avatarUrl: ordered[0].avatarUrl,
        size: size,
      );
    }

    if (ordered.length == 2) {
      final sub = size * 0.64;
      return SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: ChatUserAvatar(
                name: ordered[0].fullName,
                avatarUrl: ordered[0].avatarUrl,
                size: sub,
                borderWidth: 1.5,
                borderColor: ringColor,
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: ChatUserAvatar(
                name: ordered[1].fullName,
                avatarUrl: ordered[1].avatarUrl,
                size: sub,
                borderWidth: 1.8,
                borderColor: ringColor,
              ),
            ),
          ],
        ),
      );
    }

    if (ordered.length == 3) {
      final sub = size * 0.54;
      return SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned(
              left: (size - sub) / 2,
              top: 0,
              child: ChatUserAvatar(
                name: ordered[0].fullName,
                avatarUrl: ordered[0].avatarUrl,
                size: sub,
                borderWidth: 1.5,
                borderColor: ringColor,
              ),
            ),
            Positioned(
              left: 0,
              bottom: 0,
              child: ChatUserAvatar(
                name: ordered[1].fullName,
                avatarUrl: ordered[1].avatarUrl,
                size: sub,
                borderWidth: 1.5,
                borderColor: ringColor,
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: ChatUserAvatar(
                name: ordered[2].fullName,
                avatarUrl: ordered[2].avatarUrl,
                size: sub,
                borderWidth: 1.5,
                borderColor: ringColor,
              ),
            ),
          ],
        ),
      );
    }

    // 4+ members: Zalo-style 2x2 circular grid (+N badge on 4th slot if > 4)
    final sub = size * 0.52;
    final hasOverflow = totalCount > 4;
    final overflowCount = totalCount - 3;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: ChatUserAvatar(
              name: ordered[0].fullName,
              avatarUrl: ordered[0].avatarUrl,
              size: sub,
              borderWidth: 1.4,
              borderColor: ringColor,
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: ChatUserAvatar(
              name: ordered[1].fullName,
              avatarUrl: ordered[1].avatarUrl,
              size: sub,
              borderWidth: 1.4,
              borderColor: ringColor,
            ),
          ),
          Positioned(
            left: 0,
            bottom: 0,
            child: ChatUserAvatar(
              name: ordered[2].fullName,
              avatarUrl: ordered[2].avatarUrl,
              size: sub,
              borderWidth: 1.4,
              borderColor: ringColor,
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: hasOverflow
                ? Container(
                    width: sub,
                    height: sub,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                      border: Border.all(color: ringColor, width: 1.4),
                    ),
                    child: Center(
                      child: Text(
                        '+${overflowCount > 99 ? 99 : overflowCount}',
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF334155),
                          fontSize: (sub * 0.36).clamp(8.0, 13.0),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                : ChatUserAvatar(
                    name: ordered[3].fullName,
                    avatarUrl: ordered[3].avatarUrl,
                    size: sub,
                    borderWidth: 1.4,
                    borderColor: ringColor,
                  ),
          ),
        ],
      ),
    );
  }
}

