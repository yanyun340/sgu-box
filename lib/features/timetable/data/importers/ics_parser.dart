import 'dart:convert';
import 'dart:typed_data';
import '../../domain/course_model.dart';

/// 标准 iCalendar (.ics) 课表解析器
///
/// 支持 RFC 5545 折行、转义字符、`SUMMARY`、`LOCATION`、`DESCRIPTION`（提取教师与周次）、
/// `DTSTART`/`DTEND`（映射星期与最接近的 [SectionTime.defaults] 节次）以及 `RRULE`
/// （`INTERVAL=2` 自动识别单/双周，`COUNT`/`UNTIL` 推算结束周）。
class IcsParser {
  IcsParser._();

  static const int _paletteSize = 7;

  /// 直接解析从系统文件选择器读取的 `.ics` 原始字节（自动兼容 UTF-8 BOM / UTF-16 BOM）
  static List<Course> parseBytes(
    Uint8List bytes, {
    DateTime? semesterStart,
    int defaultStartWeek = 1,
    int defaultEndWeek = 16,
  }) {
    final decoded = decodeBytes(bytes);
    if (decoded.trim().isEmpty) return const [];
    return parse(
      decoded,
      semesterStart: semesterStart,
      defaultStartWeek: defaultStartWeek,
      defaultEndWeek: defaultEndWeek,
    );
  }

  /// 将 `.ics` 文件字节安全解码为文本，自动剔除 UTF-8 / UTF-16 BOM
  static String decodeBytes(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    // UTF-8 BOM: EF BB BF
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    // UTF-16LE BOM: FF FE
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(bytes[i] | (bytes[i + 1] << 8));
      }
      return String.fromCharCodes(units);
    }
    // UTF-16BE BOM: FE FF
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add((bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(units);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static List<Course> parse(
    String rawIcs, {
    DateTime? semesterStart,
    int defaultStartWeek = 1,
    int defaultEndWeek = 16,
  }) {
    if (rawIcs.trim().isEmpty) return const [];

    final unfoldedLines = _unfoldLines(rawIcs);
    final events = _extractEvents(unfoldedLines);
    if (events.isEmpty) return const [];

    final results = <Course>[];
    final colorMap = <String, int>{};
    final seenKeys = <String>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    for (var i = 0; i < events.length; i++) {
      final props = events[i];
      final summary = _unescape(props['SUMMARY'] ?? '').trim();
      if (summary.isEmpty) continue;

      final dtStartRaw = props['DTSTART'] ?? '';
      final dtStart = _parseIcsDateTime(dtStartRaw);
      if (dtStart == null) continue;

      final dtEnd = _parseIcsDateTime(props['DTEND'] ?? '') ??
          dtStart.add(const Duration(minutes: 95));

      final rawLocation = _unescape(props['LOCATION'] ?? '').trim();
      final description = _unescape(props['DESCRIPTION'] ?? '').trim();
      final rrule = _parseRRule(props['RRULE'] ?? '');

      final weekday = _resolveWeekday(dtStart, rrule['BYDAY']);
      final startSection = _nearestStartSection(dtStart);
      final rawEndSection = _nearestEndSection(dtEnd);
      final endSection =
          rawEndSection < startSection ? startSection : rawEndSection;

      final teacherAndLoc = _extractTeacherAndLocation(
        rawLocation: rawLocation,
        description: description,
        summary: summary,
      );
      final location = teacherAndLoc.location;
      final teacher = teacherAndLoc.teacher;

      final interval = int.tryParse(rrule['INTERVAL'] ?? '') ?? 1;
      final count = int.tryParse(rrule['COUNT'] ?? '');
      final rawUntil = rrule['UNTIL'] ?? '';
      final until = _parseIcsDateTime(rawUntil, isUntilDateOnlyEndOfDay: true);

      final weekInfo = _extractWeekInfo(
        description: description,
        summary: summary,
        dtStart: dtStart,
        semesterStart: semesterStart,
        interval: interval,
        count: count,
        until: until,
        defaultStartWeek: defaultStartWeek,
        defaultEndWeek: defaultEndWeek,
      );

      final dedupKey =
          '$summary|$weekday|$startSection|$endSection|${weekInfo.startWeek}|${weekInfo.endWeek}|${weekInfo.parity.name}';
      if (!seenKeys.add(dedupKey)) continue;

      final colorIndex = colorMap.putIfAbsent(
        summary,
        () => colorMap.length % _paletteSize,
      );

      results.add(
        Course(
          id: 'ics_${baseTs}_${results.length}',
          name: summary,
          teacher: teacher,
          location: location,
          weekday: weekday,
          startSection: startSection,
          endSection: endSection,
          startWeek: weekInfo.startWeek,
          endWeek: weekInfo.endWeek,
          parity: weekInfo.parity,
          colorIndex: colorIndex,
        ),
      );
    }

    return results;
  }

  /// 按 RFC 5545 规范展开折行（CRLF/LF 后紧跟空格或制表符表示续行）
  static List<String> _unfoldLines(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final rawLines = normalized.split('\n');
    final result = <String>[];
    for (final line in rawLines) {
      if ((line.startsWith(' ') || line.startsWith('\t')) &&
          result.isNotEmpty) {
        result[result.length - 1] += line.substring(1);
      } else {
        result.add(line);
      }
    }
    return result;
  }

  /// 提取所有 VEVENT 块中的顶层键值对（忽略属性参数，并跳过 VALARM 等嵌套子组件以免覆盖外层字段）
  static List<Map<String, String>> _extractEvents(List<String> lines) {
    final events = <Map<String, String>>[];
    Map<String, String>? current;
    var nestedDepth = 0;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final upper = line.toUpperCase();
      if (upper == 'BEGIN:VEVENT') {
        current = <String, String>{};
        nestedDepth = 0;
        continue;
      }
      if (upper == 'END:VEVENT') {
        if (current != null) {
          events.add(current);
          current = null;
        }
        nestedDepth = 0;
        continue;
      }

      if (current == null) continue;
      if (upper.startsWith('BEGIN:')) {
        nestedDepth++;
        continue;
      }
      if (upper.startsWith('END:')) {
        if (nestedDepth > 0) nestedDepth--;
        continue;
      }
      if (nestedDepth > 0) continue;

      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0) continue;

      final rawKey = line.substring(0, colonIdx);
      final value = line.substring(colonIdx + 1);
      final key = rawKey.split(';').first.trim().toUpperCase();
      current[key] = value;
    }

    return events;
  }

  static String _unescape(String input) {
    return input
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .replaceAll(r'\\', '\\');
  }

  /// 解析 ICS 日期时间（支持 YYYYMMDDTHHMMSS、YYYYMMDDTHHMMSSZ、YYYYMMDD）
  static DateTime? _parseIcsDateTime(
    String raw, {
    bool isUntilDateOnlyEndOfDay = false,
  }) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return null;

    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$',
    ).firstMatch(cleaned);
    if (match == null) return null;

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hasTime = match.group(4) != null;
    final hour = hasTime
        ? int.parse(match.group(4)!)
        : (isUntilDateOnlyEndOfDay ? 23 : 0);
    final minute = hasTime
        ? int.parse(match.group(5)!)
        : (isUntilDateOnlyEndOfDay ? 59 : 0);
    final second = hasTime
        ? int.parse(match.group(6)!)
        : (isUntilDateOnlyEndOfDay ? 59 : 0);
    final isUtc = match.group(7) == 'Z';

    if (isUtc) {
      return DateTime.utc(year, month, day, hour, minute, second).toLocal();
    }
    return DateTime(year, month, day, hour, minute, second);
  }

  static Map<String, String> _parseRRule(String raw) {
    final map = <String, String>{};
    if (raw.trim().isEmpty) return map;
    for (final part in raw.split(';')) {
      final eqIdx = part.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = part.substring(0, eqIdx).trim().toUpperCase();
      final val = part.substring(eqIdx + 1).trim().toUpperCase();
      map[key] = val;
    }
    return map;
  }

  static int _resolveWeekday(DateTime dtStart, String? byDay) {
    if (byDay != null && byDay.isNotEmpty) {
      final firstToken = byDay.split(',').first.trim();
      final dayCode = firstToken.length >= 2
          ? firstToken.substring(firstToken.length - 2)
          : firstToken;
      const byDayMap = {
        'MO': 1,
        'TU': 2,
        'WE': 3,
        'TH': 4,
        'FR': 5,
        'SA': 6,
        'SU': 7,
      };
      if (byDayMap.containsKey(dayCode)) {
        return byDayMap[dayCode]!;
      }
    }
    return dtStart.weekday.clamp(1, 7);
  }

  static int _timeToMinutes(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return 0;
    return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  static int _nearestStartSection(DateTime dt) {
    final target = dt.hour * 60 + dt.minute;
    var bestSection = 1;
    var bestDiff = 1 << 30;
    for (final s in SectionTime.defaults) {
      final diff = (_timeToMinutes(s.start) - target).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestSection = s.section;
      }
    }
    return bestSection.clamp(1, 12);
  }

  static int _nearestEndSection(DateTime dt) {
    final target = dt.hour * 60 + dt.minute;
    var bestSection = 2;
    var bestDiff = 1 << 30;
    for (final s in SectionTime.defaults) {
      final diff = (_timeToMinutes(s.end) - target).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestSection = s.section;
      }
    }
    return bestSection.clamp(1, 12);
  }

  static ({String teacher, String location}) _extractTeacherAndLocation({
    required String rawLocation,
    required String description,
    required String summary,
  }) {
    var location = rawLocation;
    var teacher = '';

    final combined = '$description\n$summary';
    final labeled = RegExp(
      r'(?:任课教师|授课教师|教师|老师|主讲|Teacher)\s*[:：]\s*([^\s,，;；\n|]+)',
      caseSensitive: false,
    ).firstMatch(combined);
    if (labeled != null) {
      teacher = labeled.group(1)!.trim();
    }

    // 兼容 WakeUp 导出格式：
    // DESCRIPTION: 第1 - 2节\n科技楼-C306\n黄艳芳未评定
    // LOCATION: 科技楼-C306 黄艳芳未评定
    final descLines = description
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (teacher.isEmpty) {
      const titleSuffix =
          r'(?:未评定|副教授|教授|讲师|助教|实验师|研究员|工程师|教练|老师)(?:\s*[（(][^）)]*[）)])?';

      // 先从描述行中找带职称的教师（如 黄艳芳未评定 / 杨月粉讲师（高校） / 梁莹副教授）
      for (final line in descLines) {
        final m = RegExp('^([\\u4e00-\\u9fa5·]{2,6})(?:\\s*[（(]?$titleSuffix[）)]?)\$')
            .firstMatch(line);
        if (m != null) {
          final rawMatchedTeacher = line;
          teacher = _stripAcademicTitle(rawMatchedTeacher);
          if (location.endsWith(' $rawMatchedTeacher')) {
            location = location
                .substring(0, location.length - rawMatchedTeacher.length)
                .trim();
          }
          break;
        }
      }

      // 若 LOCATION 是 "<教室> <教师>" 且 DESCRIPTION 中把教室和教师分两行写，直接拆分
      if (teacher.isEmpty && descLines.length >= 2) {
        for (var i = 0; i + 1 < descLines.length; i++) {
          final locCandidate = descLines[i];
          final teacherCandidate = descLines[i + 1];
          if (location == '$locCandidate $teacherCandidate' &&
              teacherCandidate.length <= 16 &&
              !RegExp(r'\d').hasMatch(teacherCandidate)) {
            location = locCandidate;
            teacher = _stripAcademicTitle(teacherCandidate);
            break;
          }
        }
      }

      // 兜底匹配描述中 “张老师 / 李教授 / 王副教授 / 陈讲师 / 兰富元助教”
      if (teacher.isEmpty) {
        final titled = RegExp(
          '([\\u4e00-\\u9fa5]{1,4}(?:老师|教授|副教授|讲师|助教|未评定))(?:\\s*[（(][^）)]*[）)])?',
        ).firstMatch(description);
        if (titled != null) {
          teacher = _stripAcademicTitle(titled.group(0)!);
        }
      }
    }

    // 兜底：若 LOCATION 末尾仍粘连教师姓名，则干净剥离
    if (teacher.isNotEmpty && location.contains(' ')) {
      final parts = location.split(RegExp(r'\s+'));
      if (parts.length >= 2 &&
          _stripAcademicTitle(parts.last) == teacher) {
        location = parts.sublist(0, parts.length - 1).join(' ').trim();
      }
    }

    return (teacher: teacher, location: location);
  }

  static String _stripAcademicTitle(String raw) {
    var t = raw.trim();
    // 清理带括号的职称，如 梁莹(副教授) / 杨月粉(讲师（高校）)
    t = t.replaceFirst(
      RegExp(
        r'\s*[（(](?:未评定|教授|副教授|讲师|助教|实验师|研究员|工程师|其他|教练|老师)(?:[（(][^）)]*[）)])?[^)）]*[)）]\s*$',
      ),
      '',
    );
    // 清理不带外层括号的职称后缀，如 黄艳芳未评定 / 梁莹副教授 / 兰富元助教（高校）
    t = t.replaceFirst(
      RegExp(
        r'(?:未评定|副教授|教授|讲师|助教|实验师|研究员|工程师)(?:\s*[（(][^）)]*[）)])?\s*$',
      ),
      '',
    );
    return t.trim();
  }

  static _WeekInfo _extractWeekInfo({
    required String description,
    required String summary,
    required DateTime dtStart,
    required DateTime? semesterStart,
    required int interval,
    required int? count,
    required DateTime? until,
    required int defaultStartWeek,
    required int defaultEndWeek,
  }) {
    final combined = '$description\n$summary';

    int? startWeek;
    int? endWeek;
    WeekParity? parity;

    // 1) 优先识别描述中的显式周次，例如 “第1-16周(单)” / “2-14双周”
    final rangeMatch = RegExp(
      r'第?\s*(\d{1,2})\s*[-~至—]\s*(\d{1,2})\s*(?:(单|双)\s*周|周(?:\s*[（(]?(单|双)周?[）)]?)?)',
    ).firstMatch(combined);
    if (rangeMatch != null) {
      startWeek = int.tryParse(rangeMatch.group(1)!);
      endWeek = int.tryParse(rangeMatch.group(2)!);
      final p = rangeMatch.group(3) ?? rangeMatch.group(4);
      if (p == '单') parity = WeekParity.odd;
      if (p == '双') parity = WeekParity.even;
    }

    if (parity == null) {
      if (combined.contains('单周')) {
        parity = WeekParity.odd;
      } else if (combined.contains('双周')) {
        parity = WeekParity.even;
      }
    }

    // 2) 若提供了开学日期，则结合 DTSTART 与 RRULE 精确推算起始周和结束周
    if (semesterStart != null) {
      final computedStart =
          SemesterCalendar.computeWeekNumber(semesterStart, dtStart);
      startWeek ??= computedStart;

      if (endWeek == null) {
        if (until != null) {
          // 严格按 RFC 5545 计算最后一次 <= UNTIL 的真实上课日，
          // 避免 UNTIL 落在下周当日 00:00（早于上课时刻）时把结束周多算 1 周。
          final stepSeconds = 7 * interval * 86400;
          final diffSeconds = until.difference(dtStart).inSeconds;
          final occurrences =
              diffSeconds >= 0 ? (diffSeconds ~/ stepSeconds) : 0;
          final lastOccurrence =
              dtStart.add(Duration(days: occurrences * 7 * interval));
          endWeek =
              SemesterCalendar.computeWeekNumber(semesterStart, lastOccurrence);
        } else if (count != null && count > 0) {
          endWeek = computedStart + (count - 1) * interval;
        }
      }
    } else if (count != null && count > 0 && endWeek == null) {
      final baseStart = startWeek ?? defaultStartWeek;
      endWeek = baseStart + (count - 1) * interval;
    }

    final resolvedStart = (startWeek ?? defaultStartWeek).clamp(1, 25);
    final resolvedEnd =
        (endWeek ?? defaultEndWeek).clamp(resolvedStart, 25);

    // 3) INTERVAL=2 且未显式标注单双周时，依据起始周奇偶判定
    if (parity == null && interval >= 2) {
      parity = resolvedStart.isOdd ? WeekParity.odd : WeekParity.even;
    }

    return _WeekInfo(
      startWeek: resolvedStart,
      endWeek: resolvedEnd,
      parity: parity ?? WeekParity.all,
    );
  }
}

class _WeekInfo {
  const _WeekInfo({
    required this.startWeek,
    required this.endWeek,
    required this.parity,
  });

  final int startWeek;
  final int endWeek;
  final WeekParity parity;
}
