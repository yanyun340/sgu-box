import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/router/app_router.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/telegram_floating_nav_bar.dart';
import 'package:sgu_box/features/automation/data/class_automation_service.dart';
import 'package:sgu_box/features/automation/presentation/class_assistant.dart';
import 'package:sgu_box/features/timetable/data/timetable_repository.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';

void main() {
  final monday = DateTime(2026, 9, 7);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('新安装的示例课程不调度，编辑后的真实课程可调度', () async {
    final courses = await TimetableRepository().loadCourses();
    expect(courses, isNotEmpty);
    final events = ClassAutomationController.expandUpcomingClassEvents(
      courses: [...courses, courses.first.copyWith(name: '真实课程')],
      semesterStart: monday,
      now: monday,
    );
    expect(events.single.title, '真实课程');
  });

  test('全学期计划不含开学前、学期结束后的课程，跨七天继续排程', () {
    const course = Course(
      id: 'real',
      name: '实验',
      teacher: '',
      location: '',
      weekday: 1,
      startSection: 1,
      endSection: 2,
      startWeek: 1,
      endWeek: 25,
      parity: WeekParity.odd,
    );
    final events = ClassAutomationController.expandUpcomingClassEvents(
      courses: const [course],
      semesterStart: monday,
      now: DateTime(2026, 8, 31),
      days: 28 * 7,
    );
    expect(events, hasLength(13));
    expect(
        events.first.startMs, DateTime(2026, 9, 7, 8).millisecondsSinceEpoch);
    expect(
        events.last.endMs, DateTime(2027, 2, 22, 9, 40).millisecondsSinceEpoch);
  });

  test('通知与勿扰只检查各自需要的授权', () {
    const state = ClassAutomationState(
      autoMuteEnabled: true,
      status: {'dnd': true, 'notifications': false, 'exact': true},
    );
    expect(state.limited, isFalse);
    expect(state.copyWith(nextClassNotifyEnabled: true).limited, isTrue);
    expect(state.copyWith(status: const {'dnd': true, 'exact': false}).limited,
        isTrue);
  });

  testWidgets('工具箱进入课堂助手后走顶层路由无悬浮栏遮挡，底部记录可正常滚动露出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 840);
    tester.view.padding = const FakeViewPadding(bottom: 32);
    tester.view.viewPadding = const FakeViewPadding(bottom: 32);
    addTearDown(tester.view.reset);
    appRouter.go('/toolbox');
    await tester.pumpWidget(ProviderScope(
      child:
          MaterialApp.router(theme: AppTheme.dark(), routerConfig: appRouter),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(TelegramFloatingNavBar), findsOneWidget);

    await tester.tap(find.byType(AssistantSummary));
    await tester.pumpAndSettle();
    expect(find.byType(ClassAssistantPage), findsOneWidget);
    expect(find.byType(TelegramFloatingNavBar), findsNothing);

    Future<void> showLogs(int count) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'sgu_box/class_automation',
        const StandardMethodCodec().encodeMethodCall(MethodCall('status', {
          'logs':
              List.generate(count, (i) => {'at': 1000, 'message': '运行记录 $i'}),
        })),
        null,
      );
      await tester.pumpAndSettle();
    }

    final safeBottom =
        tester.view.physicalSize.height / tester.view.devicePixelRatio -
            tester.view.padding.bottom / tester.view.devicePixelRatio;

    Future<void> checkBottom(String label) async {
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text(label)).dy,
          lessThan(safeBottom - 18));
    }

    await checkBottom('暂无运行记录');
    await showLogs(1);
    await checkBottom('运行记录 0');
    await showLogs(12);
    await checkBottom('更早记录');
    await tester.tap(find.text('更早记录'));
    await tester.pumpAndSettle();
    await checkBottom('运行记录 11');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ClassAssistantPage), findsNothing);
    expect(find.byType(TelegramFloatingNavBar), findsOneWidget);
  });

  testWidgets('设置页可修改提醒时间和课间策略并保存', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          theme: AppTheme.light(), home: const ClassAssistantPage()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '提前 15 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('短课间保持勿扰'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('上课中保持上岛'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上课中保持上岛'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('系统闹钟模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统闹钟模式'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('sgu_box_class_alarm_clock'), isTrue);
    expect(prefs.getInt('sgu_box_class_lead'), 15);
    expect(prefs.getBool('sgu_box_class_keep_break'), isTrue);
    expect(prefs.getBool('sgu_box_class_keep_live_in_class_v1'), isFalse);
  });

  testWidgets('权限诊断面板正确展示 Android 16 实时更新状态与测试胶囊按钮', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          theme: AppTheme.light(), home: const ClassAssistantPage()),
    ));
    await tester.pumpAndSettle();

    Future<void> pushStatus(Map<String, dynamic> status) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'sgu_box/class_automation',
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('status', status)),
        null,
      );
      await tester.pumpAndSettle();
    }

    await pushStatus({
      'sdkInt': 36,
      'liveUpdateSupported': true,
      'liveUpdateAllowed': false,
    });
    expect(find.text('Android 16 实时更新胶囊'), findsOneWidget);
    expect(find.textContaining('未允许实时更新'), findsOneWidget);
    expect(find.text('发送测试'), findsOneWidget);

    await pushStatus({
      'sdkInt': 36,
      'liveUpdateSupported': true,
      'liveUpdateAllowed': true,
    });
    expect(find.textContaining('已允许，课前与上课/洗衣倒计时'), findsOneWidget);

    await pushStatus({
      'sdkInt': 35,
      'liveUpdateSupported': false,
      'liveUpdateAllowed': false,
    });
    expect(find.textContaining('当前系统低于 Android 16'), findsOneWidget);
  });

  testWidgets('胶囊外观支持切换至液态玻璃迷你胶囊模式并展示偏移/缩放滑块', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          theme: AppTheme.dark(), home: const ClassAssistantPage()),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('液态玻璃迷你胶囊'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('液态玻璃迷你胶囊'));
    await tester.pumpAndSettle();

    expect(find.text('悬浮窗显示权限'), findsOneWidget);
    expect(find.text('实时布局预览'), findsOneWidget);
    expect(find.text('横向偏移'), findsOneWidget);
    expect(find.text('纵向偏移'), findsOneWidget);
    expect(find.text('胶囊缩放'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sgu_box_island_mode_v1'), 'liquid_overlay');
  });
}
