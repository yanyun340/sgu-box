import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/automation/data/class_automation_service.dart';
import 'package:sgu_box/features/backup/data/backup_service.dart';
import 'package:sgu_box/features/campus_guide/data/sgu_campus_guide_data.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';

void main() {
  group('ClassAutomationController.expandUpcomingClassEvents', () {
    test('按教学周、单双周与官方作息时间准确展开未来 7 天未结束课程', () {
      final semesterStart = DateTime(2026, 9, 7); // 第 1 周周一
      // 2026-12-09 是第 14 周周三 09:00（第 1-2 节进行中，第 3-4 节未开始）
      final now = DateTime(2026, 12, 9, 9, 0);

      const courses = [
        Course(
          id: 'c1',
          name: '高等数学A1',
          teacher: '郭树敏',
          location: '科技楼-A102',
          weekday: 3,
          startSection: 1,
          endSection: 2,
          startWeek: 1,
          endWeek: 16,
          parity: WeekParity.all,
        ),
        Course(
          id: 'c2',
          name: '仅单周实验课',
          teacher: '张老师',
          location: '实验楼-201',
          weekday: 3,
          startSection: 3,
          endSection: 4,
          startWeek: 1,
          endWeek: 16,
          parity: WeekParity.odd,
        ),
        Course(
          id: 'c3',
          name: '仅双周课程',
          teacher: '李老师',
          location: '科技楼-C306',
          weekday: 3,
          startSection: 5,
          endSection: 6,
          startWeek: 1,
          endWeek: 16,
          parity: WeekParity.even,
        ),
      ];

      final events = ClassAutomationController.expandUpcomingClassEvents(
        courses: courses,
        semesterStart: semesterStart,
        now: now,
        days: 7,
      );

      // 第 14 周（双周）周三应命中 c1（08:00-09:40 未结束）与 c3（14:30-16:10），不应命中单周 c2
      expect(events, hasLength(2));
      expect(events.first.title, '高等数学A1');
      expect(
        DateTime.fromMillisecondsSinceEpoch(events.first.startMs),
        DateTime(2026, 12, 9, 8, 0),
      );
      expect(
        DateTime.fromMillisecondsSinceEpoch(events.first.endMs),
        DateTime(2026, 12, 9, 9, 40),
      );
      expect(events.last.title, '仅双周课程');
      expect(
        DateTime.fromMillisecondsSinceEpoch(events.last.startMs),
        DateTime(2026, 12, 9, 14, 40),
      );
    });
  });

  group('BackupService 校验与白名单过滤', () {
    test('仅保留白名单非敏感键，自动丢弃外部注入的未知/敏感键', () {
      final raw = jsonEncode({
        'app': BackupService.magicMarker,
        'schemaVersion': 1,
        'data': {
          'sgu_box_courses_v1': '[]',
          'sgu_box_theme_mode_v1': 'dark',
          'sgu_box_secret_cookie': 'SHOULD_BE_DROPPED',
          'pdd_access_token': 'SHOULD_BE_DROPPED',
        },
      });

      final parsed = BackupService.parseAndValidateBackup(raw);
      expect(parsed.keys, containsAll(['sgu_box_courses_v1', 'sgu_box_theme_mode_v1']));
      expect(parsed.containsKey('sgu_box_secret_cookie'), isFalse);
      expect(parsed.containsKey('pdd_access_token'), isFalse);
    });

    test('拒绝非 String 脏类型与非法 scheme 的教务网址', () {
      final raw = jsonEncode({
        'app': BackupService.magicMarker,
        'schemaVersion': 1,
        'data': {
          'sgu_box_courses_v1': 12345,
          'sgu_box_jw_url_v1': 'javascript:alert(1)',
          'sgu_box_theme_mode_v1': 'light',
        },
      });
      final parsed = BackupService.parseAndValidateBackup(raw);
      expect(parsed.keys, ['sgu_box_theme_mode_v1']);
    });

    test('拒绝非法标识或不支持的 schemaVersion', () {
      expect(
        () => BackupService.parseAndValidateBackup('{"app":"other","schemaVersion":1,"data":{}}'),
        throwsFormatException,
      );
      expect(
        () => BackupService.parseAndValidateBackup(
          '{"app":"sgu_box_backup","schemaVersion":99,"data":{"sgu_box_theme_mode_v1":"dark"}}',
        ),
        throwsFormatException,
      );
    });
  });

  group('SguCampusGuideData 内置数据完整性', () {
    test('所有内置联系电话与楼宇说明均非空', () {
      final allContacts = [
        ...SguCampusGuideData.repairContacts,
        ...SguCampusGuideData.academicContacts,
        ...SguCampusGuideData.emergencyContacts,
      ];
      expect(allContacts, isNotEmpty);
      for (final c in allContacts) {
        expect(c.name, isNotEmpty);
        expect(c.phone, isNotEmpty);
      }
      expect(SguCampusGuideData.buildings, isNotEmpty);
    });
  });
}
