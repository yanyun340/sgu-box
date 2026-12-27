import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../domain/water_models.dart';
import '../domain/water_provider_client.dart';

/// 趣智校园（v3-api.china-qzxy.cn）水控客户端
/// 协议参考 MIT 开源项目 yehu-imei/linyu：
/// - 云端水表（tcpDevice）支持原生一键开阀 / 查订单 / 关阀结算
/// - 蓝牙水表（isBle == true）在设备模型中标记 `isBleOnly = true`，前端引导一键直达支付宝免广告小程序
class QuzhiWaterClient implements WaterProviderClient {
  QuzhiWaterClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl,
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 18),
                sendTimeout: const Duration(seconds: 12),
              ),
            );

  static const String baseUrl = 'https://v3-api.china-qzxy.cn';
  static const String appVersion = '6.5.28';
  static const String _configKeys =
      'module_list,advertise_type,question_list,service_phone_list,'
      'banner_list_app,activity_list_app,aliCard_popup_config';

  final Dio _dio;

  @override
  WaterVendor get vendor => WaterVendor.quzhi;

  @override
  bool get requiresCaptcha => false;

  @override
  bool get supportsPasswordLogin => true;

  /// 计算趣智校园短信验证码接口所需的 secret：
  /// `MD5(手机号前3位 + 手机号后4位 + "klcx")`（32 位小写十六进制）
  @visibleForTesting
  static String smsSecret(String telephone) {
    final phone = telephone.trim();
    if (phone.length != 11) {
      throw const WaterApiException('请输入 11 位手机号');
    }
    final raw =
        '${phone.substring(0, 3)}${phone.substring(phone.length - 4)}klcx';
    return md5.convert(utf8.encode(raw)).toString();
  }

  /// 趣智校园密码编码：MD5 后取末尾 10 位大写
  @visibleForTesting
  static String encodePassword(String rawPassword) {
    final digest = md5.convert(utf8.encode(rawPassword)).toString();
    return digest.substring(digest.length - 10).toUpperCase();
  }

  /// 判断字符串是否为合法的 `AA:BB:CC:DD:EE:FF` 格式 MAC 地址
  static bool isFormattedMac(String value) =>
      RegExp(r'^[0-9A-F]{2}(?::[0-9A-F]{2}){5}$').hasMatch(value.trim());

  static int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  static double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }

  static bool _asBool(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.trim().toLowerCase();
      return s == '1' || s == 'true';
    }
    return false;
  }

  static String _format12HexMac(String hex12) {
    final upper = hex12.toUpperCase();
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(upper.substring(i, i + 2));
    }
    return parts.join(':');
  }

  /// 从用户输入或水表二维码文本中提取 12 位 MAC 地址并格式化为 `AA:BB:CC:DD:EE:FF`：
  /// 1. 兼容带冒号/横杠的 MAC（如 `ed-6b-08-11-e8-9b`）
  /// 2. 兼容趣智水表贴纸二维码 `KLCXKJ-Water,M,AABBCCDDEEFF`
  ///    （吹风机等少数设备为 `KLCXKJ-Water,W,...`，两种都按末尾 12 位十六进制提取）
  /// 3. 兼容纯 12 位十六进制 MAC（如 `AABBCCDDEEFF`）
  /// 4. 兼容 URL 参数 `mac=` / `macAddress=` / `snCode=`
  static String normalizeDeviceInput(String raw) {
    final input = raw.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '').trim();
    if (input.isEmpty) return '';

    final macWithColons =
        RegExp(r'([0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5})').firstMatch(input);
    if (macWithColons != null) {
      return macWithColons.group(1)!.replaceAll('-', ':').toUpperCase();
    }

    // 趣智贴纸二维码格式：`KLCXKJ-Water,M,<12位MAC>`（逗号末尾为 12 位十六进制）
    if (input.contains(',')) {
      final tail = input
          .split(',')
          .last
          .trim()
          .replaceAll(':', '')
          .replaceAll('-', '')
          .replaceAll(RegExp(r'\s'), '');
      if (RegExp(r'^[0-9A-Fa-f]{12}$').hasMatch(tail)) {
        return _format12HexMac(tail);
      }
    }

    final paramMatch = RegExp(r'(?:mac|macAddress|snCode|sn|did)=([^&#\s]+)',
            caseSensitive: false)
        .firstMatch(input);
    if (paramMatch != null) {
      final rawParam = paramMatch.group(1)!;
      String extracted;
      try {
        extracted = Uri.decodeComponent(rawParam).trim();
      } catch (_) {
        extracted = rawParam.trim();
      }
      final compact = extracted.replaceAll(':', '').replaceAll('-', '');
      if (RegExp(r'^[0-9A-Fa-f]{12}$').hasMatch(compact)) {
        return _format12HexMac(compact);
      }
      return extracted;
    }

    final plain12Hex = input.replaceAll(RegExp(r'\s'), '');
    if (RegExp(r'^[0-9A-Fa-f]{12}$').hasMatch(plain12Hex)) {
      return _format12HexMac(plain12Hex);
    }

    return input;
  }

  Map<String, String> _authFields(WaterCredentials creds) => {
        'loginCode': creds.token,
        'userId': creds.userId,
        'accountId': creds.accountId,
        'projectId': creds.projectId,
        'telephone': creds.phone,
        'telPhone': creds.phone,
        'phoneSystem': 'android',
        'version': appVersion,
      };

  Options _options(WaterCredentials? creds) {
    final headers = <String, dynamic>{};
    if (creds != null && creds.projectId.isNotEmpty && creds.projectId != '0') {
      headers['Config-Project'] = creds.projectId;
      headers['Config-Keys'] = _configKeys;
    }
    return Options(
      contentType: Headers.formUrlEncodedContentType,
      headers: headers,
    );
  }

  Future<Map<String, dynamic>> _unwrap(
    Future<Response<dynamic>> future, {
    Set<int> allowedErrorCodes = const {},
  }) async {
    try {
      final resp = await future;
      if (resp.statusCode == 401) {
        throw const WaterSessionExpiredException('趣智校园登录已过期，请重新登录');
      }
      final raw = resp.data;
      final Map<String, dynamic> map;
      if (raw is Map<String, dynamic>) {
        map = raw;
      } else if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) {
          throw const WaterApiException('趣智校园返回格式异常');
        }
        map = decoded;
      } else {
        throw const WaterApiException('趣智校园返回为空');
      }

      final success = map['success'] as bool?;
      final errorCode = (map['errorCode'] as num?)?.toInt();
      final msg =
          (map['errorMessage']?.toString() ?? map['msg']?.toString() ?? '')
              .trim();

      if (errorCode == 401 ||
          errorCode == 1001 ||
          msg.contains('登录失效') ||
          msg.contains('重新登录') ||
          msg.contains('未登录') ||
          msg.contains('挤下线')) {
        throw WaterSessionExpiredException(
          msg.isEmpty ? '趣智校园登录已过期，请重新登录' : msg,
        );
      }

      // 307（设备使用中）等业务码需要调用方读取 data.isOwner / orderNo，单独放行。
      if (errorCode != null && allowedErrorCodes.contains(errorCode)) {
        return map;
      }

      if (success == false || (errorCode != null && errorCode != 0)) {
        throw WaterApiException(
          msg.isEmpty ? '请求失败（${errorCode ?? -1}）' : msg,
          code: errorCode,
        );
      }
      return map;
    } on WaterSessionExpiredException {
      rethrow;
    } on WaterApiException {
      rethrow;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        throw const WaterSessionExpiredException('趣智校园登录已过期，请重新登录');
      }
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout;
      if (isTimeout) {
        throw const WaterApiException('请求超时，请检查网络或确认设备状态', isTimeout: true);
      }
      throw const WaterApiException('网络连接失败，请稍后重试');
    }
  }

  @visibleForTesting
  static WaterCredentials parseLoginResponse(
    Map<String, dynamic> map,
    String phone,
  ) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) {
      throw const WaterApiException('登录响应缺少凭据数据');
    }
    final userAccount = data['userAccount'];
    final accountMap = userAccount is Map<String, dynamic>
        ? userAccount
        : const <String, dynamic>{};

    final loginCode = data['loginCode']?.toString() ?? '';
    final userId = data['userId']?.toString() ?? '';
    final accountId =
        (accountMap['accountId'] ?? data['accountId'])?.toString() ?? '';
    final projectId =
        (accountMap['projectId'] ?? data['projectId'])?.toString() ?? '';

    if (loginCode.isEmpty) {
      throw const WaterApiException('登录未返回有效凭证，请重试');
    }
    if (accountId.isEmpty || projectId.isEmpty) {
      throw const WaterApiException('未获取到趣智校园账户信息，请先在趣智校园完成学校绑定');
    }
    return WaterCredentials(
      vendor: WaterVendor.quzhi,
      phone: phone.trim(),
      token: loginCode,
      userId: userId,
      accountId: accountId,
      projectId: projectId,
    );
  }

  /// 解析 `/account/wallet` 响应：
  /// 优先使用 `money` / `accountRealMoneyStr` 字符串字段（单位已为元）；
  /// `accountRealMoney` 数值字段单位为**厘**（0.001 元），回退时需除以 1000。
  @visibleForTesting
  static double? parseWalletBalance(Map<String, dynamic> map) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    double? parseStr(dynamic v) {
      if (v is String && v.trim().isNotEmpty) return double.tryParse(v.trim());
      return null;
    }

    final yuanFromStr =
        parseStr(data['money']) ?? parseStr(data['accountRealMoneyStr']);
    if (yuanFromStr != null) return yuanFromStr;

    final milli = (data['accountRealMoney'] as num?)?.toDouble();
    if (milli != null) return milli / 1000.0;

    final fallback = (data['balance'] as num?)?.toDouble() ??
        (data['totalMoney'] as num?)?.toDouble();
    return fallback;
  }

  @override
  Future<WaterCaptcha?> fetchCaptcha(String phone) async => null;

  @override
  Future<void> sendSmsCode({
    required String phone,
    String? captchaUuid,
    String? captchaCode,
  }) async {
    final cleanPhone = phone.trim();
    final secret = smsSecret(cleanPhone);
    await _unwrap(
      _dio.get<dynamic>(
        '/user/verification/code/get',
        queryParameters: {
          'telephone': cleanPhone,
          'secret': secret,
          'typeId': 3,
          'platform': 1,
        },
        options: _options(null),
      ),
    );
  }

  @override
  Future<WaterCredentials> loginWithSms({
    required String phone,
    required String smsCode,
  }) async {
    final cleanPhone = phone.trim();
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/user/registerAndLogin',
        data: {
          'telephone': cleanPhone,
          'smsCode': smsCode.trim(),
          'type': 5,
          'phoneSystem': 'android',
          'version': appVersion,
        },
        options: _options(null),
      ),
    );
    return parseLoginResponse(map, cleanPhone);
  }

  @override
  Future<WaterCredentials> loginWithPassword({
    required String phone,
    required String password,
  }) async {
    final cleanPhone = phone.trim();
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/user/login',
        data: {
          'telephone': cleanPhone,
          'password': encodePassword(password),
          'phoneSystem': 'android',
          'type': 0,
          'version': appVersion,
        },
        options: _options(null),
      ),
    );
    return parseLoginResponse(map, cleanPhone);
  }

  @override
  Future<double?> fetchBalance(WaterCredentials creds) async {
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/account/wallet',
        queryParameters: _authFields(creds),
        options: _options(creds),
      ),
    );
    return parseWalletBalance(map);
  }

  @override
  Future<WaterDevice> resolveDevice(
    WaterCredentials creds,
    String rawInput,
  ) async {
    final normalized = normalizeDeviceInput(rawInput);
    if (normalized.isEmpty) {
      throw const WaterApiException('请扫描水表二维码或输入 12 位 MAC 地址');
    }
    if (!isFormattedMac(normalized)) {
      throw WaterApiException(
        '「${rawInput.trim()}」不是 12 位 MAC 地址（可能是水表外壳短编号），请点击「扫水表二维码」直接识别',
      );
    }
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/device/info/mac',
        queryParameters: {
          ..._authFields(creds),
          'macAddress': normalized,
        },
        options: _options(creds),
      ),
    );
    final data = map['data'];
    if (data is! Map<String, dynamic>) {
      throw const WaterApiException('未查询到该趣智设备，请核对编号');
    }
    final snCode = data['snCode']?.toString().trim();
    final String resolvedSn =
        (snCode == null || snCode.isEmpty) ? normalized : snCode;
    final rawDeviceId = data['deviceId']?.toString().trim();
    final deviceId =
        (rawDeviceId == null || rawDeviceId.isEmpty) ? resolvedSn : rawDeviceId;
    final rawName = data['deviceName']?.toString().trim();
    final fallbackName = data['name']?.toString().trim();
    final name = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : ((fallbackName != null && fallbackName.isNotEmpty)
            ? fallbackName
            : '趣智热水设备');
    // 只认服务端明确的 isBle 标记；切勿按 smallTypeId 或名称推断，4G 云端表也会是热水类型。
    final isBle = _asBool(data['isBle']);
    final onlineStatusId =
        _asInt(data['onlineStatusId'] ?? data['onlineStatus']);
    final isOnline = onlineStatusId == null ? true : onlineStatusId == 1;
    final withholdMoney = _asDouble(data['withholdMoney']);

    return WaterDevice(
      vendor: WaterVendor.quzhi,
      deviceId: deviceId,
      imeiOrSn: resolvedSn,
      displayName: name,
      isOnline: isOnline,
      statusDesc: isBle ? '蓝牙水表' : (isOnline ? '在线' : '离线'),
      isBleOnly: isBle,
      withholdFee: withholdMoney,
    );
  }

  /// 查询用户已关联的所有项目账户（默认项目 + 跨项目），供账单检索使用
  Future<List<({WaterCredentials creds, int billRequestType})>>
      _loadProjectContexts(WaterCredentials baseCreds) async {
    final result = <({WaterCredentials creds, int billRequestType})>[
      (creds: baseCreds, billRequestType: 2),
    ];
    final seenProjects = <String>{baseCreds.projectId};
    try {
      final map = await _unwrap(
        _dio.get<dynamic>(
          '/user/project/list',
          queryParameters: _authFields(baseCreds),
          options: _options(baseCreds),
        ),
      );
      final data = map['data'];
      if (data is List) {
        for (final item in data) {
          if (item is! Map<String, dynamic>) continue;
          final pid = item['projectId']?.toString().trim() ?? '';
          final aid = item['accountId']?.toString().trim() ?? '';
          if (pid.isEmpty || aid.isEmpty || seenProjects.contains(pid)) {
            continue;
          }
          seenProjects.add(pid);
          result.add((
            creds: WaterCredentials(
              vendor: WaterVendor.quzhi,
              phone: baseCreds.phone,
              token: baseCreds.token,
              userId: baseCreds.userId,
              accountId: aid,
              projectId: pid,
            ),
            billRequestType: 0,
          ));
        }
      }
    } on WaterSessionExpiredException {
      rethrow;
    } catch (_) {
      // 关联项目查询失败时退回仅查默认项目
    }
    return result;
  }

  /// 从最近 3 个月跨项目消费账单自动识别用户常用水表的 `deviceSnCode` / MAC 与名称
  Future<WaterDevice?> _discoverRecentDeviceFromBills(
    WaterCredentials creds, {
    double? balance,
  }) async {
    final now = DateTime.now();
    final months = <String>[
      for (var i = 0; i < 3; i++)
        () {
          final dt = DateTime(now.year, now.month - i, 1);
          return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
        }(),
    ];

    final contexts = await _loadProjectContexts(creds);

    for (final ctx in contexts) {
      for (final month in months) {
        try {
          final listMap = await _unwrap(
            _dio.get<dynamic>(
              '/order/query/account/bill/list',
              queryParameters: {
                ..._authFields(ctx.creds),
                'month': month,
                'billRequestType': ctx.billRequestType,
              },
              options: _options(ctx.creds),
            ),
          );
          final candidate = parseLatestBillSummary(listMap);
          if (candidate == null) continue;

          final detailMap = await _unwrap(
            _dio.get<dynamic>(
              '/order/query/account/bill/detail',
              queryParameters: {
                ..._authFields(ctx.creds),
                'orderId': candidate.orderId,
                'consumeDate': candidate.consumeDate,
              },
              options: _options(ctx.creds),
            ),
          );
          final device = parseBillDetailDevice(
            detailMap,
            fallbackName: candidate.description,
            balance: balance,
          );
          if (device != null) return device;
        } on WaterSessionExpiredException {
          rethrow;
        } catch (_) {
          // 账单为空或网络抖动时继续尝试下一月/下一项目
        }
      }
    }
    return null;
  }

  /// 提取最近一条含 orderId 与 consumeDate 的消费账单摘要
  @visibleForTesting
  static ({String orderId, String consumeDate, String description})?
      parseLatestBillSummary(Map<String, dynamic> map) {
    final data = map['data'];
    final List<dynamic>? list = data is List
        ? data
        : (data is Map<String, dynamic>
            ? (data['list'] as List? ?? data['records'] as List?)
            : null);
    if (list == null) return null;
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final dto = item['consumeBillDTO'] is Map<String, dynamic>
          ? item['consumeBillDTO'] as Map<String, dynamic>
          : item;
      final orderId = dto['orderId']?.toString() ?? '';
      final consumeDate = dto['consumeDate']?.toString() ?? '';
      if (orderId.isEmpty || consumeDate.isEmpty) continue;
      final desc = dto['description']?.toString() ?? '';
      return (orderId: orderId, consumeDate: consumeDate, description: desc);
    }
    return null;
  }

  /// 从账单详情中解析 `deviceSnCode` / `snCode` / `macAddress` 构建默认设备
  @visibleForTesting
  static WaterDevice? parseBillDetailDevice(
    Map<String, dynamic> map, {
    String fallbackName = '',
    double? balance,
  }) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    final rawCode = (data['deviceSnCode'] ??
                data['snCode'] ??
                data['macAddress'] ??
                data['deviceMac'] ??
                data['deviceCode'])
            ?.toString()
            .trim() ??
        '';
    if (rawCode.isEmpty) return null;
    final normalized = normalizeDeviceInput(rawCode);
    final rawDesc = (data['description']?.toString() ?? fallbackName).trim();
    final cleanName = rawDesc.contains(':')
        ? rawDesc.substring(rawDesc.indexOf(':') + 1).trim()
        : rawDesc;
    return WaterDevice(
      vendor: WaterVendor.quzhi,
      deviceId: normalized,
      imeiOrSn: normalized,
      displayName: cleanName.isNotEmpty ? cleanName : '趣智常用水表',
      isOnline: true,
      statusDesc: '已从账单自动识别',
      balance: balance,
      withholdFee: (data['preDeductMoney'] as num?)?.toDouble(),
    );
  }

  @override
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  }) async {
    final balance = await fetchBalance(creds);
    if (boundIdentifier == null || boundIdentifier.trim().isEmpty) {
      // 趣智服务端无「已绑定设备」列表接口，优先从近期消费账单自动识别常用水表
      final discovered = await _discoverRecentDeviceFromBills(
        creds,
        balance: balance,
      );
      if (discovered != null) return discovered;

      return WaterDevice(
        vendor: WaterVendor.quzhi,
        deviceId: '',
        imeiOrSn: '',
        displayName: '未绑定趣智设备',
        statusDesc: '待绑定',
        balance: balance,
      );
    }
    final normalizedBound = normalizeDeviceInput(boundIdentifier);
    if (!isFormattedMac(normalizedBound)) {
      // 历史缓存可能仅保存了非 MAC 的 snCode，无法直接调用 /device/info/mac，
      // 尝试从近期账单补全，查不到时返回 null 交由控制器保留既有设备缓存并仅刷新余额。
      final discovered = await _discoverRecentDeviceFromBills(
        creds,
        balance: balance,
      );
      return discovered;
    }
    final resolved = await resolveDevice(creds, normalizedBound);
    return resolved.copyWith(balance: balance);
  }

  @override
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  }) async {
    final snCode = device?.imeiOrSn ?? '';
    if (snCode.isEmpty) return null;
    final snapshot = await _queryUsingState(creds, snCode);
    if (!snapshot.inUse) return null;
    if (snapshot.isOwner == false) return null;
    if (snapshot.snCode.isNotEmpty && !_sameSn(snapshot.snCode, snCode)) {
      throw const WaterApiException('设备返回的序列号与当前绑定不一致，请稍后刷新重试');
    }
    if (snapshot.isOwner != true || snapshot.orderNo.isEmpty) {
      // 设备确实被占用，但归属/订单号不明确：不能把它当成“空闲”进而清掉本地未结束订单。
      throw WaterApiException(
        snapshot.message.isNotEmpty
            ? '设备正在使用中（${snapshot.message}），暂未确认订单归属，请稍后刷新'
            : '设备正在使用中，暂未确认订单归属，请稍后刷新',
      );
    }
    return WaterActiveOrder(
      vendor: WaterVendor.quzhi,
      orderNo: snapshot.orderNo,
      imeiOrSn: snCode,
      startedAt: DateTime.now(),
      deviceName: device?.shortLabel ?? '趣智水表',
      statusDesc: '使用中',
    );
  }

  static String _compactSn(String value) =>
      value.trim().replaceAll(':', '').replaceAll('-', '').toUpperCase();

  static bool _sameSn(String a, String b) {
    final ca = _compactSn(a);
    final cb = _compactSn(b);
    return ca.isNotEmpty && ca == cb;
  }

  static bool _isAlreadyClosedMessage(String message) {
    const keys = ['已在', '已结束', '已关闭', '不存在', '已完成', '未在使用', '无订单', '已结算'];
    return keys.any(message.contains);
  }

  /// 查询设备当前的云端占用情况。
  ///
  /// `/order/tcpDevice/query/rateOrder/using` 的约定：
  /// - 空闲：`success=true` 且 `data.orderNo=null`（`isOwner=true` 不代表在用）；
  /// - 使用中：`errorCode=307` 或 `data.orderNo` 非空，归属看 `data.isOwner`；
  /// - 不能只按 `success` 或 `orderNo` 判断“空闲”，否则会把未结束订单清掉。
  Future<
      ({
        bool inUse,
        bool? isOwner,
        String orderNo,
        String snCode,
        String message,
      })> _queryUsingState(
    WaterCredentials creds,
    String snCode,
  ) async {
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/order/tcpDevice/query/rateOrder/using',
        data: {
          ..._authFields(creds),
          'xfModel': 0,
          'snCode': snCode,
        },
        options: _options(creds),
      ),
      allowedErrorCodes: const {307},
    );
    final code = _asInt(map['errorCode']);
    final success = map['success'] == true;
    final rawData = map['data'];
    final data =
        rawData is Map<String, dynamic> ? rawData : const <String, dynamic>{};
    final orderNo = (data['orderNo']?.toString() ?? '').trim();
    final ownerRaw = data['isOwner'];
    final isOwner = ownerRaw == null ? null : _asBool(ownerRaw);
    final responseSn = (data['snCode']?.toString() ?? '').trim();
    final state = _asInt(data['state']);
    final inUse =
        code == 307 || (success && (orderNo.isNotEmpty || state == 1));
    final message =
        (map['errorMessage']?.toString() ?? map['msg']?.toString() ?? '')
            .trim();
    return (
      inUse: inUse,
      isOwner: isOwner,
      orderNo: orderNo,
      snCode: responseSn,
      message: message,
    );
  }

  /// `/order/consumeOrder/result/query` 的 `consumeMoney` 单位是厘（数字），
  /// 与账单列表里单位为元的字符串同名字段不同。
  Future<double?> _fetchConsumedYuan(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
    try {
      final map = await _unwrap(
        _dio.post<dynamic>(
          '/order/consumeOrder/result/query',
          data: {
            ..._authFields(creds),
            'snCode': order.imeiOrSn,
            'orderNo': order.orderNo,
          },
          options: _options(creds),
        ),
      );
      final data = map['data'];
      if (data is! Map<String, dynamic>) return null;
      final li = _asDouble(data['consumeMoney']);
      if (li == null || li <= 0) return null;
      return li / 1000.0;
    } on WaterSessionExpiredException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<WaterActiveOrder> startWater(
    WaterCredentials creds,
    WaterDevice device,
  ) async {
    if (device.imeiOrSn.isEmpty) {
      throw const WaterApiException('请先绑定趣智校园设备编号或 MAC 地址');
    }
    if (device.isBleOnly) {
      throw const WaterApiException('该水表为蓝牙设备，请点击下方「支付宝免广告直达」开启');
    }
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/order/tcpDevice/downRate/rateOrder',
        data: {
          ..._authFields(creds),
          'xfModel': 0,
          'snCode': device.imeiOrSn,
        },
        options: _options(creds),
      ),
    );
    final data = map['data'];
    var orderNo = data is Map<String, dynamic>
        ? (data['orderNo']?.toString() ?? '').trim()
        : '';
    var lastPendingMessage = '';

    // rateOrder 的 data 通常为 null；orderNo 要紧接着查 downRateResult。
    // 设备联网下发需要时间，第一次查询常常返回 errorCode=1“网络通讯慢”，
    // 只查一次就判失败会导致水已流出但 App 没有“停止用水”入口。
    if (orderNo.isEmpty) {
      for (var attempt = 0; attempt < 9 && orderNo.isEmpty; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        try {
          final check = await _unwrap(
            _dio.post<dynamic>(
              '/order/tcpDevice/query/downRateResult',
              data: {
                ..._authFields(creds),
                'snCode': device.imeiOrSn,
              },
              options: _options(creds),
            ),
          );
          final checkData = check['data'];
          if (checkData is Map<String, dynamic>) {
            final candidate = (checkData['orderNo']?.toString() ?? '').trim();
            final state = _asInt(checkData['state']);
            final result = _asInt(checkData['result']);
            final confirmed = candidate.isNotEmpty || state == 1 || result == 0;
            if (confirmed && candidate.isNotEmpty) {
              orderNo = candidate;
              break;
            }
            if (confirmed) {
              // 已经确认开阀但这一轮还没带订单号，再等一轮拿到 orderNo 才能可靠关阀。
              lastPendingMessage = '正在获取订单号';
            }
          }
        } on WaterSessionExpiredException {
          rethrow;
        } on WaterApiException catch (e) {
          lastPendingMessage = e.message;
        } catch (_) {
          // 单次网络抖动继续下一轮确认
        }
      }
    }

    if (orderNo.isEmpty) {
      try {
        final active = await queryActiveOrder(creds, device: device);
        if (active != null) return active;
      } on WaterSessionExpiredException {
        rethrow;
      } catch (_) {}
      throw WaterApiException(
        lastPendingMessage.isNotEmpty && lastPendingMessage != '正在获取订单号'
            ? '开阀结果未确认（$lastPendingMessage）：水表可能已开启，请稍后刷新查看，勿重复开阀'
            : '开阀结果未确认：水表可能已开启，请稍后刷新查看，勿重复开阀',
      );
    }

    return WaterActiveOrder(
      vendor: WaterVendor.quzhi,
      orderNo: orderNo,
      imeiOrSn: device.imeiOrSn,
      startedAt: DateTime.now(),
      deviceName: device.shortLabel,
      statusDesc: '已开启',
    );
  }

  @override
  Future<WaterActiveOrder> queryOrderStatus(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
    // 用“进行中订单”接口判断是否仍在用水。consumeOrder/result/query 只有结算金额，
    // 没有 state/status 字段，拿它轮询会永远判定“使用中”。
    final snapshot = await _queryUsingState(creds, order.imeiOrSn);
    if (snapshot.snCode.isNotEmpty &&
        !_sameSn(snapshot.snCode, order.imeiOrSn)) {
      return order.copyWith(statusDesc: '状态核对中');
    }
    final ended = !snapshot.inUse ||
        snapshot.isOwner == false ||
        (snapshot.orderNo.isNotEmpty &&
            order.orderNo.isNotEmpty &&
            snapshot.orderNo != order.orderNo);
    if (!ended) {
      return order.copyWith(statusDesc: '使用中', isActive: true);
    }
    final consumedYuan = await _fetchConsumedYuan(creds, order);
    return order.copyWith(
      statusDesc: '已结束',
      monetary: consumedYuan,
      isActive: false,
    );
  }

  @override
  Future<void> stopWater(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
    try {
      await _unwrap(
        _dio.post<dynamic>(
          '/order/tcpDevice/closeOrder',
          data: {
            ..._authFields(creds),
            'snCode': order.imeiOrSn,
            'orderNo': order.orderNo,
          },
          options: _options(creds),
        ),
      );
    } on WaterSessionExpiredException {
      rethrow;
    } on WaterApiException catch (e) {
      // 307 或“已在/已结束”等文案说明订单可能已经收口，继续走状态确认；
      // 其余明确失败（如设备离线）交给控制器保留“停止用水”入口。
      if (e.code != 307 && !_isAlreadyClosedMessage(e.message)) rethrow;
    }

    // 关阀历史结果接口可能返回 data=null，只作为辅助调用，不能当作“已关闭”的证据。
    try {
      await _unwrap(
        _dio.post<dynamic>(
          '/order/tcpDevice/closeOrder/result/query',
          data: {
            ..._authFields(creds),
            'snCode': order.imeiOrSn,
            'orderNo': order.orderNo,
          },
          options: _options(creds),
        ),
      );
    } catch (_) {}

    // 以同一设备的进行中订单为准：明确空闲、已换成别人的订单、或已换成新的订单号
    // 才算原订单结束。受理成功不等于设备已经停止出水。
    for (var attempt = 0; attempt < 9; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
      try {
        final snapshot = await _queryUsingState(creds, order.imeiOrSn);
        if (snapshot.snCode.isNotEmpty &&
            !_sameSn(snapshot.snCode, order.imeiOrSn)) {
          continue;
        }
        final ended = !snapshot.inUse ||
            snapshot.isOwner == false ||
            (snapshot.orderNo.isNotEmpty &&
                order.orderNo.isNotEmpty &&
                snapshot.orderNo != order.orderNo);
        if (ended) return;
      } on WaterSessionExpiredException {
        rethrow;
      } catch (_) {
        // 单次复核失败继续下一轮
      }
    }
    throw const WaterApiException('关阀结果未确认，设备可能仍在出水，请稍后重试');
  }
}
