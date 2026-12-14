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
    final raw = '${phone.substring(0, 3)}${phone.substring(phone.length - 4)}klcx';
    return md5.convert(utf8.encode(raw)).toString();
  }

  /// 趣智校园密码编码：MD5 后取末尾 10 位大写
  @visibleForTesting
  static String encodePassword(String rawPassword) {
    final digest = md5.convert(utf8.encode(rawPassword)).toString();
    return digest.substring(digest.length - 10).toUpperCase();
  }

  /// 从用户输入或二维码文本中提取 MAC 地址或设备 SN 编号
  @visibleForTesting
  static String normalizeDeviceInput(String raw) {
    final input = raw.trim();
    if (input.isEmpty) return '';
    final macWithColons =
        RegExp(r'([0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5})').firstMatch(input);
    if (macWithColons != null) {
      return macWithColons.group(1)!.replaceAll('-', ':').toUpperCase();
    }
    final paramMatch =
        RegExp(r'(?:mac|macAddress|snCode|sn|did)=([^&#\s]+)', caseSensitive: false)
            .firstMatch(input);
    if (paramMatch != null) {
      return Uri.decodeComponent(paramMatch.group(1)!).trim();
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

  Future<Map<String, dynamic>> _unwrap(Future<Response<dynamic>> future) async {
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
      final msg = (map['errorMessage']?.toString() ?? map['msg']?.toString() ?? '').trim();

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

      if (success == false || (errorCode != null && errorCode != 0 && success != true)) {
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
    final accountMap =
        userAccount is Map<String, dynamic> ? userAccount : const <String, dynamic>{};

    final loginCode = data['loginCode']?.toString() ?? '';
    final userId = data['userId']?.toString() ?? '';
    final accountId = (accountMap['accountId'] ?? data['accountId'])?.toString() ?? '';
    final projectId = (accountMap['projectId'] ?? data['projectId'])?.toString() ?? '';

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

  /// 解析 `/account/wallet` 响应（兼容 `money` 为字符串及 `accountRealMoney` 数值）
  @visibleForTesting
  static double? parseWalletBalance(Map<String, dynamic> map) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    double? toDouble(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String && v.trim().isNotEmpty) return double.tryParse(v.trim());
      return null;
    }

    return toDouble(data['accountRealMoney']) ??
        toDouble(data['money']) ??
        toDouble(data['balance']) ??
        toDouble(data['totalMoney']);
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
      throw const WaterApiException('请输入有效的设备 MAC 地址或编号');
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
    final snCode = data['snCode']?.toString() ?? normalized;
    final deviceId = data['deviceId']?.toString() ?? snCode;
    final name = data['deviceName']?.toString() ??
        data['name']?.toString() ??
        '趣智热水设备';
    final isBle = (data['isBle'] == true) || (data['isBle'] == 1);
    final onlineStatusId = data['onlineStatusId'] ?? data['onlineStatus'];
    final isOnline = onlineStatusId != null ? onlineStatusId == 1 : true;
    final withholdMoney = (data['withholdMoney'] as num?)?.toDouble();

    return WaterDevice(
      vendor: WaterVendor.quzhi,
      deviceId: deviceId,
      imeiOrSn: snCode,
      displayName: name,
      isOnline: isOnline,
      statusDesc: isBle ? '蓝牙水表' : (isOnline ? '在线' : '离线'),
      isBleOnly: isBle,
      withholdFee: withholdMoney,
    );
  }

  @override
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  }) async {
    final balance = await fetchBalance(creds);
    if (boundIdentifier == null || boundIdentifier.trim().isEmpty) {
      // 尚未绑定具体设备时返回账号摘要占位，供页面显示余额并引导绑定
      return WaterDevice(
        vendor: WaterVendor.quzhi,
        deviceId: '',
        imeiOrSn: '',
        displayName: '未绑定趣智设备',
        statusDesc: '待绑定',
        balance: balance,
      );
    }
    try {
      final resolved = await resolveDevice(creds, boundIdentifier);
      return resolved.copyWith(balance: balance);
    } catch (_) {
      return WaterDevice(
        vendor: WaterVendor.quzhi,
        deviceId: boundIdentifier,
        imeiOrSn: boundIdentifier,
        displayName: '已绑定趣智设备',
        statusDesc: '在线',
        balance: balance,
      );
    }
  }

  @override
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  }) async {
    final snCode = device?.imeiOrSn ?? '';
    if (snCode.isEmpty) return null;
    try {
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
      );
      final data = map['data'];
      if (data is! Map<String, dynamic>) return null;
      final orderNo = data['orderNo']?.toString() ?? '';
      if (orderNo.isEmpty) return null;
      return WaterActiveOrder(
        vendor: WaterVendor.quzhi,
        orderNo: orderNo,
        imeiOrSn: snCode,
        startedAt: DateTime.now(),
        deviceName: device?.shortLabel ?? '趣智水表',
        statusDesc: '使用中',
        monetary: (data['consumeMoney'] as num?)?.toDouble(),
      );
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
    var orderNo =
        data is Map<String, dynamic> ? data['orderNo']?.toString() ?? '' : '';

    // 云端下发后复核一次开阀状态以补齐 orderNo
    if (orderNo.isEmpty) {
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
          orderNo = checkData['orderNo']?.toString() ?? '';
        }
      } catch (_) {
        // 交由外层订单恢复兜底
      }
    }

    if (orderNo.isEmpty) {
      final active = await queryActiveOrder(creds, device: device);
      if (active != null) return active;
      throw const WaterApiException('开阀结果未确认，请刷新查看设备状态');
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
    if (data is! Map<String, dynamic>) return order;
    final state = (data['orderStatus'] as num?)?.toInt() ??
        (data['status'] as num?)?.toInt();
    final isEnded = state != null && state != 1 && state != 0;
    return order.copyWith(
      statusDesc: isEnded ? '已结束' : '使用中',
      monetary: (data['consumeMoney'] as num?)?.toDouble() ?? order.monetary,
      isActive: !isEnded,
    );
  }

  @override
  Future<void> stopWater(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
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
    // 尽力查询一次关阀结果，不阻塞主返回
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
  }
}
