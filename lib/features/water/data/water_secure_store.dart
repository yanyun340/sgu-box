import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/water_models.dart';

/// 水控本地持久化接口（凭据加密存储 + 非敏感状态缓存，便于单元测试替换）
abstract class WaterStore {
  Future<WaterVendor> loadPreferredVendor();

  /// 返回用户显式保存过的服务商；若从未显式选择则返回 null
  Future<WaterVendor?> loadSavedPreferredVendor();

  Future<void> savePreferredVendor(WaterVendor vendor);

  Future<WaterCredentials?> loadCredentials(WaterVendor vendor);
  Future<void> saveCredentials(WaterCredentials creds);
  Future<void> clearCredentials(WaterVendor vendor);

  Future<WaterDevice?> loadCachedDevice(WaterVendor vendor);
  Future<void> saveCachedDevice(WaterDevice device);
  Future<void> clearCachedDevice(WaterVendor vendor);

  Future<String?> loadBoundIdentifier(WaterVendor vendor);
  Future<void> saveBoundIdentifier(WaterVendor vendor, String identifier);
  Future<void> clearBoundIdentifier(WaterVendor vendor);

  Future<WaterActiveOrder?> loadActiveOrder(WaterVendor vendor);
  Future<void> saveActiveOrder(WaterActiveOrder order);
  Future<void> clearActiveOrder(WaterVendor vendor);

  Future<int> loadLastStartAttemptMs(WaterVendor vendor);
  Future<void> saveLastStartAttemptMs(WaterVendor vendor, int timestampMs);
}

/// 默认实现：敏感凭据走系统 Keystore/Keychain（flutter_secure_storage），
/// 非敏感缓存与偏好走 SharedPreferences。
class DefaultWaterStore implements WaterStore {
  DefaultWaterStore({FlutterSecureStorage? secureStorage})
      : _secure = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  final FlutterSecureStorage _secure;

  /// 与旧版 HomePage 保持同一 Key，老用户偏好无缝迁移
  static const _preferredVendorKey = 'sgu_box_shower_mode_v1';

  String _credsKey(WaterVendor v) => 'sgu_box_water_creds_${v.name}';
  String _deviceKey(WaterVendor v) => 'sgu_box_water_device_${v.name}';
  String _boundIdKey(WaterVendor v) => 'sgu_box_water_bound_${v.name}';
  String _orderKey(WaterVendor v) => 'sgu_box_water_order_${v.name}';
  String _cooldownKey(WaterVendor v) => 'sgu_box_water_cooldown_${v.name}';

  @override
  Future<WaterVendor?> loadSavedPreferredVendor() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_preferredVendorKey);
    if (saved == WaterVendor.quzhi.name) return WaterVendor.quzhi;
    if (saved == WaterVendor.tanei.name) return WaterVendor.tanei;
    return null;
  }

  @override
  Future<WaterVendor> loadPreferredVendor() async {
    return (await loadSavedPreferredVendor()) ?? WaterVendor.tanei;
  }

  @override
  Future<void> savePreferredVendor(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_preferredVendorKey, vendor.name);
  }

  @override
  Future<WaterCredentials?> loadCredentials(WaterVendor vendor) async {
    try {
      final raw = await _secure.read(key: _credsKey(vendor));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WaterCredentials.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveCredentials(WaterCredentials creds) async {
    await _secure.write(
      key: _credsKey(creds.vendor),
      value: jsonEncode(creds.toJson()),
    );
  }

  @override
  Future<void> clearCredentials(WaterVendor vendor) async {
    try {
      await _secure.delete(key: _credsKey(vendor));
    } catch (_) {
      // 忽略系统 Keystore 偶发删除异常
    }
  }

  @override
  Future<WaterDevice?> loadCachedDevice(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deviceKey(vendor));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WaterDevice.fromCacheJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveCachedDevice(WaterDevice device) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _deviceKey(device.vendor),
      jsonEncode(device.toCacheJson()),
    );
    if (!saved) throw const WaterApiException('设备缓存写入失败');
  }

  @override
  Future<void> clearCachedDevice(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_deviceKey(vendor));
  }

  @override
  Future<String?> loadBoundIdentifier(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString(_boundIdKey(vendor));
    return (v == null || v.trim().isEmpty) ? null : v.trim();
  }

  @override
  Future<void> saveBoundIdentifier(
      WaterVendor vendor, String identifier) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_boundIdKey(vendor), identifier.trim());
  }

  @override
  Future<void> clearBoundIdentifier(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_boundIdKey(vendor));
  }

  @override
  Future<WaterActiveOrder?> loadActiveOrder(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_orderKey(vendor));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WaterActiveOrder.fromCacheJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveActiveOrder(WaterActiveOrder order) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _orderKey(order.vendor),
      jsonEncode(order.toCacheJson()),
    );
    if (!saved) throw const WaterApiException('订单缓存写入失败');
  }

  @override
  Future<void> clearActiveOrder(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_orderKey(vendor))) {
      throw const WaterApiException('订单缓存清理失败');
    }
  }

  @override
  Future<int> loadLastStartAttemptMs(WaterVendor vendor) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_cooldownKey(vendor)) ?? 0;
  }

  @override
  Future<void> saveLastStartAttemptMs(
      WaterVendor vendor, int timestampMs) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setInt(_cooldownKey(vendor), timestampMs)) {
      throw const WaterApiException('无法保存防重复开水记录，本次未发送开水请求');
    }
  }
}
