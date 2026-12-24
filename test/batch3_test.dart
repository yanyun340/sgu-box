import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_models.dart';
import 'package:sgu_box/features/identity_code/data/pdd_dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/data/pdd_webview_session.dart';
import 'package:sgu_box/features/identity_code/data/pickup_code_extractor.dart';
import 'package:sgu_box/features/identity_code/data/tuxi_dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/domain/code_entry.dart';
import 'package:sgu_box/features/identity_code/domain/dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/presentation/cainiao_code_webview_page.dart';
import 'package:sgu_box/features/identity_code/presentation/pickup_codes_card.dart';

class _FakeDynamicProvider implements DynamicIdentityCodeProvider {
  _FakeDynamicProvider(this.providerId, this.platform);

  @override
  final String providerId;

  @override
  final CodePlatform platform;

  @override
  String get displayName => 'Mock $providerId';

  @override
  CodeFormat get format => CodeFormat.barcode128;

  @override
  int get defaultRefreshIntervalSeconds => 60;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
  }) async {
    final now = DateTime.now().add(serverTimeOffset);
    return DynamicCodeToken(
      codeValue: 'DYN_99887766',
      expiresAt: now.add(const Duration(seconds: 60)),
      refreshIntervalSeconds: 60,
      providerId: providerId,
      issuedAt: now,
      serverTimeOffset: serverTimeOffset,
    );
  }
}

void main() {
  group('PickupCodeExtractor', () {
    final fixedNow = DateTime(2026, 12, 2, 14, 30);

    test('extracts Cainiao SMS with hyphenated shelf code', () {
      const sms =
          '【菜鸟驿站】您的包裹已到达韶关学院南区菜鸟驿站，凭取件码12-3-4056到驿站领取，营业时间09:00-21:00。';
      final records = PickupCodeExtractor.extract(sms, now: fixedNow);

      expect(records, hasLength(1));
      expect(records.first.station, '菜鸟驿站');
      expect(records.first.code, '12-3-4056');
      expect(records.first.isPickedUp, isFalse);
    });

    test('extracts Duoduo / Pinduoduo SMS with numeric and letter-shelf codes',
        () {
      const duoduoSms =
          '【多多买菜】您购买的商品已到韶院自提点，请凭提货码 882194 前往领取，联系电话13800138000。';
      const pddSms =
          '【拼多多驿站】您的快递已入库，取件码：A-08-231，请及时前往取件。';

      final r1 = PickupCodeExtractor.extract(duoduoSms, now: fixedNow);
      final r2 = PickupCodeExtractor.extract(pddSms, now: fixedNow);

      expect(r1, hasLength(1));
      expect(r1.first.station, '多多买菜');
      expect(r1.first.code, '882194');

      expect(r2, hasLength(1));
      expect(r2.first.station, '拼多多驿站');
      expect(r2.first.code, 'A-08-231');
    });

    test('extracts Fengchao and Tuxi SMS formats', () {
      const fengchaoSms =
          '【丰巢】您的顺丰包裹已存入丰巢快递柜，开箱码 654321，请在24小时内取件。';
      const tuxiSms =
          '【兔喜生活】您的中通包裹已到达兔喜生活驿站，取件码3-2-1088，请凭码领取。';

      final r1 = PickupCodeExtractor.extract(fengchaoSms, now: fixedNow);
      final r2 = PickupCodeExtractor.extract(tuxiSms, now: fixedNow);

      expect(r1, hasLength(1));
      expect(r1.first.station, '丰巢快递柜');
      expect(r1.first.code, '654321');

      expect(r2, hasLength(1));
      expect(r2.first.station, '兔喜生活');
      expect(r2.first.code, '3-2-1088');
    });

    test('extracts Douyin and JD notifications with fallback station', () {
      const douyinNotif = '抖音电商 您的包裹已到达自提点，取件码 9-4-2011，请尽快领取。';
      const jdNotif = '您的包裹已入柜，凭提货码 541288 领取。';

      final r1 = PickupCodeExtractor.extract(douyinNotif, now: fixedNow);
      final r2 = PickupCodeExtractor.extract(
        jdNotif,
        now: fixedNow,
        fallbackStation: '京东',
      );

      expect(r1, hasLength(1));
      expect(r1.first.station, '抖音快递');
      expect(r1.first.code, '9-4-2011');

      expect(r2, hasLength(1));
      expect(r2.first.station, '京东');
      expect(r2.first.code, '541288');
    });

    test('rejects sensitive login/payment/OTP/bank SMS even with platform name',
        () {
      const sensitiveSamples = [
        '【京东】您正在重置登录密码，动态密码：482910，请勿泄露给他人。',
        '【拼多多】您的登录验证码为 639120，5分钟内有效。',
        '【抖音】您的支付密码校验码：991234，如非本人操作请忽略。',
        '【中国银行】您尾号1234账户扣款88.00元，当前余额1234.56元。',
      ];
      for (final msg in sensitiveSamples) {
        expect(
          PickupCodeExtractor.extract(msg, now: fixedNow),
          isEmpty,
          reason: '不应误提取敏感短信: $msg',
        );
      }
    });

    test('extracts multiple codes from batch pasted SMS lines', () {
      const batch = '''
【菜鸟驿站】您有2件包裹已到站，取件码12-3-4056、12-3-4057请及时领取
【妈妈驿站】您的圆通包裹已代收，凭取件码 B2-14-05 领取
''';
      final records = PickupCodeExtractor.extract(batch, now: fixedNow);

      expect(records, hasLength(3));
      expect(records[0].code, '12-3-4056');
      expect(records[1].code, '12-3-4057');
      expect(records[2].station, '妈妈驿站');
      expect(records[2].code, 'B2-14-05');
    });

    test('ignores non-express messages such as login OTP or dates', () {
      const bankSms =
          '【某银行】您的登录验证码为 492018，5分钟内有效，切勿泄露给他人。日期 2026-12-02。';
      final records = PickupCodeExtractor.extract(bankSms, now: fixedNow);
      expect(records, isEmpty);
    });
  });

  group('ChaoxingTask & ChaoxingNotice', () {
    final now = DateTime(2026, 12, 2, 8, 0);

    test('computes urgency and remainingLabel accurately', () {
      final overdue = ChaoxingTask(
        id: 't1',
        title: '实验报告一',
        courseName: '操作系统',
        deadline: now.subtract(const Duration(hours: 1)),
      );
      final critical = ChaoxingTask(
        id: 't2',
        title: '随堂测验',
        courseName: '数据结构',
        deadline: now.add(const Duration(hours: 3)),
      );
      final sameDayLater = ChaoxingTask(
        id: 't3',
        title: '课后习题',
        courseName: '高等数学',
        deadline: DateTime(2026, 12, 2, 23, 0),
      );
      final upcoming = ChaoxingTask(
        id: 't4',
        title: '期末大作业',
        courseName: '软件工程',
        deadline: now.add(const Duration(days: 3, hours: 2)),
      );
      final completed = critical.copyWith(isCompleted: true);

      expect(overdue.urgency(now: now), ChaoxingUrgency.overdue);
      expect(overdue.remainingLabel(now: now), '已逾期');

      expect(critical.urgency(now: now), ChaoxingUrgency.critical);
      expect(critical.remainingLabel(now: now), '剩余 3 小时');

      expect(sameDayLater.urgency(now: now), ChaoxingUrgency.today);
      expect(sameDayLater.remainingLabel(now: now), '今天截止');

      expect(upcoming.urgency(now: now), ChaoxingUrgency.upcoming);
      expect(upcoming.remainingLabel(now: now), '剩余 3 天');

      expect(completed.urgency(now: now), ChaoxingUrgency.completed);
      expect(completed.remainingLabel(now: now), '已完成');
    });

    test('serializes and deserializes ChaoxingTask & ChaoxingNotice lists', () {
      final tasks = [
        ChaoxingTask(
          id: 'cx_1',
          title: '第5章作业',
          courseName: '计算机网络',
          deadline: DateTime(2026, 12, 5, 23, 59),
          isExam: true,
        ),
      ];
      final decodedTasks =
          ChaoxingTask.decodeList(ChaoxingTask.encodeList(tasks));
      expect(decodedTasks, equals(tasks));

      final notices = [
        ChaoxingNotice(
          id: 'cxn_1',
          title: '停课通知',
          courseName: '大学物理',
          content: '本周四实验课顺延一周',
          publishedAt: DateTime(2026, 12, 2, 9, 30),
        ),
      ];
      final decodedNotices =
          ChaoxingNotice.decodeList(ChaoxingNotice.encodeList(notices));
      expect(decodedNotices, equals(notices));
    });
  });

  group('DynamicCodeToken & DynamicCodeRegistry', () {
    test('calculates remaining seconds, progress, expiry, and server offset',
        () {
      final localNow = DateTime(2026, 12, 2, 12, 0, 0);
      // 模拟服务端时钟比本机快 10 秒
      final serverNow = localNow.add(const Duration(seconds: 10));
      final offset = DynamicCodeRegistry.computeServerTimeOffset(
        serverTime: serverNow,
        localTime: localNow,
      );
      expect(offset, const Duration(seconds: 10));

      final token = DynamicCodeToken(
        codeValue: 'CAINIAO_88481234',
        expiresAt: serverNow.add(const Duration(seconds: 30)),
        refreshIntervalSeconds: 60,
        providerId: 'cainiao_dynamic_v1',
        issuedAt: serverNow.subtract(const Duration(seconds: 30)),
        serverTimeOffset: offset,
      );

      expect(token.isExpired(localNow: localNow), isFalse);
      expect(token.remainingSeconds(localNow: localNow), 30);
      expect(token.remainingProgress(localNow: localNow), closeTo(0.5, 0.001));
      expect(token.shouldRefresh(localNow: localNow, leadSeconds: 5), isFalse);

      // 本机推进 26 秒后（剩余 4 秒），应触发预刷新
      final nearExpiry = localNow.add(const Duration(seconds: 26));
      expect(token.remainingSeconds(localNow: nearExpiry), 4);
      expect(token.shouldRefresh(localNow: nearExpiry, leadSeconds: 5), isTrue);

      // 本机推进 31 秒后，令牌过期
      final afterExpiry = localNow.add(const Duration(seconds: 31));
      expect(token.isExpired(localNow: afterExpiry), isTrue);
      expect(token.remainingSeconds(localNow: afterExpiry), 0);
      expect(token.remainingProgress(localNow: afterExpiry), 0.0);
    });

    test('registers, resolves, and unregisters pluggable providers', () {
      final registry = DynamicCodeRegistry();
      final cainiao =
          _FakeDynamicProvider('cainiao_dynamic_v1', CodePlatform.cainiao);
      final pdd =
          _FakeDynamicProvider('pdd_dynamic_v1', CodePlatform.pinduoduo);

      registry.register(cainiao);
      registry.register(pdd);

      expect(registry.all, hasLength(2));
      expect(registry.hasProviderFor(CodePlatform.cainiao), isTrue);
      expect(registry.hasProviderFor(CodePlatform.tuxi), isFalse);
      expect(registry.byId('pdd_dynamic_v1'), same(pdd));
      expect(registry.byPlatform(CodePlatform.cainiao), same(cainiao));

      registry.unregister('cainiao_dynamic_v1');
      expect(registry.hasProviderFor(CodePlatform.cainiao), isFalse);
      expect(registry.all, hasLength(1));
    });
  });

  group('PddDynamicCodeProvider & PddCredentials', () {
    test('parses accesstoken, anti-content, and user-agent from Windows cURL',
        () {
      const sampleCurl = '''
curl -X POST 'https://mobile.yangkeduo.com/proxy/api/api/express_trackbox/generate_identification_code' ^
-H 'anti-content: demo_anti_12345' ^
-H 'user-agent: Mozilla/5.0 MicroMessenger/7.0' ^
-H 'accesstoken: MOCK_TOKEN_ABCDEF123456' ^
-d '{"entry_source":"WX"}'
''';
      final creds = PddCredentials.parseFromRawInput(sampleCurl);
      expect(creds.isValid, isTrue);
      expect(creds.accessToken, 'MOCK_TOKEN_ABCDEF123456');
      expect(creds.antiContent, 'demo_anti_12345');
      expect(creds.userAgent, 'Mozilla/5.0 MicroMessenger/7.0');
      expect(creds.maskedToken, 'MOCK****3456');
    });

    test('parses plain accesstoken string directly', () {
      final creds = PddCredentials.parseFromRawInput('  PLAIN_TOKEN_9988  ');
      expect(creds.isValid, isTrue);
      expect(creds.accessToken, 'PLAIN_TOKEN_9988');
      expect(creds.antiContent, isEmpty);
    });

    test('parses valid PDD generate_identification_code response JSON', () {
      final fixedNow = DateTime(2026, 12, 2, 16, 0, 0);
      final json = {
        'success': true,
        'error_code': '0',
        'error_msg': '成功',
        'result': {
          'identification_code': 'wx202612020000111122223333',
          'expire_mills': 603000,
          'mobile_info': {
            'mobile_info_desc': '已绑定常用手机号：133****0000',
          },
        },
      };

      final parsed =
          PddDynamicCodeProvider.parseResponse(json, localNow: fixedNow);
      expect(parsed.token.codeValue, 'wx202612020000111122223333');
      expect(parsed.token.refreshIntervalSeconds, 603);
      expect(parsed.token.remainingSeconds(localNow: fixedNow), 603);
      expect(parsed.mobileInfoDesc, '已绑定常用手机号：133****0000');
    });

    test('keeps 600s cycle denominator when server returns shorter remaining expire_mills',
        () {
      final fixedNow = DateTime(2026, 12, 3, 8, 20, 0);
      final json = {
        'success': true,
        'error_code': '0',
        'result': {
          'identification_code': 'wx202612034430621192376156195',
          'expire_mills': 178000,
        },
      };
      final parsed =
          PddDynamicCodeProvider.parseResponse(json, localNow: fixedNow);
      expect(parsed.token.remainingSeconds(localNow: fixedNow), 178);
      expect(parsed.token.refreshIntervalSeconds, 600);
      expect(
        parsed.token.remainingProgress(localNow: fixedNow),
        closeTo(178 / 600, 0.01),
      );
    });

    test('throws PddCodeException on auth failure response', () {
      final json = {
        'success': false,
        'error_code': '40001',
        'error_msg': '登录已失效',
      };
      expect(
        () => PddDynamicCodeProvider.parseResponse(json),
        throwsA(
          isA<PddCodeException>().having((e) => e.isAuthExpired, 'expired', true),
        ),
      );
    });
  });

  group('TuxiDynamicCodeProvider & TuxiCredentials', () {
    test('parses unionId and x-small-unionid from Windows getSignCode cURL',
        () {
      const sampleCurl = '''
curl -X POST 'https://ztwjgateway.zto.com/gateway.do' ^
-H 'x-small-unionid: mock_small_union_123456' ^
-H 'X-Zop-Name: getSignCode' ^
-H 'User-Agent: Mozilla/5.0 MicroMessenger/7.0' ^
-d '{"data":{"unionId":"MOCK_UNION_ID_99887766","forceRefresh":false}}'
''';
      final creds = TuxiCredentials.parseFromRawInput(sampleCurl);
      expect(creds.isValid, isTrue);
      expect(creds.unionId, 'MOCK_UNION_ID_99887766');
      expect(creds.smallUnionId, 'mock_small_union_123456');
      expect(creds.maskedUnionId, 'MOCK****7766');
    });

    test('parses valid Tuxi getSignCode response JSON', () {
      final fixedNow = DateTime(2026, 12, 2, 23, 30, 0);
      final json = {
        'status': true,
        'statusCode': '200',
        'message': '成功',
        'result': {
          'expireSecond': 1197,
          'signCode': 'TXM4ECB1RE9',
        },
      };

      final token =
          TuxiDynamicCodeProvider.parseResponse(json, localNow: fixedNow);
      expect(token.codeValue, 'TXM4ECB1RE9');
      expect(token.refreshIntervalSeconds, 1197);
      expect(token.remainingSeconds(localNow: fixedNow), 1197);
    });

    test('parses HAR export, Raw HTTP request, and x-small-unionid fallback', () {
      const sampleHar = '''
      {
        "log": {
          "entries": [
            {
              "request": {
                "url": "https://example.com/unrelated",
                "headers": []
              }
            },
            {
              "request": {
                "url": "https://ztwjgateway.zto.com/gateway.do",
                "headers": [
                  {"name": "X-Zop-Name", "value": "getSignCode"},
                  {"name": "x-small-unionid", "value": "HAR_SMALL_UID_01"},
                  {"name": "User-Agent", "value": "MicroMessenger/8.0.50"}
                ],
                "postData": {
                  "text": "{\\"data\\":{\\"unionId\\":\\"HAR_UNION_ID_9988\\",\\"forceRefresh\\":false}}"
                }
              }
            }
          ]
        }
      }
      ''';
      final harCreds = TuxiCredentials.parseFromRawInput(sampleHar);
      expect(harCreds.isValid, isTrue);
      expect(harCreds.unionId, 'HAR_UNION_ID_9988');
      expect(harCreds.smallUnionId, 'HAR_SMALL_UID_01');
      expect(harCreds.detectedFormat, 'HAR 抓包文件');

      const rawHttp = '''
POST /gateway.do HTTP/1.1
Host: ztwjgateway.zto.com
x-small-unionid: RAW_SMALL_UID_7766
User-Agent: MicroMessenger/8.0

{"data":{"unionId":"RAW_UNION_ID_1122"}}
''';
      final httpCreds = TuxiCredentials.parseFromRawInput(rawHttp);
      expect(httpCreds.isValid, isTrue);
      expect(httpCreds.unionId, 'RAW_UNION_ID_1122');
      expect(httpCreds.smallUnionId, 'RAW_SMALL_UID_7766');
      expect(httpCreds.detectedFormat, 'Raw HTTP 报文');

      const headerOnly = 'x-small-unionid: FALLBACK_UID_5544';
      final fallbackCreds = TuxiCredentials.parseFromRawInput(headerOnly);
      expect(fallbackCreds.isValid, isTrue);
      expect(fallbackCreds.unionId, 'FALLBACK_UID_5544');

      // 拒绝将抓包过滤域名误判为纯 unionId
      final domainCreds =
          TuxiCredentials.parseFromRawInput(TuxiCredentials.captureFilterHost);
      expect(domainCreds.isValid, isFalse);

      // 压缩 JSON 保留 x-small-unionid 与 userAgent
      final compactJson = TuxiCredentials.parseFromRawInput(
        '{"unionId":"COMPACT_UID_8888","x-small-unionid":"COMPACT_SMALL_9999","userAgent":"UA_TEST"}',
      );
      expect(compactJson.isValid, isTrue);
      expect(compactJson.unionId, 'COMPACT_UID_8888');
      expect(compactJson.smallUnionId, 'COMPACT_SMALL_9999');
      expect(compactJson.userAgent, 'UA_TEST');
    });
  });

  group('IdentityCode Issue #9 Taobao station & collapsible pickup card', () {
    test('uses pure-H5 Taobao station URL, Taobao App DeepLink, and Tuxi IDs',
        () {
      expect(
        CainiaoCodeWebViewPage.identityCodeUrl,
        contains('bizEntry=TAOBAO_GUOGUO'),
      );
      expect(
        LaunchService.taobaoAppIdentityCodeUrl,
        contains('1100410/last-mile-fe/m-end-identity-code/home'),
      );
      expect(
        LaunchService.taobaoIdentityCodeScheme,
        startsWith('taobao://pages-fast.m.taobao.com/'),
      );
      expect(LaunchService.tuxiWeChatAppId, 'wx1da66276970981e8');
      expect(LaunchService.tuxiWeChatMiniLink, startsWith('#小程序://兔喜生活/'));
      expect(LaunchService.tuxiAlipayAppId, '2021002175698278');
      expect(
        IdentityCodeEntry.defaults()
            .firstWhere((e) => e.platform == CodePlatform.cainiao)
            .title,
        '淘宝驿站',
      );
    });

    testWidgets('PickupCodesCard collapses to a single row when collapsible=true',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: PickupCodesCard(
                collapsible: true,
                initiallyExpanded: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('待取快递'), findsOneWidget);
      expect(find.text('展开'), findsOneWidget);
      expect(find.byTooltip('扫描近 7 天短信'), findsNothing);

      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('扫描近 7 天短信'), findsOneWidget);
      expect(find.byTooltip('收起待取快递'), findsOneWidget);
    });
  });

  group('PddWebViewSession & PddLoginGuardState', () {
    test('classifies PDD login, identity code, and homepage URLs accurately', () {
      expect(
        PddWebViewSession.isLoginOrVerifyUrl(
          'https://m.pinduoduo.net/login.html?from=https%3A%2F%2Fm.pinduoduo.net%2Fmdkd%2FidentificationCode',
        ),
        isTrue,
      );
      expect(
        PddWebViewSession.isLoginOrVerifyUrl(
          'https://m.pinduoduo.net/psnl_verification.html?VerifyAuthToken=abc',
        ),
        isTrue,
      );
      expect(
        PddWebViewSession.isIdentityCodeUrl(
          'https://m.pinduoduo.net/mdkd/identificationCode',
        ),
        isTrue,
      );
      expect(
        PddWebViewSession.isPddHomeRedirectAfterLogin(
          'https://m.pinduoduo.net/index.html',
        ),
        isTrue,
      );
      expect(
        PddWebViewSession.isPddHomeRedirectAfterLogin(
          'https://m.pinduoduo.net/mdkd/identificationCode',
        ),
        isFalse,
      );
    });

    test('extractAuthCookies filters blank/invalid literals and falls back to localStorage', () {
      final cookies = PddWebViewSession.extractAuthCookies(
        'PDDAccessToken=; pdd_user_id=123456; pdd_user_uin=null; api_uid=ABC==; unrelated=1',
        localStorageAccessToken: 'TOKEN_FROM_LS',
        localStorageUin: 'UIN_FROM_LS',
      );
      expect(cookies['PDDAccessToken'], 'TOKEN_FROM_LS');
      expect(cookies['pdd_user_id'], '123456');
      expect(cookies['pdd_user_uin'], 'UIN_FROM_LS');
      expect(cookies['api_uid'], 'ABC==');
      expect(cookies.containsKey('unrelated'), isFalse);
    });

    test('recovers once from post-login bounce to login.html without infinite loops', () {
      final guard = PddLoginGuardState();
      final t0 = DateTime(2026, 12, 17, 13, 0, 0);

      // 1. 进入登录页
      expect(
        guard.evaluateNavigation(
          targetUrl: PddWebViewSession.loginUrl,
          hasSyncedToken: false,
          now: t0,
        ),
        PddNavigationAction.allow,
      );

      // 2. 登录成功跳回身份码页
      expect(
        guard.evaluateNavigation(
          targetUrl: PddWebViewSession.identityCodeUrl,
          hasSyncedToken: true,
          now: t0.add(const Duration(seconds: 2)),
        ),
        PddNavigationAction.allow,
      );

      // 3. 若 6 秒内发生首次误回跳登录页且 Token 有效，触发一次纠偏恢复
      expect(
        guard.evaluateNavigation(
          targetUrl: PddWebViewSession.loginUrl,
          hasSyncedToken: true,
          now: t0.add(const Duration(seconds: 4)),
        ),
        PddNavigationAction.recoverToIdentityCode,
      );

      // 4. 若仍再次跳回登录页（凭证确实失效），直接放行进入登录页，绝不死循环
      expect(
        guard.evaluateNavigation(
          targetUrl: PddWebViewSession.loginUrl,
          hasSyncedToken: true,
          now: t0.add(const Duration(seconds: 5)),
        ),
        PddNavigationAction.allow,
      );
    });

    test('redirects back to identityCode when login dumps user to PDD homepage', () {
      final guard = PddLoginGuardState();
      final t0 = DateTime(2026, 12, 17, 13, 5, 0);

      guard.markManualLoginStart();
      expect(
        guard.evaluateNavigation(
          targetUrl: 'https://m.pinduoduo.net/index.html',
          hasSyncedToken: true,
          now: t0,
        ),
        PddNavigationAction.redirectToIdentityCode,
      );
    });

    test('builds horizontal code-only CSS injection and cleanup script for PDD', () {
      final enableJs = PddWebViewSession.buildHorizontalCodeLayoutJs(
        horizontal: true,
        enlarged: true,
      );
      expect(enableJs, contains('sgu-pdd-horizontal-fix'));
      expect(enableJs, contains('.identification-code-content'));
      expect(enableJs, contains('transform:none !important'));
      expect(enableJs, contains('min-height:168px !important'));

      final disableJs = PddWebViewSession.buildHorizontalCodeLayoutJs(
        horizontal: false,
      );
      expect(disableJs, contains('sgu-pdd-horizontal-fix'));
      expect(disableJs, contains('el.remove()'));
    });
  });
}
