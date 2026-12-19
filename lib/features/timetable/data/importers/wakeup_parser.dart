import 'dart:convert';
import '../../domain/course_model.dart';

/// WakeUp 课程表 JSON / 分享文本解析器
///
/// 兼容多种常见格式：
/// 1. WakeUp 导出的多行 `.wakeup_schedule` JSON（包含课程基础表与排课明细表）
/// 2. 标准 JSON 数组 `[{courseName/name, day/weekday, startNode/startSection, step/endSection, ...}]`
/// 3. JSON 对象包装 `{"courses": [...]}` 或 `{"courseBase": [...], "courseDetails": [...]}`
/// 4. 粘贴的 WakeUp 分享文本块或单行分隔文本（含课程名、星期、节次、周次、地点、教师）
class WakeUpParser {
  WakeUpParser._();

  static const int _paletteSize = 7;

  static List<Course> parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return const [];

    // 1. 尝试解析 WakeUp 多行 JSON 导出格式（每行一个 JSON 对象或数组）
    final multiLineCourses = _tryParseWakeUpMultiLineJson(trimmed);
    if (multiLineCourses.isNotEmpty) return multiLineCourses;

    // 2. 尝试解析单个 JSON（支持文本中夹带 JSON 片段）
    final singleJsonCourses = _tryParseSingleJson(trimmed);
    if (singleJsonCourses.isNotEmpty) return singleJsonCourses;

    // 3. 兜底解析粘贴的结构化文本块
    return _parseTextBlocks(trimmed);
  }

  /// 解析 WakeUp `.wakeup_schedule` 多行 JSON 格式：
  /// 典型结构为 5 行 JSON，其中包含：
  /// - 课程定义数组：`[{"id":1,"courseName":"高等数学","color":"#..."}]`
  /// - 排课节点数组：`[{"id":1,"day":1,"room":"教一302","teacher":"张伟","startNode":1,"step":2,"startWeek":1,"endWeek":16,"type":0}]`
  static List<Course> _tryParseWakeUpMultiLineJson(String raw) {
    final lines = raw
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (lines.length < 2) return const [];

    List<Map<String, dynamic>>? baseCourses;
    List<Map<String, dynamic>>? detailNodes;

    for (final line in lines) {
      if (!line.startsWith('[') && !line.startsWith('{')) continue;
      try {
        final decoded = jsonDecode(line);
        if (decoded is List) {
          final maps = decoded.whereType<Map<String, dynamic>>().toList();
          if (maps.isEmpty) continue;
          final sample = maps.first;
          if (sample.containsKey('courseName') &&
              !sample.containsKey('startNode') &&
              !sample.containsKey('day')) {
            baseCourses = maps;
          } else if (sample.containsKey('day') &&
              (sample.containsKey('startNode') ||
                  sample.containsKey('startSection'))) {
            detailNodes = maps;
          }
        }
      } catch (_) {
        // 忽略非 JSON 行
      }
    }

    if (detailNodes == null || detailNodes.isEmpty) return const [];

    final baseMap = <String, Map<String, dynamic>>{};
    if (baseCourses != null) {
      for (final item in baseCourses) {
        final id = item['id']?.toString();
        if (id != null) baseMap[id] = item;
      }
    }

    return _convertDetailList(detailNodes, baseMap: baseMap);
  }

  static List<Course> _tryParseSingleJson(String raw) {
    final jsonCandidate = _extractJsonSubstring(raw);
    if (jsonCandidate == null) return const [];

    try {
      final decoded = jsonDecode(jsonCandidate);
      if (decoded is List) {
        final maps = decoded.whereType<Map<String, dynamic>>().toList();
        return _convertDetailList(maps);
      }
      if (decoded is Map<String, dynamic>) {
        final shareData = decoded['shareData'];
        if (shareData is String) {
          return _tryParseWakeUpMultiLineJson(shareData);
        }
        // 兼容 {courseBase: [...], courseDetails: [...]}
        final rawBase = decoded['courseBase'] ?? decoded['baseCourses'];
        final rawDetails = decoded['courseDetails'] ??
            decoded['nodes'] ??
            decoded['courses'] ??
            decoded['data'] ??
            decoded['list'];

        final baseMap = <String, Map<String, dynamic>>{};
        if (rawBase is List) {
          for (final item in rawBase.whereType<Map<String, dynamic>>()) {
            final id = item['id']?.toString();
            if (id != null) baseMap[id] = item;
          }
        }

        if (rawDetails is List) {
          final maps = rawDetails.whereType<Map<String, dynamic>>().toList();
          return _convertDetailList(maps, baseMap: baseMap);
        }

        // 单条课程对象
        if (decoded.containsKey('courseName') || decoded.containsKey('name')) {
          return _convertDetailList([decoded]);
        }
      }
    } catch (_) {
      return const [];
    }
    return const [];
  }

  static String? _extractJsonSubstring(String raw) {
    final trimmed = raw.trim();
    if ((trimmed.startsWith('[') && trimmed.endsWith(']')) ||
        (trimmed.startsWith('{') && trimmed.endsWith('}'))) {
      return trimmed;
    }

    final firstBracket = trimmed.indexOf('[');
    final lastBracket = trimmed.lastIndexOf(']');
    if (firstBracket != -1 && lastBracket > firstBracket) {
      return trimmed.substring(firstBracket, lastBracket + 1);
    }

    final firstBrace = trimmed.indexOf('{');
    final lastBrace = trimmed.lastIndexOf('}');
    if (firstBrace != -1 && lastBrace > firstBrace) {
      return trimmed.substring(firstBrace, lastBrace + 1);
    }
    return null;
  }

  static List<Course> _convertDetailList(
    List<Map<String, dynamic>> items, {
    Map<String, Map<String, dynamic>> baseMap = const {},
  }) {
    final results = <Course>[];
    final colorMap = <String, int>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final refBase = baseMap[(item['courseId'] ?? item['id'])?.toString() ?? ''];

      final name = (item['courseName'] ??
              item['name'] ??
              refBase?['courseName'] ??
              refBase?['name'] ??
              '')
          .toString()
          .trim();
      if (name.isEmpty) continue;

      // 作息表和课程基础表也有 name，不能当作周一第一节的课。
      final weekday =
          _toInt(item['day'] ?? item['weekday'] ?? item['weekDay'], fallback: 0);

      final startSection = _toInt(
        item['startNode'] ?? item['startSection'] ?? item['start'],
        fallback: 0,
      );
      if (weekday < 1 || weekday > 7 || startSection < 1 || startSection > 12) {
        continue;
      }

      int endSection;
      if (item['endSection'] != null || item['endNode'] != null) {
        endSection = _toInt(
          item['endSection'] ?? item['endNode'],
          fallback: startSection + 1,
        );
      } else if (item['step'] != null) {
        final step = _toInt(item['step'], fallback: 2).clamp(1, 12);
        endSection = startSection + step - 1;
      } else {
        endSection = startSection + 1;
      }
      endSection = endSection.clamp(startSection, 12);

      final startWeek = _toInt(item['startWeek'], fallback: 1).clamp(1, 25);
      final endWeek =
          _toInt(item['endWeek'], fallback: 16).clamp(startWeek, 25);

      final parity = _parseParity(item['type'] ?? item['parity']);

      final location =
          (item['room'] ?? item['location'] ?? item['classroom'] ?? '')
              .toString()
              .trim();
      final teacher =
          (item['teacher'] ?? refBase?['teacher'] ?? '').toString().trim();

      final colorIndex = colorMap.putIfAbsent(
        name,
        () => colorMap.length % _paletteSize,
      );

      results.add(
        Course(
          id: 'wakeup_${baseTs}_$i',
          name: name,
          teacher: teacher,
          location: location,
          weekday: weekday,
          startSection: startSection,
          endSection: endSection,
          startWeek: startWeek,
          endWeek: endWeek,
          parity: parity,
          colorIndex: colorIndex,
        ),
      );
    }

    return results;
  }

  static int _toInt(Object? value, {required int fallback}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      return int.tryParse(value.trim()) ?? fallback;
    }
    return fallback;
  }

  static WeekParity _parseParity(Object? raw) {
    if (raw is int) {
      if (raw == 1) return WeekParity.odd;
      if (raw == 2) return WeekParity.even;
      return WeekParity.all;
    }
    final text = raw?.toString().trim().toLowerCase() ?? '';
    if (text == '1' || text == 'odd' || text.contains('单')) {
      return WeekParity.odd;
    }
    if (text == '2' || text == 'even' || text.contains('双')) {
      return WeekParity.even;
    }
    return WeekParity.all;
  }

  /// 解析粘贴的 WakeUp / 文本课表块
  /// 支持：
  /// - 单行分隔：`高等数学 | 周一 | 1-2节 | 1-16周 | 教一302 | 张伟`
  /// - 多行块（空行或 `---` 分隔）：
  ///   ```
  ///   高等数学
  ///   周一 第1-2节 1-16周(单)
  ///   教室：教一302
  ///   教师：张伟
  ///   ```
  static List<Course> _parseTextBlocks(String raw) {
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('：', ':')
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('～', '-')
        .replaceAll('—', '-');

    // 先检查是否为按行分隔的紧凑格式（每行包含星期与节次）
    final allLines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final results = <Course>[];
    final colorMap = <String, int>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    // 检测是否存在空行或分隔线划分的块
    final rawBlocks = normalized.split(RegExp(r'\n\s*\n+|\n\s*-{3,}\s*\n'));
    final blocks = rawBlocks.length > 1
        ? rawBlocks.map((b) => b.trim()).where((b) => b.isNotEmpty).toList()
        : allLines;

    for (final block in blocks) {
      final course = _parseSingleTextBlock(
        block,
        id: 'wakeup_txt_${baseTs}_${results.length}',
        colorMap: colorMap,
      );
      if (course != null) {
        results.add(course);
      }
    }

    // 若按行未能解析出结果但整体是一个块，则把整段当作单个块再尝试
    if (results.isEmpty && rawBlocks.length == 1 && allLines.length > 1) {
      final single = _parseSingleTextBlock(
        normalized,
        id: 'wakeup_txt_${baseTs}_0',
        colorMap: colorMap,
      );
      if (single != null) results.add(single);
    }

    return results;
  }

  static Course? _parseSingleTextBlock(
    String block, {
    required String id,
    required Map<String, int> colorMap,
  }) {
    final weekday = _extractWeekday(block);
    final sectionMatch = RegExp(
      r'第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*节',
    ).firstMatch(block);

    if (weekday == null || sectionMatch == null) return null;

    final startSection =
        (int.tryParse(sectionMatch.group(1)!) ?? 1).clamp(1, 12);
    final endSection =
        (int.tryParse(sectionMatch.group(2) ?? '') ?? startSection)
            .clamp(startSection, 12);

    var startWeek = 1;
    var endWeek = 16;
    var parity = WeekParity.all;

    final weekMatch = RegExp(
      r'第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*(?:(单|双)\s*周|周(?:\s*\(?(单|双)周?\)?)?)',
    ).firstMatch(block);
    if (weekMatch != null) {
      startWeek = (int.tryParse(weekMatch.group(1)!) ?? 1).clamp(1, 25);
      endWeek = (int.tryParse(weekMatch.group(2) ?? '') ?? startWeek)
          .clamp(startWeek, 25);
      final p = weekMatch.group(3) ?? weekMatch.group(4);
      if (p == '单') parity = WeekParity.odd;
      if (p == '双') parity = WeekParity.even;
    } else if (block.contains('单周')) {
      parity = WeekParity.odd;
    } else if (block.contains('双周')) {
      parity = WeekParity.even;
    }

    var teacher = '';
    var location = '';
    var name = '';

    // 支持 `|` 或 `\t` 分隔的表格行
    if (!block.contains('\n') &&
        (block.contains('|') || block.contains('\t'))) {
      final parts = block
          .split(RegExp(r'[|\t]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.isNotEmpty) {
        name = parts.first;
        for (final part in parts.skip(1)) {
          if (_extractWeekday(part) != null ||
              RegExp(r'\d+\s*节').hasMatch(part) ||
              RegExp(r'\d+\s*周').hasMatch(part)) {
            continue;
          }
          if (part.startsWith('@') ||
              RegExp(r'^(?:地点|教室)\s*:').hasMatch(part) ||
              RegExp(r'(?:楼|教|室|馆|中心|场)').hasMatch(part)) {
            if (location.isEmpty) {
              location = part
                  .replaceFirst(RegExp(r'^(?:@|(?:地点|教室)\s*:)'), '')
                  .trim();
            }
          } else if (teacher.isEmpty) {
            teacher = part
                .replaceFirst(RegExp(r'^(?:教师|老师|任课教师)\s*:'), '')
                .trim();
          }
        }
      }
    } else {
      final lines = block
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();

      for (final line in lines) {
        final nameLabel =
            RegExp(r'^(?:课程名?称?|科目)\s*:\s*(.+)$').firstMatch(line);
        if (nameLabel != null) {
          name = nameLabel.group(1)!.trim();
          continue;
        }
        final teacherLabel =
            RegExp(r'^(?:任课教师|教师|老师)\s*:\s*(.+)$').firstMatch(line);
        if (teacherLabel != null) {
          teacher = teacherLabel.group(1)!.trim();
          continue;
        }
        final locLabel =
            RegExp(r'^(?:地点|教室|上课地点)\s*:\s*(.+)$').firstMatch(line);
        if (locLabel != null) {
          location = locLabel.group(1)!.trim();
          continue;
        }
        if (line.startsWith('@') && location.isEmpty) {
          location = line.substring(1).trim();
          continue;
        }
        if (name.isEmpty &&
            _extractWeekday(line) == null &&
            !RegExp(r'\d+\s*节').hasMatch(line) &&
            !RegExp(r'\d+\s*周').hasMatch(line)) {
          name = line;
        }
      }

      if (location.isEmpty) {
        final atLoc = RegExp(r'@([^\s,，;；\n]+)').firstMatch(block);
        if (atLoc != null) location = atLoc.group(1)!.trim();
      }
    }

    if (name.isEmpty) return null;

    final colorIndex = colorMap.putIfAbsent(
      name,
      () => colorMap.length % _paletteSize,
    );

    return Course(
      id: id,
      name: name,
      teacher: teacher,
      location: location,
      weekday: weekday,
      startSection: startSection,
      endSection: endSection,
      startWeek: startWeek,
      endWeek: endWeek,
      parity: parity,
      colorIndex: colorIndex,
    );
  }

  static int? _extractWeekday(String text) {
    final m = RegExp(r'(?:星期|周)([一二三四五六日天1-7])').firstMatch(text);
    if (m == null) return null;
    const map = {
      '一': 1,
      '1': 1,
      '二': 2,
      '2': 2,
      '三': 3,
      '3': 3,
      '四': 4,
      '4': 4,
      '五': 5,
      '5': 5,
      '六': 6,
      '6': 6,
      '日': 7,
      '天': 7,
      '7': 7,
    };
    return map[m.group(1)];
  }
}
