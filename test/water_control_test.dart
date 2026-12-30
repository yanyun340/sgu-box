import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/motion/liquid_glass_physics.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/anchored_blur_menu.dart';
import 'package:sgu_box/features/home/presentation/home_page.dart';
import 'package:sgu_box/features/laundry/data/laundry_repository.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_controller.dart';
import 'package:sgu_box/features/water/data/quzhi_water_client.dart';
import 'package:sgu_box/features/water/data/tanei_water_client.dart';
import 'package:sgu_box/features/water/data/water_secure_store.dart';
import 'package:sgu_box/features/water/domain/water_models.dart';
import 'package:sgu_box/features/water/domain/water_provider_client.dart';
import 'package:sgu_box/features/water/presentation/water_controller.dart';
import 'package:sgu_box/features/water/presentation/water_page.dart';

class _MemoryWaterStore implements WaterStore {
  _MemoryWaterStore({this.savedPreferred});

  WaterVendor? savedPreferred;
  final Map<WaterVendor, WaterCredentials> creds = {};
  final Map<WaterVendor, WaterDevice> devices = {};
  final Map<WaterVendor, String> boundIds = {};
  final Map<WaterVendor, WaterActiveOrder> orders = {};
  final Map<WaterVendor, int> cooldowns = {};
  bool failOrderWrites = false;
  bool failDeviceWrites = false;
  bool failCooldownWrites = false;

  @override
  Future<WaterVendor?> loadSavedPreferredVendor() async => savedPreferred;

  @override
  Future<WaterVendor> loadPreferredVendor() async =>
      savedPreferred ?? WaterVendor.tanei;

  @override
  Future<void> savePreferredVendor(WaterVendor vendor) async =>
      savedPreferred = vendor;

  @override
  Future<WaterCredentials?> loadCredentials(WaterVendor vendor) async =>
      creds[vendor];

  @override
  Future<void> saveCredentials(WaterCredentials c) async => creds[c.vendor] = c;

  @override
  Future<void> clearCredentials(WaterVendor vendor) async =>
      creds.remove(vendor);

  @override
  Future<WaterDevice?> loadCachedDevice(WaterVendor vendor) async =>
      devices[vendor];

  @override
  Future<void> saveCachedDevice(WaterDevice device) async {
    if (failDeviceWrites) throw const WaterApiException('设备缓存不可写');
    devices[device.vendor] = device;
  }

  @override
  Future<void> clearCachedDevice(WaterVendor vendor) async =>
      devices.remove(vendor);

  @override
  Future<String?> loadBoundIdentifier(WaterVendor vendor) async =>
      boundIds[vendor];

  @override
  Future<void> saveBoundIdentifier(
    WaterVendor vendor,
    String identifier,
  ) async =>
      boundIds[vendor] = identifier;

  @override
  Future<void> clearBoundIdentifier(WaterVendor vendor) async =>
      boundIds.remove(vendor);

  @override
  Future<WaterActiveOrder?> loadActiveOrder(WaterVendor vendor) async =>
      orders[vendor];

  @override
  Future<void> saveActiveOrder(WaterActiveOrder order) async {
    if (failOrderWrites) throw StateError('订单缓存不可写');
    orders[order.vendor] = order;
  }

  @override
  Future<void> clearActiveOrder(WaterVendor vendor) async {
    if (failOrderWrites) throw const WaterApiException('订单缓存不可删除');
    orders.remove(vendor);
  }

  @override
  Future<int> loadLastStartAttemptMs(WaterVendor vendor) async =>
      cooldowns[vendor] ?? 0;

  @override
  Future<void> saveLastStartAttemptMs(
    WaterVendor vendor,
    int timestampMs,
  ) async {
    if (failCooldownWrites) throw const WaterApiException('无法保存防重复开水记录');
    cooldowns[vendor] = timestampMs;
  }
}

class _PausedInitStore extends _MemoryWaterStore {
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<WaterCredentials?> loadCredentials(WaterVendor vendor) async {
    if (vendor == WaterVendor.values.last) {
      entered.complete();
      await resume.future;
    }
    return super.loadCredentials(vendor);
  }
}

class _FakeWaterClient implements WaterProviderClient {
  _FakeWaterClient(this.vendor);

  @override
  final WaterVendor vendor;

  @override
  bool get requiresCaptcha => vendor == WaterVendor.tanei;

  @override
  bool get supportsPasswordLogin => vendor == WaterVendor.quzhi;

  WaterDevice? device;
  WaterActiveOrder? serverActiveOrder;
  WaterActiveOrder? pollResult;
  double? balanceAfterStop = 18.5;
  bool throwTimeoutOnStart = false;
  bool throwExpiredOnRefresh = false;
  int startCalls = 0;
  int stopCalls = 0;

  @override
  Future<WaterCaptcha?> fetchCaptcha(String phone) async =>
      WaterCaptcha(uuid: 'u1', imageBytes: Uint8List.fromList([1, 2, 3]));

  @override
  Future<void> sendSmsCode({
    required String phone,
    String? captchaUuid,
    String? captchaCode,
  }) async {}

  @override
  Future<WaterCredentials> loginWithSms({
    required String phone,
    required String smsCode,
  }) async =>
      WaterCredentials(vendor: vendor, phone: phone, token: 'tok_123');

  @override
  Future<WaterCredentials> loginWithPassword({
    required String phone,
    required String password,
  }) async =>
      WaterCredentials(vendor: vendor, phone: phone, token: 'tok_pwd');

  @override
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  }) async {
    if (throwExpiredOnRefresh) {
      throw const WaterSessionExpiredException();
    }
    return device;
  }

  @override
  Future<WaterDevice> resolveDevice(
    WaterCredentials creds,
    String rawInput,
  ) async =>
      device!;

  @override
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  }) async =>
      serverActiveOrder;

  @override
  Future<WaterActiveOrder> startWater(
    WaterCredentials creds,
    WaterDevice device,
  ) async {
    startCalls++;
    if (throwTimeoutOnStart) {
      throw const WaterApiException('请求超时', isTimeout: true);
    }
    final order = WaterActiveOrder(
      vendor: vendor,
      orderNo: 'ORD_001',
      imeiOrSn: device.imeiOrSn,
      startedAt: DateTime(2026, 12, 14, 19, 40),
      deviceName: device.shortLabel,
    );
    serverActiveOrder = order;
    return order;
  }

  @override
  Future<WaterActiveOrder> queryOrderStatus(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async =>
      pollResult ?? order;

  @override
  Future<void> stopWater(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) async {
    stopCalls++;
    serverActiveOrder = null;
  }

  @override
  Future<double?> fetchBalance(WaterCredentials creds) async =>
      balanceAfterStop;
}

class _DelayedOrderClient extends _FakeWaterClient {
  _DelayedOrderClient() : super(WaterVendor.tanei);
  final entered = Completer<void>();
  final pending = Completer<WaterActiveOrder>();
  @override
  Future<WaterActiveOrder> queryOrderStatus(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) {
    entered.complete();
    return pending.future;
  }
}

void main() {
  group('水控订单并发与退出保护', () {
    const v = WaterVendor.tanei;
    Future<WaterController> withOrder(_DelayedOrderClient client) async {
      final store = _MemoryWaterStore(savedPreferred: v);
      await store.saveCredentials(
        const WaterCredentials(vendor: v, phone: 'test', token: 'mock'),
      );
      client.device = const WaterDevice(
        vendor: v,
        deviceId: 'd',
        imeiOrSn: 'demo',
        displayName: 'test',
        balance: 20,
      );
      final c = WaterController(
        store: store,
        clients: {
          v: client,
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        autoInit: false,
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(c.dispose);
      await c.init();
      expect(await c.startWater(v), true);
      return c;
    }

    test('上一订单的结束回包不得清掉刷新刚发现的新订单', () async {
      final client = _DelayedOrderClient();
      final c = await withOrder(client);
      final old = client.serverActiveOrder!;
      final poll = c.pollActiveOrdersOnce();
      await client.entered.future;
      client.serverActiveOrder = WaterActiveOrder(
        vendor: v,
        orderNo: 'ORD_002',
        imeiOrSn: old.imeiOrSn,
        startedAt: DateTime.now(),
      );
      await c.refreshVendor(v);
      expect(c.state.stateFor(v).activeOrder?.orderNo, 'ORD_002');
      client.pending.complete(old.copyWith(isActive: false));
      await poll;
      expect(c.state.stateFor(v).activeOrder?.orderNo, 'ORD_002');
    });
    test('成功停水后旧轮询不得复活订单', () async {
      final client = _DelayedOrderClient();
      final c = await withOrder(client);
      final old = client.serverActiveOrder!;
      final poll = c.pollActiveOrdersOnce();
      await client.entered.future;
      expect(await c.stopWater(v), true);
      expect(c.state.isAnyWaterActive, false);
      client.pending.complete(old);
      await poll;
      expect(c.state.isAnyWaterActive, false);
    });
    test('活动订单未确认结束前保留停止入口', () async {
      final client = _DelayedOrderClient();
      final c = await withOrder(client);
      await c.logout(v);
      expect(client.serverActiveOrder, isNotNull);
      expect(c.state.isAnyWaterActive, true);
    });
    test('刷新复核超时时保留未确认结束的订单', () async {
      final client = _DelayedOrderClient();
      final c = await withOrder(client);
      client.serverActiveOrder = null;
      final refresh = c.refreshVendor(v);
      await client.entered.future;
      client.pending.completeError(TimeoutException('mock'));
      await refresh;
      expect(c.state.isAnyWaterActive, true);
    });
  });
  group('TaneiWaterClient JSON 解析', () {
    test('parseAccountWcm & mergeWcmConfig 正确解析宿舍水表、供水时段与预扣配置', () {
      final wcmResp = {
        'code': 0,
        'msg': '查询成功',
        'data': {
          'wcmObj': {
            'id': 'WCM-UUID-001',
            'imei': '860000000000001',
            'schoolName': '韶关学院（韶乐园校区）',
            'dormitoryName': '丁香苑A',
            'roomName': '606',
            'status': 0,
            'statusDesc': '在线',
            'balance': 22.5,
            'hotWaterSupplyTime': ['06:30 - 08:00', '17:00 - 00:00'],
            'hotWaterSupplyOpen': true,
            'supportBle': false,
          },
          'isBind': true,
        },
      };
      final cfgResp = {
        'code': 0,
        'data': {
          'wcmConfig': {
            'rate': 24.0,
            'turnoffTime': 300,
            'withholdFee': 5.0,
          },
        },
      };

      final parsed = TaneiWaterClient.parseAccountWcm(wcmResp);
      expect(parsed, isNotNull);
      final merged = TaneiWaterClient.mergeWcmConfig(parsed!, cfgResp);
      expect(merged.shortLabel, '丁香苑A 606');
      expect(merged.isOnline, isTrue);
      expect(merged.isBleOnly, isFalse);
      expect(merged.publicBalance, 22.5);
      expect(merged.balance, isNull);
      expect(merged.withholdFee, 5.0);
      expect(merged.autoOffSeconds, 300);
      expect(merged.isBalanceInsufficient, isFalse);
      expect(merged.supplyTimes, hasLength(2));
    });

    test('parsePersonalBalance 正确解析 getAccountInfo 嵌套的 accountInfo.balance',
        () {
      final balance = TaneiWaterClient.parsePersonalBalance({
        'code': 0,
        'msg': '执行成功',
        'data': {
          'accountInfo': {
            'balance': 16.16,
            'givenBalance': 0.5,
            'frozenBalance': 0.0,
          },
        },
      });
      expect(balance, 16.66);
    });

    test('parseOrderInfo 区分开启中与自动结束状态', () {
      final cur = WaterActiveOrder(
        vendor: WaterVendor.tanei,
        orderNo: '20261214001',
        imeiOrSn: '860000000000001',
        startedAt: DateTime(2026, 12, 14, 19, 40),
      );
      final active = TaneiWaterClient.parseOrderInfo({
        'code': 0,
        'data': {
          'wcmConsumptionOrder': {
            'status': '1',
            'statusDesc': '已开启',
            'completeTime': null,
          },
        },
      }, cur);
      expect(active.isActive, isTrue);

      final ended = TaneiWaterClient.parseOrderInfo({
        'code': 0,
        'data': {
          'wcmConsumptionOrder': {
            'status': '2',
            'statusDesc': '已结束',
            'monetary': 1.25,
            'completeTime': '2026-12-14 19:45:00',
          },
        },
      }, cur);
      expect(ended.isActive, isFalse);
      expect(ended.monetary, 1.25);
    });
  });

  group('QuzhiWaterClient 工具方法', () {
    test('smsSecret 与官方算法一致', () {
      expect(
        QuzhiWaterClient.smsSecret('13800138000'),
        'f000554d9cb90c44bd0ae2ded9a847aa',
      );
    });

    test('encodePassword 返回 MD5 后 10 位大写', () {
      final encoded = QuzhiWaterClient.encodePassword('123456');
      expect(encoded.length, 10);
      expect(encoded, encoded.toUpperCase());
    });

    test('normalizeDeviceInput 支持提取 MAC、趣智贴纸二维码与 URL 参数', () {
      expect(
        QuzhiWaterClient.normalizeDeviceInput('ed-6b-08-11-e8-9b'),
        'ED:6B:08:11:E8:9B',
      );
      expect(
        QuzhiWaterClient.normalizeDeviceInput('KLCXKJ-Water,W,a4c1386f229b'),
        'A4:C1:38:6F:22:9B',
      );
      expect(
        QuzhiWaterClient.normalizeDeviceInput('a4c1386f229b'),
        'A4:C1:38:6F:22:9B',
      );
      expect(
        QuzhiWaterClient.normalizeDeviceInput(
          'https://example.com/qr?snCode=SN889900&x=1',
        ),
        'SN889900',
      );
      expect(QuzhiWaterClient.isFormattedMac('A4:C1:38:6F:22:9B'), isTrue);
      expect(QuzhiWaterClient.isFormattedMac('QEd9463'), isFalse);
    });

    test('resolveDevice 在本地拦截外壳短编号（如 QEd9463）并提示扫码', () async {
      final client = QuzhiWaterClient();
      const creds = WaterCredentials(
        vendor: WaterVendor.quzhi,
        phone: '13800138000',
        token: 'tok',
        accountId: '1',
        projectId: '2',
      );
      await expectLater(
        () => client.resolveDevice(creds, 'QEd9463'),
        throwsA(
          isA<WaterApiException>().having(
            (e) => e.message,
            'message',
            contains('扫水表二维码'),
          ),
        ),
      );
    });

    test('parseLoginResponse 正确解析嵌套在 userAccount 中的 accountId 与 projectId', () {
      final creds = QuzhiWaterClient.parseLoginResponse({
        'success': true,
        'errorCode': 0,
        'data': {
          'userId': 10001,
          'loginCode': 'qz_login_code_abc',
          'userAccount': {
            'accountId': 20002,
            'name': '测试同学',
            'projectId': 905,
            'accountRealMoney': 16.76,
          },
        },
      }, '13800138000');

      expect(creds.token, 'qz_login_code_abc');
      expect(creds.userId, '10001');
      expect(creds.accountId, '20002');
      expect(creds.projectId, '905');
      expect(creds.isValid, isTrue);
    });

    test('parseWalletBalance 优先读取元单位 money 字符串，accountRealMoney 按厘转元', () {
      expect(
        QuzhiWaterClient.parseWalletBalance({
          'success': true,
          'data': {'accountRealMoney': 3520, 'money': '3.52'},
        }),
        3.52,
      );
      expect(
        QuzhiWaterClient.parseWalletBalance({
          'success': true,
          'data': {'accountRealMoney': 3520},
        }),
        3.52,
      );
    });

    test('parseLatestBillSummary & parseBillDetailDevice 从账单自动识别趣智水表', () {
      final summary = QuzhiWaterClient.parseLatestBillSummary({
        'success': true,
        'data': [
          {
            'consumeBillDTO': {
              'orderId': '9564403',
              'consumeDate': '2026-12-13 21:10:00',
              'description': '热水:丹枫苑3栋405',
            },
          },
        ],
      });
      expect(summary, isNotNull);
      expect(summary!.orderId, '9564403');

      final dev = QuzhiWaterClient.parseBillDetailDevice({
        'success': true,
        'data': {
          'deviceSnCode': 'SN20260001',
          'description': '热水:丹枫苑3栋405',
          'preDeductMoney': 5.0,
        },
      }, balance: 3.52);
      expect(dev, isNotNull);
      expect(dev!.imeiOrSn, 'SN20260001');
      expect(dev.displayName, '丹枫苑3栋405');
      expect(dev.balance, 3.52);
    });
  });

  group('WaterController 状态机与防呆', () {
    late _MemoryWaterStore store;
    late _FakeWaterClient tanei;
    late _FakeWaterClient quzhi;
    late DateTime fakeNow;
    late WaterController controller;

    WaterDevice sampleDevice({double balance = 20.0}) => WaterDevice(
          vendor: WaterVendor.tanei,
          deviceId: 'dev1',
          imeiOrSn: '860000000000001',
          displayName: '丁香苑A 606',
          dormitoryName: '丁香苑A',
          roomName: '606',
          balance: balance,
          withholdFee: 5.0,
          autoOffSeconds: 300,
          supplyTimes: const ['17:00 - 00:00'],
        );

    setUp(() async {
      store = _MemoryWaterStore();
      tanei = _FakeWaterClient(WaterVendor.tanei)..device = sampleDevice();
      quzhi = _FakeWaterClient(WaterVendor.quzhi);
      fakeNow = DateTime(2026, 12, 14, 19, 40, 0);
      await store.saveCredentials(
        const WaterCredentials(
          vendor: WaterVendor.tanei,
          phone: '13800138000',
          token: 'valid_jwt',
        ),
      );
      controller = WaterController(
        store: store,
        clients: {WaterVendor.tanei: tanei, WaterVendor.quzhi: quzhi},
        clock: () => fakeNow,
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await controller.init();
    });

    tearDown(() => controller.dispose());

    test('初始化读取第二家厂商期间退出第一家，不得回滚为已登录', () async {
      final first = WaterVendor.values.first;
      final paused = _PausedInitStore();
      await paused.saveCredentials(
        WaterCredentials(vendor: first, phone: '13800138000', token: 'test'),
      );
      final ctrl = WaterController(
        store: paused,
        clients: {WaterVendor.tanei: tanei, WaterVendor.quzhi: quzhi},
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final init = ctrl.init();
      await paused.entered.future;
      await ctrl.logout(first);
      paused.resume.complete();
      await init;
      expect(ctrl.state.stateFor(first).loggedIn, isFalse);
      expect(ctrl.state.stateFor(first).phone, isEmpty);
      expect(ctrl.state.hasChosenVendor, isFalse);
    });

    test('无法持久化冷却锁时不发送开水请求，恢复后可尝试一次', () async {
      store.failCooldownWrites = true;
      expect(await controller.startWater(WaterVendor.tanei), isFalse);
      expect(tanei.startCalls, 0);
      store.failCooldownWrites = false;
      expect(await controller.startWater(WaterVendor.tanei), isTrue);
      expect(tanei.startCalls, 1);
    });

    test('自动停水已确认但缓存无法更新时仍回到空闲状态', () async {
      expect(await controller.startWater(WaterVendor.tanei), isTrue);
      store.failOrderWrites = true;
      store.failDeviceWrites = true;
      tanei.pollResult = tanei.serverActiveOrder!.copyWith(isActive: false);
      await controller.pollActiveOrdersOnce();
      expect(controller.state.isAnyWaterActive, isFalse);
      expect(tanei.stopCalls, 0);
    });

    test('订单缓存写入失败仍展示已确认的开水订单并允许停止', () async {
      store.failOrderWrites = true;
      expect(await controller.startWater(WaterVendor.tanei), isTrue);
      expect(controller.state.isAnyWaterActive, isTrue);
      expect(
          controller.state.stateFor(WaterVendor.tanei).message, contains('缓存'));
      expect(await controller.stopWater(WaterVendor.tanei), isTrue);
      expect(controller.state.isAnyWaterActive, isFalse);
      expect(tanei.stopCalls, 1);
    });

    test('超时后查到正在用水，即使订单缓存不可写也保留停水入口', () async {
      store.failOrderWrites = true;
      tanei.throwTimeoutOnStart = true;
      tanei.serverActiveOrder = WaterActiveOrder(
        vendor: WaterVendor.tanei,
        orderNo: 'remote',
        imeiOrSn: sampleDevice().imeiOrSn,
        startedAt: fakeNow,
      );
      expect(await controller.startWater(WaterVendor.tanei), isTrue);
      expect(controller.state.stateFor(WaterVendor.tanei).activeOrder?.orderNo,
          'remote');
    });

    test('设备缓存不可写仍能发现远端订单，停水成功后不会提示重复关阀', () async {
      store.failDeviceWrites = true;
      tanei.serverActiveOrder = WaterActiveOrder(
        vendor: WaterVendor.tanei,
        orderNo: 'outside-app',
        imeiOrSn: sampleDevice().imeiOrSn,
        startedAt: fakeNow,
      );
      await controller.refreshVendor(WaterVendor.tanei);
      expect(controller.state.isAnyWaterActive, isTrue);
      expect(await controller.stopWater(WaterVendor.tanei), isTrue);
      expect(controller.state.isAnyWaterActive, isFalse);
      expect(controller.state.stateFor(WaterVendor.tanei).message,
          isNot(contains('再试一次')));
      expect(tanei.stopCalls, 1);
    });

    test('开水后进入用水中，8 秒内禁止重复开水，但停止按钮不受冷却限制', () async {
      final started = await controller.startWater(WaterVendor.tanei);
      expect(started, isTrue);
      expect(controller.state.isAnyWaterActive, isTrue);
      expect(controller.state.homeTitleText, '正在用水');
      expect(controller.state.homeSummaryText, '点击立即停水');

      // 立即停水必须成功（不受 8 秒启动冷却限制）
      final stopped = await controller.stopWater(WaterVendor.tanei);
      expect(stopped, isTrue);
      expect(controller.state.isAnyWaterActive, isFalse);
      expect(
          controller.state.stateFor(WaterVendor.tanei).device?.balance, 18.5);

      // 仍在 8 秒冷却期内，再次开水应被拦截
      fakeNow = fakeNow.add(const Duration(seconds: 3));
      final blocked = await controller.startWater(WaterVendor.tanei);
      expect(blocked, isFalse);
      expect(tanei.startCalls, 1);

      // 超过 8 秒后允许重新开水
      fakeNow = fakeNow.add(const Duration(seconds: 6));
      final restarted = await controller.startWater(WaterVendor.tanei);
      expect(restarted, isTrue);
      expect(tanei.startCalls, 2);
    });

    test('开水超时后自动查询服务端进行中订单并恢复为用水中', () async {
      tanei.throwTimeoutOnStart = true;
      tanei.serverActiveOrder = WaterActiveOrder(
        vendor: WaterVendor.tanei,
        orderNo: 'ORD_RECOVERED',
        imeiOrSn: '860000000000001',
        startedAt: fakeNow,
      );

      final ok = await controller.startWater(WaterVendor.tanei);
      expect(ok, isTrue);
      expect(
        controller.state.stateFor(WaterVendor.tanei).activeOrder?.orderNo,
        'ORD_RECOVERED',
      );
    });

    test('轮询检测到服务端 300 秒自动停水后自动回归空闲并刷新余额', () async {
      await controller.startWater(WaterVendor.tanei);
      expect(controller.state.isAnyWaterActive, isTrue);

      tanei.pollResult = controller.state
          .stateFor(WaterVendor.tanei)
          .activeOrder!
          .copyWith(isActive: false, statusDesc: '已结束', monetary: 1.5);
      await controller.pollActiveOrdersOnce();

      expect(controller.state.isAnyWaterActive, isFalse);
      expect(
        controller.state.stateFor(WaterVendor.tanei).message,
        contains('1.50'),
      );
    });

    test('登录态过期时清理本地凭据并回退未登录状态', () async {
      tanei.throwExpiredOnRefresh = true;
      await controller.refreshVendor(WaterVendor.tanei);

      expect(controller.state.stateFor(WaterVendor.tanei).loggedIn, isFalse);
      expect(await store.loadCredentials(WaterVendor.tanei), isNull);
    });

    test('塔内生活预扣门槛按 2.00 元判断，兼容旧缓存的 5.00 元，趣智校园沿用服务端值', () async {
      // 模拟服务端或旧缓存返回 withholdFee: 5.0，余额 3.94 应允许开水
      tanei.device = sampleDevice(balance: 3.94);
      await controller.refreshVendor(WaterVendor.tanei);
      var st = controller.state.stateFor(WaterVendor.tanei);
      expect(st.device?.withholdFee, 5.0);
      expect(st.device?.effectiveWithholdFee, 2.0);
      expect(st.device?.isBalanceInsufficient, isFalse);
      expect(st.canStartWater, isTrue);
      expect(st.startBlockedReason, isNull);

      // 恰好等于 2.00 元应允许开水
      tanei.device = sampleDevice(balance: 2.00);
      await controller.refreshVendor(WaterVendor.tanei);
      expect(
          controller.state.stateFor(WaterVendor.tanei).canStartWater, isTrue);

      // 低于 2.00 元拦截并提示 ¥2.00 预扣
      tanei.device = sampleDevice(balance: 1.99);
      await controller.refreshVendor(WaterVendor.tanei);
      st = controller.state.stateFor(WaterVendor.tanei);
      expect(st.canStartWater, isFalse);
      expect(st.startBlockedReason, '余额不足（当前 ¥1.99，需 ≥ ¥2.00 预扣）');

      // 塔内生活尚未拉取到 withholdFee 时也按 2.00 元拦截
      tanei.device = const WaterDevice(
        vendor: WaterVendor.tanei,
        deviceId: 'dev1',
        imeiOrSn: '860000000000001',
        displayName: '丁香苑A 606',
        balance: 1.50,
      );
      await controller.refreshVendor(WaterVendor.tanei);
      st = controller.state.stateFor(WaterVendor.tanei);
      expect(st.device?.effectiveWithholdFee, 2.0);
      expect(st.canStartWater, isFalse);
      expect(st.startBlockedReason, contains('需 ≥ ¥2.00 预扣'));

      // 余额未知时不误判为不足
      const nullBalDev = WaterDevice(
        vendor: WaterVendor.tanei,
        deviceId: 'dev1',
        imeiOrSn: '860000000000001',
        displayName: '丁香苑A 606',
        withholdFee: 5.0,
      );
      expect(nullBalDev.isBalanceInsufficient, isFalse);

      // 趣智校园仍按服务端返回的 withholdFee (5.0) 判定
      await store.saveCredentials(
        const WaterCredentials(
          vendor: WaterVendor.quzhi,
          phone: '13800138000',
          token: 'qz_tok',
          accountId: '1',
          projectId: '2',
        ),
      );
      quzhi.device = const WaterDevice(
        vendor: WaterVendor.quzhi,
        deviceId: 'qz1',
        imeiOrSn: 'AA:BB:CC:DD:EE:FF',
        displayName: '丹枫苑3栋405',
        balance: 3.94,
        withholdFee: 5.0,
      );
      final qzCtrl = WaterController(
        store: store,
        clients: {WaterVendor.tanei: tanei, WaterVendor.quzhi: quzhi},
        clock: () => fakeNow,
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      addTearDown(qzCtrl.dispose);
      await qzCtrl.init();
      await qzCtrl.refreshVendor(WaterVendor.quzhi);
      final qzSt = qzCtrl.state.stateFor(WaterVendor.quzhi);
      expect(qzSt.device?.effectiveWithholdFee, 5.0);
      expect(qzSt.canStartWater, isFalse);
      expect(qzSt.startBlockedReason, '余额不足（当前 ¥3.94，需 ≥ ¥5.00 预扣）');
    });

    test('非供水时段允许 24 小时开水，并保留离线拦截与首页摘要状态', () async {
      // 非供水 + 在线 + 余额 3.94（旧缓存 withholdFee: 5.0）
      tanei.device = sampleDevice(balance: 3.94).copyWith(isSupplyOpen: false);
      await controller.refreshVendor(WaterVendor.tanei);
      expect(
          controller.state.stateFor(WaterVendor.tanei).canStartWater, isTrue);
      expect(
        controller.state.stateFor(WaterVendor.tanei).startBlockedReason,
        isNull,
      );
      expect(controller.state.homeSummaryText, '非供水 · ¥3.94');
      expect(await controller.startWater(WaterVendor.tanei), isTrue);
      expect(tanei.startCalls, 1);

      // 停水后验证无余额摘要与离线优先于非供水
      await controller.stopWater(WaterVendor.tanei);
      tanei.device = const WaterDevice(
        vendor: WaterVendor.tanei,
        deviceId: 'dev1',
        imeiOrSn: '860000000000001',
        displayName: '丁香苑A 606',
        isSupplyOpen: false,
      );
      await controller.refreshVendor(WaterVendor.tanei);
      expect(controller.state.homeSummaryText, '非供水 · 可开水');

      tanei.device = sampleDevice(balance: 10.0).copyWith(
        isSupplyOpen: false,
        isOnline: false,
        statusDesc: '离线',
      );
      await controller.refreshVendor(WaterVendor.tanei);
      expect(controller.state.homeSummaryText, '水表离线');
      expect(
        controller.state.stateFor(WaterVendor.tanei).canStartWater,
        isFalse,
      );
    });
  });

  testWidgets('首页热水和洗衣卡片独立更新，不重建今日课程', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final water = WaterController(store: _MemoryWaterStore(), autoInit: false);
    final laundry = LaundryController(LaundryRepository(), autoInit: false);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          waterProvider.overrideWith((_) => water),
          laundryProvider.overrideWith((_) => laundry),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    final courses = tester.widget<Text>(find.text('今日课程'));
    final laundryTitle = tester.widget<Text>(find.text('洗衣 / 烘干'));
    expect(find.text('宿舍热水'), findsOneWidget);
    await water.setPreferredVendor(WaterVendor.quzhi);
    await tester.pump();
    final waterTitle = tester.widget<Text>(find.text('趣智热水'));
    expect(tester.widget<Text>(find.text('洗衣 / 烘干')), same(laundryTitle));
    expect(tester.widget<Text>(find.text('今日课程')), same(courses));

    await laundry.selectBuilding('香樟苑');
    await tester.pump();
    expect(find.text('香樟苑 · 洗衣'), findsOneWidget);
    expect(tester.widget<Text>(find.text('趣智热水')), same(waterTitle));
    expect(tester.widget<Text>(find.text('今日课程')), same(courses));
  });

  group('WaterPage 组件渲染', () {
    testWidgets('计时跨分钟只刷新用时，切换厂商和停水后移除计时', (tester) async {
      final store = _MemoryWaterStore();
      const vendor = WaterVendor.tanei;
      await store.saveCredentials(
        const WaterCredentials(
          vendor: vendor,
          phone: '13800138000',
          token: 'test',
        ),
      );
      final start = DateTime(2026, 12, 14, 19, 40);
      var now = start.add(const Duration(seconds: 59));
      final tanei = _FakeWaterClient(vendor)
        ..serverActiveOrder = WaterActiveOrder(
          vendor: vendor,
          orderNo: 'ORD_TIMER',
          imeiOrSn: 'test',
          startedAt: start,
        );
      final ctrl = WaterController(
        store: store,
        clients: {vendor: tanei},
        clock: () => now,
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [waterProvider.overrideWith((_) => ctrl)],
          child: MaterialApp(theme: AppTheme.light(), home: const WaterPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本次已开启 00:59'), findsOneWidget);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('本次已开启 01:00'), findsOneWidget);
      expect(tester.widget<Scaffold>(find.byType(Scaffold)), same(scaffold));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));
      expect(find.text('本次已开启 01:00'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('本次已开启 01:15'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换到趣智校园'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本次已开启'), findsNothing);
      now = now.add(const Duration(minutes: 2));
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换到塔内生活（正在用水）'));
      await tester.pumpAndSettle();
      expect(find.text('本次已开启 03:15'), findsOneWidget);
      await ctrl.stopWater(vendor);
      await tester.pumpAndSettle();
      expect(find.textContaining('本次已开启'), findsNothing);
    });

    testWidgets('未选定服务商进入 WaterPage 展示选择引导，选定后进入单一界面且支持右上角切换与退出保留选择',
        (tester) async {
      final store = _MemoryWaterStore();
      final tanei = _FakeWaterClient(WaterVendor.tanei);
      final quzhi = _FakeWaterClient(WaterVendor.quzhi);
      final ctrl = WaterController(
        store: store,
        clients: {WaterVendor.tanei: tanei, WaterVendor.quzhi: quzhi},
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [waterProvider.overrideWith((_) => ctrl)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const WaterPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 未选服务商且未登录时，先展示双服务商选择引导
      expect(find.text('宿舍热水'), findsOneWidget);
      expect(find.text('选择你所在宿舍的热水服务商'), findsOneWidget);
      expect(find.text('登录塔内生活'), findsNothing);

      // 选定「塔内生活」后进入干净单一界面
      await tester.tap(find.text('塔内生活'));
      await tester.pumpAndSettle();
      expect(ctrl.state.hasChosenVendor, isTrue);
      expect(find.text('登录塔内生活'), findsOneWidget);
      expect(find.text('选择你所在宿舍的热水服务商'), findsNothing);

      // 通过右上角菜单切换到「趣智校园」
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换到趣智校园'));
      await tester.pumpAndSettle();
      expect(find.text('登录趣智校园'), findsOneWidget);
      expect(find.text('改用密码登录'), findsOneWidget);

      // 退出账号后保持已选服务商，不重置回选择引导
      await ctrl.logout(WaterVendor.quzhi);
      await tester.pumpAndSettle();
      expect(ctrl.state.hasChosenVendor, isTrue);
      expect(ctrl.state.preferredVendor, WaterVendor.quzhi);
      expect(find.text('登录趣智校园'), findsOneWidget);
    });

    testWidgets('塔内生活非供水且余额 ¥3.94 时保留供水时段并允许一键开水，低于 ¥2.00 提示预扣门槛',
        (tester) async {
      final store = _MemoryWaterStore();
      await store.saveCredentials(
        const WaterCredentials(
          vendor: WaterVendor.tanei,
          phone: '13800138000',
          token: 'valid_jwt',
        ),
      );
      var fakeNow = DateTime(2026, 12, 20, 20, 40);
      final tanei = _FakeWaterClient(WaterVendor.tanei)
        ..device = const WaterDevice(
          vendor: WaterVendor.tanei,
          deviceId: 'dev1',
          imeiOrSn: '860000000000001',
          displayName: '丁香苑A 606',
          dormitoryName: '丁香苑A',
          roomName: '606',
          balance: 3.94,
          withholdFee: 5.0,
          autoOffSeconds: 300,
          isSupplyOpen: false,
          supplyTimes: ['06:30 - 08:00', '17:00 - 00:00'],
        );
      final ctrl = WaterController(
        store: store,
        clients: {WaterVendor.tanei: tanei},
        clock: () => fakeNow,
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [waterProvider.overrideWith((_) => ctrl)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const WaterPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 供水时段胶囊仍如实展示，且补充非阻塞提醒
      expect(
        find.text('非供水时段 · 06:30 - 08:00 / 17:00 - 00:00'),
        findsOneWidget,
      );
      expect(
        find.text('当前非供水时段，仍可开水（管路剩余热水可能不多）'),
        findsOneWidget,
      );
      expect(find.textContaining('需 ≥ ¥5.00 预扣'), findsNothing);

      // 余额 ¥3.94 可直接点击开水
      await tester.tap(find.text('一键开始用水'));
      await tester.pumpAndSettle();
      expect(tanei.startCalls, 1);
      expect(find.text('停止用水'), findsOneWidget);

      // 停水并推进冷却时间后，模拟余额低于 ¥2.00：拦截开水并展示 ¥2.00 预扣文案
      await ctrl.stopWater(WaterVendor.tanei);
      fakeNow = fakeNow.add(const Duration(seconds: 9));
      await tester.pump(const Duration(seconds: 9));
      tanei.device = tanei.device!.copyWith(balance: 1.50);
      await ctrl.refreshVendor(WaterVendor.tanei);
      await tester.pumpAndSettle();
      expect(
        find.text('余额不足（当前 ¥1.50，需 ≥ ¥2.00 预扣）'),
        findsOneWidget,
      );
      expect(
        find.text('当前非供水时段，仍可开水（管路剩余热水可能不多）'),
        findsNothing,
      );
      expect(find.text('一键开始用水'), findsOneWidget);
      await tester.tap(find.text('一键开始用水'));
      await tester.pumpAndSettle();
      expect(tanei.startCalls, 1);
    });

    testWidgets('WaterPage 点击塔内生活充值入口改为复制名称并拉起微信，不再走明文 Scheme', (tester) async {
      final harness = _mockLaunchChannels();
      final ctrl = WaterController(
        store: _MemoryWaterStore(savedPreferred: WaterVendor.tanei),
        clients: {WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei)},
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [waterProvider.overrideWith((_) => ctrl)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const WaterPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('余额充值 / 换绑宿舍（打开塔内生活）'));
      await tester.pumpAndSettle();

      expect(harness.copiedText, '塔内生活');
      expect(harness.launchedPackages, [
        ['com.tencent.mm'],
      ]);
      expect(harness.urlLaunchCalls, 0);
      expect(find.text('已复制「塔内生活」，请在微信顶部搜索进入'), findsOneWidget);
    });

    testWidgets('HomePage 首次单击宿舍热水弹出两项延展菜单选后直达，选定后长按切换仅更新默认不跳页',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final store = _MemoryWaterStore();
      final ctrl = WaterController(
        store: store,
        clients: {
          WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei),
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();
      final laundry = LaundryController(LaundryRepository(), autoInit: false);

      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, __) => const HomePage()),
          GoRoute(path: '/water', builder: (_, __) => const WaterPage()),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            waterProvider.overrideWith((_) => ctrl),
            laundryProvider.overrideWith((_) => laundry),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 未选定服务商时副标题提示选择，单击弹出仅两项向下延展菜单
      expect(find.text('点击选择服务商'), findsOneWidget);
      await tester.tap(find.text('宿舍热水'));
      await tester.pumpAndSettle();

      expect(find.text('选择你宿舍的热水服务商'), findsOneWidget);
      expect(find.text('塔内生活'), findsOneWidget);
      expect(find.text('趣智校园'), findsOneWidget);
      expect(find.text('塔内生活 · 充值 / 换绑'), findsNothing);

      // 点选「趣智校园」后保存偏好、收起菜单并直接进入趣智单一界面
      await tester.tap(find.text('趣智校园'));
      await tester.pumpAndSettle();
      expect(ctrl.state.hasChosenVendor, isTrue);
      expect(ctrl.state.preferredVendor, WaterVendor.quzhi);
      expect(find.text('登录趣智校园'), findsOneWidget);

      // 返回首页，此时长按卡片切回「塔内生活」：仅更新默认不跳页
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('趣智热水'), findsOneWidget);

      await tester.longPress(find.text('趣智热水'));
      await tester.pumpAndSettle();
      expect(find.text('切换默认宿舍热水服务商'), findsOneWidget);
      await tester.tap(find.text('塔内生活'));
      await tester.pumpAndSettle();

      expect(ctrl.state.preferredVendor, WaterVendor.tanei);
      expect(find.text('宿舍热水'), findsOneWidget);
      expect(find.text('今日课程'), findsOneWidget); // 仍停留在首页，未跳转
      expect(find.text('登录塔内生活'), findsNothing);
    });

    testWidgets('HomePage 长按宿舍热水菜单仅保留两家服务商，不显示充值直达项', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ctrl = WaterController(
        store: _MemoryWaterStore(savedPreferred: WaterVendor.tanei),
        clients: {
          WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei),
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();
      SharedPreferences.setMockInitialValues({});
      final laundry = LaundryController(LaundryRepository(), autoInit: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            waterProvider.overrideWith((_) => ctrl),
            laundryProvider.overrideWith((_) => laundry),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const HomePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.text('宿舍热水'));
      await tester.pumpAndSettle();

      expect(find.text('切换默认宿舍热水服务商'), findsOneWidget);
      expect(find.text('塔内生活'), findsOneWidget);
      expect(find.text('趣智校园'), findsOneWidget);
      expect(find.text('塔内生活 · 充值 / 换绑'), findsNothing);
      expect(find.text('趣智校园 · 充值 / 蓝牙'), findsNothing);

      await tester.tap(find.text('趣智校园'));
      await tester.pumpAndSettle();

      expect(ctrl.state.preferredVendor, WaterVendor.quzhi);
      expect(find.text('趣智热水'), findsOneWidget);
    });

    test('老用户已登录趣智但未存偏好时自动沿用，且 init 并发不覆盖用户新选择', () async {
      final legacyStore = _MemoryWaterStore()
        ..creds[WaterVendor.quzhi] = const WaterCredentials(
          vendor: WaterVendor.quzhi,
          phone: '13900139000',
          token: 'legacy_tok',
          accountId: '1',
          projectId: '2',
        );
      final legacyCtrl = WaterController(
        store: legacyStore,
        clients: {
          WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei),
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      addTearDown(legacyCtrl.dispose);
      await legacyCtrl.init();
      expect(legacyCtrl.state.hasChosenVendor, isTrue);
      expect(legacyCtrl.state.preferredVendor, WaterVendor.quzhi);

      // 模拟 init 阻塞期间用户抢先选择趣智，init 完成后不得被旧快照回滚
      final gate = Completer<void>();
      final slowStore = _SlowInitWaterStore(gate.future);
      final raceCtrl = WaterController(
        store: slowStore,
        clients: {
          WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei),
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      addTearDown(raceCtrl.dispose);
      final initFuture = raceCtrl.init();
      await raceCtrl.setPreferredVendor(WaterVendor.quzhi);
      gate.complete();
      await initFuture;
      expect(raceCtrl.state.initialized, isTrue);
      expect(raceCtrl.state.hasChosenVendor, isTrue);
      expect(raceCtrl.state.preferredVendor, WaterVendor.quzhi);
    });

    testWidgets('WaterPage 通过右上角 UI 菜单退出登录后保留当前已选服务商', (tester) async {
      final store = _MemoryWaterStore(savedPreferred: WaterVendor.quzhi)
        ..creds[WaterVendor.quzhi] = const WaterCredentials(
          vendor: WaterVendor.quzhi,
          phone: '13900139000',
          token: 'tok_qz',
          accountId: '1',
          projectId: '2',
        );
      final ctrl = WaterController(
        store: store,
        clients: {
          WaterVendor.tanei: _FakeWaterClient(WaterVendor.tanei),
          WaterVendor.quzhi: _FakeWaterClient(WaterVendor.quzhi),
        },
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      await ctrl.init();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [waterProvider.overrideWith((_) => ctrl)],
          child: MaterialApp(theme: AppTheme.light(), home: const WaterPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出当前账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出'));
      await tester.pumpAndSettle();

      expect(ctrl.state.hasChosenVendor, isTrue);
      expect(ctrl.state.preferredVendor, WaterVendor.quzhi);
      expect(find.text('登录趣智校园'), findsOneWidget);
      expect(find.text('选择你所在宿舍的热水服务商'), findsNothing);
    });

    test('LiquidPopupPhysics 三弹簧完成拉颈形成→弹断回弹→70ms淡出→吸回关闭且支持半途打断', () {
      final physics = LiquidPopupPhysics();
      const baseAnchor = Rect.fromLTWH(16, 120, 108, 96);
      const targetPanel = Rect.fromLTWH(16, 228, 256, 168);

      physics.setOpen(true);
      double maxSmoothK = 0.0;
      double maxRecoilAbs = 0.0;
      bool sawDetached = false;
      for (var i = 0; i < 60; i++) {
        physics.step(1.0 / 120.0);
        final g = physics.computeGeometry(
          baseAnchor: baseAnchor,
          targetPanel: targetPanel,
          expandDown: true,
        );
        if (g.smoothK > maxSmoothK) maxSmoothK = g.smoothK;
        if (physics.recoil.x.abs() > maxRecoilAbs) {
          maxRecoilAbs = physics.recoil.x.abs();
        }
        if (physics.open.x > 0.7 && g.smoothK < 2.0) {
          sawDetached = true;
        }
      }
      // 必须经历真实液态拉颈、断颈冲击并最终分离落位
      expect(maxSmoothK, greaterThan(10.0));
      expect(maxRecoilAbs, greaterThan(0.01));
      expect(sawDetached, isTrue);

      final settledGeom = physics.computeGeometry(
        baseAnchor: baseAnchor,
        targetPanel: targetPanel,
        expandDown: true,
      );
      expect(settledGeom.contentOpacity, greaterThan(0.95));
      expect(settledGeom.backdropAlpha, greaterThan(0.95));

      // 半途触发收起：70ms 内文字先行淡出，且 260ms 内完整吸回卡片
      physics.setOpen(false);
      for (var i = 0; i < 10; i++) {
        physics.step(1.0 / 120.0);
      }
      final midClose = physics.computeGeometry(
        baseAnchor: baseAnchor,
        targetPanel: targetPanel,
        expandDown: true,
      );
      expect(midClose.contentOpacity, lessThan(0.05));

      for (var i = 0; i < 40; i++) {
        physics.step(1.0 / 120.0);
      }
      expect(physics.isFullyClosed, isTrue);

      // 展开半途立即打断反关：不卡死且能平稳退回关闭态
      physics.setOpen(true);
      for (var i = 0; i < 12; i++) {
        physics.step(1.0 / 120.0);
      }
      physics.setOpen(false);
      for (var i = 0; i < 45; i++) {
        physics.step(1.0 / 120.0);
      }
      expect(physics.isFullyClosed, isTrue);

      // 超过 12 项的长菜单错落序号封顶，全部选项在 <= 350ms 内完全显形不卡死
      final longPhysics = LiquidPopupPhysics()..setOpen(true);
      for (var i = 0; i < 50; i++) {
        longPhysics.step(1.0 / 120.0);
      }
      expect(
        longPhysics.itemReveal(15, 16, expandDown: true),
        closeTo(1.0, 0.01),
      );

      // Reduce Motion 130ms 轻柔纯淡入与 110ms 纯淡出（无位移无拉颈）
      final rm = LiquidPopupPhysics()..setOpen(true);
      for (var i = 0; i < 20; i++) {
        rm.stepReduceMotion(1.0 / 120.0);
      }
      final rmOpen = rm.computeReduceMotionGeometry(
        baseAnchor: baseAnchor,
        targetPanel: targetPanel,
      );
      expect(rmOpen.smoothK, 0.0);
      expect(rmOpen.anchorScale, 1.0);
      expect(rmOpen.contentOpacity, closeTo(1.0, 0.01));
      rm.setOpen(false);
      for (var i = 0; i < 20; i++) {
        rm.stepReduceMotion(1.0 / 120.0);
      }
      expect(rm.isReduceMotionClosed, isTrue);
    });

    testWidgets('showAnchoredBlurMenu 支持 Escape 键关闭与真实 RepaintBoundary 快照释放',
        (tester) async {
      final anchorKey = GlobalKey();
      final bgKey = GlobalKey();
      String? result = 'unset';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(liquidGlass: true),
          home: RepaintBoundary(
            key: bgKey,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: Builder(
                  builder: (ctx) => ElevatedButton(
                    key: anchorKey,
                    onPressed: () async {
                      result = await showAnchoredBlurMenu<String>(
                        context: ctx,
                        anchorKey: anchorKey,
                        backdropSnapshotKey: bgKey,
                        anchorPreviewBuilder: (_) => const SizedBox(
                          width: 90,
                          height: 44,
                          child: Center(child: Text('触发器')),
                        ),
                        items: const [
                          AnchoredBlurMenuItem(
                            value: 'x',
                            icon: Icons.water_drop_outlined,
                            title: '选项X',
                          ),
                        ],
                      );
                    },
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('选项X'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('选项X'), findsNothing);
      expect(result, isNull);
    });

    testWidgets('showAnchoredBlurMenu 防退场连点二次 pop、支持极小分屏与底部上翻及深色/无障碍模式',
        (tester) async {
      final anchorKey = GlobalKey();
      String? lastResult;

      Future<void> pumpHost({
        required Alignment anchorAlign,
        required ThemeData theme,
        bool disableAnimations = false,
        bool highContrast = false,
      }) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: tester.view.physicalSize / tester.view.devicePixelRatio,
              disableAnimations: disableAnimations,
              highContrast: highContrast,
            ),
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Align(
                  alignment: anchorAlign,
                  child: Builder(
                    builder: (ctx) => ElevatedButton(
                      key: anchorKey,
                      onPressed: () async {
                        lastResult = await showAnchoredBlurMenu<String>(
                          context: ctx,
                          anchorKey: anchorKey,
                          headerTitle: '选择测试',
                          anchorPreviewBuilder: (_) => const SizedBox(
                            width: 100,
                            height: 44,
                            child: Center(child: Text('触发器')),
                          ),
                          items: const [
                            AnchoredBlurMenuItem(
                              value: 'a',
                              icon: Icons.water_drop_outlined,
                              title: '选项A',
                              subtitle: '说明A',
                            ),
                            AnchoredBlurMenuItem(
                              value: 'b',
                              icon: Icons.shower_outlined,
                              title: '选项B',
                              selected: true,
                            ),
                          ],
                        );
                      },
                      child: const Text('打开菜单'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // 1. 深色液态玻璃态 + 退场连点不误 pop 底层路由
      await pumpHost(
        anchorAlign: Alignment.topLeft,
        theme: AppTheme.dark(liquidGlass: true),
      );
      await tester.tap(find.text('打开菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选项A'));
      await tester.pump(const Duration(milliseconds: 30));
      // 退场途中再次点击空白处，不应破坏底层首页路由或重复弹栈
      await tester.tapAt(const Offset(400, 300));
      await tester.pumpAndSettle();
      expect(lastResult, 'a');
      expect(find.text('选项A'), findsNothing);
      expect(find.text('打开菜单'), findsOneWidget);

      // 2. 底部锚点自动上翻 + 系统返回键关闭
      await pumpHost(
        anchorAlign: Alignment.bottomRight,
        theme: AppTheme.light(liquidGlass: true),
      );
      await tester.tap(find.text('打开菜单'));
      await tester.pumpAndSettle();
      expect(find.text('选项B'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(lastResult, isNull);
      expect(find.text('选项B'), findsNothing);

      // 3. 极小分屏高度 (180 < 194) + Reduce Motion + High Contrast 不抛 ArgumentError
      tester.view.physicalSize = const Size(360, 180);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpHost(
        anchorAlign: Alignment.topLeft,
        theme: AppTheme.light(liquidGlass: true),
        disableAnimations: true,
        highContrast: true,
      );
      await tester.tap(find.text('打开菜单'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(350, 170));
      await tester.pumpAndSettle();
      expect(find.text('打开菜单'), findsOneWidget);
    });

    testWidgets('未安装微信时仍保留已复制「塔内生活」提示且 mock 可真实拦截 url_launcher',
        (tester) async {
      final harness = _mockLaunchChannels(openPackageResult: null);
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      await LaunchService.openWeChatMiniProgramBySearch(
        capturedCtx,
        miniProgramName: '塔内生活',
      );
      await tester.pumpAndSettle();

      expect(harness.copiedText, '塔内生活');
      expect(harness.urlLaunchCalls, 1); // 尝试 weixin:// 兜底且确实命中 mock 通道
      expect(find.text('未检测到微信客户端，已复制「塔内生活」'), findsOneWidget);
    });
  });
}

class _SlowInitWaterStore extends _MemoryWaterStore {
  _SlowInitWaterStore(this._gate);

  final Future<void> _gate;

  @override
  Future<WaterVendor?> loadSavedPreferredVendor() async {
    await _gate;
    return null;
  }
}

class _LaunchChannelHarness {
  String? copiedText;
  final List<List<dynamic>> launchedPackages = [];
  int urlLaunchCalls = 0;
}

_LaunchChannelHarness _mockLaunchChannels({
  String? openPackageResult = 'com.tencent.mm',
}) {
  final harness = _LaunchChannelHarness();
  const launcherChannel = MethodChannel('sgu_box/app_launcher');
  const legacyUrlChannel = MethodChannel('plugins.flutter.io/url_launcher');
  const pigeonChannels = [
    'dev.flutter.pigeon.url_launcher_android.UrlLauncherApi.launchUrl',
    'dev.flutter.pigeon.url_launcher_windows.UrlLauncherApi.launchUrl',
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      harness.copiedText = (call.arguments as Map)['text']?.toString();
    }
    return null;
  });
  messenger.setMockMethodCallHandler(launcherChannel, (call) async {
    if (call.method == 'openPackages') {
      harness.launchedPackages
          .add(List<dynamic>.from((call.arguments as Map)['packages']));
      return openPackageResult;
    }
    return null;
  });
  messenger.setMockMethodCallHandler(legacyUrlChannel, (call) async {
    if (call.method == 'launch') {
      harness.urlLaunchCalls++;
      return false;
    }
    return false;
  });
  for (final ch in pigeonChannels) {
    messenger.setMockMessageHandler(ch, (message) async {
      harness.urlLaunchCalls++;
      return const StandardMessageCodec().encodeMessage(<Object?>[false]);
    });
  }
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(launcherChannel, null);
    messenger.setMockMethodCallHandler(legacyUrlChannel, null);
    for (final ch in pigeonChannels) {
      messenger.setMockMessageHandler(ch, null);
    }
  });
  return harness;
}
