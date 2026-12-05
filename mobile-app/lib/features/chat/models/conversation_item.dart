class ChatParticipant {
  final String userId;
  final String fullName;
  final String email;
  final String? phoneNumber;
  final String? avatarUrl;
  final String role;
  final String chatRole; // 'ADMIN', 'MEMBER'

  ChatParticipant({
    required this.userId,
    required this.fullName,
    required this.email,
    this.phoneNumber,
    this.avatarUrl,
    required this.role,
    required this.chatRole,
  });

  factory ChatParticipant.fromJson(Map<String, dynamic> json) {
    final rawAvatar = (json['avatarUrl'] ?? json['avatar_url'])?.toString().trim();
    final cleanAvatar = (rawAvatar != null &&
            rawAvatar.isNotEmpty &&
            !rawAvatar.contains('ui-avatars.com/api'))
        ? rawAvatar
        : null;
    return ChatParticipant(
      userId: (json['userId'] ?? json['id'] ?? '').toString(),
      fullName: (json['fullName'] ?? json['full_name'] ?? 'Thành viên').toString(),
      email: (json['email'] ?? '').toString(),
      phoneNumber: (json['phoneNumber'] ?? json['phone_number'])?.toString(),
      avatarUrl: cleanAvatar,
      role: (json['role'] ?? 'CUSTOMER').toString(),
      chatRole: (json['chatRole'] ?? json['role'] ?? 'MEMBER').toString().toUpperCase(),
    );
  }
}

class ConversationItem {
  final String id;
  final String type; // 'CSKH', 'DIRECT', 'GROUP'
  final String title;
  final String? originalTitle;
  final String? customAlias;
  final String? avatarUrl;
  final String? creatorId;
  final String? lastMessage;
  final String? lastMessageSenderName;
  final String? lastMessageAt;
  final int memberCount;
  final int unreadCount;
  final int pinnedCount;
  final Map<String, dynamic> metadata;
  final List<ChatParticipant> participants;
  final bool isDraft;
  final String? draftTargetUserId;
  final bool blockedByMe;
  final bool blockedMe;

  ConversationItem({
    required this.id,
    required this.type,
    required this.title,
    this.originalTitle,
    this.customAlias,
    this.avatarUrl,
    this.creatorId,
    this.lastMessage,
    this.lastMessageSenderName,
    this.lastMessageAt,
    this.memberCount = 2,
    this.unreadCount = 0,
    this.pinnedCount = 0,
    this.metadata = const {},
    this.participants = const [],
    this.isDraft = false,
    this.draftTargetUserId,
    this.blockedByMe = false,
    this.blockedMe = false,
  });

  String get displayTitle =>
      (customAlias != null && customAlias!.trim().isNotEmpty) ? customAlias!.trim() : title;

  String? get cleanAvatarUrl {
    final raw = avatarUrl?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (raw.contains('ui-avatars.com/api') || raw.contains('images.unsplash.com/photo-1534528741775')) {
      return null;
    }
    return raw;
  }

  ConversationItem copyWith({
    String? id,
    String? type,
    String? title,
    String? originalTitle,
    String? customAlias,
    bool clearCustomAlias = false,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    String? creatorId,
    String? lastMessage,
    String? lastMessageSenderName,
    String? lastMessageAt,
    int? memberCount,
    int? unreadCount,
    int? pinnedCount,
    Map<String, dynamic>? metadata,
    List<ChatParticipant>? participants,
    bool? isDraft,
    String? draftTargetUserId,
    bool? blockedByMe,
    bool? blockedMe,
  }) {
    return ConversationItem(
      id: id ?? this.id,
      type: type ?? this.type,
      title: title ?? this.title,
      originalTitle: originalTitle ?? this.originalTitle,
      customAlias: clearCustomAlias ? null : (customAlias ?? this.customAlias),
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      creatorId: creatorId ?? this.creatorId,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageSenderName: lastMessageSenderName ?? this.lastMessageSenderName,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      memberCount: memberCount ?? this.memberCount,
      unreadCount: unreadCount ?? this.unreadCount,
      pinnedCount: pinnedCount ?? this.pinnedCount,
      metadata: metadata ?? this.metadata,
      participants: participants ?? this.participants,
      isDraft: isDraft ?? this.isDraft,
      draftTargetUserId: draftTargetUserId ?? this.draftTargetUserId,
      blockedByMe: blockedByMe ?? this.blockedByMe,
      blockedMe: blockedMe ?? this.blockedMe,
    );
  }

  bool get isCskh => type == 'CSKH';
  bool get isGroup => type == 'GROUP';
  bool get isDirect => type == 'DIRECT';

  factory ConversationItem.fromJson(Map<String, dynamic> json) {
    final rawParts = json['participants'];
    List<ChatParticipant> parts = [];
    if (rawParts is List) {
      parts = rawParts
          .whereType<Map>()
          .map((p) => ChatParticipant.fromJson(Map<String, dynamic>.from(p)))
          .toList();
    }

    final rawAvatar = (json['avatarUrl'] ?? json['avatar_url'])?.toString().trim();
    final sanitizedAvatar = (rawAvatar != null &&
            rawAvatar.isNotEmpty &&
            !rawAvatar.contains('ui-avatars.com/api') &&
            !rawAvatar.contains('images.unsplash.com/photo-1534528741775'))
        ? rawAvatar
        : null;

    final rawAlias = (json['customAlias'] ?? json['custom_alias'])?.toString().trim();

    return ConversationItem(
      id: (json['id'] ?? '').toString(),
      type: (json['type'] ?? 'DIRECT').toString().toUpperCase(),
      title: (json['title'] ?? (json['type'] == 'CSKH' ? 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC' : 'Cuộc trò chuyện'))
          .toString(),
      originalTitle: (json['originalTitle'] ?? json['title'])?.toString(),
      customAlias: (rawAlias != null && rawAlias.isNotEmpty) ? rawAlias : null,
      avatarUrl: sanitizedAvatar,
      creatorId: (json['creatorId'] ?? json['creator_id'])?.toString(),
      lastMessage: (json['lastMessage'] ?? json['last_message'])?.toString(),
      lastMessageSenderName: (json['lastMessageSenderName'] ?? json['last_message_sender_name'])?.toString(),
      lastMessageAt: (json['lastMessageAt'] ?? json['last_message_at'])?.toString(),
      memberCount: (json['memberCount'] is num) ? (json['memberCount'] as num).toInt() : (parts.isNotEmpty ? parts.length : 2),
      unreadCount: (json['unreadCount'] is num) ? (json['unreadCount'] as num).toInt() : 0,
      pinnedCount: (json['pinnedCount'] is num) ? (json['pinnedCount'] as num).toInt() : 0,
      metadata: json['metadata'] is Map ? Map<String, dynamic>.from(json['metadata']) : {},
      participants: parts,
      blockedByMe: json['blockedByMe'] == true,
      blockedMe: json['blockedMe'] == true,
    );
  }

  String get timeFormatted {
    if (lastMessageAt == null || lastMessageAt!.isEmpty) return '';
    try {
      final dt = DateTime.parse(lastMessageAt!).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inSeconds < 60 && diff.inSeconds >= 0) {
        return 'Vừa xong';
      }
      if (diff.inMinutes < 60 && diff.inMinutes > 0 && dt.day == now.day) {
        return '${diff.inMinutes}p';
      }
      if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
        return "${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}";
      }
      final yesterday = now.subtract(const Duration(days: 1));
      if (dt.year == yesterday.year && dt.month == yesterday.month && dt.day == yesterday.day) {
        return 'Hôm qua';
      }
      return "${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}";
    } catch (_) {
      return '';
    }
  }
}
