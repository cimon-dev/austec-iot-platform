import 'package:flutter/material.dart';
import '../constants/app_theme.dart';

enum DeviceCategory {
  rollerDoor,
  energyManage,
  environment,
  othersControl,
  dataAnalytics,
  lightSwitch,
  camera,
}

enum FamilyRole {
  owner,
  member,
  guest,
}

class CategoryMeta {
  final DeviceCategory category;
  final String title;
  final String subtitle;
  final String assetPath;
  final Color neonColor;
  // Fixed relative offset from center (dx, dy) in pixels
  final double offsetX;
  final double offsetY;

  const CategoryMeta({
    required this.category,
    required this.title,
    required this.subtitle,
    required this.assetPath,
    required this.neonColor,
    required this.offsetX,
    required this.offsetY,
  });

  String localizedTitle({bool multiline = false}) {
    switch (category) {
      case DeviceCategory.rollerDoor:
        return AppTheme.tr(multiline ? 'CỬA\nCUỐN' : 'Cửa cuốn', multiline ? 'DOORS' : 'Doors');
      case DeviceCategory.energyManage:
        return AppTheme.tr(multiline ? 'NĂNG\nLƯỢNG' : 'Năng lượng', multiline ? 'ENERGY\nMANAGE' : 'Energy Manage');
      case DeviceCategory.environment:
        return AppTheme.tr(multiline ? 'MÔI\nTRƯỜNG' : 'Môi trường', multiline ? 'ENVIRONMENT' : 'Environment');
      case DeviceCategory.othersControl:
        return AppTheme.tr(multiline ? 'THIẾT BỊ\nKHÁC' : 'Thiết bị khác', multiline ? 'OTHERS\nCONTROL' : 'Others Control');
      case DeviceCategory.dataAnalytics:
        return AppTheme.tr(multiline ? 'PHÂN\nTÍCH' : 'Phân tích', multiline ? 'DATA\nANALYTICS' : 'Data Analytics');
      case DeviceCategory.lightSwitch:
        return AppTheme.tr(multiline ? 'Ổ CẮM\n& ĐÈN' : 'Ổ cắm & đèn', multiline ? 'LIGHT &\nSWITCH' : 'Light & Switch');
      case DeviceCategory.camera:
        return AppTheme.tr('CAMERA', 'CAMERA');
    }
  }

  String get localizedSubtitle {
    switch (category) {
      case DeviceCategory.rollerDoor:
        return AppTheme.tr('Cửa cuốn & âm tường Austec', 'Austec Roller & Wall Doors');
      case DeviceCategory.energyManage:
        return AppTheme.tr('Công tơ điện tử & Pin BMS', 'Smart Meter & BMS Battery');
      case DeviceCategory.environment:
        return AppTheme.tr('Cảm biến không khí & nhiệt độ', 'Air & Temperature Sensors');
      case DeviceCategory.othersControl:
        return AppTheme.tr('Khóa & thiết bị điều khiển', 'Locks & Smart Controls');
      case DeviceCategory.dataAnalytics:
        return AppTheme.tr('Thống kê & phân tích vận hành', 'Operation Data Analytics');
      case DeviceCategory.lightSwitch:
        return AppTheme.tr('Chiếu sáng & ổ cắm thông minh', 'Lighting & Smart Sockets');
      case DeviceCategory.camera:
        return AppTheme.tr('Giám sát an ninh AI', 'AI Security Cameras');
    }
  }
}

class AuditLog {
  final String time;
  final String action;
  final int actionCode; // 1: Mở, 2: Đóng, 3: Dừng
  final String triggeredBy;
  final String deviceCode;
  final bool isAlert;

  const AuditLog({
    required this.time,
    required this.action,
    required this.actionCode,
    required this.triggeredBy,
    required this.deviceCode,
    this.isAlert = false,
  });
}

class DeviceItem {
  final String id;
  final String hardwareId;
  String name;
  final String modelName;
  final String modelCode;
  final String? imageUrl;
  DeviceCategory category;
  String roomName;
  final String badgeText; // e.g. "ÂM TƯỜNG", "GARA", "CHÍNH"
  final String deviceNumber; // e.g. "834", "1834"
  bool isOnline;
  final String warrantyUntil;
  final String warrantyCode;
  final FamilyRole userRole;
  final bool canControl;
  final bool canViewHistory;
  final bool canChildLock;
  final bool canConfig;
  String ownerName;
  final String? ownerId;

  bool get isOwner => userRole == FamilyRole.owner;
  bool get isMember => userRole == FamilyRole.member;
  bool get isGuest => userRole == FamilyRole.guest;

  bool get isWithinAllowedSchedule {
    if (isOwner) return true;
    if (!isAccessLimitActive) return true;

    final now = DateTime.now();
    final dayIdx = (now.weekday - 1) % 7;
    if (accessDays.length > dayIdx && !accessDays[dayIdx]) {
      return false;
    }

    try {
      final startParts = accessStartTime.split(':');
      final endParts = accessEndTime.split(':');
      final startMin = int.parse(startParts[0]) * 60 + int.parse(startParts[1]);
      final endMin = int.parse(endParts[0]) * 60 + int.parse(endParts[1]);
      final curMin = now.hour * 60 + now.minute;
      if (curMin < startMin || curMin > endMin) {
        return false;
      }
    } catch (_) {}
    return true;
  }

  bool get canPerformControl => canControl && isWithinAllowedSchedule;

  bool get canViewCameraStream {
    if (isOwner) return true;
    if (!canControl && !canViewHistory) return false;
    return isWithinAllowedSchedule;
  }

  String get scheduleBlockedReason {
    if (isOwner) return '';
    if (!canControl && !canViewHistory) {
      return AppTheme.tr(
        'Tài khoản của bạn đã bị chủ nhà tạm khóa quyền truy cập',
        'Your access has been temporarily suspended by the owner',
      );
    }
    if (!isAccessLimitActive) return '';

    final now = DateTime.now();
    final dayIdx = (now.weekday - 1) % 7;
    if (accessDays.length > dayIdx && !accessDays[dayIdx]) {
      return AppTheme.tr(
        'Hôm nay không nằm trong lịch xem được chủ nhà phân quyền',
        'Today is outside your permitted access schedule',
      );
    }

    try {
      final startParts = accessStartTime.split(':');
      final endParts = accessEndTime.split(':');
      final startMin = int.parse(startParts[0]) * 60 + int.parse(startParts[1]);
      final endMin = int.parse(endParts[0]) * 60 + int.parse(endParts[1]);
      final curMin = now.hour * 60 + now.minute;
      if (curMin < startMin || curMin > endMin) {
        return AppTheme.tr(
          'Ngoài khung giờ được phép xem ($accessStartTime - $accessEndTime)',
          'Outside permitted hours ($accessStartTime - $accessEndTime)',
        );
      }
    } catch (_) {}
    return AppTheme.tr(
      'Ngoài khung giờ cho phép theo phân quyền của chủ nhà',
      'Outside permitted hours set by the owner',
    );
  }

  // Thuộc tính động từ Mẫu thương phẩm (Dynamic Schema)
  Map<String, dynamic> currentProperties;
  List<Map<String, dynamic>> assignedProperties;

  // Gói dịch vụ & Hạn sử dụng (Mặc định 12 tháng khi KH)
  String subscriptionType; // 'LIMITED' hoặc 'PERPETUAL'
  String? subscriptionExpiresAt;
  String subscriptionStatus; // 'ACTIVE', 'EXPIRED', 'LIFETIME'
  String installationAddress;
  double locationLat;
  double locationLng;

  bool get isPerpetual =>
      subscriptionType.toUpperCase() == 'PERPETUAL' ||
      subscriptionStatus.toUpperCase() == 'LIFETIME';

  DateTime? get parsedSubscriptionExpiry {
    final raw = subscriptionExpiresAt?.trim() ?? '';
    if (raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    final mmYyyy = RegExp(r'^(\d{1,2})/(\d{4})$').firstMatch(raw);
    if (mmYyyy != null) {
      final m = int.tryParse(mmYyyy.group(1)!) ?? 12;
      final y = int.tryParse(mmYyyy.group(2)!) ?? 2028;
      return DateTime(y, m + 1, 0, 23, 59, 59);
    }
    return null;
  }

  int? get daysRemaining {
    if (isPerpetual) return null;
    final exp = parsedSubscriptionExpiry;
    if (exp == null) return null;
    final diff = exp.difference(DateTime.now());
    return (diff.inSeconds / 86400).ceil();
  }

  bool get isExpired {
    if (isPerpetual) return false;
    if (subscriptionStatus.toUpperCase() == 'EXPIRED') return true;
    final exp = parsedSubscriptionExpiry;
    if (exp != null && exp.isBefore(DateTime.now())) return true;
    return false;
  }

  bool get isExpiringSoon {
    if (isPerpetual || isExpired) return false;
    final days = daysRemaining;
    return days != null && days <= 30;
  }

  String get expiryDateDisplay {
    if (isPerpetual) return AppTheme.tr('Trọn đời', 'Lifetime');
    final exp = parsedSubscriptionExpiry;
    if (exp != null) {
      return '${exp.day.toString().padLeft(2, '0')}/${exp.month.toString().padLeft(2, '0')}/${exp.year}';
    }
    if (warrantyUntil.length >= 10) return warrantyUntil.substring(0, 10);
    return warrantyUntil;
  }

  // Cửa cuốn (Roller Door)
  int _positionPercent; // 0 = Đóng kín, 100 = Mở hết
  double _exactPositionPercent;
  int get positionPercent => _positionPercent;
  set positionPercent(int val) {
    _positionPercent = val.clamp(0, 100);
    _exactPositionPercent = _positionPercent.toDouble();
  }
  double get exactPositionPercent => _exactPositionPercent;
  set exactPositionPercent(double val) {
    _exactPositionPercent = val.clamp(0.0, 100.0);
    _positionPercent = _exactPositionPercent.round().clamp(0, 100);
  }
  bool isChildLockActive;
  bool isReverseDirection;
  bool isMoving;
  String movingDirection; // 'up', 'down', 'stop'
  bool isStopHighlighted; // Sáng nút Dừng trong đúng 1 giây rồi tự tắt
  int? activeIncrementalOpenPercent; // 25, 50 hoặc 75 khi đang mở thêm theo mức %
  int openTimeoutSeconds; // Cài đặt timeout mở (giây) - default 23s
  int closeTimeoutSeconds; // Cài đặt timeout đóng (giây) - default 20s
  bool isAutoScheduleActive;
  bool isAccessLimitActive;
  String accessStartTime; // '08:00'
  String accessEndTime; // '17:00'
  List<bool> accessDays; // [T2, T3, T4, T5, T6, T7, CN]
  int rfRemoteCount;
  double motorCurrentA;
  double acVoltage;
  final String deviceIp;

  // Chiếu sáng & Rơ-le (Light & Relays)
  bool isRelayOn;
  int brightnessPercent;
  List<bool> subChannels;
  double powerWatt;

  // Camera An Ninh
  bool isRecording;
  bool isAlarmActive;
  String streamResolution;

  // Cảm biến môi trường
  double temperature;
  double humidity;
  int airQualityAqi;
  int batteryPercent;

  // Quản lý năng lượng & UPS
  double batteryVoltage;
  bool isDischarging;
  double currentPowerKw;

  // Data Analytics
  String aiStatus;

  // Thiết bị khác / Khóa thông minh
  bool isLocked;
  String lastUnlockUser;

  // Lịch sử điều khiển
  List<AuditLog> auditLogs;

  DeviceItem({
    required this.id,
    required this.hardwareId,
    required this.name,
    required this.modelName,
    this.modelCode = "DOOR_GERMAN_ALU",
    this.imageUrl,
    required this.category,
    Map<String, dynamic>? currentProperties,
    List<Map<String, dynamic>>? assignedProperties,
    this.roomName = "Tầng 1 - Mặt Tiền",
    this.badgeText = "ÂM TƯỜNG",
    this.deviceNumber = "834",
    this.isOnline = true,
    this.warrantyUntil = "2028-10-21",
    this.warrantyCode = "EW-AUSTEC-24M",
    this.userRole = FamilyRole.owner,
    this.canControl = true,
    this.canViewHistory = true,
    this.canChildLock = true,
    this.canConfig = true,
    this.ownerName = "Chủ sở hữu",
    this.ownerId,
    this.subscriptionType = 'LIMITED',
    this.subscriptionExpiresAt = '2027-10-21T00:00:00.000Z',
    this.subscriptionStatus = 'ACTIVE',
    this.installationAddress = '',
    this.locationLat = 21.028511,
    this.locationLng = 105.854167,
    int positionPercent = 0,
    this.isChildLockActive = false,
    this.isReverseDirection = false,
    this.isMoving = false,
    this.movingDirection = 'stop',
    this.isStopHighlighted = false,
    this.activeIncrementalOpenPercent,
    this.openTimeoutSeconds = 23,
    this.closeTimeoutSeconds = 20,
    this.isAutoScheduleActive = false,
    this.isAccessLimitActive = true,
    this.accessStartTime = "08:00",
    this.accessEndTime = "17:00",
    List<bool>? accessDays,
    this.rfRemoteCount = 0,
    this.motorCurrentA = 0.0,
    this.acVoltage = 0.0,
    this.deviceIp = "",
    this.isRelayOn = false,
    this.brightnessPercent = 0,
    List<bool>? subChannels,
    this.powerWatt = 0.0,
    this.isRecording = false,
    this.isAlarmActive = false,
    this.streamResolution = "",
    this.temperature = 0.0,
    this.humidity = 0.0,
    this.airQualityAqi = 0,
    this.batteryPercent = 0,
    this.batteryVoltage = 0.0,
    this.isDischarging = false,
    this.currentPowerKw = 0.0,
    this.aiStatus = "",
    this.isLocked = false,
    this.lastUnlockUser = "",
    List<AuditLog>? auditLogs,
  })  : _positionPercent = positionPercent.clamp(0, 100),
        _exactPositionPercent = positionPercent.clamp(0, 100).toDouble(),
        currentProperties = currentProperties ?? {},
        assignedProperties = assignedProperties ?? [],
        accessDays = accessDays ?? [true, true, true, true, true, false, false],
        subChannels = subChannels ?? [],
        auditLogs = auditLogs ?? [];

  String get categoryDisplayName {
    switch (category) {
      case DeviceCategory.rollerDoor:
        return AppTheme.tr("Cửa Cuốn Austec", "Austec Doors");
      case DeviceCategory.energyManage:
        return AppTheme.tr("Lưu Điện & Năng Lượng", "Energy & UPS");
      case DeviceCategory.environment:
        return AppTheme.tr("Cảm Biến Môi Trường", "Environment Sensors");
      case DeviceCategory.othersControl:
        return AppTheme.tr("Thiết Bị Khác", "Other Controls");
      case DeviceCategory.dataAnalytics:
        return AppTheme.tr("Phân Tích Dữ Liệu", "Data Analytics");
      case DeviceCategory.lightSwitch:
        return AppTheme.tr("Chiếu Sáng & Rơ-le", "Light & Switch");
      case DeviceCategory.camera:
        return AppTheme.tr("Camera An Ninh AI", "AI Security Camera");
    }
  }

  String get stateSummary {
    if (!isOnline) return AppTheme.tr("Ngoại tuyến", "Offline");
    switch (category) {
      case DeviceCategory.rollerDoor:
        if (isMoving) {
          return movingDirection == 'up'
              ? AppTheme.tr("Đang mở ($positionPercent%)...", "Opening ($positionPercent%)...")
              : AppTheme.tr("Đang đóng ($positionPercent%)...", "Closing ($positionPercent%)...");
        }
        if (positionPercent <= 0) return AppTheme.tr("Đang đóng kín (0%)", "Closed (0%)");
        if (positionPercent >= 100) return AppTheme.tr("Mở hoàn toàn (100%)", "Open (100%)");
        return AppTheme.tr("Mở hé $positionPercent%", "Open $positionPercent%");

      case DeviceCategory.energyManage:
        return "${currentPowerKw.toStringAsFixed(2)} kW";

      case DeviceCategory.environment:
        return "${temperature.toStringAsFixed(1)}°C";

      case DeviceCategory.othersControl:
        return "Meters OK";

      case DeviceCategory.dataAnalytics:
        return aiStatus;

      case DeviceCategory.lightSwitch:
        final activeRelays = subChannels.where((c) => c).length;
        return isRelayOn
            ? AppTheme.tr("$activeRelays RƠ-LE BẬT", "$activeRelays RELAYS ON")
            : AppTheme.tr("TẤT CẢ TẮT", "ALL OFF");

      case DeviceCategory.camera:
        return isAlarmActive ? AppTheme.tr("CẢNH BÁO!", "ALERT!") : "REC LIVE 4K";
    }
  }

  int get openPercentage => positionPercent;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'hardwareId': hardwareId,
      'name': name,
      'customName': name,
      'modelName': modelName,
      'modelCode': modelCode,
      'imageUrl': imageUrl,
      'category': category.name,
      'deviceCategory': category.name,
      'deviceType': categoryDisplayName,
      'currentProperties': {
        ...currentProperties,
        'position_percent': positionPercent,
        'is_child_lock': isChildLockActive,
        'is_reverse_direction': isReverseDirection,
        'is_locked': isLocked,
        'is_relay_on': isRelayOn,
        'open_timeout': openTimeoutSeconds,
        'close_timeout': closeTimeoutSeconds,
        'is_auto_schedule': isAutoScheduleActive,
        'is_access_limit': isAccessLimitActive,
        'access_start': accessStartTime,
        'access_end': accessEndTime,
        'access_days': accessDays,
      },
      'assignedProperties': assignedProperties,
      'isOnline': isOnline,
      'addressDisplay': roomName,
      'ownerName': ownerName,
      'ownerId': ownerId,
      'warrantyUntil': warrantyUntil,
      'warrantyCode': warrantyCode,
      'subscriptionType': subscriptionType,
      'subscriptionExpiresAt': subscriptionExpiresAt,
      'subscriptionStatus': subscriptionStatus,
      'lat': locationLat,
      'lng': locationLng,
    };
  }
}

// Product model for native shop
class ProductItem {
  final String id;
  final String name;
  final String categoryTag;
  final String subtitle;
  final int price;
  final int? originalPrice;
  final double rating;
  final int reviewsCount;
  final String imagePath;
  final String warrantyText;
  final List<String> highlights;
  final Map<String, String> specs;

  const ProductItem({
    required this.id,
    required this.name,
    required this.categoryTag,
    required this.subtitle,
    required this.price,
    this.originalPrice,
    required this.rating,
    required this.reviewsCount,
    required this.imagePath,
    this.warrantyText = "Bảo hành chính hãng 24 tháng",
    required this.highlights,
    required this.specs,
  });

  String get formattedPrice {
    final buffer = StringBuffer();
    final str = price.toString();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(str[i]);
    }
    return "${buffer.toString()} đ";
  }
}

class ShopReviewItem {
  final String id;
  final String productId;
  final String userId;
  final String userName;
  final String? userPhone;
  final int rating;
  final String comment;
  final bool isVerifiedBuyer;
  final bool isHidden;
  final String createdAt;
  final String updatedAt;

  const ShopReviewItem({
    required this.id,
    required this.productId,
    required this.userId,
    required this.userName,
    this.userPhone,
    required this.rating,
    required this.comment,
    this.isVerifiedBuyer = true,
    this.isHidden = false,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ShopReviewItem.fromJson(Map<String, dynamic> json) {
    return ShopReviewItem(
      id: json['id']?.toString() ?? '',
      productId: json['productId']?.toString() ?? json['product_id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? json['user_id']?.toString() ?? '',
      userName: json['userName']?.toString() ?? json['user_name']?.toString() ?? 'Khách hàng',
      userPhone: json['userPhone']?.toString() ?? json['user_phone']?.toString(),
      rating: (json['rating'] as num?)?.toInt() ?? 5,
      comment: json['comment']?.toString() ?? '',
      isVerifiedBuyer: json['isVerifiedBuyer'] == true || json['is_verified_buyer'] == true,
      isHidden: json['isHidden'] == true || json['is_hidden'] == true,
      createdAt: json['createdAt']?.toString() ?? json['created_at']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString() ?? json['updated_at']?.toString() ?? '',
    );
  }
}

class ProductReviewStats {
  final double averageRating;
  final int totalReviews;
  final Map<String, int> ratingCounts;

  const ProductReviewStats({
    required this.averageRating,
    required this.totalReviews,
    required this.ratingCounts,
  });

  factory ProductReviewStats.fromJson(Map<String, dynamic> json) {
    final Map<String, int> counts = {'5': 0, '4': 0, '3': 0, '2': 0, '1': 0};
    if (json['ratingCounts'] is Map) {
      (json['ratingCounts'] as Map).forEach((k, v) {
        counts[k.toString()] = (v as num?)?.toInt() ?? 0;
      });
    }
    return ProductReviewStats(
      averageRating: (json['averageRating'] as num?)?.toDouble() ?? 5.0,
      totalReviews: (json['totalReviews'] as num?)?.toInt() ?? 0,
      ratingCounts: counts,
    );
  }
}
