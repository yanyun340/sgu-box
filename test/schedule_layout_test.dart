import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/exam/domain/exam_model.dart';
import 'package:sgu_box/features/exam/data/exam_repository.dart';
import 'package:sgu_box/features/exam/presentation/exam_page.dart';
import 'package:sgu_box/features/timetable/presentation/timetable_controller.dart';
import 'package:sgu_box/features/timetable/presentation/timetable_page.dart';

void main() {
  for (final size in [(390.0, 1.0), (320.0, 1.0), (320.0, 1.5), (360.0, 2.0)]) {
    for (final page in ['考试', '课表']) {
      testWidgets('$page ${size.$1}dp ×${size.$2}', (t) async {
        t.view.physicalSize = Size(size.$1, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final exams = [
          for (var i = 1; i <= 3; i++)
            ExamEntry(
              id: 'e$i',
              courseName: '高等数学（下）第$i组',
              location: '校本部东区第一教学楼三楼多媒体教室A302',
              seatNumber: '28',
              startTime: DateTime.now().add(Duration(days: i)),
            ),
        ];
        SharedPreferences.setMockInitialValues({
          ExamRepository.storageKey: ExamEntry.encodeList(exams),
        });
        final c = ProviderContainer();
        addTearDown(c.dispose);
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: AppTheme.light(liquidGlass: false),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(size.$2)),
                child: child!,
              ),
              home: page == '考试' ? const ExamPage() : const TimetablePage(),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 200));
        if (page == '课表') {
          c.read(timetableProvider.notifier).setSelectedWeek(
                c.read(timetableProvider).currentWeek == 1 ? 2 : 1,
              );
          await t.pump();
        }
        await t.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
