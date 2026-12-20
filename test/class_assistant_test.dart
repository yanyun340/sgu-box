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

  testWidgets('工具箱进入课堂助手后，最后一条运行记录和更早记录均可滚到悬浮栏上方', (tester) async {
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
    await tester.tap(find.byType(AssistantSummary));
    await tester.pumpAndSettle();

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

    Future<void> checkBottom(String label) async {
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(find.byType(TelegramFloatingNavBar)).dy;
      expect(tester.getBottomLeft(find.text(label)).dy, lessThan(top - 18));
    }

    await checkBottom('暂无运行记录');
    await showLogs(1);
    await checkBottom('运行记录 0');
    await showLogs(12);
    await checkBottom('更早记录');
    await tester.tap(find.text('更早记录'));
    await tester.pumpAndSettle();
    await checkBottom('运行记录 11');
  });

  testWidgets('设置页可修改提醒时间和课间策略并保存', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          theme: AppTheme.light(), home: const ClassAssistantPage()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提前 10 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提前 15 分钟').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('短课间保持勿扰'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('系统闹钟模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统闹钟模式'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('sgu_box_class_alarm_clock'), isTrue);
    expect(prefs.getInt('sgu_box_class_lead'), 15);
    expect(prefs.getBool('sgu_box_class_keep_break'), isTrue);
  });
}
