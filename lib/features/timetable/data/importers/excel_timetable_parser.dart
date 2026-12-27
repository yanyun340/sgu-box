import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../../domain/course_model.dart';

/// Excel 表格课表解析器
///
/// 支持解析：
/// 1. 标准 `.xlsx` (OOXML ZIP)
/// 2. 教务系统常见导出的 `.xls` (BIFF8 OLE2 二进制格式 & HTML 伪装 `.xls`)
/// 3. `.csv` / `.tsv` 文本表格
///
/// 布局自动识别：
/// - 优先识别**矩阵课表**（如韶关学院强智教务「学生个人课表」：第一~五大节 × 星期一~星期日，
///   自动跳过「中 午」「备注：」行，支持单格多门课程、单周 `4[周]`、`4-16[周]`、多段周次与职称清理）。
/// - 若非矩阵课表，自动回退识别**清单式课表**（按表头映射课程名/星期/节次/周次/单双周/教室/教师）。
class ExcelTimetableParser {
  ExcelTimetableParser._();

  static const int _paletteSize = 7;

  /// 解析从文件系统读取的 Excel / CSV 原始字节
  static List<Course> parseBytes(
    Uint8List bytes, {
    String? fileName,
  }) {
    if (bytes.isEmpty) return const [];
    final grid = decodeToGrid(bytes, fileName: fileName);
    if (grid.isEmpty) return const [];
    return parseGrid(grid);
  }

  /// 将 `.xlsx` / `.xls` (BIFF8 或 HTML) / `.csv` 字节解码为二维字符串表格
  static List<List<String>> decodeToGrid(
    Uint8List bytes, {
    String? fileName,
  }) {
    if (bytes.isEmpty) return const [];

    // 1. OOXML .xlsx (ZIP magic: PK\x03\x04)
    if (_startsWith(bytes, const [0x50, 0x4B, 0x03, 0x04])) {
      try {
        return _XlsxReader.readFirstSheet(bytes);
      } catch (_) {
        // 明确为二进制 ZIP 容器，解析失败时不回退到 CSV 文本解析，避免输出乱码行
        return const [];
      }
    }

    // 2. Binary BIFF8 .xls (OLE2 CFBF magic: D0 CF 11 E0 A1 B1 1A E1)
    if (_startsWith(
      bytes,
      const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1],
    )) {
      try {
        return _Biff8XlsReader.readFirstSheet(bytes);
      } catch (_) {
        // 明确为 OLE2 二进制容器，解析失败时不回退到 CSV 文本解析
        return const [];
      }
    }

    // 3. HTML 伪装 .xls 或纯文本 CSV / TSV
    final text = _decodeTextBytes(bytes);
    if (text.trim().isEmpty) return const [];

    final lower = text.toLowerCase();
    if (lower.contains('<table') && lower.contains('<tr')) {
      final htmlRows = _HtmlTableReader.readFirstTable(text);
      if (htmlRows.isNotEmpty) return htmlRows;
    }

    final ext = (fileName ?? '').toLowerCase();
    if (ext.endsWith('.csv') ||
        ext.endsWith('.tsv') ||
        ext.endsWith('.txt') ||
        text.contains(',') ||
        text.contains('\t')) {
      return _CsvReader.read(text);
    }

    return const [];
  }

  /// 从二维表格数据中自动识别矩阵课表或清单式课表并解析为课程列表
  static List<Course> parseGrid(List<List<String>> rows) {
    if (rows.isEmpty) return const [];

    final matrixCourses = _parseMatrixGrid(rows);
    if (matrixCourses.isNotEmpty) {
      return matrixCourses;
    }

    return _parseListGrid(rows);
  }

  // ---------------------------------------------------------------------------
  // 布局一：矩阵课表解析（韶关学院 / 强智教务标准个人课表）
  // ---------------------------------------------------------------------------

  static List<Course> _parseMatrixGrid(List<List<String>> rows) {
    int? headerRowIdx;
    Map<int, int> weekdayCols = const {};

    final scanLimit = rows.length < 15 ? rows.length : 15;
    for (var r = 0; r < scanLimit; r++) {
      final mapping = <int, int>{};
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        final wd = _parseWeekdayHeader(row[c]);
        if (wd != null && !mapping.containsValue(wd)) {
          mapping[c] = wd;
        }
      }
      if (mapping.length >= 3) {
        headerRowIdx = r;
        weekdayCols = mapping;
        break;
      }
    }

    if (headerRowIdx == null || weekdayCols.isEmpty) return const [];

    final minWeekdayCol = weekdayCols.keys.reduce((a, b) => a < b ? a : b);
    final results = <Course>[];
    final colorMap = <String, int>{};
    final seenKeys = <String>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    var validSectionRowIdx = 0;

    for (var r = headerRowIdx + 1; r < rows.length; r++) {
      final row = rows[r];
      if (row.every((cell) => cell.trim().isEmpty)) continue;

      // 合并星期列左侧的标签列（如「第一大节」「中  午」）
      final labelParts = <String>[];
      for (var c = 0; c < minWeekdayCol && c < row.length; c++) {
        final v = _cleanInline(row[c]);
        if (v.isNotEmpty) labelParts.add(v);
      }
      final rowLabel = labelParts.join(' ');

      // 跳过备注行 / 说明行（如第 10 行：A10 为空，B10 为「备注：军事技能...」）
      final firstNonEmpty = row
          .map(_cleanInline)
          .firstWhere((e) => e.isNotEmpty, orElse: () => '');
      if (_isRemarkOrFooterRow(rowLabel, firstNonEmpty)) {
        continue;
      }

      final secRange = _parseSectionRange(rowLabel, validSectionRowIdx);
      if (secRange == null) {
        // 如「中  午」「午休」等非上课行
        continue;
      }
      validSectionRowIdx++;

      for (final entry in weekdayCols.entries) {
        final colIdx = entry.key;
        final weekday = entry.value;
        if (colIdx >= row.length) continue;

        final rawCell = row[colIdx];
        if (rawCell.trim().length < 2) continue;

        final blocks = _splitCellIntoCourseBlocks(rawCell);
        for (final blockLines in blocks) {
          final parsed = _parseCourseBlock(blockLines);
          if (parsed == null) continue;

          final weekSegs = _parseWeekSegments(parsed.weekText);
          final colorIndex = colorMap.putIfAbsent(
            parsed.name,
            () => colorMap.length % _paletteSize,
          );

          for (final wk in weekSegs) {
            final dedupKey =
                '${parsed.name}|$weekday|${secRange.$1}|${secRange.$2}|${wk.startWeek}|${wk.endWeek}|${wk.parity.name}';
            if (!seenKeys.add(dedupKey)) continue;

            results.add(
              Course(
                id: 'xls_${baseTs}_${results.length}',
                name: parsed.name,
                teacher: parsed.teacher,
                location: parsed.location,
                weekday: weekday,
                startSection: secRange.$1,
                endSection: secRange.$2,
                startWeek: wk.startWeek,
                endWeek: wk.endWeek,
                parity: wk.parity,
                colorIndex: colorIndex,
              ),
            );
          }
        }
      }
    }

    return results;
  }

  /// 将单个矩阵单元格拆分为多个课程文本块
  ///
  /// 强智教务导出规则：
  /// - 同一格内多门课通常以空行 `\n\n` 或 `-----` / `=====` 分隔；
  /// - 若某些导出未留空行，也可通过「选课人数：xx」收尾行自动切块。
  static List<List<String>> _splitCellIntoCourseBlocks(String rawCell) {
    final normalized = rawCell
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ');

    final blocks = <List<String>>[];
    var current = <String>[];

    void flush() {
      if (current.isNotEmpty) {
        blocks.add(List<String>.from(current));
        current.clear();
      }
    }

    final rawLines = normalized.split('\n');
    for (final rawLine in rawLines) {
      final line = rawLine.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (line.isEmpty || RegExp(r'^[-=_]{3,}$').hasMatch(line)) {
        flush();
        continue;
      }

      // 容错：若前一条已经是周次+教室并出现「选课人数：」结尾且未空行，遇到新课程名自动分块
      if (current.isNotEmpty &&
          RegExp(r'^选课人数\s*[:：]').hasMatch(current.last) &&
          !_isNoiseLine(line)) {
        flush();
      }

      current.add(line);
    }
    flush();

    return blocks;
  }

  static _ParsedCellCourse? _parseCourseBlock(List<String> lines) {
    final cleaned = lines.where((l) => l.isNotEmpty).toList();
    if (cleaned.isEmpty) return null;

    // 过滤纯说明/噪声块
    final contentLines = cleaned.where((l) => !_isNoiseLine(l)).toList();
    if (contentLines.isEmpty) return null;

    final name = contentLines.first;
    if (name.isEmpty ||
        _isWeekLine(name) ||
        RegExp(r'^(备注|说明|注)\s*[:：]').hasMatch(name)) {
      return null;
    }
    // 只有单独一行且不含时间/周次信息时，跳过以免把杂项标题误当课程
    if (contentLines.length < 2) return null;

    var teacher = '';
    var weekText = '';
    var location = '';

    for (var i = 1; i < contentLines.length; i++) {
      final ln = contentLines[i];
      if (weekText.isEmpty && _isWeekLine(ln)) {
        weekText = ln;
        continue;
      }
      if (teacher.isEmpty &&
          (_isTeacherLine(ln) ||
              (i == 1 &&
                  ln.length <= 18 &&
                  !RegExp(r'\d').hasMatch(ln) &&
                  !_isLocationLine(ln)))) {
        teacher = _cleanTeacherName(ln);
        continue;
      }
      if (location.isEmpty && !_isWeekLine(ln) && !_isTeacherLine(ln)) {
        location = ln;
      }
    }

    return _ParsedCellCourse(
      name: _truncate(name, 40),
      teacher: _truncate(teacher, 24),
      location: _truncate(location, 40),
      weekText: weekText.isNotEmpty ? weekText : contentLines.skip(1).join(' '),
    );
  }

  // ---------------------------------------------------------------------------
  // 布局二：清单式 Excel 表格解析（表头列映射）
  // ---------------------------------------------------------------------------

  static List<Course> _parseListGrid(List<List<String>> rows) {
    int? headerRowIdx;
    int? nameCol;
    int? weekdayCol;
    int? sectionCol;
    int? startSectionCol;
    int? endSectionCol;
    int? weekCol;
    int? startWeekCol;
    int? endWeekCol;
    int? parityCol;
    int? locationCol;
    int? teacherCol;

    final scanLimit = rows.length < 10 ? rows.length : 10;
    for (var r = 0; r < scanLimit; r++) {
      final row = rows[r];
      int? cName;
      int? cWeekday;
      int? cSection;
      int? cStartSec;
      int? cEndSec;
      int? cWeek;
      int? cStartWk;
      int? cEndWk;
      int? cParity;
      int? cLocation;
      int? cTeacher;

      for (var c = 0; c < row.length; c++) {
        final h = _cleanInline(row[c]).replaceAll(' ', '').toLowerCase();
        if (h.isEmpty) continue;

        if (cName == null &&
            (h == '课程' ||
                h == '课程名' ||
                h == '课程名称' ||
                h == '科目' ||
                h == 'course' ||
                h == 'coursename' ||
                h == 'name')) {
          cName = c;
        } else if (cWeekday == null &&
            (h.contains('星期') ||
                h.contains('周几') ||
                h == 'day' ||
                h == 'weekday')) {
          cWeekday = c;
        } else if (cStartSec == null &&
            (h.contains('开始节') ||
                h.contains('起始节') ||
                h == 'startsection' ||
                h == 'startnode')) {
          cStartSec = c;
        } else if (cEndSec == null &&
            (h.contains('结束节') ||
                h.contains('终止节') ||
                h == 'endsection' ||
                h == 'endnode')) {
          cEndSec = c;
        } else if (cSection == null &&
            (h.contains('节次') ||
                h == '节数' ||
                h == '时间' ||
                h == 'section' ||
                h == 'sections')) {
          cSection = c;
        } else if (cStartWk == null &&
            (h.contains('开始周') ||
                h.contains('起始周') ||
                h == 'startweek')) {
          cStartWk = c;
        } else if (cEndWk == null &&
            (h.contains('结束周') ||
                h.contains('终止周') ||
                h == 'endweek')) {
          cEndWk = c;
        } else if (cParity == null &&
            (h.contains('单双') || h == '周类型' || h == 'parity')) {
          cParity = c;
        } else if (cWeek == null &&
            (h.contains('周次') || h == '周数' || h == 'weeks' || h == 'week')) {
          cWeek = c;
        } else if (cLocation == null &&
            (h.contains('教室') ||
                h.contains('地点') ||
                h.contains('场地') ||
                h == 'room' ||
                h == 'location')) {
          cLocation = c;
        } else if (cTeacher == null &&
            (h.contains('教师') ||
                h.contains('老师') ||
                h.contains('主讲') ||
                h == 'teacher')) {
          cTeacher = c;
        }
      }

      final hasTimeCol = cWeekday != null || cSection != null || cStartSec != null;
      if (cName != null && hasTimeCol) {
        headerRowIdx = r;
        nameCol = cName;
        weekdayCol = cWeekday;
        sectionCol = cSection;
        startSectionCol = cStartSec;
        endSectionCol = cEndSec;
        weekCol = cWeek;
        startWeekCol = cStartWk;
        endWeekCol = cEndWk;
        parityCol = cParity;
        locationCol = cLocation;
        teacherCol = cTeacher;
        break;
      }
    }

    if (headerRowIdx == null || nameCol == null) return const [];

    final results = <Course>[];
    final colorMap = <String, int>{};
    final seenKeys = <String>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    String cellAt(List<String> row, int? idx) {
      if (idx == null || idx < 0 || idx >= row.length) return '';
      return _cleanInline(row[idx]);
    }

    for (var r = headerRowIdx + 1; r < rows.length; r++) {
      final row = rows[r];
      final name = cellAt(row, nameCol);
      if (name.isEmpty) continue;

      final weekdayRaw = cellAt(row, weekdayCol);
      final weekday = _parseWeekdayValue(weekdayRaw);
      if (weekday == null) continue;

      int startSection = 1;
      int endSection = 2;
      final startSecVal = int.tryParse(cellAt(row, startSectionCol));
      final endSecVal = int.tryParse(cellAt(row, endSectionCol));
      if (startSecVal != null) {
        startSection = startSecVal.clamp(1, 12);
        endSection = (endSecVal ?? startSection).clamp(startSection, 12);
      } else {
        final secText = cellAt(row, sectionCol);
        final parsedSec = _parseSectionRange(secText, 0, allowSingleNumber: true);
        if (parsedSec == null) continue;
        startSection = parsedSec.$1;
        endSection = parsedSec.$2;
      }

      final parityCell = cellAt(row, parityCol);
      final explicitParity = _parseParityWord(parityCell);

      List<_WeekSegment> weekSegs;
      final startWkVal = int.tryParse(cellAt(row, startWeekCol));
      final endWkVal = int.tryParse(cellAt(row, endWeekCol));
      if (startWkVal != null) {
        final s = startWkVal.clamp(1, 25);
        final e = (endWkVal ?? s).clamp(s, 25);
        weekSegs = [
          _WeekSegment(
            startWeek: s,
            endWeek: e,
            parity: explicitParity ?? WeekParity.all,
          ),
        ];
      } else {
        final wkText = cellAt(row, weekCol);
        weekSegs = _parseWeekSegments(
          wkText,
          overrideParity: explicitParity,
        );
      }

      final location = _truncate(cellAt(row, locationCol), 40);
      final teacher = _truncate(_cleanTeacherName(cellAt(row, teacherCol)), 24);
      final colorIndex = colorMap.putIfAbsent(
        name,
        () => colorMap.length % _paletteSize,
      );

      for (final wk in weekSegs) {
        final dedupKey =
            '$name|$weekday|$startSection|$endSection|${wk.startWeek}|${wk.endWeek}|${wk.parity.name}';
        if (!seenKeys.add(dedupKey)) continue;

        results.add(
          Course(
            id: 'xls_${baseTs}_${results.length}',
            name: _truncate(name, 40),
            teacher: teacher,
            location: location,
            weekday: weekday,
            startSection: startSection,
            endSection: endSection,
            startWeek: wk.startWeek,
            endWeek: wk.endWeek,
            parity: wk.parity,
            colorIndex: colorIndex,
          ),
        );
      }
    }

    return results;
  }

  // ---------------------------------------------------------------------------
  // 字段识别与归一化工具
  // ---------------------------------------------------------------------------

  static String _cleanInline(String s) {
    return s
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _truncate(String s, int maxLen) {
    if (s.length <= maxLen) return s;
    return s.substring(0, maxLen);
  }

  static bool _isRemarkOrFooterRow(String rowLabel, String firstNonEmpty) {
    final compactLabel = rowLabel.replaceAll(RegExp(r'\s+'), '');
    final compactFirst = firstNonEmpty.replaceAll(RegExp(r'\s+'), '');
    if (RegExp(r'^(备注|说明|注|合计|总计|打印日期)').hasMatch(compactLabel)) {
      return true;
    }
    if (compactLabel.isEmpty &&
        RegExp(r'^(备注|说明|注|合计|总计|打印日期)\s*[:：]?').hasMatch(compactFirst)) {
      return true;
    }
    return false;
  }

  static int? _parseWeekdayHeader(String raw) {
    final t = _cleanInline(raw).replaceAll(' ', '');
    if (t.isEmpty || t.length > 12) return null;

    const map = {
      '星期一': 1, '周一': 1, '礼拜一': 1, '星期1': 1, '周1': 1, 'mon': 1, 'monday': 1,
      '星期二': 2, '周二': 2, '礼拜二': 2, '星期2': 2, '周2': 2, 'tue': 2, 'tuesday': 2,
      '星期三': 3, '周三': 3, '礼拜三': 3, '星期3': 3, '周3': 3, 'wed': 3, 'wednesday': 3,
      '星期四': 4, '周四': 4, '礼拜四': 4, '星期4': 4, '周4': 4, 'thu': 4, 'thursday': 4,
      '星期五': 5, '周五': 5, '礼拜五': 5, '星期5': 5, '周5': 5, 'fri': 5, 'friday': 5,
      '星期六': 6, '周六': 6, '礼拜六': 6, '星期6': 6, '周6': 6, 'sat': 6, 'saturday': 6,
      '星期日': 7, '星期天': 7, '周日': 7, '周天': 7, '礼拜日': 7, '礼拜天': 7,
      '星期7': 7, '周7': 7, 'sun': 7, 'sunday': 7,
    };
    final lower = t.toLowerCase();
    if (map.containsKey(lower)) return map[lower];

    for (final entry in map.entries) {
      if (entry.key.length >= 2 && lower.startsWith(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }

  static int? _parseWeekdayValue(String raw) {
    final header = _parseWeekdayHeader(raw);
    if (header != null) return header;

    final numVal = int.tryParse(raw.trim());
    if (numVal != null && numVal >= 1 && numVal <= 7) {
      return numVal;
    }
    return null;
  }

  static (int, int)? _parseSectionRange(
    String label,
    int fallbackIndex, {
    bool allowSingleNumber = false,
  }) {
    final t = _cleanInline(label).replaceAll(' ', '');
    if (t.isEmpty) {
      if (allowSingleNumber) return null;
      final base = (fallbackIndex * 2 + 1).clamp(1, 11);
      return (base, (base + 1).clamp(base, 12));
    }

    if (RegExp(r'(中午|午休|备注|说明|合计)').hasMatch(t) &&
        !RegExp(r'大节|第?\d+[-~]\d+').hasMatch(t)) {
      return null;
    }

    const bigMap = {
      '一': (1, 2), '1': (1, 2),
      '二': (3, 4), '2': (3, 4),
      '三': (5, 6), '3': (5, 6),
      '四': (7, 8), '4': (7, 8),
      '五': (9, 10), '5': (9, 10),
      '六': (11, 12), '6': (11, 12),
    };
    final bm = RegExp(r'第?([一二三四五六1-6])大节').firstMatch(t);
    if (bm != null && bigMap.containsKey(bm.group(1))) {
      return bigMap[bm.group(1)]!;
    }

    final rm = RegExp(r'(\d{1,2})\s*[-~至—,、]\s*(\d{1,2})').firstMatch(t);
    if (rm != null) {
      final s = int.parse(rm.group(1)!);
      final e = int.parse(rm.group(2)!);
      if (s >= 1 && e >= s && e <= 12) return (s, e);
    }

    final cm = RegExp(r'(0[1-9]|1[0-2])(0[1-9]|1[0-2])').firstMatch(t);
    if (cm != null) {
      final cs = int.parse(cm.group(1)!);
      final ce = int.parse(cm.group(2)!);
      if (cs >= 1 && ce >= cs && ce <= 12) return (cs, ce);
    }

    final single = RegExp(r'第?(\d{1,2})节').firstMatch(t);
    if (single != null) {
      final n = int.parse(single.group(1)!);
      if (n >= 1 && n <= 12) return (n, n);
    }

    if (allowSingleNumber) {
      final onlyNum = int.tryParse(t);
      if (onlyNum != null && onlyNum >= 1 && onlyNum <= 12) {
        return (onlyNum, onlyNum);
      }
      return null;
    }

    final fb = (fallbackIndex * 2 + 1).clamp(1, 11);
    return (fb, (fb + 1).clamp(fb, 12));
  }

  static bool _isNoiseLine(String ln) {
    return RegExp(
      r'^(分组名|选课人数|课程编号|班级|学分|考核方式|总学时|教学班)\s*[:：]',
    ).hasMatch(ln);
  }

  static bool _isWeekLine(String ln) {
    return RegExp(
      r'(\d+\s*[-~至—]\s*\d+|\d+)\s*(?:[\[(（]?\s*[单双]?周\s*[\])）]?|周\s*[\[(（]?[单双]周?[\])）]?)',
    ).hasMatch(ln) ||
        RegExp(r'^第?\s*\d+\s*[-~至—]\s*\d+\s*周').hasMatch(ln);
  }

  static bool _isTeacherLine(String ln) {
    return RegExp(
      r'^(?:任课教师|授课教师|教师|老师|主讲)\s*[:：]',
    ).hasMatch(ln) ||
        RegExp(
          r'(未评定|教授|副教授|讲师|助教|实验师|研究员|工程师|老师|教练)',
        ).hasMatch(ln);
  }

  static bool _isLocationLine(String ln) {
    return RegExp(
      r'(楼|教室|室|球场|操场|场|馆|区|实验室|机房|中心|基地|田径|南\d|北\d|东\d|西\d)',
    ).hasMatch(ln);
  }

  /// 清理教师名中的前缀标签与职称括号（如 `杨月粉(讲师（高校）)` -> `杨月粉`）
  static String _cleanTeacherName(String raw) {
    var t = _cleanInline(raw);
    t = t.replaceFirst(
      RegExp(r'^(?:任课教师|授课教师|教师|老师|主讲)\s*[:：]\s*'),
      '',
    );
    t = t.replaceFirst(
      RegExp(
        r'\s*[（(](?:未评定|教授|副教授|讲师|助教|实验师|研究员|工程师|其他|教练|老师)(?:[（(][^）)]*[）)])?[^)）]*[)）]\s*$',
      ),
      '',
    );
    return t.trim();
  }

  static WeekParity? _parseParityWord(String raw) {
    if (raw.contains('单')) return WeekParity.odd;
    if (raw.contains('双')) return WeekParity.even;
    return null;
  }

  /// 仅在明确的周次单双周标记中识别单/双周，避免误伤《单片机》《双语》等课程名
  static WeekParity? _detectWeekParity(String text) {
    if (RegExp(
      r'单周|[（(\[]\s*单\s*[）)\]]|(?:\d|周)\s*单(?:\s*周)?(?=$|[\s,，、)）\]])',
    ).hasMatch(text)) {
      return WeekParity.odd;
    }
    if (RegExp(
      r'双周|[（(\[]\s*双\s*[）)\]]|(?:\d|周)\s*双(?:\s*周)?(?=$|[\s,，、)）\]])',
    ).hasMatch(text)) {
      return WeekParity.even;
    }
    return null;
  }

  static List<_WeekSegment> _parseWeekSegments(
    String rawText, {
    WeekParity? overrideParity,
  }) {
    final raw = _cleanInline(rawText);
    if (raw.isEmpty) {
      return [
        _WeekSegment(
          startWeek: 1,
          endWeek: 16,
          parity: overrideParity ?? WeekParity.all,
        ),
      ];
    }

    // 仅剔除节次括号标注如 [01-02节]，保留 [周] / [单周] / [双周]
    final weekPart = raw.replaceAll(RegExp(r'\[\s*\d+[^\]]*节\s*\]'), ' ');

    // 前置共享单双周（如 "单周 1-8,10-16"）
    WeekParity? leadingSharedParity;
    if (overrideParity == null) {
      final leadMatch = RegExp(r'^\s*(单|双)周').firstMatch(weekPart);
      if (leadMatch != null) {
        leadingSharedParity =
            leadMatch.group(1) == '单' ? WeekParity.odd : WeekParity.even;
      }
    }

    final rawParts = weekPart
        .split(RegExp(r'[,，、]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final parsedChunks =
        <({int start, int end, WeekParity? parity, bool hasWeekSuffix})>[];
    for (final p in rawParts) {
      final chunkParity = overrideParity ?? _detectWeekParity(p);
      final hasWeekSuffix = p.contains('周');

      final rangeMatch =
          RegExp(r'(\d{1,2})\s*[-~至—]\s*(\d{1,2})').firstMatch(p);
      if (rangeMatch != null) {
        final s = int.parse(rangeMatch.group(1)!);
        final e = int.parse(rangeMatch.group(2)!);
        if (s >= 1 && s <= 25 && e >= s && e <= 25) {
          parsedChunks.add((
            start: s,
            end: e,
            parity: chunkParity,
            hasWeekSuffix: hasWeekSuffix,
          ));
        }
        continue;
      }

      // 单个周次需与纯数字/周次标记相符，避免误取教室号如 "302"
      final singleMatch = RegExp(
        r'^(?:第\s*)?(\d{1,2})(?:\s*(?:[\[(（]?\s*[单双]?周\s*[\])）]?|[\[(（]\s*[单双]\s*[\])）]|[单双]))?$',
      ).firstMatch(p);
      if (singleMatch != null) {
        final w = int.parse(singleMatch.group(1)!);
        if (w >= 1 && w <= 25) {
          parsedChunks.add((
            start: w,
            end: w,
            parity: chunkParity,
            hasWeekSuffix: hasWeekSuffix,
          ));
        }
      }
    }

    // 处理形如 "1-8,10-16[单周]" 的组尾共享单双周：
    // 仅当最后一段带有单/双周标记且前面所有段均未自带单双周或独立「周」字后缀时共享给整组
    WeekParity? trailingSharedParity;
    if (overrideParity == null && parsedChunks.length > 1) {
      final lastParity = parsedChunks.last.parity;
      final earlierHaveExplicitMarker = parsedChunks
          .take(parsedChunks.length - 1)
          .any((c) => c.parity != null || c.hasWeekSuffix);
      if (lastParity != null && !earlierHaveExplicitMarker) {
        trailingSharedParity = lastParity;
      }
    }

    final segs = <_WeekSegment>[
      for (final c in parsedChunks)
        _WeekSegment(
          startWeek: c.start,
          endWeek: c.end,
          parity: overrideParity ??
              c.parity ??
              trailingSharedParity ??
              leadingSharedParity ??
              WeekParity.all,
        ),
    ];

    if (segs.isEmpty) {
      final fallbackParity =
          overrideParity ?? _detectWeekParity(weekPart) ?? WeekParity.all;
      final fbRange =
          RegExp(r'(\d{1,2})\s*[-~至—]\s*(\d{1,2})').firstMatch(weekPart);
      if (fbRange != null) {
        final s = int.parse(fbRange.group(1)!).clamp(1, 25);
        final e = int.parse(fbRange.group(2)!).clamp(s, 25);
        segs.add(_WeekSegment(startWeek: s, endWeek: e, parity: fallbackParity));
      } else {
        final fbSingle =
            RegExp(r'(\d{1,2})\s*[\[(（]?\s*[单双]?周').firstMatch(weekPart);
        if (fbSingle != null) {
          final w = int.parse(fbSingle.group(1)!).clamp(1, 25);
          segs.add(
            _WeekSegment(startWeek: w, endWeek: w, parity: fallbackParity),
          );
        } else {
          segs.add(
            _WeekSegment(startWeek: 1, endWeek: 16, parity: fallbackParity),
          );
        }
      }
    }

    return segs;
  }

  static bool _startsWith(Uint8List data, List<int> prefix) {
    if (data.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (data[i] != prefix[i]) return false;
    }
    return true;
  }

  static String _decodeTextBytes(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(bytes[i] | (bytes[i + 1] << 8));
      }
      return String.fromCharCodes(units);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add((bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(units);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}

class _ParsedCellCourse {
  const _ParsedCellCourse({
    required this.name,
    required this.teacher,
    required this.location,
    required this.weekText,
  });

  final String name;
  final String teacher;
  final String location;
  final String weekText;
}

class _WeekSegment {
  const _WeekSegment({
    required this.startWeek,
    required this.endWeek,
    required this.parity,
  });

  final int startWeek;
  final int endWeek;
  final WeekParity parity;
}

// =============================================================================
// 轻量纯 Dart OOXML (.xlsx) 读取器（基于 archive）
// =============================================================================

class _XlsxReader {
  static const int _maxGridRows = 2000;
  static const int _maxGridCols = 100;
  static const int _maxXmlBytes = 20 * 1024 * 1024;

  static String? _safeDecodeXml(ArchiveFile? file) {
    if (file == null) return null;
    if (file.size > _maxXmlBytes) return null;
    final raw = file.content as List<int>;
    if (raw.length > _maxXmlBytes) return null;
    return utf8.decode(raw, allowMalformed: true);
  }

  static List<List<String>> readFirstSheet(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final entries = <String, ArchiveFile>{};
    for (final file in archive) {
      if (file.isFile) {
        entries[file.name.replaceAll('\\', '/').toLowerCase()] = file;
      }
    }

    final sharedStrings = _parseSharedStrings(entries['xl/sharedstrings.xml']);
    final sheetFile = _findFirstWorksheet(entries);
    final sheetXml = _safeDecodeXml(sheetFile);
    if (sheetXml == null || sheetXml.isEmpty) return const [];
    return _parseWorksheetXml(sheetXml, sharedStrings);
  }

  static ArchiveFile? _findFirstWorksheet(Map<String, ArchiveFile> entries) {
    final workbookFile = entries['xl/workbook.xml'];
    final relsFile = entries['xl/_rels/workbook.xml.rels'];
    final wbXml = _safeDecodeXml(workbookFile);
    final relsXml = _safeDecodeXml(relsFile);
    if (wbXml != null && relsXml != null) {

      final sheetMatch = RegExp(
        r'<(?:\w+:)?sheet\b[^>]*\b(?:\w+:)?id="([^"]+)"',
        caseSensitive: false,
      ).firstMatch(wbXml);
      if (sheetMatch != null) {
        final rId = sheetMatch.group(1)!;
        final relMatches = RegExp(
          r'<(?:\w+:)?Relationship\b[^>]*>',
          caseSensitive: false,
        ).allMatches(relsXml);
        for (final rm in relMatches) {
          final tag = rm.group(0)!;
          final idAttr = _readXmlAttr(tag, 'Id');
          if (idAttr == rId) {
            final target = _readXmlAttr(tag, 'Target');
            if (target != null && target.isNotEmpty) {
              var normalized = target.replaceAll('\\', '/').toLowerCase();
              while (normalized.startsWith('/')) {
                normalized = normalized.substring(1);
              }
              if (!normalized.startsWith('xl/')) {
                normalized = 'xl/$normalized';
              }
              if (entries.containsKey(normalized)) {
                return entries[normalized];
              }
            }
          }
        }
      }
    }

    if (entries.containsKey('xl/worksheets/sheet1.xml')) {
      return entries['xl/worksheets/sheet1.xml'];
    }
    final sheetKeys = entries.keys
        .where((k) => k.startsWith('xl/worksheets/sheet') && k.endsWith('.xml'))
        .toList()
      ..sort();
    return sheetKeys.isNotEmpty ? entries[sheetKeys.first] : null;
  }

  static List<String> _parseSharedStrings(ArchiveFile? file) {
    final xml = _safeDecodeXml(file);
    if (xml == null || xml.isEmpty) return const [];
    final result = <String>[];
    final siRegex = RegExp(
      r'<(?:\w+:)?si\b[^>]*>([\s\S]*?)</(?:\w+:)?si>',
      caseSensitive: false,
    );
    for (final m in siRegex.allMatches(xml)) {
      result.add(_extractTextRuns(m.group(1)!));
    }
    return result;
  }

  static String _extractTextRuns(String xmlFragment) {
    final buf = StringBuffer();
    final tRegex = RegExp(
      r'<(?:\w+:)?t\b[^>]*>([\s\S]*?)</(?:\w+:)?t>',
      caseSensitive: false,
    );
    for (final m in tRegex.allMatches(xmlFragment)) {
      buf.write(_decodeXmlEntities(m.group(1)!));
    }
    return buf.toString();
  }

  static List<List<String>> _parseWorksheetXml(
    String xml,
    List<String> sharedStrings,
  ) {
    final cellMap = <int, Map<int, String>>{};
    var maxRow = -1;
    var maxCol = -1;
    var nextRowIdx = 0;

    final rowRegex = RegExp(
      r'<(?:\w+:)?row\b([^>]*)>([\s\S]*?)</(?:\w+:)?row>',
      caseSensitive: false,
    );
    final cellRegex = RegExp(
      r'<(?:\w+:)?c\b([^>]*?)(?:/>|>([\s\S]*?)</(?:\w+:)?c>)',
      caseSensitive: false,
    );

    for (final rowMatch in rowRegex.allMatches(xml)) {
      final rowAttrs = rowMatch.group(1) ?? '';
      final rowBody = rowMatch.group(2) ?? '';
      final rAttr = int.tryParse(_readXmlAttr(rowAttrs, 'r') ?? '');
      final rowIdx = rAttr != null && rAttr > 0 ? rAttr - 1 : nextRowIdx;
      nextRowIdx = rowIdx + 1;
      if (rowIdx < 0 || rowIdx >= _maxGridRows) continue;

      var nextColIdx = 0;
      for (final cellMatch in cellRegex.allMatches(rowBody)) {
        final cellAttrs = cellMatch.group(1) ?? '';
        final cellBody = cellMatch.group(2) ?? '';
        final ref = _readXmlAttr(cellAttrs, 'r');
        final colIdx = ref != null ? _colRefToIndex(ref) : nextColIdx;
        nextColIdx = colIdx + 1;
        if (colIdx < 0 || colIdx >= _maxGridCols) continue;

        if (cellBody.isEmpty) continue;
        final type = (_readXmlAttr(cellAttrs, 't') ?? '').toLowerCase();

        String value = '';
        if (type == 's') {
          final vText = _extractTagText(cellBody, 'v');
          final idx = int.tryParse(vText.trim());
          if (idx != null && idx >= 0 && idx < sharedStrings.length) {
            value = sharedStrings[idx];
          }
        } else if (type == 'inlinestr') {
          value = _extractTextRuns(cellBody);
        } else if (type == 'b') {
          value = _extractTagText(cellBody, 'v').trim() == '1' ? 'TRUE' : 'FALSE';
        } else {
          value = _decodeXmlEntities(_extractTagText(cellBody, 'v'));
          if (type.isEmpty || type == 'n') {
            value = _trimTrailingZero(value);
          }
        }

        if (value.isNotEmpty) {
          (cellMap[rowIdx] ??= <int, String>{})[colIdx] = value;
          if (rowIdx > maxRow) maxRow = rowIdx;
          if (colIdx > maxCol) maxCol = colIdx;
        }
      }
    }

    if (maxRow < 0 || maxCol < 0) return const [];
    return List<List<String>>.generate(maxRow + 1, (r) {
      final rowCells = cellMap[r];
      return List<String>.generate(
        maxCol + 1,
        (c) => rowCells?[c] ?? '',
      );
    });
  }

  static String? _readXmlAttr(String attrs, String name) {
    final m = RegExp(
      '(?:^|\\s)$name\\s*=\\s*"([^"]*)"',
      caseSensitive: false,
    ).firstMatch(attrs);
    if (m != null) return m.group(1);
    final mSingle = RegExp(
      "(?:^|\\s)$name\\s*=\\s*'([^']*)'",
      caseSensitive: false,
    ).firstMatch(attrs);
    return mSingle?.group(1);
  }

  static String _extractTagText(String body, String tag) {
    final m = RegExp(
      '<(?:\\w+:)?$tag\\b[^>]*>([\\s\\S]*?)</(?:\\w+:)?$tag>',
      caseSensitive: false,
    ).firstMatch(body);
    return m?.group(1) ?? '';
  }

  static int _colRefToIndex(String ref) {
    var col = 0;
    for (var i = 0; i < ref.length; i++) {
      final code = ref.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        col = col * 26 + (code - 64);
      } else if (code >= 97 && code <= 122) {
        col = col * 26 + (code - 96);
      } else {
        break;
      }
    }
    return col > 0 ? col - 1 : 0;
  }

  static String _trimTrailingZero(String raw) {
    final t = raw.trim();
    if (t.endsWith('.0') && double.tryParse(t) != null) {
      return t.substring(0, t.length - 2);
    }
    return raw;
  }

  static String _decodeXmlEntities(String input) {
    if (!input.contains('&') && !input.contains('_x')) return input;
    var out = input.replaceAllMapped(
      RegExp(r'&#x([0-9A-Fa-f]+);'),
      (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
        return String.fromCharCode(code);
      },
    );
    out = out.replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (m) {
        final code = int.tryParse(m.group(1)!);
        if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
        return String.fromCharCode(code);
      },
    );
    out = out
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll('_x000D_', '\r')
        .replaceAll('_x000A_', '\n');
    return out;
  }
}

// =============================================================================
// 纯 Dart BIFF8 (.xls / OLE2 CFBF) 读取器（适配强智教务原版导出 .xls）
// =============================================================================

class _Biff8XlsReader {
  static const int _endOfChain = -2; // 0xFFFFFFFE
  static const int _freeSect = -1; // 0xFFFFFFFF
  static const int _maxGridRows = 2000;
  static const int _maxGridCols = 100;
  static const int _maxStreamBytes = 20 * 1024 * 1024;
  static const int _maxFatSectors = 4096;

  static List<List<String>> readFirstSheet(Uint8List bytes) {
    final workbookStream = _extractWorkbookStream(bytes);
    if (workbookStream == null || workbookStream.isEmpty) return const [];
    return _parseWorkbookStream(workbookStream);
  }

  static Uint8List? _extractWorkbookStream(Uint8List bytes) {
    if (bytes.length < 512) return null;
    final bd = ByteData.sublistView(bytes);

    final sectorShift = bd.getUint16(30, Endian.little);
    final miniSectorShift = bd.getUint16(32, Endian.little);
    if (sectorShift < 9 || sectorShift > 12) return null;
    if (miniSectorShift < 3 ||
        miniSectorShift > 12 ||
        miniSectorShift >= sectorShift) {
      return null;
    }

    final sectorSize = 1 << sectorShift;
    final miniSectorSize = 1 << miniSectorShift;
    final firstDirSector = bd.getInt32(48, Endian.little);
    final miniStreamCutoff = bd.getUint32(56, Endian.little);
    final firstMiniFatSector = bd.getInt32(60, Endian.little);
    var difatSector = bd.getInt32(68, Endian.little);
    final difatSectorCount = bd.getUint32(72, Endian.little);

    // 1. 收集所有 FAT 扇区编号（先读头部 109 个 DIFAT 槽，再沿 DIFAT 链表读取，带环路检测与扇区硬上限）
    final fileSectorCount = bytes.length ~/ sectorSize;
    final maxFatSectors =
        fileSectorCount < _maxFatSectors ? fileSectorCount : _maxFatSectors;
    final rawDifatCap = difatSectorCount + 4;
    final maxDifatHops =
        rawDifatCap < maxFatSectors ? rawDifatCap : maxFatSectors;

    final fatSectors = <int>[];
    for (var i = 0; i < 109 && fatSectors.length < maxFatSectors; i++) {
      final sec = bd.getInt32(76 + i * 4, Endian.little);
      if (sec >= 0 && sec < fileSectorCount) fatSectors.add(sec);
    }

    final visitedDifat = <int>{};
    var difatGuard = 0;
    while (difatSector >= 0 &&
        difatGuard < maxDifatHops &&
        fatSectors.length < maxFatSectors &&
        visitedDifat.add(difatSector)) {
      difatGuard++;
      final base = (difatSector + 1) * sectorSize;
      if (base < 0 || base + sectorSize > bytes.length) break;
      final entriesPerSec = (sectorSize ~/ 4) - 1;
      for (var i = 0;
          i < entriesPerSec && fatSectors.length < maxFatSectors;
          i++) {
        final sec = bd.getInt32(base + i * 4, Endian.little);
        if (sec >= 0 && sec < fileSectorCount) fatSectors.add(sec);
      }
      difatSector = bd.getInt32(base + entriesPerSec * 4, Endian.little);
    }

    // 2. 构建完整 FAT 表
    final fat = <int>[];
    for (final sec in fatSectors) {
      final base = (sec + 1) * sectorSize;
      if (base + sectorSize > bytes.length) continue;
      for (var off = 0; off < sectorSize; off += 4) {
        fat.add(bd.getInt32(base + off, Endian.little));
      }
    }

    Uint8List readChain(int startSector, int? expectedSize) {
      final out = BytesBuilder(copy: false);
      final limit = expectedSize != null && expectedSize < _maxStreamBytes
          ? expectedSize
          : _maxStreamBytes;
      var sec = startSector;
      final visited = <int>{};
      while (sec >= 0 && sec < fat.length && visited.add(sec)) {
        final base = (sec + 1) * sectorSize;
        if (base >= bytes.length) break;
        final end = (base + sectorSize).clamp(0, bytes.length);
        out.add(Uint8List.sublistView(bytes, base, end));
        if (out.length >= limit) break;
        sec = fat[sec];
        if (sec == _endOfChain || sec == _freeSect) break;
      }
      final raw = out.takeBytes();
      if (raw.length > limit) {
        return Uint8List.sublistView(raw, 0, limit);
      }
      return raw;
    }

    // 3. 读取目录流并定位 Root Entry 与 Workbook / Book 流
    final dirBytes = readChain(firstDirSector, null);
    if (dirBytes.length < 128) return null;
    final dirBd = ByteData.sublistView(dirBytes);

    int rootStart = -1;
    int rootSize = 0;
    int? wbStart;
    int? wbSize;

    final entryCount = dirBytes.length ~/ 128;
    for (var i = 0; i < entryCount; i++) {
      final base = i * 128;
      final objType = dirBytes[base + 66];
      if (objType == 0) continue;

      final nameLen = dirBd.getUint16(base + 64, Endian.little);
      final charBytes = (nameLen - 2).clamp(0, 62);
      final units = <int>[];
      for (var k = 0; k + 1 < charBytes; k += 2) {
        units.add(dirBd.getUint16(base + k, Endian.little));
      }
      final name = String.fromCharCodes(units).trim().toLowerCase();
      final startSec = dirBd.getInt32(base + 116, Endian.little);
      final streamSize = dirBd.getUint32(base + 120, Endian.little);

      if (i == 0 || objType == 5) {
        rootStart = startSec;
        rootSize = streamSize;
      } else if (objType == 2 && (name == 'workbook' || name == 'book')) {
        wbStart = startSec;
        wbSize = streamSize;
        break;
      }
    }

    if (wbStart == null || wbSize == null || wbSize <= 0 || wbSize > _maxStreamBytes) {
      return null;
    }

    if (wbSize >= miniStreamCutoff || firstMiniFatSector < 0 || rootStart < 0) {
      return readChain(wbStart, wbSize);
    }

    // 4. 小于 cutoff 的流走 MiniFAT + Root MiniStream
    final miniFatBytes = readChain(firstMiniFatSector, null);
    final miniFatBd = ByteData.sublistView(miniFatBytes);
    final miniFat = List<int>.generate(
      miniFatBytes.length ~/ 4,
      (i) => miniFatBd.getInt32(i * 4, Endian.little),
    );
    final miniStream = readChain(rootStart, rootSize);

    final out = BytesBuilder(copy: false);
    var mSec = wbStart;
    final visited = <int>{};
    while (mSec >= 0 && mSec < miniFat.length && visited.add(mSec)) {
      final base = mSec * miniSectorSize;
      if (base >= miniStream.length) break;
      final end = (base + miniSectorSize).clamp(0, miniStream.length);
      out.add(Uint8List.sublistView(miniStream, base, end));
      if (out.length >= wbSize) break;
      mSec = miniFat[mSec];
      if (mSec == _endOfChain || mSec == _freeSect) break;
    }
    final raw = out.takeBytes();
    return raw.length > wbSize ? Uint8List.sublistView(raw, 0, wbSize) : raw;
  }

  static List<List<String>> _parseWorkbookStream(Uint8List stream) {
    final bd = ByteData.sublistView(stream);
    final sst = <String>[];
    final cellMap = <int, Map<int, String>>{};
    var maxRow = -1;
    var maxCol = -1;

    var inWorksheet = false;
    var parsedFirstWorksheet = false;
    int? pendingFormulaRow;
    int? pendingFormulaCol;

    void putCell(int row, int col, String value) {
      if (value.isEmpty) return;
      if (row < 0 || row >= _maxGridRows || col < 0 || col >= _maxGridCols) {
        return;
      }
      (cellMap[row] ??= <int, String>{})[col] = value;
      if (row > maxRow) maxRow = row;
      if (col > maxCol) maxCol = col;
    }

    var offset = 0;
    while (offset + 4 <= stream.length) {
      final opcode = bd.getUint16(offset, Endian.little);
      final length = bd.getUint16(offset + 2, Endian.little);
      offset += 4;
      if (offset + length > stream.length) break;

      final payload = Uint8List.sublistView(stream, offset, offset + length);
      offset += length;

      // BOF
      if (opcode == 0x0809 && length >= 4) {
        final pbd = ByteData.sublistView(payload);
        final subType = pbd.getUint16(2, Endian.little);
        if (subType == 0x0010 && !parsedFirstWorksheet) {
          inWorksheet = true;
        }
        continue;
      }

      // EOF
      if (opcode == 0x000A) {
        if (inWorksheet) {
          inWorksheet = false;
          if (cellMap.isNotEmpty) {
            parsedFirstWorksheet = true;
            break;
          }
        }
        continue;
      }

      // SST (0x00FC) + 紧随其后的所有 CONTINUE (0x003C)
      if (opcode == 0x00FC && !inWorksheet) {
        final segments = <Uint8List>[payload];
        while (offset + 4 <= stream.length) {
          final nextOp = bd.getUint16(offset, Endian.little);
          if (nextOp != 0x003C) break;
          final nextLen = bd.getUint16(offset + 2, Endian.little);
          offset += 4;
          if (offset + nextLen > stream.length) break;
          segments.add(Uint8List.sublistView(stream, offset, offset + nextLen));
          offset += nextLen;
        }
        sst
          ..clear()
          ..addAll(_parseSstSegments(segments));
        continue;
      }

      if (!inWorksheet) continue;

      // LABELSST (0x00FD)
      if (opcode == 0x00FD && length >= 10) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final col = pbd.getUint16(2, Endian.little);
        final idx = pbd.getUint32(6, Endian.little);
        if (idx < sst.length) {
          putCell(row, col, sst[idx]);
        }
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }

      // LABEL (0x0204) / RSTRING (0x00D6)
      if ((opcode == 0x0204 || opcode == 0x00D6) && length >= 9) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final col = pbd.getUint16(2, Endian.little);
        final text = _readInlineBiff8String(payload, 6);
        putCell(row, col, text);
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }

      // FORMULA (0x0006)
      if (opcode == 0x0006 && length >= 20) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final col = pbd.getUint16(2, Endian.little);
        // 缓存字符串标志：byte[12..13] == 0xFFFF 且 byte[6] == 0x00
        if (payload[12] == 0xFF && payload[13] == 0xFF && payload[6] == 0x00) {
          pendingFormulaRow = row;
          pendingFormulaCol = col;
        } else {
          pendingFormulaRow = null;
          pendingFormulaCol = null;
        }
        continue;
      }

      // STRING (0x0207) — 紧跟在 FORMULA 后的字符串计算结果
      if (opcode == 0x0207 && pendingFormulaRow != null && pendingFormulaCol != null) {
        final text = _readInlineBiff8String(payload, 0);
        putCell(pendingFormulaRow, pendingFormulaCol, text);
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }

      // NUMBER (0x0203)
      if (opcode == 0x0203 && length >= 14) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final col = pbd.getUint16(2, Endian.little);
        final val = pbd.getFloat64(6, Endian.little);
        putCell(row, col, _formatNumber(val));
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }

      // RK (0x027E)
      if (opcode == 0x027E && length >= 10) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final col = pbd.getUint16(2, Endian.little);
        final rk = pbd.getUint32(6, Endian.little);
        putCell(row, col, _formatNumber(_decodeRk(rk)));
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }

      // MULRK (0x00BD)
      if (opcode == 0x00BD && length >= 12) {
        final pbd = ByteData.sublistView(payload);
        final row = pbd.getUint16(0, Endian.little);
        final firstCol = pbd.getUint16(2, Endian.little);
        final lastCol = pbd.getUint16(length - 2, Endian.little);
        var pos = 4;
        for (var col = firstCol; col <= lastCol && pos + 6 <= length - 2; col++) {
          final rk = pbd.getUint32(pos + 2, Endian.little);
          putCell(row, col, _formatNumber(_decodeRk(rk)));
          pos += 6;
        }
        pendingFormulaRow = null;
        pendingFormulaCol = null;
        continue;
      }
    }

    if (maxRow < 0 || maxCol < 0) return const [];
    return List<List<String>>.generate(maxRow + 1, (r) {
      final rowCells = cellMap[r];
      return List<String>.generate(
        maxCol + 1,
        (c) => rowCells?[c] ?? '',
      );
    });
  }

  static List<String> _parseSstSegments(List<Uint8List> segments) {
    final reader = _SegmentedReader(segments);
    if (reader.remaining < 8) return const [];
    reader.readUint32(); // cstTotal
    final uniqueCount = reader.readUint32();
    final strings = <String>[];

    for (var i = 0; i < uniqueCount; i++) {
      if (reader.remaining < 3) break;
      final cch = reader.readUint16();
      final flags = reader.readUint8();
      var isUtf16 = (flags & 0x01) != 0;
      final hasExt = (flags & 0x04) != 0;
      final hasRich = (flags & 0x08) != 0;

      final cRun = hasRich ? reader.readUint16() : 0;
      final cbExt = hasExt ? reader.readUint32() : 0;

      final units = <int>[];
      var charsLeft = cch;
      while (charsLeft > 0) {
        if (reader.currentSegmentRemaining == 0) {
          if (!reader.advanceSegment()) break;
          // BIFF8 规范：跨 CONTINUE 续写字符串时，新段首字节为压缩标志 grbit
          final contFlag = reader.readUint8InSegment();
          isUtf16 = (contFlag & 0x01) != 0;
        }
        final bytesPerChar = isUtf16 ? 2 : 1;
        final availChars = reader.currentSegmentRemaining ~/ bytesPerChar;
        if (availChars <= 0) break;
        final take = charsLeft < availChars ? charsLeft : availChars;
        for (var k = 0; k < take; k++) {
          if (isUtf16) {
            final lo = reader.readUint8InSegment();
            final hi = reader.readUint8InSegment();
            units.add(lo | (hi << 8));
          } else {
            units.add(reader.readUint8InSegment());
          }
        }
        charsLeft -= take;
      }

      strings.add(String.fromCharCodes(units));

      // 跳过富文本格式表与注音扩展数据
      final skipBytes = cRun * 4 + cbExt;
      if (skipBytes > 0) {
        reader.skip(skipBytes);
      }
    }

    return strings;
  }

  static String _readInlineBiff8String(Uint8List payload, int startOffset) {
    if (startOffset + 3 > payload.length) return '';
    final bd = ByteData.sublistView(payload);
    final cch = bd.getUint16(startOffset, Endian.little);
    final flags = payload[startOffset + 2];
    final isUtf16 = (flags & 0x01) != 0;
    final hasExt = (flags & 0x04) != 0;
    final hasRich = (flags & 0x08) != 0;
    var pos = startOffset + 3;
    if (hasRich) pos += 2;
    if (hasExt) pos += 4;

    final units = <int>[];
    for (var i = 0; i < cch; i++) {
      if (isUtf16) {
        if (pos + 2 > payload.length) break;
        units.add(payload[pos] | (payload[pos + 1] << 8));
        pos += 2;
      } else {
        if (pos + 1 > payload.length) break;
        units.add(payload[pos]);
        pos += 1;
      }
    }
    return String.fromCharCodes(units);
  }

  static double _decodeRk(int rk) {
    double val;
    if ((rk & 0x02) != 0) {
      // 带符号 30 位整数
      final signed = rk >= 0x80000000 ? rk - 0x100000000 : rk;
      val = (signed >> 2).toDouble();
    } else {
      final bd = ByteData(8);
      bd.setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      val = bd.getFloat64(0, Endian.little);
    }
    if ((rk & 0x01) != 0) {
      val /= 100.0;
    }
    return val;
  }

  static String _formatNumber(double val) {
    if (val.isNaN || val.isInfinite) return '';
    if (val == val.truncateToDouble()) {
      return val.toInt().toString();
    }
    return val.toString();
  }
}

class _SegmentedReader {
  _SegmentedReader(this.segments);

  final List<Uint8List> segments;
  int _segIdx = 0;
  int _pos = 0;

  int get currentSegmentRemaining =>
      _segIdx < segments.length ? segments[_segIdx].length - _pos : 0;

  int get remaining {
    var total = currentSegmentRemaining;
    for (var i = _segIdx + 1; i < segments.length; i++) {
      total += segments[i].length;
    }
    return total;
  }

  bool advanceSegment() {
    while (_segIdx + 1 < segments.length) {
      _segIdx++;
      _pos = 0;
      if (segments[_segIdx].isNotEmpty) return true;
    }
    return false;
  }

  int readUint8InSegment() {
    return segments[_segIdx][_pos++];
  }

  int readUint8() {
    while (currentSegmentRemaining == 0) {
      if (!advanceSegment()) return 0;
    }
    return segments[_segIdx][_pos++];
  }

  int readUint16() {
    final b0 = readUint8();
    final b1 = readUint8();
    return b0 | (b1 << 8);
  }

  int readUint32() {
    final b0 = readUint8();
    final b1 = readUint8();
    final b2 = readUint8();
    final b3 = readUint8();
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
  }

  void skip(int count) {
    var left = count;
    while (left > 0) {
      if (currentSegmentRemaining == 0) {
        if (!advanceSegment()) return;
      }
      final step = left < currentSegmentRemaining ? left : currentSegmentRemaining;
      _pos += step;
      left -= step;
    }
  }
}

// =============================================================================
// HTML 伪装 .xls 表格读取器 & RFC 4180 CSV/TSV 读取器
// =============================================================================

class _HtmlTableReader {
  static List<List<String>> readFirstTable(String html) {
    final tableMatch = RegExp(
      r'<table\b[^>]*>([\s\S]*?)</table>',
      caseSensitive: false,
    ).firstMatch(html);
    final target = tableMatch?.group(1) ?? html;

    final rows = <List<String>>[];
    final trRegex = RegExp(
      r'<tr\b[^>]*>([\s\S]*?)</tr>',
      caseSensitive: false,
    );
    final cellRegex = RegExp(
      r'<t[hd]\b[^>]*>([\s\S]*?)</t[hd]>',
      caseSensitive: false,
    );

    for (final tr in trRegex.allMatches(target)) {
      final row = <String>[];
      for (final cell in cellRegex.allMatches(tr.group(1)!)) {
        row.add(_htmlCellToText(cell.group(1)!));
      }
      if (row.isNotEmpty) rows.add(row);
    }
    return rows;
  }

  static String _htmlCellToText(String html) {
    var out = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li)>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    out = out
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
    return out;
  }
}

class _CsvReader {
  static List<List<String>> read(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final firstLine = normalized.split('\n').firstWhere(
          (l) => l.trim().isNotEmpty,
          orElse: () => '',
        );
    final delimiter =
        '\t'.allMatches(firstLine).length > ','.allMatches(firstLine).length
            ? '\t'
            : ',';

    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < normalized.length && normalized[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"' && cell.isEmpty) {
          inQuotes = true;
        } else if (ch == delimiter) {
          row.add(cell.toString());
          cell.clear();
        } else if (ch == '\n') {
          row.add(cell.toString());
          cell.clear();
          rows.add(row);
          row = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }

    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      rows.add(row);
    }

    return rows;
  }
}
