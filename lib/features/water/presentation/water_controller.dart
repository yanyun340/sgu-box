import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/quzhi_water_client.dart';
import '../data/tanei_water_client.dart';
import '../data/water_secure_store.dart';
import '../domain/water_models.dart';
import '../domain/water_provider_client.dart';

/// 单个水控服务商的独立 UI 状态
@immutable
class VendorWaterState {
  const VendorWaterState({
    required this.vendor,
    this.loggedIn = false,
    this.phone = '',
    this.device,
    this.activeOrder,
    this.captcha,
    this.smsCooldownSec = 0,
    this.startCooldownSec = 0,
    this.isBusy = false,
    this.isRefreshing = false,
    this.message,
    this.isError = false,
    this.lastUpdated,
  });

  final WaterVendor vendor;
  final bool loggedIn;
  final String phone;
  final WaterDevice? device;
  final WaterActiveOrder? activeOrder;
  final WaterCaptcha? captcha;
  final int smsCooldownSec;
  final int startCooldownSec;
  final bool isBusy;
  final bool isRefreshing;
  final String? message;
  final bool isError;
  final DateTime? lastUpdated;

  bool get isInUse => activeOrder != null && activeOrder!.isActive;

  bool get canStartWater {
    if (!loggedIn || isBusy || isInUse || startCooldownSec > 0) return false;
    final d = device;
    if (d == null || d.imeiOrSn.isEmpty) return false;
    if (d.isBleOnly || !d.isOnline) return false;
    if (d.isBalanceInsufficient) return false;
    return true;
  }

  /// 当前无法直接启动时的明确原因（空字符串表示可以启动）
  String? get startBlockedReason {
    if (!loggedIn) return '请先登录账号';
    final d = device;
    if (d == null || d.imeiOrSn.isEmpty) {
      return vendor == WaterVendor.tanei
          ? '未检测到已绑定宿舍水表，请先在塔内生活小程序完成一次绑定'
          : '请先输入或粘贴趣智设备编号 / MAC 地址完成绑定';
    }
    if (d.isBleOnly) return '该水表为蓝牙水表，请使用下方「支付宝免广告直达」开启';
    if (!d.isOnline) return '水表当前离线（${d.statusDesc}），请稍后刷新重试';
    if (d.isBalanceInsufficient) {
      final threshold = d.effectiveWithholdFee!;
      return '余额不足（当前 ¥${d.balance!.toStringAsFixed(2)}，需 ≥ ¥${threshold.toStringAsFixed(2)} 预扣）';
    }
    if (startCooldownSec > 0) {
      return '刚下发过开阀指令，请确认出水状态（${startCooldownSec}s）';
    }
    return null;
  }

  VendorWaterState copyWith({
    bool? loggedIn,
    String? phone,
    WaterDevice? device,
    bool clearDevice = false,
    WaterActiveOrder? activeOrder,
    bool clearActiveOrder = false,
    WaterCaptcha? captcha,
    bool clearCaptcha = false,
    int? smsCooldownSec,
    int? startCooldownSec,
    bool? isBusy,
    bool? isRefreshing,
    String? message,
    bool clearMessage = false,
    bool? isError,
    DateTime? lastUpdated,
  }) {
    return VendorWaterState(
      vendor: vendor,
      loggedIn: loggedIn ?? this.loggedIn,
      phone: phone ?? this.phone,
      device: clearDevice ? null : (device ?? this.device),
      activeOrder: clearActiveOrder ? null : (activeOrder ?? this.activeOrder),
      captcha: clearCaptcha ? null : (captcha ?? this.captcha),
      smsCooldownSec: smsCooldownSec ?? this.smsCooldownSec,
      startCooldownSec: startCooldownSec ?? this.startCooldownSec,
      isBusy: isBusy ?? this.isBusy,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      message: clearMessage ? null : (message ?? this.message),
      isError: isError ?? this.isError,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

/// 宿舍热水模块全局聚合状态
@immutable
class WaterState {
  const WaterState({
    this.preferredVendor = WaterVendor.tanei,
    this.selectedVendor = WaterVendor.tanei,
    this.hasChosenVendor = false,
    required this.vendors,
    this.initialized = false,
  });

  factory WaterState.initial() => const WaterState(
        vendors: {
          WaterVendor.tanei: VendorWaterState(vendor: WaterVendor.tanei),
          WaterVendor.quzhi: VendorWaterState(vendor: WaterVendor.quzhi),
        },
      );

  final WaterVendor preferredVendor;
  final WaterVendor selectedVendor;

  /// 用户是否已显式选择过服务商（或已登录任一服务商的老用户）
  final bool hasChosenVendor;

  final Map<WaterVendor, VendorWaterState> vendors;
  final bool initialized;

  VendorWaterState stateFor(WaterVendor vendor) =>
      vendors[vendor] ?? VendorWaterState(vendor: vendor);

  VendorWaterState get current => stateFor(selectedVendor);
  VendorWaterState get preferred => stateFor(preferredVendor);

  /// 任意厂商当前正在用水中（首页高亮警示，防止忘关水）
  WaterVendor? get activeVendor {
    for (final v in WaterVendor.values) {
      if (stateFor(v).isInUse) return v;
    }
    return null;
  }

  bool get isAnyWaterActive => activeVendor != null;

  /// 首页快捷卡片主标题
  String get homeTitleText {
    if (isAnyWaterActive) return '正在用水';
    if (!hasChosenVendor) return '宿舍热水';
    final pref = preferred;
    final dev = pref.device;
    if (pref.loggedIn && dev != null && dev.imeiOrSn.isNotEmpty) {
      return dev.shortLabel;
    }
    return preferredVendor == WaterVendor.tanei ? '宿舍热水' : '趣智热水';
  }

  /// 首页快捷卡片副标题
  String get homeSummaryText {
    if (isAnyWaterActive) return '点击立即停水';
    if (!hasChosenVendor) {
      return initialized ? '点击选择服务商' : '塔内 / 趣智';
    }
    final pref = preferred;
    final dev = pref.device;
    if (pref.loggedIn && dev != null && dev.imeiOrSn.isNotEmpty) {
      if (dev.isBleOnly) return '蓝牙表 · 支付宝直达';
      if (!dev.isOnline) return '水表离线';
      if (!dev.isSupplyOpen) {
        return dev.balance != null
            ? '非供水 · ¥${dev.balance!.toStringAsFixed(2)}'
            : '非供水 · 可开水';
      }
      if (dev.balance != null) {
        return '余额 ¥${dev.balance!.toStringAsFixed(2)}';
      }
      return '在线 · 一键控水';
    }
    return '${preferredVendor.displayName} · 控水';
  }

  WaterState copyWith({
    WaterVendor? preferredVendor,
    WaterVendor? selectedVendor,
    bool? hasChosenVendor,
    Map<WaterVendor, VendorWaterState>? vendors,
    bool? initialized,
  }) {
    return WaterState(
      preferredVendor: preferredVendor ?? this.preferredVendor,
      selectedVendor: selectedVendor ?? this.selectedVendor,
      hasChosenVendor: hasChosenVendor ?? this.hasChosenVendor,
      vendors: vendors ?? this.vendors,
      initialized: initialized ?? this.initialized,
    );
  }
}

class WaterController extends StateNotifier<WaterState> {
  WaterController({
    WaterStore? store,
    Map<WaterVendor, WaterProviderClient>? clients,
    DateTime Function()? clock,
    Duration pollInterval = const Duration(seconds: 4),
    bool autoInit = true,
  })  : _store = store ?? DefaultWaterStore(),
        _clients = clients ??
            {
              WaterVendor.tanei: TaneiWaterClient(),
              WaterVendor.quzhi: QuzhiWaterClient(),
            },
        _clock = clock ?? DateTime.now,
        _pollInterval = pollInterval,
        super(WaterState.initial()) {
    if (autoInit) {
      init();
    }
  }

  static const int startCooldownMs = 8000;

  final WaterStore _store;
  final Map<WaterVendor, WaterProviderClient> _clients;
  final DateTime Function() _clock;
  final Duration _pollInterval;

  final Map<WaterVendor, WaterCredentials> _creds = {};
  final Map<WaterVendor, int> _sessionGen = {
    for (final v in WaterVendor.values) v: 0,
  };
  final Set<WaterVendor> _opLocks = {};
  final Map<WaterVendor, Timer?> _smsTimers = {};
  final Map<WaterVendor, Timer?> _cooldownTimers = {};
  Timer? _orderPollTimer;
  bool _pollingInFlight = false;
  Future<void>? _initFuture;

  int _genOf(WaterVendor vendor) => _sessionGen[vendor] ?? 0;

  int _bumpGen(WaterVendor vendor) =>
      _sessionGen[vendor] = (_sessionGen[vendor] ?? 0) + 1;

  // 开关阀、换表和主动刷新都使早先的查询失效，即使登录账号没有变化。
  int _beginOperation(WaterVendor vendor) {
    final gen = _bumpGen(vendor);
    if (state.stateFor(vendor).isRefreshing) {
      _updateVendor(vendor, (s) => s.copyWith(isRefreshing: false));
    }
    return gen;
  }

  WaterProviderClient clientOf(WaterVendor vendor) => _clients[vendor]!;

  // 远端确认的订单状态必须能展示，即使本地缓存失败。凭据和发令前的冷却锁仍需正常写入。
  Future<bool> _tryCache(Future<void> write) async {
    try {
      await write;
      return true;
    } on Exception {
      return false;
    } on StateError {
      // 缓存尚未就绪或已经关闭时也不能丢失服务端确认的状态。
      return false;
    }
  }

  Future<bool> _showActiveOrder(
    WaterVendor vendor,
    WaterActiveOrder order,
    int gen, {
    required String message,
  }) async {
    final cached = await _tryCache(_store.saveActiveOrder(order));
    if (!mounted || _genOf(vendor) != gen) return false;
    _updateVendor(
      vendor,
      (s) => s.copyWith(
        isBusy: false,
        activeOrder: order,
        message: cached ? message : '水表已开启，订单缓存失败，请在退出前确认停水',
        isError: !cached,
        lastUpdated: _clock(),
      ),
    );
    _ensureOrderPolling();
    return true;
  }

  /// 确保本地偏好与凭据已完成首次加载（避免冷启动 50-300ms 窗口期误弹选择菜单）
  Future<void> ensureInitialized() {
    if (state.initialized) return Future<void>.value();
    return _initFuture ?? init();
  }

  Duration elapsedFor(WaterActiveOrder order) {
    final elapsed = _clock().difference(order.startedAt);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  void _updateVendor(
    WaterVendor vendor,
    VendorWaterState Function(VendorWaterState prev) transform,
  ) {
    if (!mounted) return;
    final nextMap = Map<WaterVendor, VendorWaterState>.from(state.vendors);
    nextMap[vendor] = transform(state.stateFor(vendor));
    state = state.copyWith(vendors: nextMap);
  }

  /// 初始化：加载偏好厂商、本地加密凭据、缓存设备与未完成订单
  Future<void> init() {
    return _initFuture ??= _runInit();
  }

  Future<void> _runInit() async {
    final startGen = {for (final v in WaterVendor.values) v: _genOf(v)};
    final savedPref = await _store.loadSavedPreferredVendor();
    final nextVendors = <WaterVendor, VendorWaterState>{};
    final cachedCredentials = <WaterVendor, WaterCredentials>{};

    for (final v in WaterVendor.values) {
      final creds = await _store.loadCredentials(v);
      final cachedDevice = await _store.loadCachedDevice(v);
      final cachedOrder = await _store.loadActiveOrder(v);
      final lastAttemptMs = await _store.loadLastStartAttemptMs(v);
      if (!mounted) return;
      final remainingSec = _remainingCooldownSec(lastAttemptMs);
      final isLoggedIn = creds != null && creds.isValid;

      if (isLoggedIn) cachedCredentials[v] = creds;
      nextVendors[v] = VendorWaterState(
        vendor: v,
        loggedIn: isLoggedIn,
        phone: creds?.phone ?? '',
        device: cachedDevice,
        activeOrder: cachedOrder,
        startCooldownSec: remainingSec,
      );
    }

    if (!mounted) return;
    // 等所有磁盘读取结束后一起提交，否则后一个厂商加载期间的操作会被回滚。
    WaterVendor? firstLoggedInVendor;
    for (final v in WaterVendor.values) {
      if (_genOf(v) != startGen[v]) {
        nextVendors[v] = state.stateFor(v);
      } else {
        final creds = cachedCredentials[v];
        if (creds != null) _creds[v] = creds;
      }
      if (nextVendors[v]!.loggedIn) firstLoggedInVendor ??= v;
    }
    // 防并发写覆盖：若 init 期间用户已显式选择过服务商，保留用户最新选择不被旧快照回滚
    final alreadyChosenByUser = state.hasChosenVendor;
    final hasChosen =
        alreadyChosenByUser || savedPref != null || firstLoggedInVendor != null;
    final effectivePref = alreadyChosenByUser
        ? state.preferredVendor
        : (savedPref ?? firstLoggedInVendor ?? WaterVendor.tanei);
    final effectiveSelected =
        alreadyChosenByUser ? state.selectedVendor : effectivePref;

    state = state.copyWith(
      preferredVendor: effectivePref,
      selectedVendor: effectiveSelected,
      hasChosenVendor: hasChosen,
      vendors: nextVendors,
      initialized: true,
    );

    for (final v in WaterVendor.values) {
      final remaining = nextVendors[v]!.startCooldownSec;
      if (remaining > 0 && _genOf(v) == startGen[v]) {
        _startCooldownTicker(v, remaining);
      }
    }
    if (state.isAnyWaterActive) {
      _ensureOrderPolling();
    }

    // 静默同步已登录的默认厂商（此前已先发出一帧本地缓存态，不阻塞首帧渲染）
    if (state.stateFor(effectivePref).loggedIn) {
      await refreshVendor(effectivePref, silent: true);
    }
  }

  int _remainingCooldownSec(int lastAttemptMs) {
    if (lastAttemptMs <= 0) return 0;
    final elapsed = _clock().millisecondsSinceEpoch - lastAttemptMs;
    final remainMs = startCooldownMs - elapsed;
    if (remainMs <= 0) return 0;
    return ((remainMs + 999) ~/ 1000).clamp(1, 8);
  }

  void selectVendor(WaterVendor vendor) {
    if (state.selectedVendor == vendor) return;
    state = state.copyWith(selectedVendor: vendor);
    if (state.stateFor(vendor).loggedIn) {
      unawaited(refreshVendor(vendor, silent: true));
    }
  }

  Future<void> setPreferredVendor(WaterVendor vendor) async {
    state = state.copyWith(
      preferredVendor: vendor,
      selectedVendor: vendor,
      hasChosenVendor: true,
    );
    await _store.savePreferredVendor(vendor);
    if (state.stateFor(vendor).loggedIn) {
      unawaited(refreshVendor(vendor, silent: true));
    }
  }

  /// 获取图形验证码（塔内生活）
  Future<void> loadCaptcha(WaterVendor vendor, String phone) async {
    final cleanPhone = phone.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(cleanPhone)) {
      _setMessage(vendor, '请输入正确的 11 位手机号', isError: true);
      return;
    }
    if (state.stateFor(vendor).isBusy) return;
    _updateVendor(
      vendor,
      (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
    );
    try {
      final captcha = await clientOf(vendor).fetchCaptcha(cleanPhone);
      _updateVendor(
        vendor,
        (s) => s.copyWith(isBusy: false, captcha: captcha),
      );
    } catch (e) {
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          message: _friendlyError(e),
          isError: true,
        ),
      );
    }
  }

  /// 发送短信验证码
  Future<bool> sendSmsCode(
    WaterVendor vendor, {
    required String phone,
    String? captchaCode,
  }) async {
    final cleanPhone = phone.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(cleanPhone)) {
      _setMessage(vendor, '请输入正确的 11 位手机号', isError: true);
      return false;
    }
    final cur = state.stateFor(vendor);
    if (cur.isBusy || cur.smsCooldownSec > 0) return false;
    if (clientOf(vendor).requiresCaptcha &&
        (cur.captcha == null || (captchaCode ?? '').trim().isEmpty)) {
      _setMessage(vendor, '请先获取并输入图形验证码', isError: true);
      return false;
    }

    _updateVendor(
      vendor,
      (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
    );
    try {
      await clientOf(vendor).sendSmsCode(
        phone: cleanPhone,
        captchaUuid: cur.captcha?.uuid,
        captchaCode: captchaCode?.trim(),
      );
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          smsCooldownSec: 60,
          message: '短信验证码已发送，请查收',
          isError: false,
        ),
      );
      _startSmsTicker(vendor);
      return true;
    } catch (e) {
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          message: _friendlyError(e),
          isError: true,
        ),
      );
      return false;
    }
  }

  /// 短信验证码登录
  Future<bool> loginWithSms(
    WaterVendor vendor, {
    required String phone,
    required String smsCode,
  }) async {
    final cleanPhone = phone.trim();
    final cleanCode = smsCode.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(cleanPhone)) {
      _setMessage(vendor, '请输入正确的 11 位手机号', isError: true);
      return false;
    }
    if (cleanCode.length < 4) {
      _setMessage(vendor, '请输入收到的短信验证码', isError: true);
      return false;
    }
    return _performLogin(
      vendor,
      () => clientOf(vendor).loginWithSms(
        phone: cleanPhone,
        smsCode: cleanCode,
      ),
    );
  }

  /// 密码登录（趣智校园）
  Future<bool> loginWithPassword(
    WaterVendor vendor, {
    required String phone,
    required String password,
  }) async {
    final cleanPhone = phone.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(cleanPhone)) {
      _setMessage(vendor, '请输入正确的 11 位手机号', isError: true);
      return false;
    }
    if (password.isEmpty) {
      _setMessage(vendor, '请输入登录密码', isError: true);
      return false;
    }
    return _performLogin(
      vendor,
      () => clientOf(vendor).loginWithPassword(
        phone: cleanPhone,
        password: password,
      ),
    );
  }

  Future<bool> _performLogin(
    WaterVendor vendor,
    Future<WaterCredentials> Function() action,
  ) async {
    if (state.stateFor(vendor).isBusy) return false;
    _updateVendor(
      vendor,
      (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
    );
    try {
      final creds = await action();
      if (!mounted) return false;
      _bumpGen(vendor);
      _creds[vendor] = creds;
      await _store.saveCredentials(creds);
      if (!state.hasChosenVendor) {
        state = state.copyWith(
          preferredVendor: vendor,
          selectedVendor: vendor,
          hasChosenVendor: true,
        );
        await _store.savePreferredVendor(vendor);
      }
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          loggedIn: true,
          phone: creds.phone,
          isBusy: false,
          clearCaptcha: true,
          message: '${vendor.displayName}登录成功',
          isError: false,
        ),
      );
      await refreshVendor(vendor, silent: true);
      return true;
    } catch (e) {
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          message: _friendlyError(e),
          isError: true,
        ),
      );
      return false;
    }
  }

  /// 绑定趣智设备（输入 MAC 地址 / SN 编号 / 二维码内容）
  Future<bool> bindDevice(WaterVendor vendor, String rawInput) async {
    final creds = _creds[vendor];
    if (creds == null || !creds.isValid) {
      _setMessage(vendor, '请先登录${vendor.displayName}', isError: true);
      return false;
    }
    if (state.stateFor(vendor).isBusy || _opLocks.contains(vendor)) {
      return false;
    }
    if (state.stateFor(vendor).isInUse) {
      _setMessage(vendor, '请先停止用水，再切换水表', isError: true);
      return false;
    }
    final gen = _beginOperation(vendor);
    _updateVendor(
      vendor,
      (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
    );
    try {
      final device = await clientOf(vendor).resolveDevice(creds, rawInput);
      final balance = await clientOf(vendor).fetchBalance(creds);
      if (!mounted || _genOf(vendor) != gen) return false;
      final merged =
          balance != null ? device.copyWith(balance: balance) : device;
      final normalizedInput = vendor == WaterVendor.quzhi
          ? QuzhiWaterClient.normalizeDeviceInput(rawInput)
          : '';
      final boundIdToSave = vendor == WaterVendor.quzhi &&
              QuzhiWaterClient.isFormattedMac(normalizedInput)
          ? normalizedInput
          : merged.imeiOrSn;
      await _store.saveBoundIdentifier(vendor, boundIdToSave);
      await _store.saveCachedDevice(merged);
      if (!mounted || _genOf(vendor) != gen) return false;
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          device: merged,
          message: '已绑定设备：${merged.shortLabel}',
          isError: false,
          lastUpdated: _clock(),
        ),
      );
      return true;
    } on WaterSessionExpiredException catch (e) {
      if (_genOf(vendor) == gen) {
        await _handleSessionExpired(vendor, e.message);
      }
      return false;
    } catch (e) {
      if (_genOf(vendor) == gen) {
        _updateVendor(
          vendor,
          (s) => s.copyWith(
            isBusy: false,
            message: _friendlyError(e),
            isError: true,
          ),
        );
      }
      return false;
    }
  }

  /// 刷新设备状态、供水时段、余额及进行中订单
  Future<void> refreshVendor(WaterVendor vendor, {bool silent = false}) async {
    final creds = _creds[vendor];
    if (creds == null || !creds.isValid) return;
    final current = state.stateFor(vendor);
    if (current.isRefreshing || current.isBusy || _opLocks.contains(vendor)) {
      return;
    }
    final gen = _bumpGen(vendor);

    _updateVendor(
      vendor,
      (s) => s.copyWith(
        isRefreshing: true,
        clearMessage: !silent,
      ),
    );

    try {
      final boundId = await _store.loadBoundIdentifier(vendor);
      var device = await clientOf(vendor).fetchDeviceStatus(
        creds,
        boundIdentifier: boundId,
      );
      if (!mounted || _genOf(vendor) != gen) return;
      if (device == null && state.stateFor(vendor).device != null) {
        try {
          final latestBal = await clientOf(vendor).fetchBalance(creds);
          if (!mounted || _genOf(vendor) != gen) return;
          if (latestBal != null) {
            device =
                state.stateFor(vendor).device!.copyWith(balance: latestBal);
          }
        } on WaterSessionExpiredException {
          rethrow;
        } catch (_) {}
      }
      final deviceCached = device == null ||
          device.imeiOrSn.isEmpty ||
          await _tryCache(_store.saveCachedDevice(device));
      if (!mounted || _genOf(vendor) != gen) return;

      // 同步服务端进行中订单（覆盖杀后台、跨微信开水、超时恢复等场景）
      var activeOrder = await clientOf(vendor).queryActiveOrder(
        creds,
        device: device ?? state.stateFor(vendor).device,
      );
      if (!mounted || _genOf(vendor) != gen) return;

      // 若 queryActiveOrder 返回空，但本地记录着未结束订单，则用 queryOrderStatus 复核一次
      final localOrder = state.stateFor(vendor).activeOrder;
      if (activeOrder == null && localOrder != null) {
        // 复核超时交给外层错误处理，保留本地停水入口直到明确结束。
        final checked =
            await clientOf(vendor).queryOrderStatus(creds, localOrder);
        if (!mounted || _genOf(vendor) != gen) return;
        if (checked.isActive) activeOrder = checked;
      }

      // 若刷新期间用户退出登录或触发了开阀/停水操作，则不覆盖最新状态
      if (!mounted || _genOf(vendor) != gen) return;
      if (_opLocks.contains(vendor)) {
        _updateVendor(vendor, (s) => s.copyWith(isRefreshing: false));
        return;
      }

      final orderCached = await _tryCache(activeOrder == null
          ? _store.clearActiveOrder(vendor)
          : _store.saveActiveOrder(activeOrder));
      if (!mounted || _genOf(vendor) != gen) return;

      final cached = deviceCached && orderCached;
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isRefreshing: false,
          device: device ?? s.device,
          activeOrder: activeOrder,
          clearActiveOrder: activeOrder == null,
          lastUpdated: _clock(),
          message:
              !cached ? '已获取最新状态，本机缓存更新失败' : (silent ? s.message : '状态已刷新'),
          isError: !cached || (silent && s.isError),
        ),
      );

      if (activeOrder != null) {
        _ensureOrderPolling();
      } else {
        _stopOrderPollingIfIdle();
      }
    } on WaterSessionExpiredException catch (e) {
      if (_genOf(vendor) == gen) {
        await _handleSessionExpired(vendor, e.message);
      }
    } catch (e) {
      if (_genOf(vendor) == gen) {
        _updateVendor(
          vendor,
          (s) => s.copyWith(
            isRefreshing: false,
            message: silent ? s.message : _friendlyError(e),
            isError: silent ? s.isError : true,
          ),
        );
      }
    }
  }

  /// 一键开始用水（带同步互斥锁、8 秒持久化冷却锁、状态预检与超时恢复）
  Future<bool> startWater(WaterVendor vendor) async {
    if (_opLocks.contains(vendor)) return false;
    final creds = _creds[vendor];
    if (creds == null || !creds.isValid) {
      _setMessage(vendor, '请先登录${vendor.displayName}', isError: true);
      return false;
    }
    final cur = state.stateFor(vendor);
    if (cur.isBusy) return false;
    if (cur.isInUse) {
      _setMessage(vendor, '当前已在用水中，请直接点击「停止用水」', isError: false);
      return false;
    }

    _opLocks.add(vendor);
    final gen = _beginOperation(vendor);
    try {
      // 检查持久化冷却锁（以真实时钟为准，避免后台暂停 Timer 导致假冷却）
      final lastAttemptMs = await _store.loadLastStartAttemptMs(vendor);
      if (!mounted || _genOf(vendor) != gen) return false;
      final remainSec = _remainingCooldownSec(lastAttemptMs);
      if (remainSec > 0) {
        _startCooldownTicker(vendor, remainSec);
        _setMessage(vendor, '刚发送过开阀指令，请确认出水状态（${remainSec}s）', isError: true);
        return false;
      }
      if (cur.startCooldownSec > 0) {
        _cooldownTimers[vendor]?.cancel();
        _updateVendor(vendor, (s) => s.copyWith(startCooldownSec: 0));
      }

      final blocked = state.stateFor(vendor).startBlockedReason;
      if (blocked != null) {
        _setMessage(vendor, blocked, isError: true);
        return false;
      }
      final device = state.stateFor(vendor).device!;

      // 发请求前先持久化冷却时间戳，防止超时或切后台连点导致重复扣费
      final nowMs = _clock().millisecondsSinceEpoch;
      await _store.saveLastStartAttemptMs(vendor, nowMs);
      if (!mounted || _genOf(vendor) != gen) return false;
      _startCooldownTicker(vendor, startCooldownMs ~/ 1000);

      _updateVendor(
        vendor,
        (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
      );

      final order = await clientOf(vendor).startWater(creds, device);
      if (!mounted || _genOf(vendor) != gen) return false;
      return await _showActiveOrder(
        vendor,
        order,
        gen,
        message: '水表已开启，用完请点击「停止用水」',
      );
    } on WaterSessionExpiredException catch (e) {
      if (_genOf(vendor) == gen) {
        await _handleSessionExpired(vendor, e.message);
      }
      return false;
    } on WaterApiException catch (e) {
      if (!mounted || _genOf(vendor) != gen) return false;
      if (e.isTimeout) {
        final device = state.stateFor(vendor).device;
        if (device != null) {
          // 超时不直接判失败：立刻查服务端进行中订单，防止已开阀却漏显停水按钮
          final recovered =
              await _tryRecoverOrderAfterTimeout(vendor, creds, device, gen);
          if (recovered) return true;
        }
      }
      if (!mounted || _genOf(vendor) != gen) return false;
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          message: e.message,
          isError: true,
        ),
      );
      return false;
    } catch (e) {
      if (_genOf(vendor) == gen) {
        _updateVendor(
          vendor,
          (s) => s.copyWith(
            isBusy: false,
            message: _friendlyError(e),
            isError: true,
          ),
        );
      }
      return false;
    } finally {
      _opLocks.remove(vendor);
    }
  }

  Future<bool> _tryRecoverOrderAfterTimeout(
    WaterVendor vendor,
    WaterCredentials creds,
    WaterDevice device,
    int gen,
  ) async {
    try {
      final active = await clientOf(vendor).queryActiveOrder(
        creds,
        device: device,
      );
      if (!mounted || _genOf(vendor) != gen) return false;
      if (active != null) {
        return await _showActiveOrder(
          vendor,
          active,
          gen,
          message: '检测到水表已开启，用完请点击「停止用水」',
        );
      }
    } catch (_) {}
    return false;
  }

  /// 一键停止用水（不受启动冷却锁限制，失败保留状态方便立即重试）
  Future<bool> stopWater(WaterVendor vendor) async {
    if (_opLocks.contains(vendor)) return false;
    final creds = _creds[vendor];
    final cur = state.stateFor(vendor);
    final order = cur.activeOrder;
    if (creds == null || !creds.isValid || order == null) return false;
    if (cur.isBusy) return false;

    _opLocks.add(vendor);
    final gen = _beginOperation(vendor);
    _updateVendor(
      vendor,
      (s) => s.copyWith(isBusy: true, clearMessage: true, isError: false),
    );

    try {
      await clientOf(vendor).stopWater(creds, order);
      if (!mounted || _genOf(vendor) != gen) return false;
      final cleared = await _tryCache(_store.clearActiveOrder(vendor));
      if (!mounted || _genOf(vendor) != gen) return false;

      // 关阀后刷新余额与最终消费信息
      double? newBalance;
      try {
        newBalance = await clientOf(vendor).fetchBalance(creds);
      } catch (_) {}
      if (!mounted || _genOf(vendor) != gen) return false;

      final nextDevice = (newBalance != null && cur.device != null)
          ? cur.device!.copyWith(balance: newBalance)
          : cur.device;
      final deviceCached = nextDevice == null ||
          nextDevice.imeiOrSn.isEmpty ||
          await _tryCache(_store.saveCachedDevice(nextDevice));
      if (!mounted || _genOf(vendor) != gen) return false;

      final cached = cleared && deviceCached;
      final balanceText =
          newBalance == null ? '' : '，当前余额 ¥${newBalance.toStringAsFixed(2)}';
      _updateVendor(
        vendor,
        (s) => s.copyWith(
          isBusy: false,
          clearActiveOrder: true,
          device: nextDevice,
          message: cached ? '已停止用水$balanceText' : '已停止用水，本机缓存更新失败',
          isError: !cached,
          lastUpdated: _clock(),
        ),
      );
      _stopOrderPollingIfIdle();
      return true;
    } on WaterSessionExpiredException catch (e) {
      if (_genOf(vendor) == gen) {
        await _handleSessionExpired(vendor, e.message);
      }
      return false;
    } catch (e) {
      // 保留 activeOrder，让用户随时可以再次点停止
      if (_genOf(vendor) == gen) {
        _updateVendor(
          vendor,
          (s) => s.copyWith(
            isBusy: false,
            message: '停水请求失败（${_friendlyError(e)}），请再试一次',
            isError: true,
          ),
        );
      }
      return false;
    } finally {
      _opLocks.remove(vendor);
    }
  }

  /// 退出单个厂商账号（不影响另一个厂商）
  Future<void> logout(WaterVendor vendor) async {
    final current = state.stateFor(vendor);
    if (current.isInUse || current.isBusy || _opLocks.contains(vendor)) {
      _setMessage(vendor, '请等待操作完成并确认停止用水后再退出', isError: true);
      return;
    }
    _bumpGen(vendor);
    _creds.remove(vendor);
    await _store.clearCredentials(vendor);
    await _store.clearCachedDevice(vendor);
    await _tryCache(_store.clearActiveOrder(vendor));
    await _store.clearBoundIdentifier(vendor);
    _smsTimers[vendor]?.cancel();
    _cooldownTimers[vendor]?.cancel();
    _updateVendor(
      vendor,
      (_) => VendorWaterState(
        vendor: vendor,
        message: '已退出${vendor.displayName}账号',
      ),
    );
    _stopOrderPollingIfIdle();
  }

  /// 主动轮询进行中订单（供定时器和单元测试调用）
  Future<void> pollActiveOrdersOnce() async {
    if (_pollingInFlight || !mounted) return;
    _pollingInFlight = true;
    try {
      for (final vendor in WaterVendor.values) {
        final cur = state.stateFor(vendor);
        final order = cur.activeOrder;
        final creds = _creds[vendor];
        if (order == null ||
            creds == null ||
            cur.isBusy ||
            cur.isRefreshing ||
            _opLocks.contains(vendor)) {
          continue;
        }
        final gen = _genOf(vendor);

        try {
          final updated = await clientOf(vendor).queryOrderStatus(creds, order);
          if (!mounted || _genOf(vendor) != gen) continue;
          if (!updated.isActive) {
            await _tryCache(_store.clearActiveOrder(vendor));
            if (!mounted || _genOf(vendor) != gen) continue;
            double? balance;
            try {
              balance = await clientOf(vendor).fetchBalance(creds);
            } catch (_) {}
            if (!mounted || _genOf(vendor) != gen) continue;
            final nextDev = (balance != null && cur.device != null)
                ? cur.device!.copyWith(balance: balance)
                : cur.device;
            if (nextDev != null && nextDev.imeiOrSn.isNotEmpty) {
              await _tryCache(_store.saveCachedDevice(nextDev));
            }
            if (!mounted || _genOf(vendor) != gen) continue;
            final feeText = updated.monetary != null
                ? '，本次消费 ¥${updated.monetary!.toStringAsFixed(2)}'
                : '';
            _updateVendor(
              vendor,
              (s) => s.copyWith(
                clearActiveOrder: true,
                device: nextDev,
                message: '水表已自动停止用水$feeText',
                isError: false,
                lastUpdated: _clock(),
              ),
            );
          } else {
            _updateVendor(
              vendor,
              (s) => s.copyWith(activeOrder: updated),
            );
          }
        } on WaterSessionExpiredException catch (e) {
          if (_genOf(vendor) == gen) {
            await _handleSessionExpired(vendor, e.message);
          }
        } catch (_) {
          // 轮询偶发网络抖动静默忽略，等待下次轮询
        }
      }
      _stopOrderPollingIfIdle();
    } finally {
      _pollingInFlight = false;
    }
  }

  void _ensureOrderPolling() {
    _orderPollTimer ??= Timer.periodic(_pollInterval, (_) {
      unawaited(pollActiveOrdersOnce());
    });
  }

  void _stopOrderPollingIfIdle() {
    if (!mounted) {
      _orderPollTimer?.cancel();
      _orderPollTimer = null;
      return;
    }
    if (!state.isAnyWaterActive) {
      _orderPollTimer?.cancel();
      _orderPollTimer = null;
    }
  }

  void _startSmsTicker(WaterVendor vendor) {
    _smsTimers[vendor]?.cancel();
    _smsTimers[vendor] = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = state.stateFor(vendor).smsCooldownSec - 1;
      if (next <= 0) {
        timer.cancel();
        _updateVendor(vendor, (s) => s.copyWith(smsCooldownSec: 0));
      } else {
        _updateVendor(vendor, (s) => s.copyWith(smsCooldownSec: next));
      }
    });
  }

  void _startCooldownTicker(WaterVendor vendor, int initialSec) {
    _cooldownTimers[vendor]?.cancel();
    _updateVendor(vendor, (s) => s.copyWith(startCooldownSec: initialSec));
    _cooldownTimers[vendor] =
        Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = state.stateFor(vendor).startCooldownSec - 1;
      if (next <= 0) {
        timer.cancel();
        _updateVendor(vendor, (s) => s.copyWith(startCooldownSec: 0));
      } else {
        _updateVendor(vendor, (s) => s.copyWith(startCooldownSec: next));
      }
    });
  }

  Future<void> _handleSessionExpired(WaterVendor vendor, String msg) async {
    _bumpGen(vendor);
    _creds.remove(vendor);
    await _store.clearCredentials(vendor);
    await _tryCache(_store.clearActiveOrder(vendor));
    _updateVendor(
      vendor,
      (s) => VendorWaterState(
        vendor: vendor,
        phone: s.phone,
        message: msg,
        isError: true,
      ),
    );
    _stopOrderPollingIfIdle();
  }

  void _setMessage(WaterVendor vendor, String msg, {required bool isError}) {
    _updateVendor(
      vendor,
      (s) => s.copyWith(message: msg, isError: isError),
    );
  }

  String _friendlyError(Object e) {
    if (e is WaterApiException) return e.message;
    if (e is WaterSessionExpiredException) return e.message;
    return e.toString().replaceFirst('Exception: ', '');
  }

  @override
  void dispose() {
    _orderPollTimer?.cancel();
    for (final t in _smsTimers.values) {
      t?.cancel();
    }
    for (final t in _cooldownTimers.values) {
      t?.cancel();
    }
    super.dispose();
  }
}

final waterProvider = StateNotifierProvider<WaterController, WaterState>(
  (ref) => WaterController(),
);
