import 'chat_attachment.dart';

class ChatReplySnapshot {
  final int id;
  final String senderId;
  final String senderName;
  final String content;
  final String messageType;
  final String? attachmentUrl;
  final String? stickerId;

  const ChatReplySnapshot({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.content,
    this.messageType = 'TEXT',
    this.attachmentUrl,
    this.stickerId,
  });

  factory ChatReplySnapshot.fromJson(Map<String, dynamic> json) {
    return ChatReplySnapshot(
      id: (json['id'] is num) ? (json['id'] as num).toInt() : int.tryParse('${json['id']}') ?? 0,
      senderId: (json['senderId'] ?? json['sender_id'] ?? '').toString(),
      senderName: (json['senderName'] ?? json['sender_name'] ?? 'Thành viên').toString(),
      content: (json['content'] ?? '').toString(),
      messageType: (json['messageType'] ?? json['message_type'] ?? 'TEXT').toString().toUpperCase(),
      attachmentUrl: (json['attachmentUrl'] ?? json['attachment_url'])?.toString(),
      stickerId: (json['stickerId'] ?? json['sticker_id'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'senderId': senderId,
        'senderName': senderName,
        'content': content,
        'messageType': messageType,
        if (attachmentUrl != null) 'attachmentUrl': attachmentUrl,
        if (stickerId != null) 'stickerId': stickerId,
      };
}

class ChatMessageModel {
  final dynamic id;
  final String conversationId;
  final String senderId;
  final String senderRole;
  final String senderName;
  final String? senderAvatar;
  final String messageType; // 'TEXT', 'IMAGE', 'VIDEO', 'FILE', 'STICKER', 'DEVICE_SNAPSHOT', 'SYSTEM'
  final String content;
  final List<ChatAttachment> attachments;
  final String? clientTempId;
  final Map<String, dynamic> metadata;
  final int? replyToId;
  final ChatReplySnapshot? replySnapshot;
  final Map<String, List<String>> reactions;
  final bool isPinned;
  final String? pinnedBy;
  final String? pinnedByName;
  final bool isRecalled;
  final Map<String, dynamic>? forwardedFrom;
  final String createdAt;
  final bool isSending;
  final bool isMe;

  ChatMessageModel({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.senderRole,
    required this.senderName,
    this.senderAvatar,
    this.messageType = 'TEXT',
    required this.content,
    this.attachments = const [],
    this.clientTempId,
    this.metadata = const {},
    this.replyToId,
    this.replySnapshot,
    this.reactions = const {},
    this.isPinned = false,
    this.pinnedBy,
    this.pinnedByName,
    this.isRecalled = false,
    this.forwardedFrom,
    required this.createdAt,
    this.isSending = false,
    this.isMe = false,
  });

  int? get numericId {
    if (id is int) return id as int;
    if (id is num) return (id as num).toInt();
    return int.tryParse('$id');
  }

  bool get isSystem => messageType == 'SYSTEM';
  bool get isSticker => !isRecalled && (messageType == 'STICKER' || (metadata['stickerId']?.toString().isNotEmpty == true));
  String? get stickerId => metadata['stickerId']?.toString();
  String? get stickerLabel => metadata['stickerLabel']?.toString();
  bool get isDeviceSnapshot =>
      !isRecalled &&
      (messageType == 'DEVICE_SNAPSHOT' ||
          metadata.containsKey('hardwareId') ||
          metadata['selectedDevice'] is Map);
  bool get isForwarded => forwardedFrom != null && forwardedFrom!.isNotEmpty;

  int get totalReactionCount {
    int sum = 0;
    for (final users in reactions.values) {
      sum += users.length;
    }
    return sum;
  }

  DateTime? get createdDateTime {
    try {
      return DateTime.parse(createdAt).toLocal();
    } catch (_) {
      return null;
    }
  }

  String get dateKey {
    final dt = createdDateTime;
    if (dt == null) return '';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  factory ChatMessageModel.fromJson(Map<String, dynamic> json, {String? currentUserId}) {
    final senderId = (json['senderId'] ?? json['sender_id'] ?? '').toString();
    final isMe = currentUserId != null && currentUserId.isNotEmpty && senderId == currentUserId;
    final isRecalled = json['isRecalled'] == true || json['is_recalled'] == true;

    List<ChatAttachment> atts = [];
    if (!isRecalled) {
      final rawAtts = json['attachments'];
      if (rawAtts is List) {
        atts = rawAtts.map((a) {
          if (a is Map) return ChatAttachment.fromJson(Map<String, dynamic>.from(a));
          if (a is String) {
            return ChatAttachment(
              url: a,
              name: 'Ảnh đính kèm',
              size: 0,
              mimeType: 'image/jpeg',
              mediaType: 'image',
            );
          }
          return ChatAttachment(
            url: a.toString(),
            name: 'Tệp',
            size: 0,
            mimeType: 'application/octet-stream',
            mediaType: 'file',
          );
        }).toList();
      } else if (json['attachmentUrls'] is List) {
        atts = (json['attachmentUrls'] as List).map((u) {
          return ChatAttachment(
            url: u.toString(),
            name: 'Ảnh đính kèm',
            size: 0,
            mimeType: 'image/jpeg',
            mediaType: 'image',
          );
        }).toList();
      }
    }

    final Map<String, List<String>> parsedReactions = {};
    final rawReactions = json['reactions'];
    if (!isRecalled && rawReactions is Map) {
      rawReactions.forEach((k, v) {
        if (v is List && v.isNotEmpty) {
          parsedReactions[k.toString()] = v.map((e) => e.toString()).toList();
        }
      });
    }

    ChatReplySnapshot? replySnap;
    final rawReply = json['replySnapshot'] ?? json['reply_snapshot'];
    if (rawReply is Map) {
      replySnap = ChatReplySnapshot.fromJson(Map<String, dynamic>.from(rawReply));
    }

    final rawReplyId = json['replyToId'] ?? json['reply_to_id'];
    final replyToId = rawReplyId is num ? rawReplyId.toInt() : int.tryParse('${rawReplyId ?? ''}');

    final rawFwd = json['forwardedFrom'] ?? json['forwarded_from'];
    final forwardedFrom = rawFwd is Map ? Map<String, dynamic>.from(rawFwd) : null;

    final rawAvatar = (json['senderAvatar'] ?? json['sender_avatar'])?.toString().trim();
    final cleanAvatar = (rawAvatar != null && rawAvatar.isNotEmpty && !rawAvatar.contains('ui-avatars.com/api'))
        ? rawAvatar
        : null;

    return ChatMessageModel(
      id: json['id'] ?? json['clientTempId'] ?? DateTime.now().millisecondsSinceEpoch,
      conversationId: (json['conversationId'] ?? json['conversation_id'] ?? json['ticketId'] ?? '').toString(),
      senderId: senderId,
      senderRole: (json['senderRole'] ?? json['sender_role'] ?? json['sender'] ?? 'CUSTOMER').toString().toUpperCase(),
      senderName: (json['senderName'] ?? json['sender_name'] ?? (isMe ? 'Tôi' : 'Thành viên')).toString(),
      senderAvatar: cleanAvatar,
      messageType: (json['messageType'] ?? json['message_type'] ?? 'TEXT').toString().toUpperCase(),
      content: isRecalled ? '' : (json['content'] ?? json['text'] ?? json['message'] ?? '').toString(),
      attachments: atts,
      clientTempId: (json['clientTempId'] ?? json['client_temp_id'])?.toString(),
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'])
          : (json['deviceSnapshot'] is Map ? Map<String, dynamic>.from(json['deviceSnapshot']) : {}),
      replyToId: replyToId,
      replySnapshot: replySnap,
      reactions: parsedReactions,
      isPinned: !isRecalled && (json['isPinned'] == true || json['is_pinned'] == true),
      pinnedBy: (json['pinnedBy'] ?? json['pinned_by'])?.toString(),
      pinnedByName: (json['pinnedByName'] ?? json['pinned_by_name'])?.toString(),
      isRecalled: isRecalled,
      forwardedFrom: forwardedFrom,
      createdAt: (json['createdAt'] ?? json['created_at'] ?? DateTime.now().toIso8601String()).toString(),
      isSending: false,
      isMe: isMe,
    );
  }

  String get timeFormatted {
    final dt = createdDateTime;
    if (dt == null) return '';
    return "${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}";
  }

  ChatMessageModel copyWith({
    dynamic id,
    bool? isSending,
    Map<String, List<String>>? reactions,
    bool? isPinned,
    String? pinnedBy,
    String? pinnedByName,
    bool? isRecalled,
    String? content,
    List<ChatAttachment>? attachments,
  }) {
    return ChatMessageModel(
      id: id ?? this.id,
      conversationId: conversationId,
      senderId: senderId,
      senderRole: senderRole,
      senderName: senderName,
      senderAvatar: senderAvatar,
      messageType: messageType,
      content: content ?? this.content,
      attachments: attachments ?? this.attachments,
      clientTempId: clientTempId,
      metadata: metadata,
      replyToId: replyToId,
      replySnapshot: replySnapshot,
      reactions: reactions ?? this.reactions,
      isPinned: isPinned ?? this.isPinned,
      pinnedBy: pinnedBy ?? this.pinnedBy,
      pinnedByName: pinnedByName ?? this.pinnedByName,
      isRecalled: isRecalled ?? this.isRecalled,
      forwardedFrom: forwardedFrom,
      createdAt: createdAt,
      isSending: isSending ?? this.isSending,
      isMe: isMe,
    );
  }
}
