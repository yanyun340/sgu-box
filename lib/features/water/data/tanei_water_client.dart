import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../domain/water_models.dart';
import '../domain/water_provider_client.dart';

/// 塔内生活（广州小马智能 / minienergy.cn）纯云端水控客户端
class TaneiWaterClient implements WaterProviderClient {
  TaneiWaterClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl,
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 18),
                sendTimeout: const Duration(seconds: 12),
                headers: const {
                  'X-Requested-With': 'XMLHttpRequest',
                  'Accept': '*/*',
                  'Accept-Language': 'zh-CN,zh;q=0.9',
                },
              ),
            );

  static const String baseUrl = 'https://www.minienergy.cn/service-tnsh/client';

  final Dio _dio;

  @override
  WaterVendor get vendor => WaterVendor.tanei;

  @override
  bool get requiresCaptcha => true;

  @override
  bool get supportsPasswordLogin => false;

  Options _authOptions(WaterCredentials? creds, {String? contentType}) {
    return Options(
      contentType: contentType ?? Headers.formUrlEncodedContentType,
      headers: {
        'userToken': creds?.token ?? '',
      },
    );
  }

  Future<Map<String, dynamic>> _unwrap(Future<Response<dynamic>> future) async {
    try {
      final resp = await future;
      if (resp.statusCode == 401) {
        throw const WaterSessionExpiredException();
      }
      final raw = resp.data;
      final Map<String, dynamic> map;
      if (raw is Map<String, dynamic>) {
        map = raw;
      } else if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) {
          throw const WaterApiException('服务端返回格式异常');
        }
        map = decoded;
      } else {
        throw const WaterApiException('服务端返回为空');
      }

      final code = (map['code'] as num?)?.toInt() ?? -1;
      final msg = (map['msg']?.toString() ?? '').trim();

      if (code == 401 ||
          msg.contains('登录已过期') ||
          msg.contains('token失效') ||
          msg.contains('Token失效') ||
          msg.contains('未登录') ||
          msg.contains('请重新登录')) {
        throw WaterSessionExpiredException(
          msg.isEmpty ? '塔内生活登录已过期，请重新登录' : msg,
        );
      }

      if (code != 0) {
        throw WaterApiException(
          msg.isEmpty ? '请求失败（$code）' : msg,
          code: code,
        );
      }
      return map;
    } on WaterSessionExpiredException {
      rethrow;
    } on WaterApiException {
      rethrow;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        throw const WaterSessionExpiredException();
      }
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout;
      if (isTimeout) {
        throw const WaterApiException('请求超时，请检查网络或确认设备状态', isTimeout: true);
      }
      throw WaterApiException(
        e.message?.isNotEmpty == true ? '网络异常，请稍后重试' : '网络连接失败',
      );
    }
  }

  @override
  Future<WaterCaptcha?> fetchCaptcha(String phone) async {
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/user/captcha',
        queryParameters: {'mobileNo': phone.trim()},
        options: _authOptions(null),
      ),
    );
    final data = map['data'];
    if (data is! Map<String, dynamic>) {
      throw const WaterApiException('图形验证码获取失败');
    }
    final uuid = data['captchaUuid']?.toString() ?? '';
    final imgStr = data['img']?.toString() ?? '';
    if (uuid.isEmpty || imgStr.isEmpty) {
      throw const WaterApiException('图形验证码数据不完整');
    }
    final cleaned = imgStr.contains(',') ? imgStr.split(',').last : imgStr;
    try {
      final bytes = base64Decode(cleaned.replaceAll(RegExp(r'\s+'), ''));
      if (bytes.isEmpty) {
        throw const WaterApiException('图形验证码数据为空，请点击重试');
      }
      return WaterCaptcha(
        uuid: uuid,
        imageBytes: bytes,
      );
    } on WaterApiException {
      rethrow;
    } catch (_) {
      throw const WaterApiException('图形验证码解码失败，请点击重试');
    }
  }

  @override
  Future<void> sendSmsCode({
    required String phone,
    String? captchaUuid,
    String? captchaCode,
  }) async {
    if (captchaUuid == null ||
        captchaUuid.isEmpty ||
        captchaCode == null ||
        captchaCode.trim().isEmpty) {
      throw const WaterApiException('请先输入图形验证码');
    }
    await _unwrap(
      _dio.get<dynamic>(
        '/user/getValidCodeC',
        queryParameters: {
          'mobileNo': phone.trim(),
          'service': 'login',
          'captchaUuid': captchaUuid,
          'captchaCode': captchaCode.trim(),
        },
        options: _authOptions(null, contentType: Headers.jsonContentType),
      ),
    );
  }

  @override
  Future<WaterCredentials> loginWithSms({
    required String phone,
    required String smsCode,
  }) async {
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/user/loginByVerifyCode',
        data: {
          // 实测后端仅对 code 做非空校验，传入非空占位值即可脱离微信环境登录
          'code': 'sgu_box_app',
          'phoneNumber': phone.trim(),
          'verifyCode': smsCode.trim(),
        },
        options: _authOptions(null, contentType: Headers.jsonContentType),
      ),
    );
    final data = map['data'];
    final token =
        data is Map<String, dynamic> ? data['userToken']?.toString() ?? '' : '';
    if (token.isEmpty) {
      throw const WaterApiException('登录未返回有效凭证，请重试');
    }
    return WaterCredentials(
      vendor: WaterVendor.tanei,
      phone: phone.trim(),
      token: token,
    );
  }

  @override
  Future<WaterCredentials> loginWithPassword({
    required String phone,
    required String password,
  }) {
    throw UnsupportedError('塔内生活仅支持短信验证码登录');
  }

  @override
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  }) async {
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/account/wcm/queryAccountWcm',
        options: _authOptions(creds),
      ),
    );
    final parsed = parseAccountWcm(map);
    if (parsed == null) return null;
    WaterDevice device = parsed;

    // 个人模式扣的是个人账户余额（/user/getAccountInfo -> data.accountInfo.balance），
    // 与 queryAccountWcm 返回的宿舍公共账户余额（publicBalance）相互独立。
    try {
      final personalBalance = await fetchBalance(creds);
      if (personalBalance != null) {
        device = device.copyWith(balance: personalBalance);
      }
    } on WaterSessionExpiredException {
      rethrow;
    } catch (_) {
      // 忽略个人余额拉取偶发失败
    }

    // 顺手拉取计费与自动关阀配置（失败不影响主流程）
    if (device.deviceId.isNotEmpty) {
      try {
        final cfgMap = await _unwrap(
          _dio.get<dynamic>(
            '/account/wcm/queryWcmConfig',
            queryParameters: {'wcmId': device.deviceId},
            options: _authOptions(creds),
          ),
        );
        device = mergeWcmConfig(device, cfgMap);
      } on WaterSessionExpiredException {
        rethrow;
      } catch (_) {
        // 忽略配置拉取偶发失败
      }
    }
    return device;
  }

  @override
  Future<WaterDevice> resolveDevice(
    WaterCredentials creds,
    String rawInput,
  ) async {
    final device = await fetchDeviceStatus(creds);
    if (device == null) {
      throw const WaterApiException('当前账号未绑定宿舍水表，请先在塔内生活小程序完成一次宿舍绑定');
    }
    return device;
  }

  @override
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  }) async {
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/account/wcm/queryInUseOrder',
        options: _authOptions(creds),
      ),
    );
    return parseInUseOrder(map, fallbackImei: device?.imeiOrSn ?? '');
  }

  @override
  Future<WaterActiveOrder> startWater(
    WaterCredentials creds,
    WaterDevice device,
  ) async {
    final map = await _unwrap(
      _dio.post<dynamic>(
        '/account/wcm/consumptionStart',
        data: {'imei': device.imeiOrSn},
        options: _authOptions(creds),
      ),
    );
    final data = map['data'];
    final orderNo =
        data is Map<String, dynamic> ? data['orderNo']?.toString() ?? '' : '';
    if (orderNo.isEmpty) {
      throw const WaterApiException('开阀未返回订单号，请核实水表状态');
    }
    return WaterActiveOrder(
      vendor: WaterVendor.tanei,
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
      _dio.get<dynamic>(
        '/account/wcm/queryOrderInfo',
        queryParameters: {
          'orderNo': order.orderNo,
          'imei': order.imeiOrSn,
        },
        options: _authOptions(creds),
      ),
    );
    return parseOrderInfo(map, order);
  }

  @override
  Future<void> stopWater(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
    await _unwrap(
      _dio.post<dynamic>(
        '/account/wcm/consumptionEnd',
        data: {
          'orderNo': order.orderNo,
          'imei': order.imeiOrSn,
        },
        options: _authOptions(creds),
      ),
    );
  }

  @override
  Future<double?> fetchBalance(WaterCredentials creds) async {
    final map = await _unwrap(
      _dio.get<dynamic>(
        '/user/getAccountInfo',
        options: _authOptions(creds),
      ),
    );
    return parsePersonalBalance(map);
  }

  /// 解析 `/user/getAccountInfo` 个人账户可用余额（`data.accountInfo.balance + givenBalance`）
  @visibleForTesting
  static double? parsePersonalBalance(Map<String, dynamic> map) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    final info = data['accountInfo'] is Map<String, dynamic>
        ? data['accountInfo'] as Map<String, dynamic>
        : (data['account'] is Map<String, dynamic>
            ? data['account'] as Map<String, dynamic>
            : data);
    final base = (info['balance'] as num?)?.toDouble();
    final given = (info['givenBalance'] as num?)?.toDouble() ?? 0.0;
    if (base == null) return null;
    return base + given;
  }

  /// 解析 `queryAccountWcm` 响应（公开供单元测试校验）
  @visibleForTesting
  static WaterDevice? parseAccountWcm(Map<String, dynamic> map) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    final isBind = data['isBind'] as bool? ?? false;
    final obj = data['wcmObj'];
    if (!isBind || obj is! Map<String, dynamic>) return null;

    final id = obj['id']?.toString() ?? '';
    final imei = obj['imei']?.toString() ?? '';
    if (imei.isEmpty) return null;

    final schoolName = obj['schoolName']?.toString() ?? '';
    final dormName = obj['dormitoryName']?.toString() ?? '';
    final roomName = obj['roomName']?.toString() ?? '';
    final status = (obj['status'] as num?)?.toInt() ?? 0;
    final statusDesc = obj['statusDesc']?.toString() ?? (status == 0 ? '在线' : '离线');
    final publicBalance = (obj['balance'] as num?)?.toDouble();
    final publicGivenBalance = (obj['givenBalance'] as num?)?.toDouble();
    final supplyOpen = obj['hotWaterSupplyOpen'] as bool? ?? true;
    final supportBle = obj['supportBle'] as bool? ?? false;
    final supplyTimes = (obj['hotWaterSupplyTime'] as List?)
            ?.map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList(growable: false) ??
        const <String>[];

    final displayName = [dormName, roomName].where((s) => s.isNotEmpty).join(' ');

    return WaterDevice(
      vendor: WaterVendor.tanei,
      deviceId: id.isEmpty ? imei : id,
      imeiOrSn: imei,
      displayName: displayName.isEmpty ? '宿舍水表' : displayName,
      schoolName: schoolName,
      dormitoryName: dormName,
      roomName: roomName,
      isOnline: status == 0,
      statusDesc: statusDesc,
      isBleOnly: supportBle,
      publicBalance: publicBalance,
      publicGivenBalance: publicGivenBalance,
      supplyTimes: supplyTimes,
      isSupplyOpen: supplyOpen,
    );
  }

  /// 合并 `queryWcmConfig` 计费与自动关阀配置
  @visibleForTesting
  static WaterDevice mergeWcmConfig(
    WaterDevice base,
    Map<String, dynamic> cfgMap,
  ) {
    final data = cfgMap['data'];
    final cfg = data is Map<String, dynamic> ? data['wcmConfig'] : null;
    if (cfg is! Map<String, dynamic>) return base;
    return base.copyWith(
      withholdFee: (cfg['withholdFee'] as num?)?.toDouble(),
      autoOffSeconds: (cfg['turnoffTime'] as num?)?.toInt(),
      rate: (cfg['rate'] as num?)?.toDouble(),
    );
  }

  /// 解析 `queryInUseOrder` 响应
  @visibleForTesting
  static WaterActiveOrder? parseInUseOrder(
    Map<String, dynamic> map, {
    String fallbackImei = '',
  }) {
    final data = map['data'];
    if (data is! Map<String, dynamic>) return null;
    final order = data['order'];
    if (order is! Map<String, dynamic>) return null;
    final orderNo = order['orderNo']?.toString() ?? '';
    if (orderNo.isEmpty) return null;
    final imei = order['imei']?.toString() ?? fallbackImei;
    final startStr = order['startTime']?.toString();
    final parsedStart = startStr != null ? DateTime.tryParse(startStr) : null;
    return WaterActiveOrder(
      vendor: WaterVendor.tanei,
      orderNo: orderNo,
      imeiOrSn: imei,
      startedAt: parsedStart ?? DateTime.now(),
      deviceName: order['deviceName']?.toString() ?? '',
      statusDesc: order['statusDesc']?.toString() ?? '已开启',
      monetary: (order['monetary'] as num?)?.toDouble(),
      waterQuantity: (order['waterQuantity'] as num?)?.toDouble(),
    );
  }

  /// 解析 `queryOrderInfo` 响应
  @visibleForTesting
  static WaterActiveOrder parseOrderInfo(
    Map<String, dynamic> map,
    WaterActiveOrder current,
  ) {
    final data = map['data'];
    final obj = data is Map<String, dynamic> ? data['wcmConsumptionOrder'] : null;
    if (obj is! Map<String, dynamic>) return current;

    final status = obj['status']?.toString() ?? '';
    final statusDesc = obj['statusDesc']?.toString() ?? current.statusDesc;
    final completeTime = obj['completeTime']?.toString();
    final endTime = obj['endTime']?.toString();

    final isEnded = (completeTime != null && completeTime.isNotEmpty) ||
        (endTime != null && endTime.isNotEmpty) ||
        (status.isNotEmpty && status != '1' && status != '0') ||
        statusDesc.contains('结束') ||
        statusDesc.contains('完成') ||
        statusDesc.contains('已关闭') ||
        statusDesc.contains('已停止');

    return current.copyWith(
      deviceName: obj['deviceName']?.toString().isNotEmpty == true
          ? obj['deviceName'].toString()
          : current.deviceName,
      statusDesc: statusDesc,
      monetary: (obj['monetary'] as num?)?.toDouble() ?? current.monetary,
      waterQuantity:
          (obj['waterQuantity'] as num?)?.toDouble() ?? current.waterQuantity,
      isActive: !isEnded,
    );
  }
}
