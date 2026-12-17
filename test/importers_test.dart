import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/timetable/data/importers/chaoxing_timetable_script.dart';
import 'package:sgu_box/features/timetable/data/importers/excel_timetable_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/ics_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/ocr_timetable_parser.dart';
import 'package:sgu_box/features/timetable/data/importers/timetable_file_picker.dart';
import 'package:sgu_box/features/timetable/data/importers/wakeup_parser.dart';
import 'package:sgu_box/features/timetable/data/timetable_repository.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';
import 'package:sgu_box/features/timetable/presentation/import_hub_page.dart';

class _FakeFilePicker extends TimetableFilePicker {
  const _FakeFilePicker(this.file);

  final PickedTimetableFile? file;

  @override
  Future<PickedTimetableFile?> pickFile({
    List<String> allowedExtensions = const [],
  }) async =>
      file;
}

/// 构造真实可解压的 OOXML .xlsx 字节流用于端到端解析测试
Uint8List _buildTestXlsx(List<List<String>> rows) {
  final sharedStrings = <String>[];
  final stringIndex = <String, int>{};

  int intern(String value) {
    return stringIndex.putIfAbsent(value, () {
      sharedStrings.add(value);
      return sharedStrings.length - 1;
    });
  }

  String escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  String colName(int c) {
    var n = c + 1;
    final chars = <int>[];
    while (n > 0) {
      final rem = (n - 1) % 26;
      chars.insert(0, 65 + rem);
      n = (n - 1) ~/ 26;
    }
    return String.fromCharCodes(chars);
  }

  final sheetBuf = StringBuffer()
    ..write(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetData>',
    );

  for (var r = 0; r < rows.length; r++) {
    sheetBuf.write('<row r="${r + 1}">');
    final row = rows[r];
    for (var c = 0; c < row.length; c++) {
      final cell = row[c];
      if (cell.isEmpty) continue;
      final idx = intern(cell);
      sheetBuf.write('<c r="${colName(c)}${r + 1}" t="s"><v>$idx</v></c>');
    }
    sheetBuf.write('</row>');
  }
  sheetBuf.write('</sheetData></worksheet>');

  final sstBuf = StringBuffer()
    ..write(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'count="${sharedStrings.length}" uniqueCount="${sharedStrings.length}">',
    );
  for (final s in sharedStrings) {
    sstBuf.write('<si><t xml:space="preserve">${escapeXml(s)}</t></si>');
  }
  sstBuf.write('</sst>');

  const workbookXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets>'
      '</workbook>';

  const relsXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '</Relationships>';

  final archive = Archive();
  void addTextFile(String name, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  }

  addTextFile('xl/workbook.xml', workbookXml);
  addTextFile('xl/_rels/workbook.xml.rels', relsXml);
  addTextFile('xl/sharedStrings.xml', sstBuf.toString());
  addTextFile('xl/worksheets/sheet1.xml', sheetBuf.toString());

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// 构造真实 OLE2 CFBF + BIFF8 .xls 二进制字节流用于验证原版强智教务 .xls 解析
Uint8List _buildTestBiff8Xls(List<List<String>> rows) {
  final wb = BytesBuilder();

  void writeRecord(int opcode, List<int> payload) {
    final hdr = ByteData(4)
      ..setUint16(0, opcode, Endian.little)
      ..setUint16(2, payload.length, Endian.little);
    wb.add(hdr.buffer.asUint8List());
    wb.add(payload);
  }

  final sst = <String>[];
  final sstIdx = <String, int>{};
  int intern(String s) => sstIdx.putIfAbsent(s, () {
        sst.add(s);
        return sst.length - 1;
      });

  for (final row in rows) {
    for (final cell in row) {
      if (cell.isNotEmpty) intern(cell);
    }
  }

  // Workbook Globals BOF (type 0x0005)
  final bofGlobal = ByteData(16)
    ..setUint16(0, 0x0600, Endian.little)
    ..setUint16(2, 0x0005, Endian.little);
  writeRecord(0x0809, bofGlobal.buffer.asUint8List());

  // SST (0x00FC) with UTF-16LE strings
  final sstPayload = BytesBuilder();
  final sstHeader = ByteData(8)
    ..setUint32(0, sst.length, Endian.little)
    ..setUint32(4, sst.length, Endian.little);
  sstPayload.add(sstHeader.buffer.asUint8List());
  for (final s in sst) {
    final units = s.codeUnits;
    final rec = ByteData(3 + units.length * 2)
      ..setUint16(0, units.length, Endian.little)
      ..setUint8(2, 0x01); // UTF-16LE
    for (var i = 0; i < units.length; i++) {
      rec.setUint16(3 + i * 2, units[i], Endian.little);
    }
    sstPayload.add(rec.buffer.asUint8List());
  }
  writeRecord(0x00FC, sstPayload.takeBytes());
  writeRecord(0x000A, const []); // Globals EOF

  // Worksheet BOF (type 0x0010)
  final bofSheet = ByteData(16)
    ..setUint16(0, 0x0600, Endian.little)
    ..setUint16(2, 0x0010, Endian.little);
  writeRecord(0x0809, bofSheet.buffer.asUint8List());

  for (var r = 0; r < rows.length; r++) {
    for (var c = 0; c < rows[r].length; c++) {
      final v = rows[r][c];
      if (v.isEmpty) continue;
      final labelSst = ByteData(10)
        ..setUint16(0, r, Endian.little)
        ..setUint16(2, c, Endian.little)
        ..setUint16(4, 0, Endian.little)
        ..setUint32(6, sstIdx[v]!, Endian.little);
      writeRecord(0x00FD, labelSst.buffer.asUint8List());
    }
  }
  writeRecord(0x000A, const []); // Sheet EOF

  // 打包成标准 OLE2 CFBF (512B 扇区，强制 Workbook >= 4096B 走常规 FAT 链)
  final wbBytesRaw = wb.takeBytes();
  final wbSize = wbBytesRaw.length < 4096 ? 4096 : wbBytesRaw.length;
  final wbSectors = (wbSize + 511) ~/ 512;

  // Sector 0: FAT, Sector 1: Directory, Sector 2..(2+wbSectors-1): Workbook
  final totalSectors = 2 + wbSectors;
  final out = Uint8List(512 * (1 + totalSectors));
  final bd = ByteData.sublistView(out);

  // Header
  const magic = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
  for (var i = 0; i < 8; i++) {
    out[i] = magic[i];
  }
  bd.setUint16(24, 0x003E, Endian.little);
  bd.setUint16(26, 0x0003, Endian.little);
  bd.setUint16(28, 0xFFFE, Endian.little);
  bd.setUint16(30, 9, Endian.little); // sectorShift = 512B
  bd.setUint16(32, 6, Endian.little); // miniSectorShift = 64B
  bd.setUint32(44, 1, Endian.little); // fatSectorCount
  bd.setInt32(48, 1, Endian.little); // firstDirSector = 1
  bd.setUint32(56, 4096, Endian.little); // miniStreamCutoff
  bd.setInt32(60, -2, Endian.little); // firstMiniFatSector = ENDOFCHAIN
  bd.setInt32(68, -2, Endian.little); // firstDifatSector = ENDOFCHAIN
  bd.setUint32(72, 0, Endian.little);
  for (var i = 0; i < 109; i++) {
    bd.setInt32(76 + i * 4, i == 0 ? 0 : -1, Endian.little);
  }

  // FAT sector (sector 0 -> offset 512)
  const fatBase = 512;
  for (var i = 0; i < 128; i++) {
    bd.setInt32(fatBase + i * 4, -1, Endian.little);
  }
  bd.setInt32(fatBase + 0 * 4, -3, Endian.little); // FATSECT
  bd.setInt32(fatBase + 1 * 4, -2, Endian.little); // Directory ENDOFCHAIN
  for (var i = 0; i < wbSectors; i++) {
    final sec = 2 + i;
    bd.setInt32(
      fatBase + sec * 4,
      i == wbSectors - 1 ? -2 : sec + 1,
      Endian.little,
    );
  }

  // Directory sector (sector 1 -> offset 1024)
  void writeDirEntry(int index, String name, int objType, int startSec, int size) {
    final base = 1024 + index * 128;
    for (var i = 0; i < name.length; i++) {
      bd.setUint16(base + i * 2, name.codeUnitAt(i), Endian.little);
    }
    bd.setUint16(base + 64, (name.length + 1) * 2, Endian.little);
    out[base + 66] = objType;
    bd.setInt32(base + 116, startSec, Endian.little);
    bd.setUint32(base + 120, size, Endian.little);
  }

  writeDirEntry(0, 'Root Entry', 5, -2, 0);
  writeDirEntry(1, 'Workbook', 2, 2, wbSize);

  // Workbook stream data (sector 2 -> offset 1536)
  out.setRange(1536, 1536 + wbBytesRaw.length, wbBytesRaw);
  return out;
}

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

    test('parseBytes handles UTF-8 BOM and UTF-16LE BOM .ics file payloads', () {
      const ics =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\n'
          'SUMMARY:离散数学\r\n'
          'LOCATION:科技楼-A201\r\n'
          'DESCRIPTION:教师：周敏\\n第1-16周\r\n'
          'DTSTART:20260907T080000\r\n'
          'DTEND:20260907T094000\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';

      // UTF-8 with BOM
      final utf8BomBytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(ics)]);
      final fromUtf8 = IcsParser.parseBytes(utf8BomBytes);
      expect(fromUtf8, hasLength(1));
      expect(fromUtf8.first.name, '离散数学');
      expect(fromUtf8.first.location, '科技楼-A201');
      expect(fromUtf8.first.teacher, '周敏');

      // UTF-16LE with BOM
      final utf16Bytes = BytesBuilder()..add([0xFF, 0xFE]);
      for (final unit in ics.codeUnits) {
        utf16Bytes.add([unit & 0xFF, (unit >> 8) & 0xFF]);
      }
      final fromUtf16 = IcsParser.parseBytes(utf16Bytes.takeBytes());
      expect(fromUtf16, hasLength(1));
      expect(fromUtf16.first.name, '离散数学');
    });

    test('handles WakeUp exported .ics with nested VALARM, midnight UTC UNTIL, and teacher/location splitting', () {
      const wakeupIcs = '''
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//YZune//WakeUpSchedule//EN
BEGIN:VEVENT
SUMMARY:思想道德与法治
DTSTART;TZID=Asia/Shanghai:20261002T080000
DTEND;TZID=Asia/Shanghai:20261002T094000
RRULE:FREQ=WEEKLY;UNTIL=20261022T160000Z;INTERVAL=1
LOCATION:科技楼-C306 黄艳芳未评定
DESCRIPTION:第1 - 2节\\n科技楼-C306\\n黄艳芳未评定
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=START:-PT20M
DESCRIPTION:思想道德与法治@科技楼-C306\\n
END:VALARM
END:VEVENT
BEGIN:VEVENT
SUMMARY:高等数学A1
DTSTART;TZID=Asia/Shanghai:20261002T144000
DTEND;TZID=Asia/Shanghai:20261002T162000
RRULE:FREQ=WEEKLY;UNTIL=20261008T160000Z;INTERVAL=1
LOCATION:科技楼-A302 郭树敏副教授
DESCRIPTION:第5 - 6节\\n科技楼-A302\\n郭树敏副教授
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=START:-PT20M
DESCRIPTION:高等数学A1@科技楼-A302\\n
END:VALARM
END:VEVENT
BEGIN:VEVENT
SUMMARY:军事理论
DTSTART;TZID=Asia/Shanghai:20261016T164000
DTEND;TZID=Asia/Shanghai:20261016T211000
RRULE:FREQ=WEEKLY;UNTIL=20261217T160000Z;INTERVAL=1
LOCATION:南2-D402 兰富元助教（高校）
DESCRIPTION:第7 - 10节\\n南2-D402\\n兰富元助教（高校）
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=START:-PT20M
DESCRIPTION:军事理论@南2-D402\\n
END:VALARM
END:VEVENT
END:VCALENDAR
''';
      final courses = IcsParser.parse(
        wakeupIcs,
        semesterStart: DateTime(2026, 9, 7),
      );
      expect(courses, hasLength(3));

      expect(courses[0].name, '思想道德与法治');
      expect(courses[0].weekday, 5);
      expect(courses[0].startSection, 1);
      expect(courses[0].endSection, 2);
      expect(courses[0].startWeek, 4);
      expect(courses[0].endWeek, 6);
      expect(courses[0].location, '科技楼-C306');
      expect(courses[0].teacher, '黄艳芳');

      expect(courses[1].name, '高等数学A1');
      expect(courses[1].weekday, 5);
      expect(courses[1].startSection, 5);
      expect(courses[1].endSection, 6);
      expect(courses[1].startWeek, 4);
      expect(courses[1].endWeek, 4);
      expect(courses[1].location, '科技楼-A302');
      expect(courses[1].teacher, '郭树敏');

      expect(courses[2].name, '军事理论');
      expect(courses[2].weekday, 5);
      expect(courses[2].startSection, 7);
      expect(courses[2].endSection, 10);
      expect(courses[2].startWeek, 6);
      expect(courses[2].endWeek, 14);
      expect(courses[2].location, '南2-D402');
      expect(courses[2].teacher, '兰富元');
    });
  });

  group('ExcelTimetableParser', () {
    final sguRealStudentGrid = <List<String>>[
      ['韶关学院 傅嘉伟 学生个人课表'],
      ['学年学期：2026-2027-1 班级：26数据科学与大数据技术02 学院：信息工程学院 打印日期：2026-11-04'],
      ['', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'],
      [
        '第一大节',
        '',
        '',
        '\n思想道德与法治\n黄艳芳(未评定)\n4-16[周]\n科技楼-C306\n分组名：无\n选课人数：53\n',
        '\nC程序设计\n梁莹(副教授)\n4-14[周]\n科技楼-C307\n分组名：无\n选课人数：62\n',
        '\n思想道德与法治\n黄艳芳(未评定)\n4-6[周]\n科技楼-C306\n分组名：无\n选课人数：53\n\n大数据导论\n梁莹(副教授)\n7-14[周]\n科技楼-C308\n分组名：无\n选课人数：53\n',
        '',
        '',
      ],
      [
        '第二大节',
        '',
        '\n高等数学A1\n郭树敏(副教授)\n4-16[周]\n科技楼-A102\n分组名：无\n选课人数：109\n',
        '\n高等数学A1\n郭树敏(副教授)\n4-16[周]\n科技楼-A102\n分组名：无\n选课人数：109\n',
        '\n高等数学A1\n郭树敏(副教授)\n4-16[周]\n科技楼-A203\n分组名：无\n选课人数：109\n',
        '',
        '',
        '',
      ],
      ['中  午', '', '', '', '', '', '', ''],
      [
        '第三大节',
        '\n职业生涯规划\n余嘉颖(未评定)\n6-9[周]\n科技楼-C404\n分组名：无\n选课人数：53\n',
        '\n大学英语A1\n杨月粉(讲师（高校）)\n4-16[周]\n科技楼-A302\n分组名：26B31\n选课人数：73\n',
        '',
        '\n大学英语A1\n杨月粉(讲师（高校）)\n4-16[周]\n科技楼-A302\n分组名：26B31\n选课人数：73\n',
        '\n高等数学A1\n郭树敏(副教授)\n4[周]\n科技楼-A302\n分组名：无\n选课人数：109\n\nC程序设计\n梁莹(副教授)\n9-16[周]\n西区实验教学综合楼-A305\n分组名：无\n选课人数：62\n',
        '',
        '',
      ],
      [
        '第四大节',
        '',
        '\nC程序设计\n梁莹(副教授)\n4-16[周]\n科技楼-C408\n分组名：无\n选课人数：62\n',
        '',
        '\n大学体育1\n何福根(讲师（高校）)\n4-17[周]\n北区篮球场\n分组名：身体素质训练\n选课人数：53\n',
        '\n军事理论\n兰富元(助教（高校）)\n6-14[周]\n南2-D402\n分组名：无\n选课人数：215\n',
        '',
        '',
      ],
      [
        '第五大节',
        '',
        '\n大学生心理健康教育\n杨炜成(助教（高校）)\n5-9[周]\n科技楼-A402\n分组名：无\n选课人数：107\n',
        '',
        '',
        '\n军事理论\n兰富元(助教（高校）)\n6-14[周]\n南2-D402\n分组名：无\n选课人数：215\n',
        '',
        '',
      ],
      ['', '备注：军事技能 黄韬 2-3周;C程序设计 梁莹 9-16周;'],
    ];

    test('parses real Shaoguan University .xlsx student timetable accurately (17 entries)', () {
      final xlsxBytes = _buildTestXlsx(sguRealStudentGrid);
      final courses = ExcelTimetableParser.parseBytes(
        xlsxBytes,
        fileName: '学生个人课表.xlsx',
      );

      expect(courses, hasLength(17));

      // 校验周五第一大节单格双课程拆分
      final friSec1 = courses
          .where((c) => c.weekday == 5 && c.startSection == 1 && c.endSection == 2)
          .toList();
      expect(friSec1, hasLength(2));
      expect(friSec1[0].name, '思想道德与法治');
      expect(friSec1[0].teacher, '黄艳芳');
      expect(friSec1[0].startWeek, 4);
      expect(friSec1[0].endWeek, 6);
      expect(friSec1[0].location, '科技楼-C306');
      expect(friSec1[1].name, '大数据导论');
      expect(friSec1[1].teacher, '梁莹');
      expect(friSec1[1].startWeek, 7);
      expect(friSec1[1].endWeek, 14);
      expect(friSec1[1].location, '科技楼-C308');

      // 校验「中  午」行被跳过，第三大节精准映射为 5-6 节且含单周 4[周]
      final friSec3 = courses
          .where((c) => c.weekday == 5 && c.startSection == 5 && c.endSection == 6)
          .toList();
      expect(friSec3, hasLength(2));
      expect(friSec3[0].name, '高等数学A1');
      expect(friSec3[0].teacher, '郭树敏');
      expect(friSec3[0].startWeek, 4);
      expect(friSec3[0].endWeek, 4);
      expect(friSec3[0].location, '科技楼-A302');
      expect(friSec3[1].name, 'C程序设计');
      expect(friSec3[1].startWeek, 9);
      expect(friSec3[1].endWeek, 16);
      expect(friSec3[1].location, '西区实验教学综合楼-A305');

      // 校验嵌套括号职称清理：杨月粉(讲师（高校）) -> 杨月粉
      final english = courses.firstWhere((c) => c.name == '大学英语A1');
      expect(english.teacher, '杨月粉');
      expect(english.location, '科技楼-A302');

      // 校验备注行未误解析为课程
      expect(courses.any((c) => c.name.contains('备注') || c.name.contains('军事技能')), isFalse);

      // 校验同名课程共享相同配色索引
      final mathColors =
          courses.where((c) => c.name == '高等数学A1').map((c) => c.colorIndex).toSet();
      expect(mathColors, hasLength(1));
    });

    test('parses binary BIFF8 .xls (OLE2) workbook accurately', () {
      final xlsBytes = _buildTestBiff8Xls(sguRealStudentGrid);
      final courses = ExcelTimetableParser.parseBytes(
        xlsBytes,
        fileName: '学生个人课表.xls',
      );
      expect(courses, hasLength(17));
      expect(
        courses.any(
          (c) =>
              c.name == '大学体育1' &&
              c.teacher == '何福根' &&
              c.location == '北区篮球场' &&
              c.weekday == 4 &&
              c.startSection == 7 &&
              c.endSection == 8 &&
              c.startWeek == 4 &&
              c.endWeek == 17,
        ),
        isTrue,
      );
    });

    test('parses HTML-disguised .xls and multi-segment odd/even weeks', () {
      const htmlXls = '''
<html><body><table>
  <tr><th>节次</th><th>星期一</th><th>星期二</th><th>星期三</th></tr>
  <tr>
    <td>第一大节</td>
    <td>数据结构<br/>林老师(教授)<br/>1-5,7-15[单周]<br/>英东信息楼-401</td>
    <td></td>
    <td></td>
  </tr>
</table></body></html>
''';
      final courses = ExcelTimetableParser.parseBytes(
        Uint8List.fromList(utf8.encode(htmlXls)),
        fileName: 'export.xls',
      );
      expect(courses, hasLength(2));
      expect(courses[0].name, '数据结构');
      expect(courses[0].teacher, '林老师');
      expect(courses[0].startWeek, 1);
      expect(courses[0].endWeek, 5);
      expect(courses[0].parity, WeekParity.odd);
      expect(courses[1].startWeek, 7);
      expect(courses[1].endWeek, 15);
      expect(courses[1].parity, WeekParity.odd);
    });

    test('parses flat list table (.xlsx / .csv) with column headers', () {
      const csv = '''
课程名称,星期,节次,周次,单双周,教室,教师
操作系统原理,周三,5-6节,1-16周,,英东信息楼401,黄老师
形势与政策,4,7-8,2-14周,双周,大礼堂101,张老师
''';
      final courses = ExcelTimetableParser.parseBytes(
        Uint8List.fromList(utf8.encode(csv)),
        fileName: 'my_courses.csv',
      );
      expect(courses, hasLength(2));
      expect(courses[0].name, '操作系统原理');
      expect(courses[0].weekday, 3);
      expect(courses[0].startSection, 5);
      expect(courses[0].endSection, 6);
      expect(courses[0].location, '英东信息楼401');
      expect(courses[0].teacher, '黄老师');

      expect(courses[1].name, '形势与政策');
      expect(courses[1].weekday, 4);
      expect(courses[1].startSection, 7);
      expect(courses[1].endSection, 8);
      expect(courses[1].startWeek, 2);
      expect(courses[1].endWeek, 14);
      expect(courses[1].parity, WeekParity.even);
    });
  });

  group('TimetableRepository WebVPN deprecation', () {
    test('falls back to default campus URL when legacy WebVPN URL was saved', () async {
      SharedPreferences.setMockInitialValues({
        'sgu_box_jw_url_v1': 'https://webvpn.sgu.edu.cn/users/sign_in',
      });
      final repo = TimetableRepository();
      final url = await repo.loadJwUrl();
      expect(url, TimetableRepository.defaultJwUrl);
    });
  });

  group('ImportHubPage file import UI', () {
    testWidgets('supports submitting an .ics file directly in ICS import sheet', (tester) async {
      SharedPreferences.setMockInitialValues({});
      const sampleIcs =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\n'
          'SUMMARY:软件工程\r\n'
          'LOCATION:科技楼-B204\r\n'
          'DESCRIPTION:教师：陈伟\\n第1-16周\r\n'
          'DTSTART:20260907T080000\r\n'
          'DTEND:20260907T094000\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';
      final fakePicker = _FakeFilePicker(
        PickedTimetableFile(
          name: 'sgu_schedule.ics',
          bytes: Uint8List.fromList(utf8.encode(sampleIcs)),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ImportHubPage(filePicker: fakePicker),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('ICS 日历导入'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('选择 .ics 文件'));
      await tester.pumpAndSettle();

      expect(find.textContaining('sgu_schedule.ics'), findsOneWidget);
      expect(find.text('预览并导入（1 门）'), findsOneWidget);
    });

    testWidgets('supports submitting an .xlsx file in standalone Excel import sheet', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final xlsxBytes = _buildTestXlsx([
        ['', '星期一', '星期二', '星期三'],
        ['第一大节', '\n高等数学A1\n郭树敏(副教授)\n4-16[周]\n科技楼-A102\n', '', ''],
      ]);
      final fakePicker = _FakeFilePicker(
        PickedTimetableFile(name: '个人课表.xlsx', bytes: xlsxBytes),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ImportHubPage(filePicker: fakePicker),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Excel 表格课表导入'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('选择 Excel 文件（.xlsx / .xls）'));
      await tester.pumpAndSettle();

      expect(find.textContaining('个人课表.xlsx'), findsOneWidget);
      expect(find.text('预览并导入（1 门）'), findsOneWidget);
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
