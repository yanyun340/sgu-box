import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';
import 'package:sgu_box/features/timetable/presentation/timetable_controller.dart';
import 'package:sgu_box/features/automation/data/class_automation_service.dart';
import 'package:sgu_box/features/exam/data/exam_repository.dart';
import 'package:sgu_box/features/exam/domain/exam_model.dart';
import 'package:sgu_box/features/timetable/data/timetable_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer box;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    box = ProviderContainer();
    addTearDown(box.dispose);
  });
  test('开学前同一星期几的首页课程和提醒应一致', () {
    final start = DateTime(2027, 3, 1);
    final now = DateTime(2027, 2, 22);
    final state = TimetableState(
      courses: const [
        Course(
          id: '1',
          name: '数学',
          teacher: '',
          location: '',
          weekday: 1,
          startSection: 1,
          endSection: 2,
          startWeek: 1,
          endWeek: 16,
        ),
      ],
      semesterStart: start,
      selectedWeek: 1,
      jwUrl: '',
    );
    final today = state.coursesForDay(
      now.weekday,
      week: SemesterCalendar.weekForDate(start, now),
    );
    final events = ClassAutomationController.expandUpcomingClassEvents(
      courses: state.courses,
      semesterStart: start,
      now: now,
      days: 1,
    );
    expect(events, isEmpty);
    expect(today.map((e) => e.name), isEmpty);
  });
  test('显式选择的 HTTPS 入口重启后仍使用 HTTPS', () async {
    final repo = TimetableRepository();
    const url = 'https://jwc.sgu.edu.cn/jsxsd/';
    await repo.saveJwUrl(url);
    expect(await repo.loadJwUrl(), url);
  });
  test('修改批量导入的考试后重新导入原行，删除单条不应连删', () async {
    const line = '数学 2027-01-12 08:30-10:30 善德楼302';
    final notifier = box.read(examProvider.notifier);
    await notifier.reload();
    final row = ExamRepository.parseBatchText(line).single;
    await notifier.addBatchExams([row]);
    await notifier.addOrUpdateExam(
      row.copyWith(startTime: DateTime(2027, 1, 13, 9)),
    );
    await notifier.addBatchExams(ExamRepository.parseBatchText(line));
    expect(box.read(examProvider).exams.length, 2);
    await notifier.deleteExam(row.id);
    expect(box.read(examProvider).exams.length, 1);
  });
  test('无效的单个时间不得静默变成上午九点', () {
    final parsed = ExamRepository.parseBatchText('数学 2027-01-12 25:30 善德楼302');
    expect(parsed.map((e) => e.timeRangeText), isEmpty);
  });
  test('初始加载同时提交新考试，原考试应保留', () async {
    final old = ExamEntry(
      id: 'one',
      courseName: '旧',
      startTime: DateTime(2027, 1, 12),
    );
    await const ExamRepository().saveExams([old]);
    final notifier = box.read(examProvider.notifier);
    await notifier.addOrUpdateExam(
      ExamEntry(id: 'two', courseName: '新', startTime: DateTime(2027, 1, 14)),
    );
    expect(
      (await const ExamRepository().loadExams()).map((e) => e.id),
      contains('one'),
    );
  });
}
