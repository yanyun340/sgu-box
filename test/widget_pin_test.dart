import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/automation/data/class_automation_service.dart';
import 'package:sgu_box/features/toolbox/presentation/toolbox_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('sgu_box/class_automation');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('pinTodayTimetableWidget returns requested/unsupported per native reply',
      () async {
    String? mockResult = 'requested';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pinTodayTimetableWidget') {
        if (mockResult == 'throw') {
          throw PlatformException(code: 'ERR', message: 'boom');
        }
        return mockResult;
      }
      return true;
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ctrl = container.read(classAutomationProvider.notifier);

    expect(
      await ctrl.pinTodayTimetableWidget(isAndroidOverride: false),
      'unsupported',
    );
    expect(
      await ctrl.pinTodayTimetableWidget(isAndroidOverride: true),
      'requested',
    );

    mockResult = 'unsupported';
    expect(
      await ctrl.pinTodayTimetableWidget(isAndroidOverride: true),
      'unsupported',
    );

    mockResult = null;
    expect(
      await ctrl.pinTodayTimetableWidget(isAndroidOverride: true),
      'unsupported',
    );

    mockResult = 'throw';
    expect(
      await ctrl.pinTodayTimetableWidget(isAndroidOverride: true),
      'unsupported',
    );
  });

  testWidgets('ToolboxPage renders widget pin entry and opens guide fallback',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ToolboxPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今日课表桌面小组件'), findsOneWidget);
    expect(find.text('添加到桌面'), findsOneWidget);

    await tester.tap(find.text('今日课表桌面小组件'));
    await tester.pumpAndSettle();

    // 在非 Android 测试宿主下会降级展示手动添加指引弹窗
    expect(find.text('手动添加桌面小组件'), findsOneWidget);
    expect(find.textContaining('安卓小部件'), findsOneWidget);

    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();
    expect(find.text('手动添加桌面小组件'), findsNothing);
  });
}
