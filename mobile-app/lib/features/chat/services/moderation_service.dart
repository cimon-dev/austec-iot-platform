import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/constants/api_config.dart';
import '../../../core/services/auth_service.dart';

class BlockedUserItem {
  final String userId;
  final String fullName;
  final String? avatarUrl;
  final String blockedAt;

  const BlockedUserItem({
    required this.userId,
    required this.fullName,
    this.avatarUrl,
    required this.blockedAt,
  });

  factory BlockedUserItem.fromJson(Map<String, dynamic> json) {
    return BlockedUserItem(
      userId: (json['userId'] ?? '').toString(),
      fullName: (json['fullName'] ?? 'Người dùng Austec').toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      blockedAt: (json['blockedAt'] ?? '').toString(),
    );
  }
}

class ModerationService {
  static final ModerationService _instance = ModerationService._internal();
  factory ModerationService() => _instance;
  ModerationService._internal();

  String get _baseUrl => ApiConfig.baseUrl;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${AuthService().token ?? ''}',
      };

  final Set<String> _cachedBlockedIds = {};
  Set<String> get cachedBlockedIds => Set.unmodifiable(_cachedBlockedIds);

  Future<List<BlockedUserItem>> getBlockedUsers() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/api/chat/blocks'), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['blocks'] is List) {
          final list = (data['blocks'] as List)
              .map((e) => BlockedUserItem.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList();
          _cachedBlockedIds
            ..clear()
            ..addAll(list.map((e) => e.userId));
          return list;
        }
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> blockUser(String userId) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/api/chat/blocks'),
            headers: _headers,
            body: jsonEncode({'userId': userId}),
          )
          .timeout(const Duration(seconds: 12));
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        _cachedBlockedIds.add(userId);
        return {'success': true};
      }
      return {'success': false, 'error': data['error']?.toString() ?? 'Không thể chặn người dùng này.'};
    } catch (_) {
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> unblockUser(String userId) async {
    try {
      final res = await http
          .delete(
            Uri.parse('$_baseUrl/api/chat/blocks/${Uri.encodeComponent(userId)}'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 12));
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        _cachedBlockedIds.remove(userId);
        return {'success': true};
      }
      return {'success': false, 'error': data['error']?.toString() ?? 'Không thể bỏ chặn.'};
    } catch (_) {
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }

  Future<Map<String, dynamic>> submitReport({
    required String targetType, // MESSAGE | USER | REVIEW | CONVERSATION
    required String targetId,
    String? targetUserId,
    String? conversationId,
    required String reasonCode, // SPAM | HARASSMENT | SEXUAL | VIOLENCE | SCAM | OTHER
    String? note,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/api/reports'),
            headers: _headers,
            body: jsonEncode({
              'targetType': targetType,
              'targetId': targetId,
              if (targetUserId != null && targetUserId.isNotEmpty) 'targetUserId': targetUserId,
              if (conversationId != null && conversationId.isNotEmpty) 'conversationId': conversationId,
              'reasonCode': reasonCode,
              if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
            }),
          )
          .timeout(const Duration(seconds: 12));
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'alreadyReported': data['alreadyReported'] == true,
          'message': data['message']?.toString() ??
              'Cảm ơn bạn đã báo cáo. Chúng tôi sẽ xem xét và xử lý trong vòng 24 giờ.',
        };
      }
      return {'success': false, 'error': data['error']?.toString() ?? 'Không thể gửi báo cáo.'};
    } catch (_) {
      return {'success': false, 'error': 'Không có kết nối mạng. Vui lòng thử lại.'};
    }
  }
}

