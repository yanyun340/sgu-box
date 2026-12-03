import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/timetable/data/importers/chaoxing_timetable_script.dart';
import 'package:sgu_box/features/timetable/data/importers/ics_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/ocr_timetable_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/wakeup_parser.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';

class _FakeOcrEngine implements OfflineOcrEngine {
  _FakeOcrEngine(this.lines);

  final List<String> lines;

  @override
  bool get isAvailable => true;

  @override
  Future<List<String>> recognizeLines(String imagePath) async => lines;
}

void main() {
  group('IcsParser', () {
    test('parses standard VEVENT with teacher, location, sections and RRULE parity', () {
      const sampleIcs = '''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
SUMMARY:高等数学A
LOCATION:教一302
DESCRIPTION:任课教师：张伟\\n第1-16周
DTSTART;TZID=Asia/Shanghai:20260907T082000
DTEND;TZID=Asia/Shanghai:20260907T100000
RRULE:FREQ=WEEKLY;COUNT=16
END:VEVENT
BEGIN:VEVENT
SUMMARY:大学物理实验
LOCATION:实验楼B208
DESCRIPTION:教师:李明
DTSTART;TZID=Asia/Shanghai:20260916T143000
DTEND;TZID=Asia/Shanghai:20260916T161000
RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=7
END:VEVENT
END:VCALENDAR
''';

      // 2026-09-07 为周一（第1周），2026-09-16 为周三（第2周）
      final courses = IcsParser.parse(
        sampleIcs,
        semesterStart: DateTime(2026, 9, 7),
      );

      expect(courses.length, 2);

      final math = courses[0];
      expect(math.name, '高等数学A');
      expect(math.location, '教一302');
      expect(math.teacher, '张伟');
      expect(math.weekday, 1);
      expect(math.startSection, 1);
      expect(math.endSection, 2);
      expect(math.startWeek, 1);
      expect(math.endWeek, 16);
      expect(math.parity, WeekParity.all);

      final physics = courses[1];
      expect(physics.name, '大学物理实验');
      expect(physics.location, '实验楼B208');
      expect(physics.teacher, '李明');
      expect(physics.weekday, 3);
      expect(physics.startSection, 5);
      expect(physics.endSection, 6);
      expect(physics.startWeek, 2);
      expect(physics.endWeek, 14);
      expect(physics.parity, WeekParity.even);
    });

    test('supports RFC 5545 folded lines and odd week INTERVAL=2 without semesterStart', () {
      const foldedIcs =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\n'
          'SUMMARY:计算机网络与\r\n 通信技术\r\n'
          'LOCATION:信息楼\\,305\r\n'
          'DESCRIPTION:主讲：王芳\r\n'
          'DTSTART:20260908T102000\r\n'
          'DTEND:20260908T120000\r\n'
          'RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=8\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';

      final courses = IcsParser.parse(foldedIcs);
      expect(courses.length, 1);
      expect(courses.first.name, '计算机网络与通信技术');
      expect(courses.first.location, '信息楼,305');
      expect(courses.first.teacher, '王芳');
      expect(courses.first.weekday, 2);
      expect(courses.first.startSection, 3);
      expect(courses.first.endSection, 4);
      expect(courses.first.parity, WeekParity.odd);
      expect(courses.first.startWeek, 1);
      expect(courses.first.endWeek, 15);
    });

    test('maps DTSTART on Monday right after Sunday semesterStart to week 1-16', () {
      const sundayStartIcs = '''
BEGIN:VCALENDAR
BEGIN:VEVENT
SUMMARY:线性代数
LOCATION:教二105
DTSTART:20260914T082000
DTEND:20260914T100000
RRULE:FREQ=WEEKLY;COUNT=16
END:VEVENT
END:VCALENDAR
''';
      final courses = IcsParser.parse(
        sundayStartIcs,
        semesterStart: DateTime(2026, 9, 13),
      );
      expect(courses, hasLength(1));
      expect(courses.first.startWeek, 1);
      expect(courses.first.endWeek, 16);
    });

    test('returns empty list on blank or invalid text', () {
      expect(IcsParser.parse(''), isEmpty);
      expect(IcsParser.parse('NOT AN ICS FILE'), isEmpty);
    });
  });

  group('WakeUpParser', () {
    test('parses WakeUp multi-line JSON export format with base & detail lists', () {
      const wakeUpExport = '''
{"courseLen":45,"id":1,"name":"默认作息"}
[{"node":1,"startTime":"08:20","endTime":"09:05"}]
{"maxWeek":20,"nodes":12}
[{"id":1,"courseName":"数据结构","color":"#2563EB"},{"id":2,"courseName":"操作系统","color":"#0D9488"}]
[{"id":1,"day":1,"room":"教一302","teacher":"赵敏","startNode":1,"step":2,"startWeek":1,"endWeek":16,"type":0},{"id":2,"day":4,"room":"实验楼B208","teacher":"陈浩","startNode":5,"step":3,"startWeek":2,"endWeek":16,"type":2}]
''';

      final courses = WakeUpParser.parse(wakeUpExport);
      expect(courses.length, 2);

      expect(courses[0].name, '数据结构');
      expect(courses[0].weekday, 1);
      expect(courses[0].startSection, 1);
      expect(courses[0].endSection, 2);
      expect(courses[0].startWeek, 1);
      expect(courses[0].endWeek, 16);
      expect(courses[0].parity, WeekParity.all);
      expect(courses[0].location, '教一302');
      expect(courses[0].teacher, '赵敏');

      expect(courses[1].name, '操作系统');
      expect(courses[1].weekday, 4);
      expect(courses[1].startSection, 5);
      expect(courses[1].endSection, 7);
      expect(courses[1].startWeek, 2);
      expect(courses[1].endWeek, 16);
      expect(courses[1].parity, WeekParity.even);
    });

    test('parses raw JSON array and wrapped object payload', () {
      const jsonArray = '''
这是来自「WakeUp课程表」的课表分享：
[
  {"courseName": "线性代数", "day": 2, "startNode": 3, "step": 2, "startWeek": 1, "endWeek": 15, "type": 1, "room": "教二101", "teacher": "周老师"}
]
''';
      final courses = WakeUpParser.parse(jsonArray);
      expect(courses.length, 1);
      expect(courses.first.name, '线性代数');
      expect(courses.first.weekday, 2);
      expect(courses.first.startSection, 3);
      expect(courses.first.endSection, 4);
      expect(courses.first.parity, WeekParity.odd);
      expect(courses.first.location, '教二101');
      expect(courses.first.teacher, '周老师');
    });

    test('parses pasted structured text blocks and pipe-separated lines', () {
      const textPayload = '''
软件工程
周三 第1-2节 1-16周(单)
地点：综合楼402
教师：林教授

大学英语 | 周五 | 3-4节 | 2-14周(双) | 外语楼201 | 王老师
''';
      final courses = WakeUpParser.parse(textPayload);
      expect(courses.length, 2);

      expect(courses[0].name, '软件工程');
      expect(courses[0].weekday, 3);
      expect(courses[0].startSection, 1);
      expect(courses[0].endSection, 2);
      expect(courses[0].parity, WeekParity.odd);
      expect(courses[0].location, '综合楼402');
      expect(courses[0].teacher, '林教授');

      expect(courses[1].name, '大学英语');
      expect(courses[1].weekday, 5);
      expect(courses[1].startSection, 3);
      expect(courses[1].endSection, 4);
      expect(courses[1].startWeek, 2);
      expect(courses[1].endWeek, 14);
      expect(courses[1].parity, WeekParity.even);
      expect(courses[1].location, '外语楼201');
      expect(courses[1].teacher, '王老师');
    });
  });

  group('OcrTimetableParser', () {
    test('parses multi-line OCR text with weekday headers, sections, weeks, rooms & teachers', () {
      const ocrOutput = '''
周一
高等数学
1-2节 1-16周 @教一302
教师：张伟

数据结构与算法
第3-4节 1-15周(单)
实验楼B208 李教授

星期三
大学物理 第5-6节 2-16双周 信息楼305 王老师
''';

      final courses = OcrTimetableParser.parseText(ocrOutput);
      expect(courses.length, 3);

      expect(courses[0].name, '高等数学');
      expect(courses[0].weekday, 1);
      expect(courses[0].startSection, 1);
      expect(courses[0].endSection, 2);
      expect(courses[0].startWeek, 1);
      expect(courses[0].endWeek, 16);
      expect(courses[0].location, '教一302');
      expect(courses[0].teacher, '张伟');
      expect(courses[0].parity, WeekParity.all);

      expect(courses[1].name, '数据结构与算法');
      expect(courses[1].weekday, 1);
      expect(courses[1].startSection, 3);
      expect(courses[1].endSection, 4);
      expect(courses[1].startWeek, 1);
      expect(courses[1].endWeek, 15);
      expect(courses[1].parity, WeekParity.odd);
      expect(courses[1].location, '实验楼B208');
      expect(courses[1].teacher, '李教授');

      expect(courses[2].name, '大学物理');
      expect(courses[2].weekday, 3);
      expect(courses[2].startSection, 5);
      expect(courses[2].endSection, 6);
      expect(courses[2].startWeek, 2);
      expect(courses[2].endWeek, 16);
      expect(courses[2].parity, WeekParity.even);
      expect(courses[2].location, '信息楼305');
      expect(courses[2].teacher, '王老师');
    });

    test('normalizes full-width digits and supports OfflineOcrEngine hook', () async {
      final fakeEngine = _FakeOcrEngine([
        '周四',
        '编译原理',
        '第７－８节 １－１６周 @教二204 陈老师',
      ]);

      final courses = await OcrTimetableParser.parseImage(
        '/tmp/mock_schedule.png',
        engine: fakeEngine,
      );

      expect(courses.length, 1);
      expect(courses.first.name, '编译原理');
      expect(courses.first.weekday, 4);
      expect(courses.first.startSection, 7);
      expect(courses.first.endSection, 8);
      expect(courses.first.startWeek, 1);
      expect(courses.first.endWeek, 16);
      expect(courses.first.location, '教二204');
      expect(courses.first.teacher, '陈老师');
    });
  });

  group('ChaoxingTimetableScript', () {
    test('parses both direct and Android double-encoded WebView JSON result', () {
      final rawArray = jsonEncode([
        {
          'name': '数据库原理',
          'teacher': '刘老师',
          'location': '信息楼401',
          'weekday': 2,
          'startSection': 1,
          'endSection': 2,
          'startWeek': 1,
          'endWeek': 16,
          'parity': 'all',
        },
      ]);

      final direct = ChaoxingTimetableScript.parseWebViewResult(rawArray);
      expect(direct.length, 1);
      expect(direct.first.name, '数据库原理');
      expect(direct.first.location, '信息楼401');

      // 模拟 Android WebView 多包一层引号的字符串返回
      final doubleEncoded = jsonEncode(rawArray);
      final unwrapped = ChaoxingTimetableScript.parseWebViewResult(doubleEncoded);
      expect(unwrapped.length, 1);
      expect(unwrapped.first.name, '数据库原理');
      expect(unwrapped.first.weekday, 2);
    });
  });
}
