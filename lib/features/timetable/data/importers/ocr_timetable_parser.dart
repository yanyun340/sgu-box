import '../../domain/course_model.dart';

/// 离线 OCR 引擎抽象接口
///
/// 移动端接入 Google ML Kit（如 `google_mlkit_text_recognition`）时实现此接口即可，
/// 同时保持纯 Dart 单元测试的可测性与无平台依赖。
abstract class OfflineOcrEngine {
  /// 从本地图片路径识别并返回按行排列的文本
  Future<List<String>> recognizeLines(String imagePath);

  /// 当前运行环境是否已接入真实离线 OCR 引擎
  bool get isAvailable;
}

/// 默认占位 OCR 引擎（未集成原生 ML Kit 时使用，引导用户粘贴或编辑识别文本）
class StubOfflineOcrEngine implements OfflineOcrEngine {
  const StubOfflineOcrEngine();

  @override
  bool get isAvailable => false;

  @override
  Future<List<String>> recognizeLines(String imagePath) async => const [];
}

/// 离线 OCR 课表文本结构化解析器
///
/// 针对截图 OCR 识别出的行文本进行容错解析：
/// - 星期标题行：`周一` / `星期二` / `Wednesday`
/// - 节次范围：`1-2节` / `第3-4节` / `第5节`
/// - 周次与单双周：`1-16周` / `1-15周(单)` / `2-16双周` / `单周` / `双周`
/// - 教室地点：`@教一302` / `实验楼B208` / `地点：信息楼305`
/// - 任课教师：`教师：王教授` / `李老师`
class OcrTimetableParser {
  OcrTimetableParser._();

  static const int _paletteSize = 7;

  /// 通过注入的 [OfflineOcrEngine] 从图片路径直接解析课表
  static Future<List<Course>> parseImage(
    String imagePath, {
    required OfflineOcrEngine engine,
  }) async {
    final lines = await engine.recognizeLines(imagePath);
    return parseLines(lines);
  }

  /// 解析整段 OCR 识别文本
  static List<Course> parseText(String rawText) {
    if (rawText.trim().isEmpty) return const [];
    final normalized = _normalizeText(rawText);
    return parseLines(normalized.split('\n'));
  }

  /// 解析按行排列的 OCR 文本
  static List<Course> parseLines(List<String> rawLines) {
    if (rawLines.isEmpty) return const [];

    final lines = rawLines
        .map(_normalizeText)
        .map((e) => e.trim())
        .toList();

    final results = <Course>[];
    final colorMap = <String, int>{};
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    int? activeWeekday;
    _CourseDraft? draft;

    void flushDraft() {
      if (draft == null) return;
      final built = draft!.toCourse(
        id: 'ocr_${baseTs}_${results.length}',
        fallbackWeekday: activeWeekday,
        colorMap: colorMap,
      );
      if (built != null) {
        results.add(built);
      }
      draft = null;
    }

    for (final line in lines) {
      if (line.isEmpty) {
        flushDraft();
        continue;
      }

      // 1) 纯星期标题行（如 “周一”、“星期三”、“【周二】”）
      final pureWeekday = _parsePureWeekdayHeader(line);
      if (pureWeekday != null) {
        flushDraft();
        activeWeekday = pureWeekday;
        continue;
      }

      // 2) 单行包含完整课程信息（含节次，且包含课程名或星期）
      final inlineCourse = _tryParseInlineCourse(
        line,
        activeWeekday: activeWeekday,
        id: 'ocr_${baseTs}_${results.length}',
        colorMap: colorMap,
      );
      if (inlineCourse != null) {
        flushDraft();
        activeWeekday = inlineCourse.weekday;
        results.add(inlineCourse);
        continue;
      }

      // 3) 多行块模式：逐行向当前草稿补充信息
      final lineWeekday = _extractWeekday(line);
      final section = _extractSectionRange(line);
      final week = _extractWeekRange(line);
      final location = _extractLocation(line);
      final teacher = _extractTeacher(line);

      final hasMetadata = section != null ||
          week != null ||
          location != null ||
          teacher != null ||
          lineWeekday != null;

      if (!hasMetadata) {
        // 没有元数据特征，视为新的课程名称行
        if (draft != null && draft!.hasCoreInfo) {
          flushDraft();
        }
        draft ??= _CourseDraft(weekday: activeWeekday);
        if (draft!.name.isEmpty) {
          draft!.name = line;
        } else {
          // 如果已有课程名但还没拿到节次，可能是上一行是噪音，刷新为新草稿
          flushDraft();
          draft = _CourseDraft(name: line, weekday: activeWeekday);
        }
      } else {
        // 如果当前草稿已经具备完整节次，且这一行又出现了新节次，则先提交旧草稿
        if (draft != null &&
            draft!.startSection != null &&
            section != null) {
          flushDraft();
        }
        draft ??= _CourseDraft(weekday: activeWeekday);

        if (lineWeekday != null) {
          draft!.weekday = lineWeekday;
          activeWeekday = lineWeekday;
        }
        if (section != null) {
          draft!.startSection = section.$1;
          draft!.endSection = section.$2;
        }
        if (week != null) {
          draft!.startWeek = week.$1;
          draft!.endWeek = week.$2;
          if (week.$3 != WeekParity.all) {
            draft!.parity = week.$3;
          }
        } else {
          final parityOnly = _extractParityOnly(line);
          if (parityOnly != null) {
            draft!.parity = parityOnly;
          }
        }
        if (location != null && draft!.location.isEmpty) {
          draft!.location = location;
        }
        if (teacher != null && draft!.teacher.isEmpty) {
          draft!.teacher = teacher;
        }

        // 若该行除了元数据外还附带课程名（例如 “数据结构 1-2节”）
        if (draft!.name.isEmpty) {
          final leftover = _stripMetadataTokens(line);
          if (leftover.isNotEmpty) {
            draft!.name = leftover;
          }
        }
      }
    }

    flushDraft();
    return results;
  }

  /// 全角数字/符号归一化，提升 OCR 容错率
  static String _normalizeText(String input) {
    final buffer = StringBuffer();
    for (final code in input.codeUnits) {
      if (code >= 0xFF10 && code <= 0xFF19) {
        // 全角数字 ０-９ -> 0-9
        buffer.writeCharCode(code - 0xFF10 + 0x30);
      } else if (code == 0xFF1A) {
        buffer.write(':');
      } else if (code == 0xFF08) {
        buffer.write('(');
      } else if (code == 0xFF09) {
        buffer.write(')');
      } else if (code == 0xFF5E ||
          code == 0xFF0D ||
          code == 0x2014 ||
          code == 0x2013) {
        buffer.write('-');
      } else if (code == 0x3000) {
        buffer.write(' ');
      } else {
        buffer.writeCharCode(code);
      }
    }
    return buffer.toString().replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  static int? _parsePureWeekdayHeader(String line) {
    final cleaned = line
        .replaceAll(RegExp(r'[\[\]【】()（）:：\-\s]'), '')
        .trim();
    if (cleaned.isEmpty || cleaned.length > 10) return null;

    const exactMap = {
      '周一': 1,
      '星期一': 1,
      '礼拜一': 1,
      'mon': 1,
      'monday': 1,
      '周二': 2,
      '星期二': 2,
      '礼拜二': 2,
      'tue': 2,
      'tuesday': 2,
      '周三': 3,
      '星期三': 3,
      '礼拜三': 3,
      'wed': 3,
      'wednesday': 3,
      '周四': 4,
      '星期四': 4,
      '礼拜四': 4,
      'thu': 4,
      'thursday': 4,
      '周五': 5,
      '星期五': 5,
      '礼拜五': 5,
      'fri': 5,
      'friday': 5,
      '周六': 6,
      '星期六': 6,
      '礼拜六': 6,
      'sat': 6,
      'saturday': 6,
      '周日': 7,
      '周天': 7,
      '星期日': 7,
      '星期天': 7,
      '礼拜日': 7,
      '礼拜天': 7,
      'sun': 7,
      'sunday': 7,
    };

    return exactMap[cleaned.toLowerCase()];
  }

  static Course? _tryParseInlineCourse(
    String line, {
    required int? activeWeekday,
    required String id,
    required Map<String, int> colorMap,
  }) {
    final section = _extractSectionRange(line);
    if (section == null) return null;

    final weekday = _extractWeekday(line) ?? activeWeekday;
    if (weekday == null) return null;

    final week = _extractWeekRange(line);
    final location = _extractLocation(line) ?? '';
    final teacher = _extractTeacher(line) ?? '';

    final name = _stripMetadataTokens(line);
    if (name.isEmpty) return null;

    // 单行模式要求除了节次外至少包含课程名且含周次/地点/教师/显式星期之一，避免误把纯元数据行当整门课
    final hasExtra = week != null ||
        location.isNotEmpty ||
        teacher.isNotEmpty ||
        _extractWeekday(line) != null;
    if (!hasExtra) return null;

    var parity = week?.$3 ?? WeekParity.all;
    if (parity == WeekParity.all) {
      parity = _extractParityOnly(line) ?? WeekParity.all;
    }

    final colorIndex = colorMap.putIfAbsent(
      name,
      () => colorMap.length % _paletteSize,
    );

    return Course(
      id: id,
      name: name,
      teacher: teacher,
      location: location,
      weekday: weekday.clamp(1, 7),
      startSection: section.$1,
      endSection: section.$2,
      startWeek: week?.$1 ?? 1,
      endWeek: week?.$2 ?? 16,
      parity: parity,
      colorIndex: colorIndex,
    );
  }

  static int? _extractWeekday(String text) {
    final m = RegExp(r'(?:星期|周|礼拜)([一二三四五六日天1-7])').firstMatch(text);
    if (m != null) {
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
    return null;
  }

  static (int, int)? _extractSectionRange(String text) {
    final m = RegExp(
      r'第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*节',
    ).firstMatch(text);
    if (m == null) return null;
    final start = (int.tryParse(m.group(1)!) ?? 1).clamp(1, 12);
    final end =
        (int.tryParse(m.group(2) ?? '') ?? start).clamp(start, 12);
    return (start, end);
  }

  static (int, int, WeekParity)? _extractWeekRange(String text) {
    final m = RegExp(
      r'第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*(?:(单|双)\s*周|周(?:\s*\(?(单|双)周?\)?)?)',
    ).firstMatch(text);
    if (m == null) return null;
    final start = (int.tryParse(m.group(1)!) ?? 1).clamp(1, 25);
    final end = (int.tryParse(m.group(2) ?? '') ?? start).clamp(start, 25);
    final p = m.group(3) ?? m.group(4);
    final parity = p == '单'
        ? WeekParity.odd
        : p == '双'
            ? WeekParity.even
            : WeekParity.all;
    return (start, end, parity);
  }

  static WeekParity? _extractParityOnly(String text) {
    if (RegExp(r'(?:\(单\)|单周)').hasMatch(text)) return WeekParity.odd;
    if (RegExp(r'(?:\(双\)|双周)').hasMatch(text)) return WeekParity.even;
    return null;
  }

  static String? _extractLocation(String text) {
    final atMatch = RegExp(r'@([^\s,，;；|]+)').firstMatch(text);
    if (atMatch != null) return atMatch.group(1)!.trim();

    final labeled = RegExp(
      r'(?:上课地点|地点|教室)\s*:\s*([^\s,，;；|]+)',
    ).firstMatch(text);
    if (labeled != null) return labeled.group(1)!.trim();

    final building = RegExp(
      r'((?:教学楼|实验楼|信息楼|综合楼|外语楼|理科楼|文科楼|艺术楼|体育馆|实训楼|教[一二三四五六七八九十\d]|主楼|北楼|南楼|东楼|西楼)[A-Za-z0-9\-一二三四五六七八九十]*)',
    ).firstMatch(text);
    if (building != null) return building.group(1)!.trim();

    return null;
  }

  static String? _extractTeacher(String text) {
    final labeled = RegExp(
      r'(?:任课教师|授课教师|教师|老师)\s*:\s*([^\s,，;；|]+)',
    ).firstMatch(text);
    if (labeled != null) return labeled.group(1)!.trim();

    final titled = RegExp(
      r'([\u4e00-\u9fa5]{1,4}(?:老师|教授|副教授|讲师))',
    ).firstMatch(text);
    if (titled != null) return titled.group(1)!.trim();

    return null;
  }

  /// 从单行中移除已知的星期、节次、周次、地点、教师标记，提取课程名称
  static String _stripMetadataTokens(String line) {
    var s = line;
    s = s.replaceAll(RegExp(r'(?:星期|周|礼拜)[一二三四五六日天1-7]'), ' ');
    s = s.replaceAll(
      RegExp(r'第?\s*\d{1,2}\s*(?:[-~至]\s*\d{1,2})?\s*节'),
      ' ',
    );
    s = s.replaceAll(
      RegExp(
        r'第?\s*\d{1,2}\s*(?:[-~至]\s*\d{1,2})?\s*(?:[单双]\s*周|周(?:\s*\(?[单双]周?\)?)?)',
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'(?:\([单双]\)|[单双]周)'), ' ');
    s = s.replaceAll(RegExp(r'@[^\s,，;；|]+'), ' ');
    s = s.replaceAll(RegExp(r'(?:上课地点|地点|教室)\s*:\s*[^\s,，;；|]+'), ' ');
    s = s.replaceAll(
      RegExp(
        r'(?:教学楼|实验楼|信息楼|综合楼|外语楼|理科楼|文科楼|艺术楼|体育馆|实训楼|教[一二三四五六七八九十\d]|主楼|北楼|南楼|东楼|西楼)[A-Za-z0-9\-一二三四五六七八九十]*',
      ),
      ' ',
    );
    s = s.replaceAll(
      RegExp(r'(?:任课教师|授课教师|教师|老师)\s*:\s*[^\s,，;；|]+'),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[\u4e00-\u9fa5]{1,4}(?:老师|教授|副教授|讲师)'), ' ');
    s = s.replaceAll(RegExp(r'[|,，;；\t]+'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }
}

class _CourseDraft {
  _CourseDraft({
    this.name = '',
    this.weekday,
  });

  String name;
  String teacher = '';
  String location = '';
  int? weekday;
  int? startSection;
  int? endSection;
  int startWeek = 1;
  int endWeek = 16;
  WeekParity parity = WeekParity.all;

  bool get hasCoreInfo => name.isNotEmpty && startSection != null;

  Course? toCourse({
    required String id,
    required int? fallbackWeekday,
    required Map<String, int> colorMap,
  }) {
    final resolvedWeekday = weekday ?? fallbackWeekday;
    if (name.trim().isEmpty || resolvedWeekday == null || startSection == null) {
      return null;
    }

    final cleanName = name.trim();
    final colorIndex = colorMap.putIfAbsent(
      cleanName,
      () => colorMap.length % 7,
    );

    final sStart = startSection!.clamp(1, 12);
    final sEnd = (endSection ?? sStart).clamp(sStart, 12);

    return Course(
      id: id,
      name: cleanName,
      teacher: teacher.trim(),
      location: location.trim(),
      weekday: resolvedWeekday.clamp(1, 7),
      startSection: sStart,
      endSection: sEnd,
      startWeek: startWeek.clamp(1, 25),
      endWeek: endWeek.clamp(startWeek.clamp(1, 25), 25),
      parity: parity,
      colorIndex: colorIndex,
    );
  }
}
