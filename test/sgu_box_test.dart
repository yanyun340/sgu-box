import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/core/services/changelog_service.dart';
import 'package:sgu_box/core/services/update_service.dart';
import 'package:sgu_box/features/identity_code/domain/code_entry.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';

void main() {
  group('SemesterCalendar', () {
    test('computes current week accurately from semester Monday', () {
      final start = DateTime(2026, 9, 7); // Monday
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 7)), 1);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 13)), 1);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 14)), 2);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 1)), 1);
    });

    test('does not shift by an extra week when semester starts on Sunday', () {
      final sundayStart = DateTime(2026, 9, 13); // Sunday
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 14)),
        1,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 19)),
        1,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 20)),
        2,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 12, 3)),
        12,
      );
    });

    test('defaultSemesterStart aligns 2026-12-09 to SGU week 14', () {
      final start = SemesterCalendar.defaultSemesterStart(DateTime(2026, 12, 9));
      expect(start, DateTime(2026, 9, 7));
      expect(
        SemesterCalendar.computeWeekNumber(start, DateTime(2026, 12, 9)),
        14,
      );
      expect(
        SemesterCalendar.defaultSemesterStart(DateTime(2027, 1, 11)),
        DateTime(2026, 9, 7),
      );
    });
  });

  group('Course model', () {
    test('respects week range and odd/even parity', () {
      const oddCourse = Course(
        id: '1',
        name: '形势与政策',
        teacher: '张老师',
        location: '大礼堂',
        weekday: 4,
        startSection: 7,
        endSection: 8,
        startWeek: 1,
        endWeek: 8,
        parity: WeekParity.odd,
      );

      expect(oddCourse.isActiveInWeek(1), isTrue);
      expect(oddCourse.isActiveInWeek(2), isFalse);
      expect(oddCourse.isActiveInWeek(7), isTrue);
      expect(oddCourse.isActiveInWeek(9), isFalse);
      expect(oddCourse.span, 2);
    });

    test('round-trips JSON encoding and decoding', () {
      const list = [
        Course(
          id: 'c1',
          name: '数据结构',
          teacher: '林老师',
          location: '教一 302',
          weekday: 1,
          startSection: 1,
          endSection: 2,
          startWeek: 1,
          endWeek: 16,
          parity: WeekParity.even,
          colorIndex: 2,
        ),
      ];
      final raw = Course.encodeList(list);
      final decoded = Course.decodeList(raw);
      expect(decoded.length, 1);
      expect(decoded.first.name, '数据结构');
      expect(decoded.first.parity, WeekParity.even);
      expect(decoded.first.colorIndex, 2);
    });

    test('matches SGU official section times for sections 1-10', () {
      expect(SectionTime.rangeText(1, 2), '08:00 - 09:40');
      expect(SectionTime.rangeText(3, 4), '10:00 - 11:40');
      expect(SectionTime.rangeText(5, 6), '14:40 - 16:20');
      expect(SectionTime.rangeText(7, 8), '16:40 - 18:10');
      expect(SectionTime.rangeText(9, 10), '19:30 - 21:10');
      expect(SectionTime.defaults[0].end, '08:45');
      expect(SectionTime.defaults[1].start, '08:55');
      expect(SectionTime.defaults[7].start, '17:25');
    });
  });

  group('IdentityCodeEntry', () {
    test('round-trips JSON serialization', () {
      final defaults = IdentityCodeEntry.defaults();
      final updated = [
        defaults.first.copyWith(codeValue: 'PDD12345678', pickupNote: '12-3-4056'),
        ...defaults.skip(1),
      ];
      final decoded = IdentityCodeEntry.decodeList(
        IdentityCodeEntry.encodeList(updated),
      );
      expect(decoded.first.codeValue, 'PDD12345678');
      expect(decoded.first.pickupNote, '12-3-4056');
      expect(decoded.first.hasValue, isTrue);
    });
  });

  group('UpdateService', () {
    test('compares semantic versions accurately', () {
      expect(UpdateService.compareVersions('v1.1.0', '1.0.0'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.0', '1.0.0'), 0);
      expect(UpdateService.compareVersions('1.0.0', '1.2.0'), lessThan(0));
      expect(UpdateService.compareVersions('v2.0.0', '1.9.9'), greaterThan(0));
    });
  });

  group('ChangelogService', () {
    test('parses multi-version CHANGELOG.md sections and items accurately', () {
      const sample = '''
# 更新日志

## [v1.1.4] - 2026-12-02
### ✨ 新增
- 更新完成后首次打开自动弹窗
- 工具箱新增更新日志入口

### 🐛 修复
- 修复某处小问题

## [v1.1.3] - 2026-12-01
### ✨ 新增
- 拼多多动态码支持
''';
      final releases = ChangelogService.parseMarkdown(sample);
      expect(releases, hasLength(2));
      expect(releases.first.version, '1.1.4');
      expect(releases.first.tag, 'v1.1.4');
      expect(releases.first.date, '2026-12-02');
      expect(releases.first.sections, hasLength(2));
      expect(releases.first.sections[0].heading, '✨ 新增');
      expect(releases.first.sections[0].items, hasLength(2));
      expect(releases.first.sections[1].heading, '🐛 修复');
      expect(releases.first.totalItems, 3);
      expect(releases[1].version, '1.1.3');
    });
  });
}
