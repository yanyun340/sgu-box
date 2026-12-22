import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

/// 校园地图单次定位结果（坐标已从 WGS-84 纠偏为 GCJ-02）
@immutable
class CampusLocationFix {
  const CampusLocationFix({
    required this.location,
    required this.accuracyMeters,
    required this.timestamp,
  });

  final LatLng location;
  final double accuracyMeters;
  final DateTime timestamp;
}

/// 定位通道异常（携带面向用户的可读错误文案）
class CampusLocationException implements Exception {
  const CampusLocationException({required this.code, required this.message});

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 校园地图定位服务（通过 Android 原生 LocationManager + GCJ-02 纠偏，零新增 Pub 依赖）
class CampusLocationService {
  const CampusLocationService();

  static const MethodChannel _channel = MethodChannel('sgu_box/campus_location');

  static const double _earthAxis = 6378245.0;
  static const double _eccentricitySq = 0.00669342162296594323;
  static const Distance _distance = Distance();

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('hasLocationPermission');
      return granted ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    try {
      final granted =
          await _channel.invokeMethod<bool>('requestLocationPermission');
      return granted ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    if (!isSupported) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('openAppSettings');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<CampusLocationFix> fetchCurrentLocation() async {
    if (!isSupported) {
      throw const CampusLocationException(
        code: 'UNSUPPORTED_PLATFORM',
        message: '当前平台暂不支持原生校园定位',
      );
    }

    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getCurrentLocation',
      );
      if (raw == null) {
        throw const CampusLocationException(
          code: 'EMPTY_RESULT',
          message: '未能获取当前位置，请稍后重试',
        );
      }

      final lat = (raw['lat'] as num?)?.toDouble();
      final lng = (raw['lng'] as num?)?.toDouble();
      if (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat.abs() > 90.0 ||
          lng.abs() > 180.0) {
        throw const CampusLocationException(
          code: 'INVALID_COORDS',
          message: '定位坐标异常，请移步室外重试',
        );
      }

      final accuracy = (raw['accuracy'] as num?)?.toDouble() ?? 50.0;
      final timestampMs = (raw['timestampMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;

      return CampusLocationFix(
        location: wgs84ToGcj02(lat, lng),
        accuracyMeters: accuracy.isFinite && accuracy > 0 ? accuracy : 50.0,
        timestamp: DateTime.fromMillisecondsSinceEpoch(timestampMs),
      );
    } on MissingPluginException {
      throw const CampusLocationException(
        code: 'UNSUPPORTED_PLATFORM',
        message: '当前客户端未集成原生定位通道',
      );
    } on PlatformException catch (e) {
      throw CampusLocationException(
        code: e.code,
        message: e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : '定位失败，请检查定位权限与系统定位开关',
      );
    }
  }

  /// WGS-84 → GCJ-02（中国大陆火星坐标系纠偏；境外坐标原样返回）
  static LatLng wgs84ToGcj02(double lat, double lng) {
    if (_outOfChina(lat, lng)) {
      return LatLng(lat, lng);
    }
    var dLat = _transformLat(lng - 105.0, lat - 35.0);
    var dLng = _transformLng(lng - 105.0, lat - 35.0);
    final radLat = lat / 180.0 * math.pi;
    var magic = math.sin(radLat);
    magic = 1 - _eccentricitySq * magic * magic;
    final sqrtMagic = math.sqrt(magic);
    dLat = (dLat * 180.0) /
        ((_earthAxis * (1 - _eccentricitySq)) /
            (magic * sqrtMagic) *
            math.pi);
    dLng = (dLng * 180.0) / (_earthAxis / sqrtMagic * math.cos(radLat) * math.pi);
    return LatLng(lat + dLat, lng + dLng);
  }

  /// 计算两坐标之间的直线距离（米）
  static double distanceMeters(LatLng a, LatLng b) {
    return _distance.as(LengthUnit.Meter, a, b).toDouble();
  }

  /// 格式化面向用户的距离文案（例如 `距您 85m` / `距您 1.5km`）
  static String formatDistance(double meters) {
    if (!meters.isFinite || meters < 0) return '距您 --';
    if (meters < 999.5) {
      final rounded = meters.round();
      return '距您 ${rounded < 1 ? 1 : rounded}m';
    }
    final tenths = (meters / 100.0).round();
    return '距您 ${tenths ~/ 10}.${tenths % 10}km';
  }

  static bool _outOfChina(double lat, double lng) {
    return lng < 72.004 || lng > 137.8347 || lat < 0.8293 || lat > 55.8271;
  }

  static double _transformLat(double x, double y) {
    var ret = -100.0 +
        2.0 * x +
        3.0 * y +
        0.2 * y * y +
        0.1 * x * y +
        0.2 * math.sqrt(x.abs());
    ret += (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    ret += (20.0 * math.sin(y * math.pi) +
            40.0 * math.sin(y / 3.0 * math.pi)) *
        2.0 /
        3.0;
    ret += (160.0 * math.sin(y / 12.0 * math.pi) +
            320.0 * math.sin(y * math.pi / 30.0)) *
        2.0 /
        3.0;
    return ret;
  }

  static double _transformLng(double x, double y) {
    var ret = 300.0 +
        x +
        2.0 * y +
        0.1 * x * x +
        0.1 * x * y +
        0.1 * math.sqrt(x.abs());
    ret += (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    ret += (20.0 * math.sin(x * math.pi) +
            40.0 * math.sin(x / 3.0 * math.pi)) *
        2.0 /
        3.0;
    ret += (150.0 * math.sin(x / 12.0 * math.pi) +
            300.0 * math.sin(x / 30.0 * math.pi)) *
        2.0 /
        3.0;
    return ret;
  }
}
