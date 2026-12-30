import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_api.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_repository.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_homework_session.dart';
import 'package:sgu_box/features/chaoxing/data/chaoxing_repository.dart';
import 'package:sgu_box/features/chaoxing/domain/chaoxing_homework_models.dart';
import 'package:sgu_box/features/chaoxing/presentation/chaoxing_webview_page.dart';

// 仅模拟 WebView 对 Dart 发出的事件，不访问真实网页或登录账号。
class _Navigation extends PlatformNavigationDelegate {
  _Navigation(super.params) : super.implementation();
  late PageEventCallback finish;
  late PageEventCallback start;
  @override
  Future<void> setOnPageFinished(PageEventCallback cb) async => finish = cb;
  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback cb) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback cb) async => start = cb;
  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback cb) async {}
  @override
  Future<void> setOnProgress(ProgressCallback cb) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback cb) async {}
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();
  Uri? loaded;
  Completer<void>? delay;
  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      loaded = params.uri;
  @override
  Future<void> setPlatformNavigationDelegate(
      PlatformNavigationDelegate handler) async {}
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setUserAgent(String? ua) async {}
  @override
  Future<void> runJavaScript(String js) async {
    if (js.contains('sgu-box-cx-polish')) await delay?.future;
  }

  @override
  Future<Object> runJavaScriptReturningResult(String js) async => '0';
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Web extends WebViewPlatform {
  late _Controller browser;
  late _Navigation navigation;
  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      browser = _Controller(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
          PlatformNavigationDelegateCreationParams params) =>
      navigation = _Navigation(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
          PlatformWebViewWidgetCreationParams params) =>
      _View(params);
}

class _Api extends Fake implements ChaoxingHomeworkApi {
  _Api(this.store);
  final ChaoxingCookieStore store;
  int calls = 0;
  @override
  Future<List<ChaoxingHomeworkItem>> fetchAllHomework() async {
    calls++;
    final id = store.snapshot['UID']!;
    return [ChaoxingHomeworkItem(key: id, name: '作业$id')];
  }
}

void main() {
  const home = 'https://i.chaoxing.com/base';
  late _Web web;
  late String cookie;
  late _Api api;
  late ProviderContainer container;
  late bool failed;
  setUp(() {
    final previous = WebViewPlatform.instance;
    WebViewPlatform.instance = web = _Web();
    if (previous != null) {
      addTearDown(() => WebViewPlatform.instance = previous);
    }
    SharedPreferences.setMockInitialValues({});
    cookie = 'UID=A';
    failed = false;
    final store = ChaoxingCookieStore(webViewCookieReader: (url) async {
      if (failed) throw StateError('webview unavailable');
      return cookie;
    });
    api = _Api(store);
    final repo = ChaoxingHomeworkRepository(
        session: ChaoxingHomeworkSession(cookieStore: store), api: api);
    container = ProviderContainer(overrides: [
      chaoxingHomeworkRepositoryProvider.overrideWithValue(repo)
    ]);
    addTearDown(container.dispose);
  });
  Future<void> launch(WidgetTester t) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
            theme: AppTheme.light(liquidGlass: false),
            home: const ChaoxingWebViewPage(
                initialUrl: 'https://example.org/'))));
    await t.pump();
    expect(web.browser.loaded.toString(), 'https://i.chaoxing.com/');
  }

  testWidgets('登录页携带作业回跳地址时不提前触发同步', (t) async {
    await launch(t);
    web.navigation.finish('https://passport2.chaoxing.com/login?return=$home');
    await t.pumpAndSettle();
    expect(api.calls, 0);
    expect(container.read(chaoxingDashboardProvider).isConnected, isFalse);
  });
  testWidgets('首页换号后刷新作业，退出清空同步条目', (t) async {
    await launch(t);
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 1);
    expect(
        container.read(chaoxingDashboardProvider).tasks.single.id, 'cx_hw_A');
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 1);
    cookie = 'UID=B';
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 2);
    expect(
        container.read(chaoxingDashboardProvider).tasks.single.id, 'cx_hw_B');
    cookie = '';
    web.navigation.finish('https://passport2.chaoxing.com/login');
    await t.pumpAndSettle();
    expect(container.read(chaoxingDashboardProvider).tasks, isEmpty);
    expect(container.read(chaoxingDashboardProvider).isConnected, isFalse);
  });
  testWidgets('未认证页面不能仅凭地址标记已登录', (t) async {
    cookie = '';
    await launch(t);
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 0);
    expect(container.read(chaoxingDashboardProvider).isConnected, isFalse);
  });
  testWidgets('暂时无法读取会话后下次成功页面加载能补做同步', (t) async {
    failed = true;
    await launch(t);
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 0);
    failed = false;
    web.navigation.finish(home);
    await t.pumpAndSettle();
    expect(api.calls, 1);
  });
  testWidgets('首页脚本完成前离开页面不能继续使用已卸载的 ref', (t) async {
    await launch(t);
    final delay = Completer<void>();
    web.browser.delay = delay;
    web.navigation.finish(home);
    await t.pump();
    await t.pumpWidget(const SizedBox.shrink());
    delay.complete();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(api.calls, 0);
  });

  testWidgets('首页脚本尚未返回就跳转到登录页，旧回调不能发起同步', (t) async {
    await launch(t);
    final delay = Completer<void>();
    web.browser.delay = delay;
    web.navigation.finish(home);
    await t.pump();
    web.navigation.start('https://passport2.chaoxing.com/login');
    delay.complete();
    await t.pump();
    expect(api.calls, 0);
    expect(container.read(chaoxingDashboardProvider).isConnected, isFalse);
  });
}
