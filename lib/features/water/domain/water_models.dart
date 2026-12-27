import 'package:flutter/foundation.dart';

/// 宿舍热水服务商类型
enum WaterVendor {
  tanei('塔内生活', '纯云端控水 · 扫码/一键控水'),
  quzhi('趣智校园', '云端控水 · 蓝牙兜底');

  const WaterVendor(this.displayName, this.shortDesc);

  final String displayName;
  final String shortDesc;
}

/// 图形验证码数据（塔内生活登录前获取）
@immutable
class WaterCaptcha {
  const WaterCaptcha({
    required this.uuid,
    required this.imageBytes,
  });

  final String uuid;
  final Uint8List imageBytes;
}

/// 统一水表设备信息
@immutable
class WaterDevice {
  const WaterDevice({
    required this.vendor,
    required this.deviceId,
    required this.imeiOrSn,
    required this.displayName,
    this.schoolName = '',
    this.dormitoryName = '',
    this.roomName = '',
    this.isOnline = true,
    this.statusDesc = '在线',
    this.isBleOnly = false,
    this.balance,
    this.publicBalance,
    this.publicGivenBalance,
    this.supplyTimes = const [],
    this.isSupplyOpen = true,
    this.withholdFee,
    this.autoOffSeconds,
    this.rate,
  });

  final WaterVendor vendor;
  final String deviceId;
  final String imeiOrSn;
  final String displayName;
  final String schoolName;
  final String dormitoryName;
  final String roomName;
  final bool isOnline;
  final String statusDesc;
  final bool isBleOnly;
  final double? balance;

  /// 塔内生活宿舍公共账户余额（共用模式：直接在物理水表滑动开启）
  final double? publicBalance;
  final double? publicGivenBalance;
  final List<String> supplyTimes;
  final bool isSupplyOpen;
  final double? withholdFee;
  final int? autoOffSeconds;
  final double? rate;

  /// 首页卡片短标题（如「丁香苑A 606」）
  String get shortLabel {
    final parts = [dormitoryName.trim(), roomName.trim()]
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isNotEmpty) return parts.join(' ');
    return displayName.isNotEmpty ? displayName : vendor.displayName;
  }

  /// 塔内生活客户端允许开水的最低预扣门槛（元）
  static const double taneiMinStartBalance = 2.0;

  /// 实际用于开水校验与提示的预扣门槛（塔内生活忽略服务端返回值与旧缓存，客户端统一按 2.00 元预检；趣智校园沿用服务端值）
  double? get effectiveWithholdFee {
    if (vendor == WaterVendor.tanei) return taneiMinStartBalance;
    return withholdFee;
  }

  /// 余额是否低于预扣门槛（仅在两项均已知时判断）
  bool get isBalanceInsufficient {
    final threshold = effectiveWithholdFee;
    if (balance == null || threshold == null) return false;
    return balance! < threshold;
  }

  WaterDevice copyWith({
    String? deviceId,
    String? imeiOrSn,
    String? displayName,
    String? schoolName,
    String? dormitoryName,
    String? roomName,
    bool? isOnline,
    String? statusDesc,
    bool? isBleOnly,
    double? balance,
    double? publicBalance,
    double? publicGivenBalance,
    List<String>? supplyTimes,
    bool? isSupplyOpen,
    double? withholdFee,
    int? autoOffSeconds,
    double? rate,
  }) {
    return WaterDevice(
      vendor: vendor,
      deviceId: deviceId ?? this.deviceId,
      imeiOrSn: imeiOrSn ?? this.imeiOrSn,
      displayName: displayName ?? this.displayName,
      schoolName: schoolName ?? this.schoolName,
      dormitoryName: dormitoryName ?? this.dormitoryName,
      roomName: roomName ?? this.roomName,
      isOnline: isOnline ?? this.isOnline,
      statusDesc: statusDesc ?? this.statusDesc,
      isBleOnly: isBleOnly ?? this.isBleOnly,
      balance: balance ?? this.balance,
      publicBalance: publicBalance ?? this.publicBalance,
      publicGivenBalance: publicGivenBalance ?? this.publicGivenBalance,
      supplyTimes: supplyTimes ?? this.supplyTimes,
      isSupplyOpen: isSupplyOpen ?? this.isSupplyOpen,
      withholdFee: withholdFee ?? this.withholdFee,
      autoOffSeconds: autoOffSeconds ?? this.autoOffSeconds,
      rate: rate ?? this.rate,
    );
  }

  Map<String, dynamic> toCacheJson() => {
        'vendor': vendor.name,
        'deviceId': deviceId,
        'imeiOrSn': imeiOrSn,
        'displayName': displayName,
        'schoolName': schoolName,
        'dormitoryName': dormitoryName,
        'roomName': roomName,
        'isOnline': isOnline,
        'statusDesc': statusDesc,
        'isBleOnly': isBleOnly,
        'balance': balance,
        'publicBalance': publicBalance,
        'publicGivenBalance': publicGivenBalance,
        'supplyTimes': supplyTimes,
        'isSupplyOpen': isSupplyOpen,
        'withholdFee': withholdFee,
        'autoOffSeconds': autoOffSeconds,
        'rate': rate,
      };

  static WaterDevice? fromCacheJson(Map<String, dynamic>? map) {
    if (map == null) return null;
    final vendorName = map['vendor']?.toString();
    final vendor = WaterVendor.values.where((v) => v.name == vendorName).firstOrNull;
    final imeiOrSn = map['imeiOrSn']?.toString() ?? '';
    if (vendor == null || imeiOrSn.isEmpty) return null;
    return WaterDevice(
      vendor: vendor,
      deviceId: map['deviceId']?.toString() ?? imeiOrSn,
      imeiOrSn: imeiOrSn,
      displayName: map['displayName']?.toString() ?? '',
      schoolName: map['schoolName']?.toString() ?? '',
      dormitoryName: map['dormitoryName']?.toString() ?? '',
      roomName: map['roomName']?.toString() ?? '',
      isOnline: map['isOnline'] as bool? ?? true,
      statusDesc: map['statusDesc']?.toString() ?? '在线',
      isBleOnly: map['isBleOnly'] as bool? ?? false,
      balance: (map['balance'] as num?)?.toDouble(),
      publicBalance: (map['publicBalance'] as num?)?.toDouble(),
      publicGivenBalance: (map['publicGivenBalance'] as num?)?.toDouble(),
      supplyTimes: (map['supplyTimes'] as List?)
              ?.map((e) => e.toString())
              .toList(growable: false) ??
          const [],
      isSupplyOpen: map['isSupplyOpen'] as bool? ?? true,
      withholdFee: (map['withholdFee'] as num?)?.toDouble(),
      autoOffSeconds: (map['autoOffSeconds'] as num?)?.toInt(),
      rate: (map['rate'] as num?)?.toDouble(),
    );
  }
}

/// 正在进行中的用水订单
@immutable
class WaterActiveOrder {
  const WaterActiveOrder({
    required this.vendor,
    required this.orderNo,
    required this.imeiOrSn,
    required this.startedAt,
    this.deviceName = '',
    this.statusDesc = '已开启',
    this.monetary,
    this.waterQuantity,
    this.isActive = true,
  });

  final WaterVendor vendor;
  final String orderNo;
  final String imeiOrSn;
  final DateTime startedAt;
  final String deviceName;
  final String statusDesc;
  final double? monetary;
  final double? waterQuantity;
  final bool isActive;

  WaterActiveOrder copyWith({
    String? deviceName,
    String? statusDesc,
    double? monetary,
    double? waterQuantity,
    bool? isActive,
  }) {
    return WaterActiveOrder(
      vendor: vendor,
      orderNo: orderNo,
      imeiOrSn: imeiOrSn,
      startedAt: startedAt,
      deviceName: deviceName ?? this.deviceName,
      statusDesc: statusDesc ?? this.statusDesc,
      monetary: monetary ?? this.monetary,
      waterQuantity: waterQuantity ?? this.waterQuantity,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toCacheJson() => {
        'vendor': vendor.name,
        'orderNo': orderNo,
        'imeiOrSn': imeiOrSn,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'deviceName': deviceName,
        'statusDesc': statusDesc,
      };

  static WaterActiveOrder? fromCacheJson(Map<String, dynamic>? map) {
    if (map == null) return null;
    final vendorName = map['vendor']?.toString();
    final vendor = WaterVendor.values.where((v) => v.name == vendorName).firstOrNull;
    final orderNo = map['orderNo']?.toString() ?? '';
    final imeiOrSn = map['imeiOrSn']?.toString() ?? '';
    if (vendor == null || orderNo.isEmpty || imeiOrSn.isEmpty) return null;
    final startedMs = (map['startedAt'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    return WaterActiveOrder(
      vendor: vendor,
      orderNo: orderNo,
      imeiOrSn: imeiOrSn,
      startedAt: DateTime.fromMillisecondsSinceEpoch(startedMs),
      deviceName: map['deviceName']?.toString() ?? '',
      statusDesc: map['statusDesc']?.toString() ?? '已开启',
    );
  }
}

/// 登录后持久化的加密凭据快照
@immutable
class WaterCredentials {
  const WaterCredentials({
    required this.vendor,
    required this.phone,
    required this.token,
    this.userId = '',
    this.accountId = '',
    this.projectId = '',
  });

  final WaterVendor vendor;
  final String phone;

  /// 塔内生活为 JWT `userToken`；趣智校园为 `loginCode`
  final String token;
  final String userId;
  final String accountId;
  final String projectId;

  bool get isValid {
    if (token.isEmpty) return false;
    // 趣智校园接口强依赖 accountId 与 projectId，缺项视为无效凭据以便重新登录补齐
    if (vendor == WaterVendor.quzhi) {
      return accountId.isNotEmpty && projectId.isNotEmpty;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
        'vendor': vendor.name,
        'phone': phone,
        'token': token,
        'userId': userId,
        'accountId': accountId,
        'projectId': projectId,
      };

  static WaterCredentials? fromJson(Map<String, dynamic>? map) {
    if (map == null) return null;
    final vendorName = map['vendor']?.toString();
    final vendor = WaterVendor.values.where((v) => v.name == vendorName).firstOrNull;
    final token = map['token']?.toString() ?? '';
    if (vendor == null || token.isEmpty) return null;
    return WaterCredentials(
      vendor: vendor,
      phone: map['phone']?.toString() ?? '',
      token: token,
      userId: map['userId']?.toString() ?? '',
      accountId: map['accountId']?.toString() ?? '',
      projectId: map['projectId']?.toString() ?? '',
    );
  }
}

/// 登录态过期异常（触发清理凭据并回退登录页）
class WaterSessionExpiredException implements Exception {
  const WaterSessionExpiredException([this.message = '登录已过期，请重新登录']);
  final String message;

  @override
  String toString() => message;
}

/// 水控服务端业务异常
class WaterApiException implements Exception {
  const WaterApiException(this.message, {this.code, this.isTimeout = false});
  final String message;
  final int? code;
  final bool isTimeout;

  @override
  String toString() => message;
}
