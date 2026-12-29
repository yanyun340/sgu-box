import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/backup/data/backup_service.dart';
import 'package:sgu_box/features/backup/presentation/backup_sheet.dart';
import 'package:sgu_box/features/campus_guide/presentation/campus_guide_page.dart';
import 'package:sgu_box/features/exam/data/exam_repository.dart';
import 'package:sgu_box/features/exam/domain/exam_model.dart';
import 'package:sgu_box/features/identity_code/data/pickup_code_extractor.dart';
import 'package:sgu_box/features/timetable/data/timetable_repository.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('超限应在导出前明确报错，旧备份恢复应列出跳过项', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sgu_box_theme_mode_v1', 'dark');
    const repo = ExamRepository();
    await repo.saveExams(
      List.generate(
        501,
        (i) => ExamEntry(
          id: 'e$i',
          courseName: '科目$i',
          startTime: DateTime(2027, 1, 1),
        ),
      ),
    );
    await expectLater(BackupService.exportToJson(), throwsFormatException);
    final raw = jsonEncode({
      'app': BackupService.magicMarker,
      'schemaVersion': 1,
      'data': {ExamRepository.storageKey: prefs.getString(ExamRepository.storageKey), 'sgu_box_theme_mode_v1': 'dark'},
    });
    final result = await BackupService.importFromJson(raw);
    expect(result.skippedKeys, [ExamRepository.storageKey]);
    expect(result.restoredKeys, 1);
  });

  test('默认复制内容应移除取件原文和教务临时参数', () async {
    final box = ProviderContainer();
    addTearDown(box.dispose);
    await box
        .read(pickupRecordsProvider.notifier)
        .importFromText('【菜鸟驿站】包裹取件码1234 收件人ReviewOnly');
    await TimetableRepository().saveJwUrl(
      'https://jwc.sgu.edu.cn/jsxsd/?ticket=ReviewTicket',
    );
    final backup = await BackupService.exportToJson();
    expect(
      [
        backup.jsonString.contains('ReviewOnly'),
        backup.jsonString.contains('ReviewTicket'),
      ],
      [false, false],
    );
    expect(backup.jsonString, isNot(contains('sgu_box_pickup_records_v1')));
    final included = await BackupService.exportToJson(includePickupCodes: true);
    expect(included.jsonString, isNot(contains('ReviewOnly')));
    expect(included.jsonString, contains('1234'));
  });

  testWidgets('备份恢复考试后立即失效并刷新 examProvider，后续新增不会覆写丢失已恢复考试',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 840);
    addTearDown(tester.view.reset);

    late WidgetRef capturedRef;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                final examState = ref.watch(examProvider);
                return Column(
                  children: [
                    Text('exam_count:${examState.exams.length}'),
                    FilledButton(
                      onPressed: () => showBackupRestoreSheet(context, ref),
                      child: const Text('打开备份'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(capturedRef.read(examProvider).isLoading, isFalse);
    expect(capturedRef.read(examProvider).exams, isEmpty);
    expect(find.text('exam_count:0'), findsOneWidget);

    await tester.tap(find.text('打开备份'));
    await tester.pumpAndSettle();

    final restoredExam = ExamEntry(
      id: 'exam_restored_1',
      courseName: '高等数学',
      type: ExamType.finalExam,
      startTime: DateTime(2027, 1, 12, 8, 30),
      durationMinutes: 120,
      location: '善德楼302',
      seatNumber: '18',
    );
    final backupJson = jsonEncode({
      'app': BackupService.magicMarker,
      'schemaVersion': BackupService.currentSchemaVersion,
      'data': {
        ExamRepository.storageKey: ExamEntry.encodeList([restoredExam]),
      },
    });

    await tester.enterText(find.byType(TextField), backupJson);
    await tester.pump();
    await tester.tap(find.text('恢复上方内容'));
    await tester.pumpAndSettle();

    expect(find.textContaining('恢复成功'), findsOneWidget);
    final afterRestore = capturedRef.read(examProvider);
    expect(afterRestore.isLoading, isFalse);
    expect(afterRestore.exams.map((e) => e.id), ['exam_restored_1']);
    expect(afterRestore.exams.single.courseName, '高等数学');
    expect(find.text('exam_count:1'), findsOneWidget);

    final newExam = ExamEntry(
      id: 'exam_added_2',
      courseName: '线性代数',
      type: ExamType.finalExam,
      startTime: DateTime(2027, 1, 15, 14, 30),
      durationMinutes: 120,
      location: '立德楼A201',
      seatNumber: '09',
    );
    await capturedRef.read(examProvider.notifier).addOrUpdateExam(newExam);
    await tester.pumpAndSettle();

    final afterEdit = capturedRef.read(examProvider);
    expect(
      afterEdit.exams.map((e) => e.id).toList(),
      ['exam_restored_1', 'exam_added_2'],
    );
    final persisted = await const ExamRepository().loadExams();
    expect(
      persisted.map((e) => e.id).toList(),
      ['exam_restored_1', 'exam_added_2'],
    );
  });

  test('BackupService 拦截超过 1000 条的异常列表配置', () {
    final hugeList = List.generate(1001, (i) => {'id': 'r_$i'});
    final raw = jsonEncode({
      'app': BackupService.magicMarker,
      'schemaVersion': BackupService.currentSchemaVersion,
      'data': {
        'sgu_box_pickup_records_v1': jsonEncode(hugeList),
      },
    });
    expect(
      () => BackupService.parseAndValidateBackup(raw),
      throwsA(isA<FormatException>()),
    );
  });

  testWidgets('校园指南新增常用电话弹层退场期间键盘收起不触发 TextEditingController 释放异常',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 840);
    addTearDown(tester.view.reset);

    double keyboardInset = 240.0;
    late StateSetter setHostState;

    await tester.pumpWidget(
      ProviderScope(
        child: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return MediaQuery(
              data: MediaQueryData(
                size: const Size(390, 840),
                viewInsets: EdgeInsets.only(bottom: keyboardInset),
              ),
              child: MaterialApp(
                theme: AppTheme.light(),
                home: const CampusGuidePage(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('添加常用电话'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '宿管阿姨');
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 40));

    // 模拟退场动画期间软键盘收起引起 viewInsets 变化重建
    setHostState(() => keyboardInset = 0.0);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
