import '../../../core/constants/app_theme.dart';

class ChatStickerItem {
  final String id;
  final String packId;
  final String labelVi;
  final String labelEn;

  const ChatStickerItem({
    required this.id,
    required this.packId,
    required this.labelVi,
    required this.labelEn,
  });

  String get assetPath => 'assets/stickers/$id.svg';
  String get label => AppTheme.tr(labelVi, labelEn);
}

class ChatStickerPack {
  final String id;
  final String nameVi;
  final String nameEn;
  final String coverStickerId;
  final List<ChatStickerItem> stickers;

  const ChatStickerPack({
    required this.id,
    required this.nameVi,
    required this.nameEn,
    required this.coverStickerId,
    required this.stickers,
  });

  String get name => AppTheme.tr(nameVi, nameEn);
}

class ChatStickerCatalog {
  static const List<ChatStickerPack> packs = [
    ChatStickerPack(
      id: 'mochi',
      nameVi: 'Mochi Dễ Thương',
      nameEn: 'Cute Mochi',
      coverStickerId: 'mochi_hello',
      stickers: [
        ChatStickerItem(id: 'mochi_hello', packId: 'mochi', labelVi: 'Xin chào!', labelEn: 'Hello!'),
        ChatStickerItem(id: 'mochi_ok', packId: 'mochi', labelVi: 'OK luôn!', labelEn: 'All good!'),
        ChatStickerItem(id: 'mochi_love', packId: 'mochi', labelVi: 'Yêu thương', labelEn: 'Love it'),
        ChatStickerItem(id: 'mochi_haha', packId: 'mochi', labelVi: 'Cười xỉu', labelEn: 'Haha'),
        ChatStickerItem(id: 'mochi_thanks', packId: 'mochi', labelVi: 'Cảm ơn nhé', labelEn: 'Thank you'),
        ChatStickerItem(id: 'mochi_sorry', packId: 'mochi', labelVi: 'Xin lỗi nha', labelEn: 'Sorry'),
        ChatStickerItem(id: 'mochi_wow', packId: 'mochi', labelVi: 'Tuyệt quá!', labelEn: 'Wow!'),
        ChatStickerItem(id: 'mochi_cry', packId: 'mochi', labelVi: 'Huhu...', labelEn: 'So sad'),
        ChatStickerItem(id: 'mochi_fighting', packId: 'mochi', labelVi: 'Cố lên!', labelEn: 'You got this!'),
        ChatStickerItem(id: 'mochi_sleep', packId: 'mochi', labelVi: 'Ngủ ngon', labelEn: 'Good night'),
        ChatStickerItem(id: 'mochi_wait', packId: 'mochi', labelVi: 'Đợi xíu nhé', labelEn: 'One sec'),
        ChatStickerItem(id: 'mochi_celebrate', packId: 'mochi', labelVi: 'Chúc mừng!', labelEn: 'Congrats!'),
      ],
    ),
    ChatStickerPack(
      id: 'bot',
      nameVi: 'Austec Bot',
      nameEn: 'Austec Bot',
      coverStickerId: 'bot_hi',
      stickers: [
        ChatStickerItem(id: 'bot_hi', packId: 'bot', labelVi: 'Chào bạn!', labelEn: 'Hi there!'),
        ChatStickerItem(id: 'bot_done', packId: 'bot', labelVi: 'Đã xong!', labelEn: 'All done!'),
        ChatStickerItem(id: 'bot_check', packId: 'bot', labelVi: 'Đang kiểm tra', labelEn: 'Checking'),
        ChatStickerItem(id: 'bot_fast', packId: 'bot', labelVi: 'Siêu tốc!', labelEn: 'Super fast!'),
        ChatStickerItem(id: 'bot_love', packId: 'bot', labelVi: 'Hài lòng', labelEn: 'Awesome'),
        ChatStickerItem(id: 'bot_door', packId: 'bot', labelVi: 'Cửa an toàn', labelEn: 'Door safe'),
        ChatStickerItem(id: 'bot_star', packId: 'bot', labelVi: '5 sao!', labelEn: '5 stars!'),
        ChatStickerItem(id: 'bot_fix', packId: 'bot', labelVi: 'Hỗ trợ ngay', labelEn: 'Fixing now'),
        ChatStickerItem(id: 'bot_call', packId: 'bot', labelVi: 'Liên hệ ngay', labelEn: 'Call now'),
        ChatStickerItem(id: 'bot_coffee', packId: 'bot', labelVi: 'Nghỉ xíu nhé', labelEn: 'Coffee break'),
        ChatStickerItem(id: 'bot_thumbsup', packId: 'bot', labelVi: 'Chuẩn luôn!', labelEn: 'Thumbs up!'),
        ChatStickerItem(id: 'bot_gift', packId: 'bot', labelVi: 'Quà tặng', labelEn: 'Gift for you'),
      ],
    ),
  ];

  static final Map<String, ChatStickerItem> _byId = {
    for (final pack in packs)
      for (final s in pack.stickers) s.id: s,
  };

  static ChatStickerItem? findById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _byId[id];
  }
}

const List<String> kQuickReactionEmojis = ['❤️', '👍', '😂', '😮', '😢', '😡'];

