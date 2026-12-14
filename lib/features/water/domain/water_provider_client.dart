import 'water_models.dart';

/// 多厂商宿舍水控统一协议接口
abstract class WaterProviderClient {
  WaterVendor get vendor;

  /// 是否需要图形验证码才能发短信（塔内生活需要，趣智不需要）
  bool get requiresCaptcha;

  /// 是否支持密码登录（趣智支持，塔内生活仅短信登录）
  bool get supportsPasswordLogin;

  /// 拉取图形验证码；不需要时返回 null
  Future<WaterCaptcha?> fetchCaptcha(String phone);

  /// 发送短信验证码
  Future<void> sendSmsCode({
    required String phone,
    String? captchaUuid,
    String? captchaCode,
  });

  /// 短信验证码登录
  Future<WaterCredentials> loginWithSms({
    required String phone,
    required String smsCode,
  });

  /// 账号密码登录（若厂商不支持则抛出 UnsupportedError）
  Future<WaterCredentials> loginWithPassword({
    required String phone,
    required String password,
  });

  /// 拉取当前账号绑定的默认设备及余额/供水时段状态；
  /// [boundIdentifier] 为本地额外绑定的设备标识（如趣智 MAC/SN）
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  });

  /// 手动/扫码绑定设备（主要用于趣智校园按 MAC/SN 解析设备）
  Future<WaterDevice> resolveDevice(
    WaterCredentials creds,
    String rawInput,
  );

  /// 查询服务端当前正在进行中的订单（用于启动超时或重启恢复）
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  });

  /// 下发开阀指令
  Future<WaterActiveOrder> startWater(
    WaterCredentials creds,
    WaterDevice device,
  );

  /// 轮询指定订单状态（识别是否仍在用水中或已自动停水）
  Future<WaterActiveOrder> queryOrderStatus(
    WaterCredentials creds,
    WaterActiveOrder order,
  );

  /// 下发关阀结算指令
  Future<void> stopWater(
    WaterCredentials creds,
    WaterActiveOrder order,
  );

  /// 刷新账户余额（关阀后调用）
  Future<double?> fetchBalance(WaterCredentials creds);
}
