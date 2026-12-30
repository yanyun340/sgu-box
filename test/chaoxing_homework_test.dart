import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_parser.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_repository.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_session.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_repository.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_homework_models.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_models.dart';
import 'package:sgu_box/features/chaoxing/presentation/chaoxing_homework_detail_page.dart';
import 'package:sgu_box/features/chaoxing/presentation/chaoxing_homework_page.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _textResponse(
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChaoxingHomeworkParser.parseList', () {
    test('parses stu-work list, dedups enc_task, and detects gray closed icon',
        () {
      const html = '''
      <ul>
        <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=1001&amp;clazzId=2001&amp;taskrefId=9001">
          <p>数据结构第3章作业</p>
          <span>《数据结构》</span>
          <span>未提交</span>
          <span>剩余 5 小时 30 分钟</span>
        </li>
        <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=1001&amp;clazzId=2001&amp;taskrefId=9001&amp;enc_task=SIGNED_ENC_1">
          <p>数据结构第3章作业</p>
          <span>《数据结构》</span>
          <span>未提交</span>
          <span>剩余 5 小时 30 分钟</span>
        </li>
        <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=1002&amp;clazzId=2002&amp;taskrefId=9002&amp;enc_task=SIGNED_ENC_2">
          <p>高等数学小测</p>
          <span>《高等数学A1》</span>
          <span>已完成</span>
        </li>
        <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=1003&amp;clazzId=2003&amp;taskrefId=9003&amp;enc_task=SIGNED_ENC_3">
          <img src="/static/icon-gray.png" />
          <p>P104 实训任务</p>
          <span>《工程实训》</span>
          <span>未提交</span>
        </li>
      </ul>
      ''';

      final items = ChaoxingHomeworkParser.parseList(html);
      expect(items, hasLength(3));

      final hw1 = items[0];
      expect(hw1.workId, '9001');
      expect(hw1.encTask, 'SIGNED_ENC_1');
      expect(hw1.courseName, '数据结构');
      expect(hw1.isTodo, isTrue);
      expect(hw1.isDueToday, isTrue);
      expect(hw1.leftMinutes, 330);

      final hw2 = items[1];
      expect(hw2.isDone, isTrue);
      expect(hw2.isTodo, isFalse);

      final hw3 = items[2];
      expect(hw3.isClosed, isTrue);
      expect(hw3.isExpired, isTrue);
      expect(hw3.isTodo, isFalse);

      final summary = ChaoxingHomeworkSummary.fromItems(items);
      expect(summary.courseCount, 3);
      expect(summary.todoCount, 1);
      expect(summary.todayCount, 1);
      expect(summary.doneCount, 1);
      expect(summary.expiredCount, 1);
      expect(summary.nearestText(), '最近剩 5 小时');
    });

    test('parses leftMinutesOf across day/hour/minute and closed states', () {
      expect(ChaoxingHomeworkParser.leftMinutesOf('剩余 2 天 3 小时'), 2 * 1440 + 180);
      expect(ChaoxingHomeworkParser.leftMinutesOf('剩余 45 分钟'), 45);
      expect(ChaoxingHomeworkParser.leftMinutesOf('已截止'), 0);
      expect(
        ChaoxingHomeworkParser.leftMinutesOf(''),
        ChaoxingHomeworkItem.maxLeftMinutes,
      );
    });

    test('buildMobileWebUrl prefers mobile href or constructs phone doHomeWork',
        () {
      const fromMobileList = ChaoxingHomeworkItem(
        courseId: '101',
        classId: '202',
        workId: '303',
        encTask: 'ENC1',
        href:
            'https://mooc1-api.chaoxing.com/work/phone/doHomeWork?courseId=101&workId=303',
      );
      final url1 = fromMobileList.buildMobileWebUrl(cpiFallback: '88888');
      expect(url1, contains('/work/phone/doHomeWork'));
      expect(url1, contains('cpi=88888'));

      const fromPcList = ChaoxingHomeworkItem(
        courseId: '101',
        classId: '202',
        cpi: '99999',
        workId: '303',
        answerId: '404',
        encTask: 'ENC2',
        href: 'https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?workId=303',
      );
      final url2 = fromPcList.buildMobileWebUrl();
      expect(url2, startsWith('https://mooc1-api.chaoxing.com/mooc-ans/work/phone/doHomeWork'));
      expect(url2, contains('cpi=99999'));
      expect(url2, contains('workAnswerId=404'));
      expect(url2, contains('enc=ENC2'));
    });
  });

  group('ChaoxingHomeworkParser.parseDetail', () {
    test(
        'parses read-only detail with mark_title, grouped stems, images, scores, and attachments',
        () {
      const html = '''
      <html>
        <head><title>作业详情-学习通</title></head>
        <body>
          <h2 class="mark_title">操作系统实验一</h2>
          <div>《操作系统》 满分：100 截止时间：2026-12-20 23:59</div>
          <div class="mark_score"><i>92</i>分</div>
          <p class="attach"><a href="/download/lab1.pdf" type="pdf">实验指导书.pdf</a></p>
          <iframe class="attach-iframe" filename="补充数据.zip" filetype="zip" filesize="2.1MB"></iframe>
          <div class="reading_answer readingItem101">
            <div class="reader_answer_tit">阅读以下进程调度材料并回答第 1 题</div>
            <div id="question501">
              <input type="hidden" name="answertype501" value="0" />
              <div class="mark_name">1. 哪种调度算法可能产生饥饿？<img src="//p.ananas.chaoxing.com/stem1.png" /></div>
              <input type="radio" id="optA" value="A" /><label for="optA">A. 时间片轮转</label>
              <input type="radio" id="optB" value="B" checked /><label for="optB">B. 短作业优先</label>
              <div class="totalScore fr"><i>10</i>分</div>
            </div>
          </div>
          <div id="question502">
            <input type="hidden" name="answertype502" value="4" />
            <div class="mark_name">2. 简述死锁的四个必要条件。</div>
            <dd class="textwrap stuAnswerContent">
              我的答案：互斥、占有并等待、不可剥夺、循环等待
              <img src="https://p.ananas.chaoxing.com/ans2.jpg" />
            </dd>
            <div class="totalScore fr"><i>20</i>分</div>
          </div>
        </body>
      </html>
      ''';

      final detail = ChaoxingHomeworkParser.parseDetail(
        html,
        pageUrl:
            'https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=10&classId=20&cpi=30&workId=40',
      );

      expect(detail.readOnly, isTrue);
      expect(detail.title, '操作系统实验一');
      expect(detail.courseName, '操作系统');
      expect(detail.fullScore, 100);
      expect(detail.myTotalScore, 92);
      expect(detail.deadlineText, contains('2026-12-20'));
      expect(detail.attachments, hasLength(2));
      expect(
        detail.attachments.first.href,
        'https://mooc1.chaoxing.com/download/lab1.pdf',
      );
      expect(detail.attachments[1].name, '补充数据.zip');

      expect(detail.questions, hasLength(2));
      final q1 = detail.questions[0];
      expect(q1.kind, ChaoxingQuestionKind.single);
      expect(q1.groupId, 'readingItem101');
      expect(q1.groupStem, contains('进程调度材料'));
      expect(q1.stemImages, ['https://p.ananas.chaoxing.com/stem1.png']);
      expect(q1.options, hasLength(2));
      expect(q1.existingAnswer, 'B');
      expect(q1.score, 10);

      final q2 = detail.questions[1];
      expect(q2.kind, ChaoxingQuestionKind.essay);
      expect(q2.existingAnswer, contains('互斥'));
      expect(q2.myAnswerImages, ['https://p.ananas.chaoxing.com/ans2.jpg']);
      expect(q2.score, 20);
    });

    test('detects face verification requirement', () {
      const html = '<html><body>请使用手机 APP 采集人脸 knowledge/startface</body></html>';
      final detail = ChaoxingHomeworkParser.parseDetail(html);
      expect(detail.faceRequired, isTrue);
    });
  });

  group('ChaoxingCookieStore', () {
    test('merges WebView cookies and applies Set-Cookie updates/deletions',
        () async {
      final store = ChaoxingCookieStore(
        webViewCookieReader: (url) async {
          if (url.contains('i.chaoxing.com')) return 'UID=12345; vc3=abc';
          if (url.contains('mooc1.chaoxing.com')) return 'uf=xyz; foo=deleted';
          return null;
        },
      );
      final hasAuth = await store.syncFromWebView();
      expect(hasAuth, isTrue);
      expect(store.snapshot['UID'], '12345');
      expect(store.snapshot['uf'], 'xyz');
      expect(store.snapshot.containsKey('foo'), isFalse);

      store.absorbSetCookies([
        'vc3=renewed_token; Path=/; HttpOnly',
        'uf=; Max-Age=0; Path=/',
      ]);
      expect(store.snapshot['vc3'], 'renewed_token');
      expect(store.snapshot.containsKey('uf'), isFalse);
    });
  });

  group('ChaoxingHomeworkRepository', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('fetches stu-work, caches snapshot, and preserves cache on failure',
        () async {
      var failNext = false;
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) {
          if (failNext) {
            return _textResponse('403 Forbidden', statusCode: 403);
          }
          if (options.uri.path.contains('stu-work')) {
            return _textResponse('''
              <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=101&amp;clazzId=202&amp;taskrefId=303&amp;enc_task=ENC1">
                <p>编译原理作业1</p>
                <span>《编译原理》</span>
                <span>未提交</span>
                <span>剩余 1 天 2 小时</span>
              </li>
            ''');
          }
          return _textResponse('', statusCode: 404);
        });

      final store = ChaoxingCookieStore(
        webViewCookieReader: (_) async => 'UID=999; vc3=tok',
      );
      final repo = ChaoxingHomeworkRepository(
        session: ChaoxingHomeworkSession(cookieStore: store, dio: dio),
        delayFn: (_) async {},
      );

      final first = await repo.refresh(force: true);
      expect(first.error, ChaoxingHomeworkError.none);
      expect(first.items, hasLength(1));
      expect(first.items.first.name, '编译原理作业1');
      expect(first.fromCache, isFalse);

      // 非强制刷新直接命中 6h 本地缓存
      failNext = true;
      final cached = await repo.refresh(force: false);
      expect(cached.fromCache, isTrue);
      expect(cached.items, hasLength(1));

      // 强制刷新遇 403 时保留旧缓存并附带错误，不白屏
      final fallback = await repo.refresh(force: true);
      expect(fallback.fromCache, isTrue);
      expect(fallback.items, hasLength(1));
      expect(fallback.error, ChaoxingHomeworkError.forbidden);
    });

    test('loadDetail supplements missing cpi from course list and recovers encTask',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) {
          final url = options.uri.toString();
          if (url.contains('backclazzdata')) {
            return _textResponse(
              jsonEncode({
                'result': 1,
                'channelList': [
                  {
                    'content': {
                      'state': 0,
                      'id': '202',
                      'cpi': '88888',
                      'course': {
                        'data': [
                          {'id': '101', 'name': '计算机网络', 'teacherfactor': '张老师'},
                        ],
                      },
                    },
                  },
                ],
              }),
            );
          }
          if (url.contains('stucoursemiddle')) {
            return _textResponse(
              '<html><body>${' ' * 900}'
              '<input name="cpi" value="88888" />'
              '<input name="workEnc" value="WENC_12345678" />'
              '<input name="enc" value="STUENC_1" />'
              '<input name="t" value="1700000000" />'
              '</body></html>',
            );
          }
          if (url.contains('/mooc2/work/list')) {
            return _textResponse('''
              <li class="goTask" data="https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=101&amp;clazzId=202&amp;cpi=88888&amp;taskrefId=303&amp;enc_task=FRESH_ENC">
                <p>计网第一次作业</p>
                <span>《计算机网络》</span>
                <span>未提交</span>
              </li>
            ''');
          }
          if (url.contains('/mooc2/work/task')) {
            if (!url.contains('FRESH_ENC')) {
              return _textResponse('【9010】操作异常，请输入图片中的验证码');
            }
            return _textResponse('''
              <html>
                <head><title>作业详情-学习通</title></head>
                <body>
                  <h2 class="mark_title">计网第一次作业</h2>
                  <div id="question701">
                    <input type="hidden" name="answertype701" value="3" />
                    <div class="mark_name">1. TCP 是面向连接的协议。</div>
                  </div>
                </body>
              </html>
            ''');
          }
          return _textResponse('', statusCode: 404);
        });

      final store = ChaoxingCookieStore(
        webViewCookieReader: (_) async => 'UID=999; vc3=tok',
      );
      final repo = ChaoxingHomeworkRepository(
        session: ChaoxingHomeworkSession(cookieStore: store, dio: dio),
        delayFn: (_) async {},
      );

      final detail = await repo.loadDetail(
        const ChaoxingHomeworkItem(
          key: '303',
          name: '计网第一次作业',
          courseName: '计算机网络',
          courseId: '101',
          classId: '202',
          workId: '303',
          encTask: 'STALE_ENC',
        ),
      );
      expect(detail.title, '计网第一次作业');
      expect(detail.questions, hasLength(1));
      expect(detail.questions.first.kind, ChaoxingQuestionKind.judge);
    });
  });

  group('ChaoxingDashboardNotifier.syncFromNativeHomework', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('preserves manual tasks while syncing native homework states',
        () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(chaoxingDashboardProvider.notifier);
      final fixedNow = DateTime(2026, 12, 17, 16, 0);

      await notifier.addTask(
        ChaoxingTask(
          id: 'manual_1',
          title: '手动备忘实验报告',
          courseName: '软件工程',
          deadline: fixedNow.add(const Duration(days: 2)),
        ),
      );

      await notifier.syncFromNativeHomework(
        const [
          ChaoxingHomeworkItem(
            key: '501',
            name: '原生同步待交作业',
            courseName: '机器学习',
            leftText: '剩余 10 小时',
            leftMinutes: 600,
          ),
          ChaoxingHomeworkItem(
            key: '502',
            name: '已完成作业',
            courseName: '机器学习',
            isDone: true,
          ),
          ChaoxingHomeworkItem(
            key: '503',
            name: '历史无倒计时实训',
            courseName: '实训',
            isClosed: true,
            leftMinutes: 0,
          ),
        ],
        now: fixedNow,
      );

      final state = container.read(chaoxingDashboardProvider);
      expect(state.pendingTasks.map((t) => t.id), containsAll(['manual_1', 'cx_hw_501']));
      expect(state.completedTasks.map((t) => t.id), contains('cx_hw_502'));
      expect(state.tasks.any((t) => t.id == 'cx_hw_503'), isFalse);

      // 1. 用户本地手动标完后，再次拉取（云端仍未交）绝不覆盖个人完成状态
      await notifier.toggleTaskCompleted('manual_1');
      await notifier.setTaskManualCompleted('cx_hw_501', true);
      // 2. 用户把云端已交的作业手动改回未完成，再次拉取也不应被云端已交覆盖
      await notifier.setTaskManualCompleted('cx_hw_502', false);

      await notifier.syncFromNativeHomework(
        const [
          ChaoxingHomeworkItem(
            key: '501',
            name: '原生同步待交作业',
            courseName: '机器学习',
            leftText: '剩余 8 小时',
            leftMinutes: 480,
            isDone: false,
          ),
          ChaoxingHomeworkItem(
            key: '502',
            name: '已完成作业',
            courseName: '机器学习',
            isDone: true,
          ),
        ],
        now: fixedNow,
      );

      final afterResync = container.read(chaoxingDashboardProvider);
      expect(afterResync.completedTasks.map((t) => t.id), containsAll(['manual_1', 'cx_hw_501']));
      expect(afterResync.pendingTasks.map((t) => t.id), contains('cx_hw_502'));
      expect(afterResync.hasManualOverride('cx_hw_501'), isTrue);
      expect(afterResync.hasManualOverride('cx_hw_502'), isTrue);

      // 3. 用户回退手动覆盖后，立即恢复跟随学习通云端状态
      await notifier.revertManualStatusOverride('cx_hw_501', cloudCompleted: false);
      await notifier.revertManualStatusOverride('cx_hw_502', cloudCompleted: true);
      final afterRevert = container.read(chaoxingDashboardProvider);
      expect(afterRevert.hasManualOverride('cx_hw_501'), isFalse);
      expect(afterRevert.hasManualOverride('cx_hw_502'), isFalse);
      expect(afterRevert.pendingTasks.map((t) => t.id), contains('cx_hw_501'));
      expect(afterRevert.completedTasks.map((t) => t.id), contains('cx_hw_502'));
    });

    test(
      'auto-cleans legacy WebView cx_sync duplicates on load, sync, and import',
      () async {
        final fixedNow = DateTime(2026, 12, 17, 18, 0);
        final legacyTasks = [
          ChaoxingTask(
            id: 'cx_hw_1001_9001',
            title: '实验六、函数的应用',
            courseName: 'C语言程序设计',
            deadline: fixedNow.add(const Duration(days: 19)),
            isCompleted: false,
          ),
          ChaoxingTask(
            id: 'cx_sync_1700000000_0',
            title: '实验六、函数的应用',
            courseName: '开始时间: 12-11 14:53',
            deadline: fixedNow.add(const Duration(days: 19)),
            isCompleted: true,
          ),
          ChaoxingTask(
            id: 'cx_1700000099',
            title: '自建复习计划',
            courseName: '高等数学',
            deadline: fixedNow.add(const Duration(days: 5)),
            isCompleted: false,
          ),
        ];

        SharedPreferences.setMockInitialValues({
          'sgu_box_chaoxing_tasks_v1': ChaoxingTask.encodeList(legacyTasks),
          'sgu_box_chaoxing_connected_v1': true,
        });

        final container = ProviderContainer();
        addTearDown(container.dispose);

        container.read(chaoxingDashboardProvider);
        // 等待异步 _load 完成
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final loaded = container.read(chaoxingDashboardProvider);
        expect(loaded.tasks.any((t) => t.id.startsWith('cx_sync_')), isFalse);
        expect(
          loaded.tasks.where((t) => t.title == '实验六、函数的应用'),
          hasLength(1),
        );
        expect(loaded.tasks.any((t) => t.id == 'cx_1700000099'), isTrue);
        expect(loaded.manualStatusOverrides, isEmpty);

        // 即使再次从 WebView DOM 导入同名旧条目，也不应产生重复
        final notifier = container.read(chaoxingDashboardProvider.notifier);
        final importRes = await notifier.importFromWebViewJson(
          jsonEncode({
            'tasks': [
              {
                'id': 'cx_sync_1700000001_0',
                'title': '实验六、函数的应用',
                'courseName': '开始时间: 12-11 14:53',
                'deadline': fixedNow.add(const Duration(days: 19)).toIso8601String(),
              },
            ],
          }),
        );
        expect(importRes.addedTasks, 0);
        expect(
          container
              .read(chaoxingDashboardProvider)
              .tasks
              .where((t) => t.title == '实验六、函数的应用'),
          hasLength(1),
        );
      },
    );
  });

  group('ChaoxingHomeworkDetailPage scrolling', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets(
      'scrolls smoothly back to top when a long question card fills the viewport',
      (tester) async {
        final longLines = List<String>.generate(
          60,
          (i) => '(${i + 1}) 实验要求与函数设计说明：请完成第 ${i + 1} 项模块化分析与代码实现。',
        ).join('\n');

        final dio = Dio()
          ..httpClientAdapter = _MockAdapter((options) {
            return _textResponse('''
              <html>
                <head><title>作业详情-学习通</title></head>
                <body>
                  <h2 class="mark_title">实验六、函数的应用</h2>
                  <div id="question801">
                    <input type="hidden" name="answertype801" value="4" />
                    <div class="mark_name">$longLines</div>
                  </div>
                </body>
              </html>
            ''');
          });

        final repo = ChaoxingHomeworkRepository(
          session: ChaoxingHomeworkSession(
            cookieStore: ChaoxingCookieStore(
              webViewCookieReader: (_) async => 'UID=999; vc3=tok',
            ),
            dio: dio,
          ),
          delayFn: (_) async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chaoxingHomeworkRepositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(
              home: ChaoxingHomeworkDetailPage(
                item: ChaoxingHomeworkItem(
                  key: '801',
                  name: '实验六、函数的应用',
                  courseName: 'C程序设计',
                  courseId: '101',
                  classId: '202',
                  cpi: '303',
                  workId: '801',
                  encTask: 'ENC_OK',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final listFinder = find.byType(ListView);
        expect(listFinder, findsOneWidget);
        expect(find.text('实验六、函数的应用'), findsOneWidget);

        // 向下滚动，使长题干白色卡片完全占满整个视口
        await tester.drag(listFinder, const Offset(0, -600));
        await tester.pumpAndSettle();
        await tester.drag(listFinder, const Offset(0, -600));
        await tester.pumpAndSettle();

        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: listFinder, matching: find.byType(Scrollable)),
        );
        expect(scrollable.position.pixels, greaterThan(500));

        // 直接在占满屏幕的长题干区域向上滑回顶部（模拟手指下滑手势）
        await tester.dragFrom(
          tester.getCenter(listFinder),
          const Offset(0, 700),
        );
        await tester.pumpAndSettle();
        await tester.dragFrom(
          tester.getCenter(listFinder),
          const Offset(0, 700),
        );
        await tester.pumpAndSettle();

        expect(scrollable.position.pixels, equals(0.0));
        expect(find.text('实验六、函数的应用'), findsOneWidget);
      },
    );
  });

  group('ChaoxingHomeworkPage course grouping (#8)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('groupHomeworkByCourse groups by course, falls back cleanly, and sorts by urgency', () {
      const items = [
        ChaoxingHomeworkItem(
          key: '1',
          name: '高数第4章',
          courseName: '高等数学',
          leftText: '剩余 3 天',
          leftMinutes: 4320,
        ),
        ChaoxingHomeworkItem(
          key: '2',
          name: 'C语言实验六',
          courseName: 'C语言程序设计',
          leftText: '剩余 5 小时',
          leftMinutes: 300,
        ),
        ChaoxingHomeworkItem(
          key: '3',
          name: 'C语言第10章',
          courseName: 'C语言程序设计',
          leftText: '剩余 10 天',
          leftMinutes: 14400,
        ),
        ChaoxingHomeworkItem(
          key: '4',
          name: '未归属任务',
          courseName: '',
          leftText: '剩余 2 天',
          leftMinutes: 2880,
        ),
      ];

      final urgentGroups = groupHomeworkByCourse(items, sortByUrgency: true);
      expect(urgentGroups.map((g) => g.courseName).toList(), [
        'C语言程序设计',
        '未分类课程',
        '高等数学',
      ]);
      expect(urgentGroups[0].items.map((e) => e.name).toList(), [
        'C语言实验六',
        'C语言第10章',
      ]);
      expect(urgentGroups[0].hasUrgentDue, isTrue);
      expect(urgentGroups[0].nearestLeftText, '剩余 5 小时');

      final countGroups = groupHomeworkByCourse(items, sortByUrgency: false);
      expect(countGroups.first.courseName, 'C语言程序设计');
      expect(countGroups.first.items, hasLength(2));
    });

    testWidgets(
      'starts collapsed by course, expands course folder on tap, and supports flat mode toggle',
      (tester) async {
        final snapshot = ChaoxingHomeworkSnapshot(
          items: const [
            ChaoxingHomeworkItem(
              key: 'a1',
              name: '数据结构实验三',
              courseName: '数据结构',
              leftText: '剩余 6 小时',
              leftMinutes: 360,
            ),
            ChaoxingHomeworkItem(
              key: 'a2',
              name: '数据结构第5章',
              courseName: '数据结构',
              leftText: '剩余 4 天',
              leftMinutes: 5760,
            ),
            ChaoxingHomeworkItem(
              key: 'b1',
              name: '英语阅读作业',
              courseName: '大学英语',
              leftText: '剩余 2 天',
              leftMinutes: 2880,
            ),
          ],
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
          fromCache: true,
        );
        SharedPreferences.setMockInitialValues({});
        final repo = ChaoxingHomeworkRepository(session: ChaoxingHomeworkSession(
          cookieStore: ChaoxingCookieStore(webViewCookieReader: (_) async => 'UID=999'),
        ));
        await repo.syncAccount();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('sgu_box_chaoxing_hw_snapshot_v1', snapshot.encodeJson());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [chaoxingHomeworkRepositoryProvider.overrideWithValue(repo)],
            child: const MaterialApp(home: ChaoxingHomeworkPage()),
          ),
        );
        await tester.pumpAndSettle();

        // 默认按课程收纳：课程卡片可见，未点开前具体作业处于收起隐藏状态
        expect(find.text('数据结构'), findsOneWidget);
        expect(find.text('大学英语'), findsOneWidget);
        expect(find.text('数据结构实验三'), findsNothing);
        expect(find.text('英语阅读作业'), findsNothing);

        // 点开「数据结构」分类，显示该课程下的 2 项作业，另一门课程仍保持收纳
        await tester.tap(find.text('数据结构'));
        await tester.pumpAndSettle();
        expect(find.text('数据结构实验三'), findsOneWidget);
        expect(find.text('数据结构第5章'), findsOneWidget);
        expect(find.text('英语阅读作业'), findsNothing);

        // 再次点击「数据结构」重新收纳
        await tester.tap(find.text('数据结构'));
        await tester.pumpAndSettle();
        expect(find.text('数据结构实验三'), findsNothing);

        // 点击「全部展开」展开全部课程
        await tester.tap(find.text('全部展开'));
        await tester.pumpAndSettle();
        expect(find.text('数据结构实验三'), findsOneWidget);
        expect(find.text('英语阅读作业'), findsOneWidget);
        expect(find.text('全部收起'), findsOneWidget);

        // 切换「平铺」模式直接展示全部作业卡片
        await tester.tap(find.text('平铺'));
        await tester.pumpAndSettle();
        expect(find.text('数据结构实验三'), findsOneWidget);
        expect(find.text('英语阅读作业'), findsOneWidget);
      },
    );
  });
}
