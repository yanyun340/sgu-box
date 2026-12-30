import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_api.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_session.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_repository.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_homework_models.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_repository.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_models.dart';

class _FixtureApi extends Fake implements ChaoxingHomeworkApi {
  final detailStarted = Completer<void>();
  final detail = Completer<ChaoxingHomeworkDetail>();
  bool expired = false;

  @override
  Future<List<ChaoxingHomeworkItem>> fetchAllHomework() async {
    if (expired) {
      throw const ChaoxingHomeworkException('登录失效',
          kind: ChaoxingHomeworkError.needLogin);
    }
    return const [ChaoxingHomeworkItem(key: 'B', name: 'B作业')];
  }

  @override
  Future<ChaoxingHomeworkDetail> fetchHomeworkDetail(
      ChaoxingHomeworkItem item, {String cpiFallback = ''}) {
    detailStarted.complete();
    return detail.future;
  }
}

class _ChangingApi extends Fake implements ChaoxingHomeworkApi {
  final first = Completer<List<ChaoxingHomeworkItem>>();
  final entered = Completer<void>();
  @override
  Future<List<ChaoxingHomeworkItem>> fetchAllHomework() async {
    if (!entered.isCompleted) {
      entered.complete();
      return first.future;
    }
    return const [ChaoxingHomeworkItem(key: 'B', name: '新作业')];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final signedIn in [true, false]) {
    test(signedIn ? '换号不得返回 A 的作业' : '明确退出后强刷不得继续返回 A 的作业', () async {
      final old = ChaoxingHomeworkSnapshot(
        items: const [ChaoxingHomeworkItem(key: 'A', name: 'A作业')],
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'sgu_box_chaoxing_hw_snapshot_v1',
        old.encodeJson(),
      );
      final store = ChaoxingCookieStore(
        webViewCookieReader: (_) async => signedIn ? 'UID=B' : '',
      );
      final repo = ChaoxingHomeworkRepository(
        session: ChaoxingHomeworkSession(cookieStore: store),
        api: _FixtureApi(),
      );
      final snap = await repo.refresh(force: !signedIn);
      expect(snap.items.map((e) => e.name), isNot(contains('A作业')));
    });
  }
  test('WebView 读取异常保留磁盘数据，重新确认同一账号后才可读取', () async {
    var failed = false;
    ChaoxingHomeworkRepository create() => ChaoxingHomeworkRepository(
      session: ChaoxingHomeworkSession(
        cookieStore: ChaoxingCookieStore(webViewCookieReader: (url) async {
          if (failed && url.contains('i.chaoxing.com')) throw StateError('读取异常');
          return url.contains('i.chaoxing.com') ? 'UID=B' : null;
        }),
      ),
      api: _FixtureApi(),
    );
    await create().refresh(force: true);
    failed = true;
    final cold = create();
    expect(await cold.loadCachedSnapshot(), isNull);
    expect((await cold.refresh()).error, ChaoxingHomeworkError.offline);
    failed = false;
    expect((await cold.loadCachedSnapshot())!.items.single.key, 'B');
  });

  test('账号切换后忽略旧请求的会话更新', () async {
    var cookie = 'UID=A';
    final store = ChaoxingCookieStore(webViewCookieReader: (_) async => cookie);
    await store.syncFromWebView();
    final started = Completer<void>();
    final finish = Completer<void>();
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) async {
      started.complete();
      await finish.future;
      handler.resolve(Response<String>(
        requestOptions: request,
        statusCode: 200,
        headers: Headers.fromMap({'set-cookie': ['UID=A; Path=/']}),
        data: 'A',
      ));
    }));
    final session = ChaoxingHomeworkSession(cookieStore: store, dio: dio);
    final request = session.getText('https://i.chaoxing.com/');
    await started.future;
    cookie = 'UID=B';
    await store.syncFromWebView();
    finish.complete();
    await expectLater(request, throwsA(isA<ChaoxingHomeworkException>()));
    expect(store.snapshot['UID'], 'B');
  });

  test('详情请求在换号或服务端判定登录失效后迟到均不得展示', () async {
    for (final switchUser in [true, false]) {
      var cookie = 'UID=B';
      final api = _FixtureApi();
      final repo = ChaoxingHomeworkRepository(
        api: api,
        session: ChaoxingHomeworkSession(
          cookieStore: ChaoxingCookieStore(webViewCookieReader: (_) async => cookie),
        ),
      );
      final before = await repo.refresh(force: true);
      final pending = repo.loadDetail(before.items.single);
      await api.detailStarted.future;
      if (switchUser) {
        cookie = 'UID=C';
        await repo.syncAccount();
      } else {
        api.expired = true;
        final result = await repo.refresh(force: true);
        expect(result.items, isEmpty);
        expect(result.error, ChaoxingHomeworkError.needLogin);
      }
      api.detail.complete(const ChaoxingHomeworkDetail(title: '旧答案'));
      await expectLater(pending, throwsA(isA<ChaoxingHomeworkException>()));
      expect(await repo.loadCachedSnapshot(), isNull);
    }
  });

  test('账号变更清空看板并丢弃迟到的旧快照，退出仍保留手动任务', () async {
    var cookie = 'UID=A';
    final api = _ChangingApi();
    final repo = ChaoxingHomeworkRepository(
        api: api,
        session: ChaoxingHomeworkSession(
          cookieStore:
              ChaoxingCookieStore(webViewCookieReader: (_) async => cookie),
        ));
    final container = ProviderContainer(overrides: [
      chaoxingHomeworkRepositoryProvider.overrideWithValue(repo)
    ]);
    addTearDown(container.dispose);
    final board = container.read(chaoxingDashboardProvider.notifier);
    await board.addTask(ChaoxingTask(
        id: 'manual',
        title: '自定义',
        courseName: '自定义',
        deadline: DateTime(2027)));
    final notifier = container.read(chaoxingHomeworkProvider.notifier);
    final stale = notifier.refresh(force: true);
    await api.entered.future;
    cookie = 'UID=B';
    await notifier.refresh();
    api.first.complete(const [ChaoxingHomeworkItem(key: 'A', name: '旧作业')]);
    await stale;
    expect((await repo.loadCachedSnapshot())!.items.single.key, 'B');
    expect(container.read(chaoxingHomeworkProvider).snapshot.items.single.key,
        'B');
    expect(container.read(chaoxingDashboardProvider).tasks.map((t) => t.id),
        ['manual', 'cx_hw_B']);
    cookie = '';
    await notifier.refresh();
    expect(container.read(chaoxingDashboardProvider).tasks.single.id, 'manual');
    expect(await repo.loadCachedSnapshot(), isNull);
  });
}
