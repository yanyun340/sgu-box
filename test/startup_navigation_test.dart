import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/router/app_router.dart';
import 'package:sgu_box/core/services/changelog_service.dart';
import 'package:sgu_box/features/laundry/data/laundry_repository.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_controller.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_page.dart';
import 'package:sgu_box/features/laundry/domain/laundry_machine.dart';
import 'package:sgu_box/features/water/presentation/water_page.dart';
import 'package:sgu_box/features/home/presentation/home_page.dart';
import 'package:sgu_box/main.dart';

void main() {
  testWidgets('无网络冷启动、桌面快捷方式与通知往返', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        {'sgu_box_last_seen_changelog_version_v1': '2.2.0'});
    ChangelogService.currentVersionOverride = () async => '2.2.0';
    addTearDown(() => ChangelogService.currentVersionOverride = null);
    final messenger = tester.binding.defaultBinaryMessenger;
    const nav = MethodChannel('sgu_box/navigation');
    const quick = MethodChannel('plugins.flutter.io/quick_actions');
    final shortcuts = <String>[];
    messenger.setMockMethodCallHandler(nav, (call) async {
      expect(call.method, 'consumeInitialRoute');
      return '/laundry?highlightSn=123&kind=dryer';
    });
    messenger.setMockMethodCallHandler(quick, (call) async {
      if (call.method == 'setShortcutItems') {
        for (final item in call.arguments as List) {
          shortcuts.add(item['type'] as String);
        }
      }
      return null;
    });
    addTearDown(() {
      for (final channel in [nav, quick]) {
        messenger.setMockMethodCallHandler(channel, null);
        channel.setMethodCallHandler(null);
      }
    });
    // 首页有持续动画，等待两帧完成页面切换，不等待所有动画停下。
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    }

    // 强制离线，避免测试访问更新服务或校园接口。
    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(ProviderScope(overrides: [
        laundryProvider.overrideWith(
            (ref) => LaundryController(LaundryRepository(), autoInit: false)),
      ], child: const SguBoxApp()));
      await settle();
      expect(shortcuts,
          containsAll(['shower_scan', 'laundry_scan', 'identity_code']));
      expect(appRouter.state.uri.path, '/laundry');
      final first = tester.widget<LaundryPage>(find.byType(LaundryPage));
      expect(first.highlightKind, LaundryMachineKind.dryer);
      expect(first.highlightMachineSn, 123);
      appRouter.pop();
      await settle();
      expect(find.byType(HomePage), findsOneWidget);
      await messenger.handlePlatformMessage(
          quick.name,
          const StandardMethodCodec()
              .encodeMethodCall(const MethodCall('launch', 'shower_scan')),
          null);
      await settle();
      expect(find.byType(WaterPage), findsOneWidget);
      await messenger.handlePlatformMessage(
          nav.name,
          const StandardMethodCodec().encodeMethodCall(const MethodCall(
              'navigate', '/laundry?highlightSn=321&kind=washer')),
          null);
      await settle();
      final second = tester.widget<LaundryPage>(find.byType(LaundryPage));
      expect(second.highlightKind, LaundryMachineKind.washer);
      expect(second.highlightMachineSn, 321);
      appRouter.pop();
      await settle();
      expect(find.byType(WaterPage), findsOneWidget);
      appRouter.pop();
      await settle();
      expect(find.byType(HomePage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }, createHttpClient: (_) => throw const SocketException('offline fixture'));
  });
}
