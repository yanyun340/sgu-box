import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/core/services/update_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/backup/data/backup_service.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_parser.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_repository.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_session.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_homework_models.dart';
import 'package:sgu_box/features/identity_code/data/pdd_dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/data/pickup_code_extractor.dart';
import 'package:sgu_box/features/identity_code/data/pickup_collector_service.dart';
import 'package:sgu_box/features/identity_code/domain/code_entry.dart';
import 'package:sgu_box/features/identity_code/domain/dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/presentation/identity_code_controller.dart';
import 'package:sgu_box/features/identity_code/presentation/pdd_login_webview_page.dart';
import 'package:sgu_box/features/laundry/data/laundry_repository.dart';
import 'package:sgu_box/features/laundry/data/laundry_tracker_service.dart';
import 'package:sgu_box/features/laundry/domain/laundry_machine.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_controller.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_page.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_live_service.dart';
import 'package:sgu_box/features/timetable/data/importers/excel_timetable_parser.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';
import 'package:sgu_box/features/water/data/quzhi_water_client.dart';
import 'package:sgu_box/features/water/data/tanei_water_client.dart';
import 'package:sgu_box/features/water/data/water_secure_store.dart';
import 'package:sgu_box/features/water/domain/water_models.dart';
import 'package:sgu_box/features/water/domain/water_provider_client.dart';
import 'package:sgu_box/features/water/presentation/water_controller.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _htmlResp(
  String body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromBytes(
    utf8.encode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      ...?headers,
    },
  );
}

ResponseBody _jsonResp(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

class _FakePddProvider extends PddDynamicCodeProvider {
  _FakePddProvider({required this.onFetch}) : super(store: _MemoryPddStore());

  final Future<PddCodeFetchResult> Function() onFetch;
  int fetchCalls = 0;

  @override
  Future<PddCredentials> readCredentials() async =>
      const PddCredentials(accessToken: 'TOKEN_TEST_12345678');

  @override
  Future<PddCodeFetchResult> fetchCodeWithMeta({
    Duration serverTimeOffset = Duration.zero,
  }) {
    fetchCalls++;
    return onFetch();
  }
}

class _MemoryPddStore extends PddCredentialStore {
  PddCredentials _creds = const PddCredentials(accessToken: 'TOKEN_TEST_12345678');

  @override
  Future<PddCredentials> read() async => _creds;

  @override
  Future<void> save(PddCredentials creds) async => _creds = creds;

  @override
  Future<void> clear() async => _creds = const PddCredentials(accessToken: '');
}

class _MemoryWaterStore implements WaterStore {
  final Map<WaterVendor, WaterCredentials> creds = {};
  final Map<WaterVendor, WaterDevice> devices = {};
  final Map<WaterVendor, String> boundIds = {};
  final Map<WaterVendor, WaterActiveOrder> orders = {};
  final Map<WaterVendor, int> cooldowns = {};
  WaterVendor? preferred;

  @override
  Future<WaterVendor?> loadSavedPreferredVendor() async => preferred;

  @override
  Future<WaterVendor> loadPreferredVendor() async =>
      preferred ?? WaterVendor.tanei;

  @override
  Future<void> savePreferredVendor(WaterVendor vendor) async =>
      preferred = vendor;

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
  Future<void> saveCachedDevice(WaterDevice device) async =>
      devices[device.vendor] = device;

  @override
  Future<void> clearCachedDevice(WaterVendor vendor) async =>
      devices.remove(vendor);

  @override
  Future<String?> loadBoundIdentifier(WaterVendor vendor) async =>
      boundIds[vendor];

  @override
  Future<void> saveBoundIdentifier(WaterVendor vendor, String id) async =>
      boundIds[vendor] = id;

  @override
  Future<void> clearBoundIdentifier(WaterVendor vendor) async =>
      boundIds.remove(vendor);

  @override
  Future<WaterActiveOrder?> loadActiveOrder(WaterVendor vendor) async =>
      orders[vendor];

  @override
  Future<void> saveActiveOrder(WaterActiveOrder order) async =>
      orders[order.vendor] = order;

  @override
  Future<void> clearActiveOrder(WaterVendor vendor) async =>
      orders.remove(vendor);

  @override
  Future<int> loadLastStartAttemptMs(WaterVendor vendor) async =>
      cooldowns[vendor] ?? 0;

  @override
  Future<void> saveLastStartAttemptMs(WaterVendor vendor, int ts) async =>
      cooldowns[vendor] = ts;
}

class _SlowRefreshWaterClient implements WaterProviderClient {
  _SlowRefreshWaterClient(this.deviceCompleter);

  final Completer<WaterDevice?> deviceCompleter;

  @override
  WaterVendor get vendor => WaterVendor.tanei;
  @override
  bool get requiresCaptcha => false;
  @override
  bool get supportsPasswordLogin => false;

  @override
  Future<WaterCaptcha?> fetchCaptcha(String phone) async => null;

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
      const WaterCredentials(
        vendor: WaterVendor.tanei,
        phone: '13800138000',
        token: 'tok',
      );

  @override
  Future<WaterCredentials> loginWithPassword({
    required String phone,
    required String password,
  }) =>
      throw UnimplementedError();

  @override
  Future<WaterDevice?> fetchDeviceStatus(
    WaterCredentials creds, {
    String? boundIdentifier,
  }) =>
      deviceCompleter.future;

  @override
  Future<WaterDevice> resolveDevice(WaterCredentials creds, String rawInput) =>
      throw UnimplementedError();

  @override
  Future<WaterActiveOrder?> queryActiveOrder(
    WaterCredentials creds, {
    WaterDevice? device,
  }) async =>
      null;

  @override
  Future<WaterActiveOrder> startWater(
    WaterCredentials creds,
    WaterDevice device,
  ) =>
      throw UnimplementedError();

  @override
  Future<WaterActiveOrder> queryOrderStatus(
    WaterCredentials creds,
    WaterActiveOrder order,
  ) =>
      throw UnimplementedError();

  @override
  Future<void> stopWater(WaterCredentials creds, WaterActiveOrder order) async {}

  @override
  Future<double?> fetchBalance(WaterCredentials creds) async => 10.0;
}

class _PartialFailureLaundryRepo extends LaundryRepository {
  _PartialFailureLaundryRepo({
    required this.machines,
    required this.failedKinds,
  });

  final List<LaundryMachine> machines;
  final List<LaundryMachineKind> failedKinds;

  @override
  Future<List<LaundryMachine>> fetchCampusMachines(LaundryCampus campus) async =>
      machines;

  @override
  List<LaundryMachineKind> failedKindsFor(LaundryCampus campus) => failedKinds;

  @override
  Future<LaundryCampus> loadPreferredCampus() async => LaundryCampus.main;
  @override
  Future<void> savePreferredCampus(LaundryCampus campus) async {}
  @override
  Future<String> loadPreferredBuilding() async => '香樟苑';
  @override
  Future<void> savePreferredBuilding(String building) async {}
  @override
  Future<String> loadPreferredRoom() async => '香樟苑41栋1楼';
  @override
  Future<void> savePreferredRoom(String room) async {}
}

class _FakeWebSocket extends Stream<dynamic> implements WebSocket {
  final StreamController<dynamic> _incoming = StreamController<dynamic>();
  bool closed = false;

  @override
  Duration? pingInterval;

  @override
  int get readyState => closed ? WebSocket.closed : WebSocket.open;

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  @override
  void add(dynamic data) {}

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _incoming.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _buildMinimalXlsx(String sheetXml) {
  final archive = Archive();
  final bytes = utf8.encode(sheetXml);
  archive.addFile(
    ArchiveFile('xl/worksheets/sheet1.xml', bytes.length, bytes),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chaoxing 安全校验、会话 Cookie 与解析修复', () {
    test('isChaoxingHost 严格限制官方域名，拒绝伪造后缀', () {
      expect(isChaoxingHost(Uri.parse('https://chaoxing.com/a')), isTrue);
      expect(
        isChaoxingHost(Uri.parse('https://mooc1.chaoxing.com/work')),
        isTrue,
      );
      expect(
        isChaoxingHost(Uri.parse('https://evilchaoxing.com/steal')),
        isFalse,
      );
      expect(
        isChaoxingHost(Uri.parse('https://chaoxing.com.evil.com/steal')),
        isFalse,
      );
      expect(
        isChaoxingHost(Uri.parse('https://user@mooc1.chaoxing.com/work')),
        isFalse,
      );
      expect(
        isChaoxingHost(Uri.parse('https://chaoxing.com@evil.com/steal')),
        isFalse,
      );
      expect(isChaoxingHost(Uri.parse('javascript:alert(1)')), isFalse);

      const spoofItem = ChaoxingHomeworkItem(
        courseId: '1',
        classId: '2',
        workId: '3',
        href: 'https://evilchaoxing.com/phish',
      );
      expect(
        spoofItem.buildMobileWebUrl(),
        startsWith('https://mooc1-api.chaoxing.com/'),
      );

      // buildWebUrl 排除协议相对路径 //evil.com，同时正常拼接站内相对路径 /mooc-ans/...
      const protoRelativeItem = ChaoxingHomeworkItem(href: '//evil.com/steal');
      expect(
        protoRelativeItem.buildWebUrl(),
        'https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work',
      );
      const relativeItem = ChaoxingHomeworkItem(href: '/mooc-ans/work/detail');
      expect(
        relativeItem.buildWebUrl(),
        'https://mooc1.chaoxing.com/mooc-ans/work/detail',
      );
    });

    test('getText / getBytes 重定向至非超星域名时剥离 Cookie 且不吸收第三方 Set-Cookie', () async {
      final adapter = _RecordingAdapter((options) {
        if (options.uri.host == 'mooc1.chaoxing.com') {
          return _htmlResp(
            '',
            statusCode: 302,
            headers: {
              HttpHeaders.locationHeader: ['https://cdn.example.com/file'],
            },
          );
        }
        if (options.uri.host == 'p.ananas.chaoxing.com') {
          return ResponseBody.fromBytes(
            const [],
            302,
            headers: {
              HttpHeaders.locationHeader: ['https://oss.example.com/pic.png'],
            },
          );
        }
        if (options.uri.host == 'cdn.example.com') {
          return _htmlResp(
            'external ok',
            headers: {
              HttpHeaders.setCookieHeader: ['UID=POISONED; Path=/'],
            },
          );
        }
        return ResponseBody.fromBytes(const [1, 2, 3, 4], 200);
      });

      final store = ChaoxingCookieStore(
        webViewCookieReader: (_) async => 'UID=100; vc3=secret',
      );
      await store.syncFromWebView();
      final session = ChaoxingHomeworkSession(
        cookieStore: store,
        dio: Dio()..httpClientAdapter = adapter,
      );

      final textResp = await session.getText('https://mooc1.chaoxing.com/start');
      expect(textResp.body, 'external ok');
      expect(adapter.requests[0].headers['Cookie'], contains('vc3=secret'));
      expect(adapter.requests[1].headers.containsKey('Cookie'), isFalse);
      expect(store.snapshot['UID'], '100');

      final imgBytes =
          await session.getBytes('https://p.ananas.chaoxing.com/img.png');
      expect(imgBytes, equals(Uint8List.fromList([1, 2, 3, 4])));
      expect(adapter.requests[2].headers['Cookie'], contains('vc3=secret'));
      expect(adapter.requests[3].headers.containsKey('Cookie'), isFalse);
    });

    test('ChaoxingCookieStore.syncFromWebView 在退出/换号后清空旧 Cookie', () async {
      var loggedIn = true;
      final store = ChaoxingCookieStore(
        webViewCookieReader: (url) async {
          if (!loggedIn) return null;
          return url.contains('i.chaoxing.com') ? 'UID=100; vc3=tok1' : null;
        },
      );
      expect(await store.syncFromWebView(), isTrue);
      expect(store.snapshot['UID'], '100');

      loggedIn = false;
      expect(await store.syncFromWebView(), isFalse);
      expect(store.snapshot, isEmpty);
    });

    test('ChaoxingHomeworkParser 保留学生答案内全角冒号且不吞并阅读材料后的独立题', () {
      const html = '''
      <html><body>
        <div class="reading_answer readingItem101">
          <div class="reader_answer_tit">材料正文</div>
          <div id="question501">
            <input type="hidden" name="answertype501" value="0" />
            <div class="mark_name">1. 材料内子题</div>
          </div>
        </div>
        <div id="question502">
          <input type="hidden" name="answertype502" value="4" />
          <div class="mark_name">2. 独立简答题</div>
          <dd class="stuAnswerContent">我的答案：时间复杂度：O(n)，空间复杂度：O(1)</dd>
        </div>
      </body></html>
      ''';
      final detail = ChaoxingHomeworkParser.parseDetail(html);
      expect(detail.questions, hasLength(2));
      expect(detail.questions[0].groupId, 'readingItem101');
      expect(detail.questions[1].groupId, isEmpty);
      expect(detail.questions[1].groupStem, isEmpty);
      expect(
        detail.questions[1].existingAnswer,
        '时间复杂度：O(n)，空间复杂度：O(1)',
      );
    });

    test('ChaoxingHomeworkRepository 刷新成功但返回 0 条作业时覆盖旧缓存，不再复活历史作业', () async {
      SharedPreferences.setMockInitialValues({});
      var emptyServer = false;
      final dio = Dio()
        ..httpClientAdapter = _RecordingAdapter((options) {
          if (emptyServer) return _htmlResp('<html><body>暂无作业</body></html>');
          return _htmlResp('''
            <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=1&amp;clazzId=2&amp;taskrefId=9&amp;enc_task=E1">
              <p>旧作业</p><span>《课程A》</span><span>未提交</span><span>剩余 1 天</span>
            </li>
          ''');
        });
      final repo = ChaoxingHomeworkRepository(
        session: ChaoxingHomeworkSession(
          cookieStore: ChaoxingCookieStore(
            webViewCookieReader: (_) async => 'UID=1; vc3=t',
          ),
          dio: dio,
        ),
        delayFn: (_) async {},
      );

      final first = await repo.refresh(force: true);
      expect(first.items, hasLength(1));

      emptyServer = true;
      final second = await repo.refresh(force: true);
      expect(second.items, isEmpty);

      final cached = await repo.loadCachedSnapshot();
      expect(cached, isNotNull);
      expect(cached!.items, isEmpty);
    });
  });

  group('身份码与快递取件码修复', () {
    test('PickupCodeExtractor 提取含「尾号」的快递短信，同时仍拦截银行卡扣款短信', () {
      const expressSms =
          '【菜鸟驿站】您手机尾号8899的快递已到达韶关学院东区驿站，凭取件码 12-3-4056 领取。';
      final extracted = PickupCodeExtractor.extract(expressSms);
      expect(extracted, hasLength(1));
      expect(extracted.first.code, '12-3-4056');

      const bankSms = '【某银行】您尾号1234的银行卡消费88元，请确认。';
      expect(PickupCodeExtractor.extract(bankSms), isEmpty);
    });

    test('PickupCodeExtractor 敏感词过滤与 Android 端统一口径（对照样本表）', () {
      const blockedSamples = [
        '您尾号 1234 的账户已变动，取件码 12-3-4567',
        '您的账户尾号1234已变动，取件码 12-3-4567',
        '您的信用卡账单已生成，金额500元，包裹取件码 12-3-4567',
        '【中国邮政】您申请的信用卡已到达菜鸟驿站，取件码 12-3-4567',
        '您的借记卡尾号5678发生交易，取件码 12-3-4567',
      ];
      for (final msg in blockedSamples) {
        expect(
          PickupCodeExtractor.extract(msg),
          isEmpty,
          reason: '应拦截敏感金融短信: $msg',
        );
      }

      const allowedSamples = [
        '【菜鸟驿站】您尾号 1234 的包裹已到站，取件码 12-3-4567',
        '【菜鸟驿站】您尾号1234的包裹已到站，取件码 12-3-4567',
      ];
      for (final msg in allowedSamples) {
        final extracted = PickupCodeExtractor.extract(msg);
        expect(extracted, hasLength(1), reason: '应放行含包裹尾号的快递短信: $msg');
        expect(extracted.first.code, '12-3-4567');
      }
    });

    test('PickupRecordsNotifier 允许新包裹复用已取走的历史取件码，但不复活同一条历史已取短信', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(pickupRecordsProvider.notifier);
      final day1 = DateTime(2026, 12, 1, 10, 0);
      final day3 = DateTime(2026, 12, 3, 15, 0);

      final firstCount = await notifier.importCapturedMessages([
        CapturedPickupMessage(
          text: '【菜鸟驿站】您的包裹已到站，取件码 1-2-3001 请尽快领取',
          source: '短信',
          timestamp: day1,
        ),
      ]);
      expect(firstCount, 1);

      final firstId = container.read(pickupRecordsProvider).first.id;
      await notifier.togglePickedUp(firstId);
      expect(container.read(pickupRecordsProvider).first.isPickedUp, isTrue);

      // 重复扫描第 1 天的同一条已取短信 -> 不复活
      final rescanOld = await notifier.importCapturedMessages([
        CapturedPickupMessage(
          text: '【菜鸟驿站】您的包裹已到站，取件码 1-2-3001 请尽快领取',
          source: '短信',
          timestamp: day1.add(const Duration(seconds: 30)),
        ),
      ]);
      expect(rescanOld, 0);

      // 第 3 天新包裹复用货架号 1-2-3001 -> 正常录入
      final newParcel = await notifier.importCapturedMessages([
        CapturedPickupMessage(
          text: '【菜鸟驿站】您的新包裹已到站，取件码 1-2-3001 请尽快领取',
          source: '短信',
          timestamp: day3,
        ),
      ]);
      expect(newParcel, 1);
      expect(
        container.read(pickupRecordsProvider).where((r) => !r.isPickedUp),
        hasLength(1),
      );
    });

    test('PddDynamicCodeProvider.parseResponse 对极短 expire_mills 做下限钳位', () {
      final now = DateTime(2026, 12, 20, 12, 0, 0);
      final parsed = PddDynamicCodeProvider.parseResponse(
        {
          'success': true,
          'result': {
            'identification_code': 'wx_short_test',
            'expire_mills': 2000,
          },
        },
        localNow: now,
      );
      expect(parsed.token.remainingSeconds(localNow: now), 15);
      expect(
        parsed.token.expiresAt.difference(now),
        const Duration(seconds: 15),
      );
    });

    test('IdentityCodeNotifier 在鉴权失效或网络报错后阻止自动轮询风暴', () async {
      SharedPreferences.setMockInitialValues({});
      var authExpired = false;
      final fakePdd = _FakePddProvider(
        onFetch: () async {
          if (authExpired) {
            throw const PddCodeException('登录失效', isAuthExpired: true);
          }
          throw const PddCodeException('网络抖动');
        },
      );
      final container = ProviderContainer(
        overrides: [
          pddDynamicCodeProvider.overrideWithValue(fakePdd),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(identityCodeProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final callsAfterInit = fakePdd.fetchCalls;

      // 立即再次触发自动刷新应被退避窗口拦截
      final blockedNet = await notifier.refreshDynamicCode(
        CodePlatform.pinduoduo,
        isAuto: true,
      );
      expect(blockedNet.ok, isFalse);
      expect(fakePdd.fetchCalls, callsAfterInit);

      // 手动强制刷新仍可触发；命中鉴权失效后彻底熔断自动刷新
      authExpired = true;
      await notifier.refreshDynamicCode(CodePlatform.pinduoduo, force: true);
      expect(fakePdd.fetchCalls, callsAfterInit + 1);
      expect(notifier.canAutoRefresh(CodePlatform.pinduoduo), isFalse);
    });

    test('PddLoginWebViewPage.extractAccessToken 容忍非法百分号编码不崩溃', () {
      expect(
        PddLoginWebViewPage.extractAccessToken('PDDAccessToken=abc%ZZ123; a=1'),
        'abc%ZZ123',
      );
    });
  });

  group('课表解析与 Course 模型边界修复', () {
    test('ExcelTimetableParser 不误判《单片机》《双语》为单双周且支持分段单双周', () {
      final courses = ExcelTimetableParser.parseGrid([
        ['', '星期一', '星期二', '星期三'],
        [
          '第一大节',
          '单片机原理\n张老师\n1-16[周]\n科技楼-201',
          '双语教学\n李老师\n1-16[周]\n科技楼-202',
          '软件工程实验\n王老师\n1-5(单),6-10(双)\n实验楼-301',
        ],
        [
          '第二大节',
          '线性代数\n赵老师\n1-8,10-16[单周]\n教一-101',
          '物理实验\n周老师\n1-8[周],9-16[双周]\n实验楼-102',
          '',
        ],
      ]);

      final mcu = courses.firstWhere((c) => c.name == '单片机原理');
      expect(mcu.parity, WeekParity.all);

      final bilingual = courses.firstWhere((c) => c.name == '双语教学');
      expect(bilingual.parity, WeekParity.all);

      final se = courses.where((c) => c.name == '软件工程实验').toList();
      expect(se, hasLength(2));
      expect(se[0].startWeek, 1);
      expect(se[0].endWeek, 5);
      expect(se[0].parity, WeekParity.odd);
      expect(se[1].startWeek, 6);
      expect(se[1].endWeek, 10);
      expect(se[1].parity, WeekParity.even);

      final linear = courses.where((c) => c.name == '线性代数').toList();
      expect(linear, hasLength(2));
      expect(linear.every((c) => c.parity == WeekParity.odd), isTrue);

      final phy = courses.where((c) => c.name == '物理实验').toList();
      expect(phy, hasLength(2));
      expect(phy[0].parity, WeekParity.all);
      expect(phy[1].parity, WeekParity.even);
    });

    test('ExcelTimetableParser 防御超大稀疏行列 OOM、越界 XML 实体与损坏 BIFF8 头', () {
      final hugeSparseXlsx = _buildMinimalXlsx('''
        <?xml version="1.0" encoding="UTF-8"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1">
              <c r="B1" t="inlineStr"><is><t>星期一</t></is></c>
              <c r="C1" t="inlineStr"><is><t>星期二</t></is></c>
              <c r="D1" t="inlineStr"><is><t>星期三</t></is></c>
            </row>
            <row r="2">
              <c r="A2" t="inlineStr"><is><t>第一大节</t></is></c>
              <c r="B2" t="inlineStr"><is><t>高等数学&#99999999;
张老师
1-16[周]
教一-101</t></is></c>
            </row>
            <row r="1048576">
              <c r="XFD1048576" t="inlineStr"><is><t>BOM</t></is></c>
            </row>
          </sheetData>
        </worksheet>
      ''');

      final grid = ExcelTimetableParser.decodeToGrid(hugeSparseXlsx);
      expect(grid.length, lessThanOrEqualTo(5));
      final courses = ExcelTimetableParser.parseBytes(hugeSparseXlsx);
      expect(courses, hasLength(1));

      // 构造非法 miniSectorShift=30 的 OLE2 头部，确认返回空列表而非异常崩溃
      final badBiff = Uint8List(512);
      badBiff.setRange(0, 8, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
      final bd = ByteData.sublistView(badBiff);
      bd.setUint16(30, 9, Endian.little);
      bd.setUint16(32, 30, Endian.little);
      expect(ExcelTimetableParser.decodeToGrid(badBiff), isEmpty);
    });

    test('ExcelTimetableParser 拦截 1KB 自环 DIFAT 畸形 .xls 防止死循环与 OOM', () {
      // 用例 1：头部 109 槽置空（-1），强制进入 DIFAT 链并触发扇区 0 自环（visitedDifat 阻断）
      final selfLoopXls = Uint8List(1024);
      selfLoopXls.setRange(0, 8, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
      final bd1 = ByteData.sublistView(selfLoopXls);
      bd1.setUint16(30, 9, Endian.little); // sectorSize = 512
      bd1.setUint16(32, 6, Endian.little); // miniSectorSize = 64
      bd1.setInt32(48, 0, Endian.little); // firstDirSector = 0
      bd1.setUint32(56, 4096, Endian.little); // miniStreamCutoff
      bd1.setInt32(60, -2, Endian.little); // firstMiniFatSector = ENDOFCHAIN
      bd1.setInt32(68, 0, Endian.little); // firstDifatSector = 0
      bd1.setUint32(72, 1000000, Endian.little); // difatSectorCount = 1,000,000
      for (var i = 0; i < 109; i++) {
        bd1.setInt32(76 + i * 4, -1, Endian.little);
      }
      // 扇区 0（偏移 512..1023）：前 127 槽置空（仅第 0 槽放 0），末尾 nextDifatSector 指向自身 0
      bd1.setInt32(512, 0, Endian.little);
      for (var i = 1; i < 127; i++) {
        bd1.setInt32(512 + i * 4, -1, Endian.little);
      }
      bd1.setInt32(512 + 127 * 4, 0, Endian.little);

      // 用例 2：扇区 0 全部 127 槽填 0 + 末尾自环 0，同时验证 fatSectors 硬上限封顶
      final floodXls = Uint8List.fromList(selfLoopXls);
      final bd2 = ByteData.sublistView(floodXls);
      for (var i = 0; i < 128; i++) {
        bd2.setInt32(512 + i * 4, 0, Endian.little);
      }

      final sw = Stopwatch()..start();
      expect(ExcelTimetableParser.decodeToGrid(selfLoopXls), isEmpty);
      expect(ExcelTimetableParser.parseBytes(selfLoopXls), isEmpty);
      expect(ExcelTimetableParser.decodeToGrid(floodXls), isEmpty);
      expect(ExcelTimetableParser.parseBytes(floodXls), isEmpty);
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('Course.fromMap 保证 endSection >= startSection 且 endWeek >= startWeek', () {
      final c = Course.fromMap({
        'id': 'c1',
        'name': '数据结构',
        'weekday': 9,
        'startSection': 7,
        'endSection': 2,
        'startWeek': 12,
        'endWeek': 4,
      });
      expect(c.weekday, 7);
      expect(c.startSection, 7);
      expect(c.endSection, 7);
      expect(c.startWeek, 12);
      expect(c.endWeek, 12);
    });
  });

  group('水控、洗衣与班车状态机修复', () {
    test('QuzhiWaterClient 传播登录失效且异常时不伪造在线设备，容忍畸形 URL 编码', () async {
      expect(
        QuzhiWaterClient.normalizeDeviceInput('https://x.cn?snCode=SN%ZZ123'),
        'SN%ZZ123',
      );

      final adapter401 = _RecordingAdapter((options) {
        if (options.path == '/account/wallet') {
          return _jsonResp({'success': true, 'data': {'money': '10.00'}});
        }
        return _jsonResp(
          {'success': false, 'errorCode': 401, 'errorMessage': '登录失效'},
        );
      });
      final client = QuzhiWaterClient(
        dio: Dio(BaseOptions(baseUrl: QuzhiWaterClient.baseUrl))
          ..httpClientAdapter = adapter401,
      );
      const creds = WaterCredentials(
        vendor: WaterVendor.quzhi,
        phone: '13800138000',
        token: 'tok',
        accountId: '1',
        projectId: '2',
      );
      await expectLater(
        () => client.fetchDeviceStatus(
          creds,
          boundIdentifier: 'AA:BB:CC:DD:EE:FF',
        ),
        throwsA(isA<WaterSessionExpiredException>()),
      );
    });

    test('TaneiWaterClient 坏 Base64 图形码抛 WaterApiException，余额接口 401 传播过期异常',
        () async {
      final badCaptchaClient = TaneiWaterClient(
        dio: Dio(BaseOptions(baseUrl: TaneiWaterClient.baseUrl))
          ..httpClientAdapter = _RecordingAdapter(
            (_) => _jsonResp({
              'code': 0,
              'data': {'captchaUuid': 'u1', 'img': '!!!not-base64!!!'},
            }),
          ),
      );
      await expectLater(
        () => badCaptchaClient.fetchCaptcha('13800138000'),
        throwsA(isA<WaterApiException>()),
      );

      final expiredBalanceClient = TaneiWaterClient(
        dio: Dio(BaseOptions(baseUrl: TaneiWaterClient.baseUrl))
          ..httpClientAdapter = _RecordingAdapter((options) {
            if (options.path == '/account/wcm/queryAccountWcm') {
              return _jsonResp({
                'code': 0,
                'data': {
                  'isBind': true,
                  'wcmObj': {'id': 'w1', 'imei': '8600001', 'status': 0},
                },
              });
            }
            return _jsonResp({'code': 401, 'msg': '登录已过期'});
          }),
      );
      await expectLater(
        () => expiredBalanceClient.fetchDeviceStatus(
          const WaterCredentials(
            vendor: WaterVendor.tanei,
            phone: '13800138000',
            token: 'jwt',
          ),
        ),
        throwsA(isA<WaterSessionExpiredException>()),
      );
    });

    test('WaterController 退出登录后在途刷新晚到不得复活已清空状态', () async {
      final store = _MemoryWaterStore();
      await store.saveCredentials(
        const WaterCredentials(
          vendor: WaterVendor.tanei,
          phone: '13800138000',
          token: 'jwt',
        ),
      );
      final completer = Completer<WaterDevice?>();
      final ctrl = WaterController(
        store: store,
        clients: {WaterVendor.tanei: _SlowRefreshWaterClient(completer)},
        pollInterval: const Duration(hours: 1),
        autoInit: false,
      );
      addTearDown(ctrl.dispose);

      // 不等待 init 里的静默刷新，手动初始化并触发在途刷新
      final initFuture = ctrl.init();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await ctrl.logout(WaterVendor.tanei);

      completer.complete(
        const WaterDevice(
          vendor: WaterVendor.tanei,
          deviceId: 'd1',
          imeiOrSn: '8600001',
          displayName: '丁香苑A 606',
        ),
      );
      await initFuture;

      expect(ctrl.state.stateFor(WaterVendor.tanei).loggedIn, isFalse);
      expect(ctrl.state.stateFor(WaterVendor.tanei).device, isNull);
      expect(await store.loadCachedDevice(WaterVendor.tanei), isNull);
    });

    test('LaundryController 部分机型拉取失败时保留用户常用苑区并提示 partialWarning', () async {
      final repo = _PartialFailureLaundryRepo(
        machines: const [
          LaundryMachine(
            machineSn: 101,
            placeId: 'p1',
            buildingName: '紫竹苑',
            floorName: '1栋',
            roomName: '1楼',
            address: '紫竹苑1栋1楼',
            kind: LaundryMachineKind.dryer,
            status: LaundryStatus.idle,
            statusDesc: '空闲',
            remainderMins: 0,
            distance: 100,
          ),
        ],
        failedKinds: const [LaundryMachineKind.washer],
      );
      final ctrl = LaundryController(repo, autoInit: false);
      addTearDown(ctrl.dispose);

      await ctrl.selectBuilding('香樟苑');
      await ctrl.selectRoom('香樟苑41栋1楼');
      await ctrl.refresh();

      expect(ctrl.state.selectedBuilding, '香樟苑');
      expect(ctrl.state.selectedRoom, '香樟苑41栋1楼');
      expect(ctrl.state.partialWarning, contains('洗衣机'));
    });

    test('LaundryTrackerController 拦截 machineSn <= 0 且按 kind+sn 隔离查找', () async {
      final container = ProviderContainer(overrides: [
        laundryRepositoryProvider.overrideWithValue(
          _PartialFailureLaundryRepo(machines: const [], failedKinds: const []),
        ),
      ]);
      addTearDown(container.dispose);
      final ctrl = container.read(laundryTrackerProvider.notifier);

      final res = await ctrl.startMachine(
        const LaundryMachine(
          machineSn: 0,
          placeId: 'p1',
          buildingName: '香樟苑',
          floorName: '41栋',
          roomName: '1楼',
          address: '香樟苑41栋1楼',
          kind: LaundryMachineKind.washer,
          status: LaundryStatus.running,
          statusDesc: '运行中',
          remainderMins: 15,
          distance: 50,
        ),
      );
      expect(res, LaundryTrackStartResult.failed);

      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'sgu_box/laundry_tracker',
        codec.encodeMethodCall(const MethodCall('tasksChanged', [
          {'id': 'washer1', 'kind': 'washer', 'machineSn': 12},
          {'id': 'dryer1', 'kind': 'dryer', 'machineSn': 12},
        ])),
        null,
      );
      expect(ctrl.findByMachineSn(12, kind: LaundryMachineKind.washer)?.id,
          'washer1');
      expect(ctrl.findByMachineSn(12, kind: LaundryMachineKind.dryer)?.id,
          'dryer1');
      expect(ctrl.findByMachineSn(12, kind: LaundryMachineKind.shoeWasher),
          isNull);
      expect(ctrl.findByMachineSn(0), isNull);
    });

    testWidgets('LaundryPage 在 360dp 窄屏与 1.25x 字号下无 RenderFlex 溢出',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _PartialFailureLaundryRepo(
        machines: const [
          LaundryMachine(
            machineSn: 11,
            placeId: 'p1',
            buildingName: '香樟苑',
            floorName: '41栋',
            roomName: '1楼',
            address: '香樟苑41栋1楼',
            kind: LaundryMachineKind.washer,
            status: LaundryStatus.idle,
            statusDesc: '空闲',
            remainderMins: 0,
            distance: 50,
          ),
        ],
        failedKinds: const [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [laundryRepositoryProvider.overrideWithValue(repo)],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.25),
            ),
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const LaundryPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('ShuttleLiveService 快速 stop+start 关闭过期在途 WebSocket 不泄漏孤儿连接', () async {
      final firstCompleter = Completer<WebSocket>();
      final secondCompleter = Completer<WebSocket>();
      var calls = 0;

      final service = ShuttleLiveService(
        socketConnector: (_, {protocols}) {
          calls++;
          return calls == 1 ? firstCompleter.future : secondCompleter.future;
        },
      );
      addTearDown(service.dispose);

      service.start();
      service.stop();
      service.start();

      final staleWs = _FakeWebSocket();
      final freshWs = _FakeWebSocket();
      firstCompleter.complete(staleWs);
      secondCompleter.complete(freshWs);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(staleWs.closed, isTrue);
      expect(freshWs.closed, isFalse);
    });
  });

  group('BackupService / UpdateService / LaunchService 安全校验', () {
    test('BackupService 放行手动覆盖与考试键，过滤脏 JSON / 非法枚举值 / 坏考试 Schema', () {
      final raw = jsonEncode({
        'app': BackupService.magicMarker,
        'schemaVersion': 1,
        'data': {
          'sgu_box_courses_v1': 'not-valid-json',
          'sgu_box_semester_start_v1': 'not-a-date',
          'sgu_box_theme_mode_v1': 'neon_invalid',
          'sgu_box_laundry_preferred_campus_v1': 'unknown_campus',
          'sgu_box_chaoxing_manual_overrides_v1': '{"cx_hw_1":true}',
          'sgu_box_exams_v1':
              '[{"id":"ex1","courseName":"高等数学","startTimeMs":1768177800000}]',
          'sgu_box_jw_url_v1': 'https://jwc.sgu.edu.cn/jsxsd/',
        },
      });
      final parsed = BackupService.parseAndValidateBackup(raw);
      expect(parsed.containsKey('sgu_box_courses_v1'), isFalse);
      expect(parsed.containsKey('sgu_box_semester_start_v1'), isFalse);
      expect(parsed.containsKey('sgu_box_theme_mode_v1'), isFalse);
      expect(parsed.containsKey('sgu_box_laundry_preferred_campus_v1'), isFalse);
      expect(
        parsed.keys,
        containsAll([
          'sgu_box_chaoxing_manual_overrides_v1',
          'sgu_box_exams_v1',
          'sgu_box_jw_url_v1',
        ]),
      );

      // 拒绝空对象 [{}]、非字符串 id 或任意畸形对象覆盖本地考试数据
      for (final badExams in const [
        '[{}]',
        '[{"evil":true}]',
        '[{"id":"ex1","courseName":"高等数学"}]',
        '[{"id":"e1","courseName":"高等数学","startTimeMs":1768177800000},{"id":999,"courseName":"大学物理","startTimeMs":1768264200000}]',
      ]) {
        final badBackup = jsonEncode({
          'app': BackupService.magicMarker,
          'schemaVersion': 1,
          'data': {
            'sgu_box_exams_v1': badExams,
            'sgu_box_theme_mode_v1': 'dark',
          },
        });
        final filtered = BackupService.parseAndValidateBackup(badBackup);
        expect(
          filtered.containsKey('sgu_box_exams_v1'),
          isFalse,
          reason: '应拒绝非法考试备份数据: $badExams',
        );
      }

      // 超过 500 条上限的考试数组亦应被拒绝
      final overLimit = jsonEncode(
        List.generate(
          501,
          (i) => {
            'id': 'e$i',
            'courseName': '课程$i',
            'startTimeMs': 1768177800000 + i * 1000,
          },
        ),
      );
      final overLimitBackup = jsonEncode({
        'app': BackupService.magicMarker,
        'schemaVersion': 1,
        'data': {
          'sgu_box_exams_v1': overLimit,
          'sgu_box_theme_mode_v1': 'light',
        },
      });
      expect(
        BackupService.parseAndValidateBackup(overLimitBackup)
            .containsKey('sgu_box_exams_v1'),
        isFalse,
      );
    });

    test('UpdateService 严格限制仓库白名单、tagName/apkName、端口/userInfo 与镜像域名', () {
      expect(
        UpdateService.parseLatestMetaJson({
          'tagName': 'v2.2.0',
          'apkUrl': 'https://evil.example.com/fake.apk',
        }),
        isNull,
      );
      expect(
        UpdateService.parseLatestMetaJson({
          'tagName': 'v2.2.0',
          'htmlUrl': 'https://evil.example.com/releases',
        }),
        isNull,
      );
      // 拦截 tagName 路径穿越（即使省略 apkUrl/htmlUrl）
      expect(
        UpdateService.parseLatestMetaJson({
          'tagName': '../../../../attacker/evil/releases/download/v9.9.9',
          'version': '9.9.9',
          'downloadMirrorPrefixes': ['https://attacker-mirror.example/'],
        }),
        isNull,
      );
      // 拦截含 query/fragment/percent/路径分隔符的 apkName
      for (final badApkName in const [
        'sgu-box.apk?redirect=evil',
        'sgu-box.apk#frag',
        'a%2fb.apk',
        '../evil.apk',
        'sub/evil.apk',
      ]) {
        expect(
          UpdateService.parseLatestMetaJson({
            'tagName': 'v2.2.0',
            'apkName': badApkName,
          }),
          isNull,
          reason: '应拒绝非法 apkName: $badApkName',
        );
      }

      // isTrustedRepoUrl 拦截 userInfo、非 443 端口、非 /releases/download/ 下载路径
      expect(
        UpdateService.isTrustedRepoUrl(
          'https://evil@github.com/yanyun340/sgu-box/releases/download/v2.2.0/sgu-box.apk',
          requireDownloadPath: true,
        ),
        isFalse,
      );
      expect(
        UpdateService.isTrustedRepoUrl(
          'https://github.com:8443/yanyun340/sgu-box/releases/download/v2.2.0/sgu-box.apk',
          requireDownloadPath: true,
        ),
        isFalse,
      );
      expect(
        UpdateService.isTrustedRepoUrl(
          'https://github.com/yanyun340/sgu-box/blob/main/README.md',
          requireDownloadPath: true,
        ),
        isFalse,
      );

      // 远端 downloadMirrorPrefixes 仅放行受信任代理白名单，阻断任意第三方域名
      final valid = UpdateService.parseLatestMetaJson({
        'tagName': 'v2.2.0',
        'apkUrl':
            'https://github.com/yanyun340/sgu-box/releases/download/v2.2.0/sgu-box-v2.2.0-arm64.apk',
        'downloadMirrorPrefixes': [
          'https://attacker-mirror.example/',
          'https://evil@gh-proxy.com/',
          'https://gh-proxy.com:8443/',
          'https://gh-proxy.com/https://evil.com/',
          'https://gh-proxy.com/',
        ],
      });
      expect(valid, isNotNull);
      expect(valid!.mirrorPrefixes, ['https://gh-proxy.com/']);

      final candidates = UpdateService.buildDownloadCandidateUrls(
        apkUrl: valid.apkUrl,
        remoteMirrorPrefixes: const [
          'https://attacker-mirror.example/',
          'https://ghfast.top',
          'https://gh-proxy.com/',
        ],
        fallbackMirrorPrefixes: const ['https://hk.gh-proxy.com/', ''],
      );
      expect(
        candidates.any((u) => u.contains('attacker-mirror.example')),
        isFalse,
      );
      expect(candidates, [
        'https://ghfast.top/${valid.apkUrl}',
        'https://gh-proxy.com/${valid.apkUrl}',
        'https://hk.gh-proxy.com/${valid.apkUrl}',
        valid.apkUrl,
      ]);
      expect(
        UpdateService.buildDownloadCandidateUrls(
          apkUrl: 'https://evil.example.com/fake.apk',
        ),
        isEmpty,
      );

      final safeName = UpdateService.safeApkFileName('../../2.2.0/evil');
      expect(safeName, startsWith('sgu_box_'));
      expect(safeName, endsWith('.apk'));
      expect(safeName, isNot(contains('..')));
      expect(safeName, isNot(contains('/')));
      expect(safeName, isNot(contains('\\')));
    });

    test('LaunchService.isAllowedExternalUrl 仅放行带主机的 http/https 网址', () {
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('https://www.sgu.edu.cn')),
        isTrue,
      );
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('http://jwc.sgu.edu.cn')),
        isTrue,
      );
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('javascript:alert(1)')),
        isFalse,
      );
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('file:///etc/passwd')),
        isFalse,
      );
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('intent://scan/#Intent;end')),
        isFalse,
      );
      expect(
        LaunchService.isAllowedExternalUrl(Uri.parse('https://')),
        isFalse,
      );
    });
  });
}
