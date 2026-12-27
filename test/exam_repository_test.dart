import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/exam/data/exam_repository.dart';
import 'package:sgu_box/features/exam/domain/exam_model.dart';
import 'package:sgu_box/features/exam/presentation/exam_home_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ExamEntry 模型与倒计时状态测试', () {
    final now = DateTime(2026, 1, 10, 10, 0);

    test('准确判定已结束、进行中、24h 紧迫态与倒计时徽章文案', () {
      final ended = ExamEntry(
        id: 'e1',
        courseName: '大学物理',
        startTime: DateTime(2026, 1, 9, 8, 30),
        durationMinutes: 120,
      );
      expect(ended.isEnded(now: now), isTrue);
      expect(ended.isOngoing(now: now), isFalse);
      expect(ended.isUrgent(now: now), isFalse);
      expect(ended.countdownBadge(now: now), '已结束');

      final ongoing = ExamEntry(
        id: 'e2',
        courseName: '线性代数',
        startTime: DateTime(2026, 1, 10, 9, 0),
        durationMinutes: 120,
      );
      expect(ongoing.isOngoing(now: now), isTrue);
      expect(ongoing.isEnded(now: now), isFalse);
      expect(ongoing.isUrgent(now: now), isTrue);
      expect(ongoing.countdownBadge(now: now), '考试中 · 剩60分');

      final urgentHours = ExamEntry(
        id: 'e3',
        courseName: '概率论',
        startTime: DateTime(2026, 1, 10, 15, 30),
      );
      expect(urgentHours.isUrgent(now: now), isTrue);
      expect(urgentHours.countdownBadge(now: now), '5小时30分');

      final urgentMinutes = ExamEntry(
        id: 'e4',
        courseName: '数据结构',
        startTime: DateTime(2026, 1, 10, 10, 35),
      );
      expect(urgentMinutes.isUrgent(now: now), isTrue);
      expect(urgentMinutes.countdownBadge(now: now), '35分钟后');

      final futureDays = ExamEntry(
        id: 'e5',
        courseName: '操作系统',
        type: ExamType.finalExam,
        startTime: DateTime(2026, 1, 14, 8, 30),
      );
      expect(futureDays.isUrgent(now: now), isFalse);
      expect(futureDays.countdownBadge(now: now), '3天后');
      expect(futureDays.timeRangeText, '08:30–10:30');
    });

    test('JSON 编解码往返一致，并容错跳过损坏条目', () {
      final list = [
        ExamEntry(
          id: 'ex_1',
          courseName: '高等数学A1',
          type: ExamType.finalExam,
          startTime: DateTime(2026, 1, 12, 8, 30),
          durationMinutes: 120,
          location: '善德楼302',
          seatNumber: '28',
          note: '带学生证',
        ),
        ExamEntry(
          id: 'ex_2',
          courseName: '大学英语六级',
          type: ExamType.cet,
          startTime: DateTime(2026, 6, 13, 15, 0),
          durationMinutes: 140,
          location: '立德楼A201',
          seatNumber: '12',
        ),
      ];

      final raw = ExamEntry.encodeList(list);
      final decoded = ExamEntry.decodeList(raw);
      expect(decoded, equals(list));

      // 容错测试：非数组、坏 JSON、空对象及缺关键字段条目安全过滤
      expect(ExamEntry.decodeList('not-json'), isEmpty);
      expect(ExamEntry.decodeList('{"invalid":true}'), isEmpty);
      expect(ExamEntry.decodeList('[{}]'), isEmpty);
      expect(
        ExamEntry.tryFromMap({
          'courseName': '缺 id 科目',
          'startTimeMs': 1700000000000,
        }),
        isNull,
      );
      expect(
        ExamEntry.tryFromMap({
          'id': 'e_no_time',
          'courseName': '缺时间科目',
        }),
        isNull,
      );
      expect(
        ExamEntry.tryFromMap({
          'id': 999,
          'courseName': '异常 id 类型',
          'startTimeMs': 1700000000000,
        }),
        isNull,
      );

      // 混合「1 条正常 + 1 条 id: 999 异常类型 + 1 条空对象 + 1 条非字符串字段」：单条容错不清空整表
      final mixed = ExamEntry.decodeList(
        '[{"id":"e1","courseName":"高等数学","startTimeMs":1768177800000,"durationMinutes":9999},'
        '{"id":999,"courseName":"大学物理","startTimeMs":1768264200000},'
        '{},'
        '{"id":"e2","courseName":"异常地点","startTimeMs":1768264200000,"location":123},'
        '{"id":"e3","courseName":"","startTimeMs":1768264200000}]',
      );
      expect(mixed, hasLength(1));
      expect(mixed.first.id, 'e1');
      expect(mixed.first.courseName, '高等数学');
      expect(mixed.first.durationMinutes, 480); // clamp 上限保护
    });
  });

  group('ExamRepository 离线批量解析与持久化测试', () {
    final refNow = DateTime(2025, 12, 20, 12, 0);

    test('使用约定的存储键 sgu_box_exams_v1 完成读写持久化', () async {
      expect(ExamRepository.storageKey, 'sgu_box_exams_v1');
      SharedPreferences.setMockInitialValues({});
      const repo = ExamRepository();

      final items = [
        ExamEntry(
          id: 'id_1',
          courseName: '计算机网络',
          startTime: DateTime(2026, 1, 15, 14, 30),
          location: '才德楼301',
          seatNumber: '09',
        ),
      ];
      await repo.saveExams(items);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('sgu_box_exams_v1'), isNotNull);

      final loaded = await repo.loadExams();
      expect(loaded, equals(items));
    });

    test('批量正则解析教务表格、空格行、键值对、缺少年份与多考试类型', () {
      const pasted = '''
课程名称\t考试时间\t考试地点\t座位号
高等数学A1\t2026-01-12(08:30-10:30)\t善德楼302\t28
概率论与数理统计  2026年1月14日 14:30-16:30  立德楼A201  座位号：15
大学英语四级  2026-06-13 09:00-11:20  树德楼105  32号
数据结构 01月15日 10:00-12:00 才德楼301 12座
科目：操作系统补考 时间：2026/02/28 14:40-16:40 考场：科技楼B302 座位：07
教师资格证笔试 2026-03-07 09:00 弘德楼201 18座
非法日期测试 2026-02-31 09:00 善德楼101
''';

      final parsed = ExamRepository.parseBatchText(
        pasted,
        referenceNow: refNow,
      );
      expect(parsed, hasLength(6));

      // 结果按开考时间升序排列
      expect(parsed[0].courseName, '高等数学A1');
      expect(parsed[0].startTime, DateTime(2026, 1, 12, 8, 30));
      expect(parsed[0].durationMinutes, 120);
      expect(parsed[0].location, '善德楼302');
      expect(parsed[0].seatNumber, '28');
      expect(parsed[0].type, ExamType.finalExam);

      expect(parsed[1].courseName, '概率论与数理统计');
      expect(parsed[1].startTime, DateTime(2026, 1, 14, 14, 30));
      expect(parsed[1].location, '立德楼A201');
      expect(parsed[1].seatNumber, '15');

      // 12 月粘贴 01 月 15 日自动跨年到 2026 年
      expect(parsed[2].courseName, '数据结构');
      expect(parsed[2].startTime, DateTime(2026, 1, 15, 10, 0));
      expect(parsed[2].location, '才德楼301');
      expect(parsed[2].seatNumber, '12');

      expect(parsed[3].courseName, '操作系统补考');
      expect(parsed[3].type, ExamType.makeup);
      expect(parsed[3].startTime, DateTime(2026, 2, 28, 14, 40));
      expect(parsed[3].location, '科技楼B302');
      expect(parsed[3].seatNumber, '07');

      expect(parsed[4].courseName, '教师资格证笔试');
      expect(parsed[4].type, ExamType.teacherCert);
      expect(parsed[4].durationMinutes, 120); // 仅给开始时间时默认 120 分钟
      expect(parsed[4].location, '弘德楼201');
      expect(parsed[4].seatNumber, '18');

      expect(parsed[5].courseName, '大学英语四级');
      expect(parsed[5].type, ExamType.cet);
      expect(parsed[5].durationMinutes, 140); // 09:00-11:20 = 140 分钟
      expect(parsed[5].location, '树德楼105');
      expect(parsed[5].seatNumber, '32');
    });

    test('ExamNotifier 支持增删改、批量去重导入与清空已结束考试', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(examProvider.notifier);
      final now = DateTime(2026, 1, 10, 12, 0);

      final pastExam = ExamEntry(
        id: 'past_1',
        courseName: '思想道德与法治',
        startTime: DateTime(2026, 1, 5, 8, 30),
      );
      final futureExam = ExamEntry(
        id: 'future_1',
        courseName: '高等数学',
        startTime: DateTime(2026, 1, 15, 8, 30),
        location: '善德楼302',
      );

      await notifier.addOrUpdateExam(pastExam);
      await notifier.addOrUpdateExam(futureExam);

      // 批量导入包含重复项与新项，应只新增不重复的 1 条
      final added = await notifier.addBatchExams([
        futureExam.copyWith(id: 'dup_id'),
        ExamEntry(
          id: 'future_2',
          courseName: '大学英语',
          startTime: DateTime(2026, 1, 12, 14, 30),
        ),
      ]);
      expect(added, 1);

      final state = container.read(examProvider);
      expect(state.upcomingExams(now: now).map((e) => e.courseName), [
        '大学英语',
        '高等数学',
      ]);
      expect(state.endedExams(now: now).map((e) => e.courseName), [
        '思想道德与法治',
      ]);

      await notifier.clearEndedExams(now: now);
      expect(container.read(examProvider).endedExams(now: now), isEmpty);
      expect(container.read(examProvider).upcomingExams(now: now), hasLength(2));

      await notifier.deleteExam('future_1');
      expect(container.read(examProvider).exams, hasLength(1));
    });

    testWidgets('ExamHomeCard 无未结束考试时完全隐藏，有待考时展示倒计时与去考场入口', (tester) async {
      final now = DateTime(2026, 1, 10, 10, 0);
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: ExamHomeCard(now: now)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 无待考时完全隐藏，不渲染标题与卡片
      expect(find.text('考试倒计时'), findsNothing);

      // 注入 1 场 24h 内即将开考（含可匹配考场）+ 1 场已结束考试
      final seeded = [
        ExamEntry(
          id: 'ended_1',
          courseName: '已结束科目',
          startTime: DateTime(2026, 1, 8, 8, 30),
        ),
        ExamEntry(
          id: 'urgent_1',
          courseName: '概率论与数理统计',
          startTime: DateTime(2026, 1, 10, 14, 30),
          location: '善德楼302',
          seatNumber: '28',
        ),
      ];
      SharedPreferences.setMockInitialValues({
        ExamRepository.storageKey: ExamEntry.encodeList(seeded),
      });

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: ExamHomeCard(now: now)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('考试倒计时'), findsOneWidget);
      expect(find.text('概率论与数理统计'), findsOneWidget);
      expect(find.text('已结束科目'), findsNothing);
      expect(find.text('去考场'), findsOneWidget);
    });
  });
}
