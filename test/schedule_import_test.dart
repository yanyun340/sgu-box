import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/timetable/data/importers/native_ocr_engine.dart';
import 'package:sgu_box/features/timetable/data/importers/ocr_timetable_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/timetable_file_picker.dart';
import 'package:sgu_box/features/timetable/data/importers/wakeup_parser.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';
import 'package:sgu_box/features/timetable/presentation/import_hub_page.dart';

const _export = '''
{"name":"默认作息"}
[{"node":1,"startTime":"08:00"}]
{"maxWeek":20}
[{"courseName":"代数","id":0}]
[{"id":0,"day":4,"startNode":3,"step":2,"startWeek":2,"endWeek":14,"type":2}]
''';

class _SchedulePicker extends TimetableFilePicker {
  @override
  Future<PickedTimetableFile?> pickFile(
      {List<String> allowedExtensions = const []}) async {
    expect(allowedExtensions, contains('wakeup_schedule'));
    return PickedTimetableFile(
      name: '秋季.wakeup_schedule',
      bytes: utf8.encode('\uFEFF$_export'),
    );
  }
}

Future<void> _open(WidgetTester tester, String title) async {
  SharedPreferences.setMockInitialValues({'sgu_box_courses_v1': '[]'});
  await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          home: ImportHubPage(
    filePicker: _SchedulePicker(),
    pickScreenshot: () async => 'schedule.jpg',
  ))));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(title));
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sgu_box/timetable_ocr');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('WakeUp 课程基础表、口令和作息配置不能生成虚构课程', () {
    expect(WakeUpParser.parse('[{"id":1,"courseName":"代数"}]'), isEmpty);
    expect(WakeUpParser.parse('分享口令为「测试」'), isEmpty);
    expect(WakeUpParser.parse('{"name":"默认作息"}'), isEmpty);
    final course =
        WakeUpParser.parse(jsonEncode({'shareData': _export})).single;
    expect(course.name, '代数');
    expect(course.parity, WeekParity.even);
    expect(course.weekday, 4);
  });

  testWidgets('WakeUp 本地文件可预览，取消预览不会写入课表', (tester) async {
    await _open(tester, '课表文件导入');
    expect(find.text('WakeUp 课表导入'), findsNothing);
    await tester.tap(find.text('选择课表文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览并导入（1 门）'));
    await tester.pumpAndSettle();
    expect(find.text('代数'), findsOneWidget);
    expect(find.textContaining('周四 第3-4节 · 2-14周 · 双周'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('当前课表已有 0 门课程'), findsOneWidget);
  });

  test('中文截图按星期分列，周次只限截图所在周，保留拆行的教室编号', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'recognize');
      expect(call.arguments['path'], 'schedule.jpg');
      return {
        'header': '第 15 周 周六',
        'cards': [
          for (int day = 2; day <= 4; day++)
            {'day': day, 'start': 3, 'end': 4, 'text': '课 程A1 ＠理工楼-A10 2'},
        ],
      };
    });
    final courses = await OcrTimetableParser.parseImage('schedule.jpg',
        engine: const NativeOcrEngine());
    expect(courses.map((c) => c.weekday), [2, 3, 4]);
    for (final c in courses) {
      expect(c.name, '课程A1');
      expect(c.location, '理工楼-A102');
      expect([c.startSection, c.endSection, c.startWeek, c.endWeek],
          [3, 4, 15, 15]);
    }
  });

  testWidgets('截图底部被截断时要求补全，校对后可预览并写入', (tester) async {
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
              'header': '第14周(非本周)',
              'cards': [
                {'day': 5, 'start': 7, 'end': null, 'text': '实验课@B201'},
              ],
            });
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final line = tester.widget<TextField>(field).controller!.text;
    expect(line, '周五 第7-?节 第14周 实验课 @B201');
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.text('覆盖导入'), findsNothing);
    await tester.enterText(field, line.replaceFirst('?', '9'));
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('周五 第7-9节 · 14-14周 · B201'), findsOneWidget);
    await tester.tap(find.text('追加导入'));
    await tester.pumpAndSettle();
    expect(find.text('当前课表已有 1 门课程'), findsOneWidget);
  });

  testWidgets('离线识别失败可重试，保留手工输入', (tester) async {
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'OCR_FAILED'));
    await _open(tester, '截图 / OCR 智能导入');
    await tester.enterText(find.byType(TextField), '手工输入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(find.textContaining('截图读取或识别失败'), findsOneWidget);
    expect(find.text('手工输入'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('关闭导入弹窗后忽略迟到的 OCR 结果', (tester) async {
    final response = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (_) => response.future);
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    response.complete({
      'lines': ['周一 第1-2节 数学']
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('当前课表已有 0 门课程'), findsOneWidget);
  });

  test('孤立 @ 结尾不污染课程名，且前置无星期草稿不会引发课程 ID 碰撞', () async {
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
              'header': '第8周',
              'cards': [
                {'day': 1, 'start': 1, 'end': 2, 'text': '高等数学@'},
              ],
            });
    final lines = await const NativeOcrEngine().recognizeLines('fake.png');
    expect(lines, ['周一 第1-2节 第8周 高等数学']);

    final courses = OcrTimetableParser.parseText(
      '无星期草稿\n1-2节\n周一 第3-4节 线性代数\n周二 第5-6节 大学英语',
    );
    expect(courses.length, 2);
    expect(courses.map((c) => c.id).toSet().length, 2);
  });

  testWidgets('网格校对支持单双周编辑，清空文本后退出网格限制', (tester) async {
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
              'header': '第10周',
              'cards': [
                {'day': 1, 'start': 1, 'end': 2, 'text': '高等数学@教一302'},
              ],
            });
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(field, '周一 第1-2节 第1-15单周 高等数学 @教一302');
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('高等数学'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    await tester.enterText(field, '');
    await tester.enterText(field, '周一 第3-4节 线性代数');
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('线性代数'), findsWidgets);
  });

  testWidgets('原生返回详细错误原因时透出展示', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(
        code: 'OCR_ENGINE_FAILED',
        message: '识别引擎异常（IllegalStateException）',
      ),
    );
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(
      find.text('截图读取或识别失败：识别引擎异常（IllegalStateException）'),
      findsOneWidget,
    );
  });

  testWidgets('5 列课表含省略号截断教室时给出非阻断提示并可正常预览导入', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'header': '第 16 周',
        'cards': [
          {'day': 2, 'start': 3, 'end': 4, 'text': '高等数学A1@科技楼-A102'},
          {'day': 5, 'start': 5, 'end': 6, 'text': 'C程序设计@西区实验教学...'},
        ],
      },
    );
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(find.textContaining('检测到省略号截断'), findsOneWidget);
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('高等数学A1'), findsWidgets);
    expect(find.textContaining('C程序设计'), findsWidgets);
    expect(find.textContaining('西区实验教学...'), findsOneWidget);
  });

  testWidgets('取消二次选图保留省略号提示，网格校对兼容中文输入法全角格式', (tester) async {
    var pickCount = 0;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'header': '第 16 周',
        'cards': [
          {'day': 5, 'start': 5, 'end': 6, 'text': 'C程序设计@西区实验教学...'},
        ],
      },
    );
    SharedPreferences.setMockInitialValues({'sgu_box_courses_v1': '[]'});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: ImportHubPage(
          pickScreenshot: () async => pickCount++ == 0 ? 'schedule.jpg' : null,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('截图 / OCR 智能导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('截图 / OCR 智能导入'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(find.textContaining('检测到省略号截断'), findsOneWidget);

    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(find.textContaining('检测到省略号截断'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField),
      '周天 第１-２节 第1～16周 高等数学\n周二 第3至4节 第1-15周(单周) 线性代数',
    );
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('高等数学'), findsWidgets);
    expect(find.textContaining('线性代数'), findsWidgets);
  });

  testWidgets('非 OCR 平台异常不透出英文系统消息', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(
        code: 'PERMISSION_DENIED',
        message: 'Raw English gallery error',
      ),
    );
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();
    expect(find.text('截图读取或识别失败，请重新选择或粘贴文字'), findsOneWidget);
    expect(find.textContaining('Raw English'), findsNothing);
  });

  testWidgets('全角 ＠ 在网格校对中正确归一化并拦截缺课程名行', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'header': '第 16 周',
        'cards': [
          {'day': 1, 'start': 1, 'end': 2, 'text': '高等数学@教一302'},
        ],
      },
    );
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();

    // 无课程名、仅全角 ＠教室 应被拦截
    await tester.enterText(find.byType(TextField), '周一 第1-2节 第1-16周 ＠教一302');
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请补全问号'), findsOneWidget);

    // 正常全角 ＠教室 应拆出独立课程名与教室
    await tester.enterText(
      find.byType(TextField),
      '周一 第1-2节 第1-16周 高等数学 ＠教一302',
    );
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.text('高等数学'), findsWidgets);
    expect(find.textContaining('教一302'), findsWidgets);
    expect(find.textContaining('＠'), findsNothing);
  });

  test('支持第15教学周表头、卡片内置周次区间及无@多行韶院教室拆分', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'header': '韶院盒子 第 15 教学周',
        'cards': [
          {'day': 1, 'start': 1, 'end': 2, 'text': '高等数学\n笃行楼A302'},
          {'day': 3, 'start': 3, 'end': 4, 'text': '数据结构\n(1-15单周)\n科技楼201'},
        ],
      },
    );
    final courses = await OcrTimetableParser.parseImage(
      'sgu_schedule.png',
      engine: const NativeOcrEngine(),
    );
    expect(courses, hasLength(2));
    expect(courses[0].name, '高等数学');
    expect(courses[0].location, '笃行楼A302');
    expect([courses[0].startWeek, courses[0].endWeek], [15, 15]);
    expect(courses[1].name, '数据结构');
    expect(courses[1].location, '科技楼201');
    expect([courses[1].startWeek, courses[1].endWeek], [1, 15]);
    expect(courses[1].parity, WeekParity.odd);
  });

  testWidgets('缺少顶部周次时支持一键批量补全第1-16周后正常预览导入', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'header': '2026-2027-1 学期课表',
        'cards': [
          {'day': 1, 'start': 1, 'end': 2, 'text': '线性代数\n理工楼B102'},
          {'day': 2, 'start': 3, 'end': 4, 'text': '大学英语@英东楼205'},
        ],
      },
    );
    await _open(tester, '截图 / OCR 智能导入');
    await tester.tap(find.text('选择课表截图'));
    await tester.pumpAndSettle();

    expect(find.text('一键补全为 第1-16周'), findsOneWidget);
    await tester.tap(find.text('一键补全为 第1-16周'));
    await tester.pumpAndSettle();

    expect(find.text('一键补全为 第1-16周'), findsNothing);
    await tester.tap(find.text('解析并预览'));
    await tester.pumpAndSettle();
    expect(find.text('线性代数'), findsOneWidget);
    expect(find.textContaining('理工楼B102'), findsOneWidget);
    expect(find.text('大学英语'), findsOneWidget);
    expect(find.textContaining('英东楼205'), findsOneWidget);
  });
}
