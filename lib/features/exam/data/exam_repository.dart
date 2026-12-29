import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/exam_model.dart';

/// 考试倒计时纯本地仓库与教务考试文本批量解析器
class ExamRepository {
  const ExamRepository();

  /// 与 BackupService 白名单对齐的持久化键名
  static const String storageKey = 'sgu_box_exams_v1';

  Future<List<ExamEntry>> loadExams() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const [];
    return ExamEntry.decodeList(raw);
  }

  Future<void> saveExams(List<ExamEntry> exams) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, ExamEntry.encodeList(exams));
  }

  /// 纯离线正则批量解析教务考试安排 / 群公告文本
  ///
  /// 支持以下常见粘贴格式：
  /// - 教务表格行：`高等数学A1\t2026-01-12(08:30-10:30)\t善德楼302\t28`
  /// - 空格分隔行：`概率论与数理统计  2026年1月14日 14:30-16:30  立德楼A201  座位号：15`
  /// - 键值对行：`科目：操作系统 时间：2026/01/16 14:40-16:40 考场：科技楼B302 座位：09`
  /// - 缺少年份：`数据结构 01月15日 10:00-12:00 才德楼301 12座`
  static List<ExamEntry> parseBatchText(
    String rawText, {
    DateTime? referenceNow,
    ExamType defaultType = ExamType.finalExam,
  }) {
    final now = referenceNow ?? DateTime.now();
    final lines = rawText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');

    final results = <ExamEntry>[];
    final seenKeys = <String>{};
    var seq = 0;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || _isHeaderLine(line)) continue;

      final parsed = _parseSingleLine(
        line,
        now: now,
        defaultType: defaultType,
        seq: seq,
      );
      if (parsed == null) continue;

      final dedupeKey =
          '${parsed.courseName.toLowerCase()}|${parsed.startTime.millisecondsSinceEpoch}';
      if (seenKeys.add(dedupeKey)) {
        results.add(parsed);
        seq++;
      }
    }

    results.sort((a, b) => a.startTime.compareTo(b.startTime));
    return results;
  }

  static final RegExp _fullDateRegex = RegExp(
    r'(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?',
  );
  static final RegExp _shortDateRegex = RegExp(
    r'(?<!\d)(\d{1,2})\s*月\s*(\d{1,2})\s*日|(?<!\d)(\d{1,2})[-/](\d{1,2})(?=\s|\(|（|$)',
  );
  static final RegExp _timeRangeRegex = RegExp(
    r'(\d{1,2})[:：](\d{2})\s*[-~至到–—]\s*(\d{1,2})[:：](\d{2})',
  );
  static final RegExp _singleTimeRegex = RegExp(r'(?<!\d)(\d{1,2})[:：](\d{2})(?!\d)');

  static final RegExp _labeledCourseRegex = RegExp(
    r'(?:课程名?称?|科目|考试科目)\s*[:：]\s*([^\t,，;；]+?)(?=\s+(?:考试)?(?:时间|日期|考场|地点|教室|座位|类型)|$)',
  );
  static final RegExp _labeledLocationRegex = RegExp(
    r'(?:考场地点|考试地点|考场|教室|地点)\s*[:：]\s*([^\t,，;；]+?)(?=\s+(?:座位号?|座号|备注|时间|日期)|$)',
  );
  static final RegExp _labeledSeatRegex = RegExp(
    r'(?:座位号?|座号)\s*[:：]?\s*([A-Za-z]?\d{1,3})\s*[号座]?',
  );
  static final RegExp _suffixSeatRegex = RegExp(
    r'(?<![\d:-])(\d{1,3})\s*(?:号座|座|号)(?=\s|$|[，,。；;])',
  );
  static final RegExp _buildingLocationRegex = RegExp(
    r'((?:立德|科技|善德|树德|弘德|厚德|育德|修德|美德|文德|才德|才博|行德|德馨|黎灿|英东|行知|知行|知书|知礼|知遇|善思|敏思|健思|思创|思源|思诚|勤思|静思|仁思|慎思|思贤|真思|学思|思齐|明德|崇德|蔡加赞|蔡志明|卢道和|美术|实验|信息|外语|外国语|医学|南区?1号?教学?|南区?2号?教学?|南一|南二|南1|南2|教一|教二|黄田坝|韩家山|十里亭|体育馆|音乐厅)楼?[\w\-－—A-Za-z0-9#室机房厅]*)',
  );

  static bool _isHeaderLine(String line) {
    final compact = line.replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 4) return true;
    final hasDateOrTime = _fullDateRegex.hasMatch(line) ||
        _shortDateRegex.hasMatch(line) ||
        _timeRangeRegex.hasMatch(line) ||
        _singleTimeRegex.hasMatch(line);
    if (!hasDateOrTime) return true;
    return compact.contains('课程名称') && compact.contains('考试时间');
  }

  static ExamEntry? _parseSingleLine(
    String line, {
    required DateTime now,
    required ExamType defaultType,
    required int seq,
  }) {
    // 1. 提取日期
    int? year;
    int? month;
    int? day;
    Match? dateMatch = _fullDateRegex.firstMatch(line);
    if (dateMatch != null) {
      year = int.tryParse(dateMatch.group(1)!);
      month = int.tryParse(dateMatch.group(2)!);
      day = int.tryParse(dateMatch.group(3)!);
    } else {
      dateMatch = _shortDateRegex.firstMatch(line);
      if (dateMatch == null) return null;
      final mStr = dateMatch.group(1) ?? dateMatch.group(3);
      final dStr = dateMatch.group(2) ?? dateMatch.group(4);
      month = int.tryParse(mStr ?? '');
      day = int.tryParse(dStr ?? '');
      if (month == null || day == null) return null;
      year = now.year;
      final candidate = DateTime(year, month, day);
      // 若缺少年份且日期已过去超过 60 天（如 12 月粘贴 1 月期末考试），自动顺延至次年
      if (now.difference(candidate).inDays > 60) {
        year = now.year + 1;
      }
    }

    if (year == null ||
        month == null ||
        day == null ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31) {
      return null;
    }

    // 2. 提取时间段或开始时间
    var startHour = 9;
    var startMinute = 0;
    var durationMinutes = 120;

    Match? timeMatch = _timeRangeRegex.firstMatch(line);
    if (timeMatch != null) {
      final sh = int.tryParse(timeMatch.group(1)!);
      final sm = int.tryParse(timeMatch.group(2)!);
      final eh = int.tryParse(timeMatch.group(3)!);
      final em = int.tryParse(timeMatch.group(4)!);
      if (sh == null ||
          sm == null ||
          eh == null ||
          em == null ||
          sh > 23 ||
          sm > 59 ||
          eh > 23 ||
          em > 59) {
        return null;
      }
      startHour = sh;
      startMinute = sm;
      final diff = (eh * 60 + em) - (sh * 60 + sm);
      if (diff < 15 || diff > 480) return null;
      durationMinutes = diff;
    } else {
      timeMatch = _singleTimeRegex.firstMatch(line);
      if (timeMatch != null) {
        final sh = int.tryParse(timeMatch.group(1)!);
        final sm = int.tryParse(timeMatch.group(2)!);
        if (sh == null || sm == null || sh > 23 || sm > 59) return null;
        startHour = sh;
        startMinute = sm;
      }
    }

    final startTime = DateTime(year, month, day, startHour, startMinute);
    // 验证日期未因非法日（如 2 月 31 日）溢出到下月
    if (startTime.month != month || startTime.day != day) {
      return null;
    }

    // 3. 识别考试类型
    final detectedType = _detectExamType(line, defaultType);

    // 4. 提取座位号
    var seat = '';
    final labeledSeat = _labeledSeatRegex.firstMatch(line);
    if (labeledSeat != null) {
      seat = labeledSeat.group(1)!.trim();
    } else {
      final suffixSeat = _suffixSeatRegex.firstMatch(line);
      if (suffixSeat != null) {
        seat = suffixSeat.group(1)!.trim();
      }
    }

    // 5. 提取考场地点
    var location = '';
    final labeledLoc = _labeledLocationRegex.firstMatch(line);
    if (labeledLoc != null) {
      location = labeledLoc.group(1)!.trim();
    } else {
      // 从日期/时间之后查找地点更不易与课程名混淆
      final tailStart = timeMatch?.end ?? dateMatch.end;
      final tail = tailStart < line.length ? line.substring(tailStart) : '';
      final buildingInTail = _buildingLocationRegex.firstMatch(tail);
      if (buildingInTail != null) {
        location = buildingInTail.group(1)!.trim();
      } else {
        final buildingAny = _buildingLocationRegex.firstMatch(line);
        if (buildingAny != null) {
          location = buildingAny.group(1)!.trim();
        }
      }
    }

    // 处理制表符 / 多空格列格式（支持无关键词教室与尾列纯数字座位号）
    final columns = line
        .split(RegExp(r'\t+|\s{2,}'))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();

    if (columns.length >= 3) {
      final timeColIdx = columns.indexWhere(
        (c) =>
            _fullDateRegex.hasMatch(c) ||
            _shortDateRegex.hasMatch(c) ||
            _timeRangeRegex.hasMatch(c),
      );
      if (timeColIdx >= 0) {
        if (location.isEmpty && timeColIdx + 1 < columns.length) {
          final cand = _stripFieldLabel(columns[timeColIdx + 1]);
          if (cand.isNotEmpty && !RegExp(r'^\d{1,3}$').hasMatch(cand)) {
            location = cand;
          }
        }
        if (seat.isEmpty) {
          for (var i = timeColIdx + 1; i < columns.length; i++) {
            final col = columns[i];
            if (col == location) continue;
            final pureNum = RegExp(r'^(?:座位号?[:：]?)?([A-Za-z]?\d{1,3})[号座]?$')
                .firstMatch(col);
            if (pureNum != null) {
              seat = pureNum.group(1)!;
              break;
            }
          }
        }
      }
    }

    // 6. 提取课程名
    var courseName = '';
    final labeledCourse = _labeledCourseRegex.firstMatch(line);
    if (labeledCourse != null) {
      courseName = labeledCourse.group(1)!.trim();
    } else {
      final beforeDate = line.substring(0, dateMatch.start).trim();
      courseName = _cleanCourseCandidate(beforeDate);
      if (courseName.isEmpty && columns.isNotEmpty) {
        for (final col in columns) {
          if (_fullDateRegex.hasMatch(col) ||
              _shortDateRegex.hasMatch(col) ||
              _timeRangeRegex.hasMatch(col)) {
            continue;
          }
          if (location.isNotEmpty && col.contains(location)) continue;
          final cleaned = _cleanCourseCandidate(col);
          if (cleaned.isNotEmpty) {
            courseName = cleaned;
            break;
          }
        }
      }
    }

    if (courseName.isEmpty) return null;

    return ExamEntry(
      id: 'exam_${startTime.millisecondsSinceEpoch}_${courseName.hashCode.abs()}_$seq',
      courseName: courseName,
      type: detectedType,
      startTime: startTime,
      durationMinutes: durationMinutes,
      location: location,
      seatNumber: seat,
    );
  }

  static ExamType _detectExamType(String line, ExamType fallback) {
    final lower = line.toLowerCase();
    if (lower.contains('补考') || lower.contains('缓考')) return ExamType.makeup;
    if (lower.contains('四级') ||
        lower.contains('六级') ||
        lower.contains('四六级') ||
        lower.contains('cet')) {
      return ExamType.cet;
    }
    if (lower.contains('教资') || lower.contains('教师资格')) {
      return ExamType.teacherCert;
    }
    if (lower.contains('期中')) return ExamType.midterm;
    if (lower.contains('期末')) return ExamType.finalExam;
    return fallback;
  }

  static String _stripFieldLabel(String raw) {
    return raw
        .replaceFirst(RegExp(r'^(考场地点|考试地点|考场|教室|地点)\s*[:：]\s*'), '')
        .trim();
  }

  static String _cleanCourseCandidate(String raw) {
    var s = raw.trim();
    // 去掉开头的【期末考试】、[补考]、序号 `1.` / `(1)` 等前缀
    s = s.replaceAll(RegExp(r'^[【\[]?(?:期末|期中|补考|缓考|四六级|教资)?考试?[】\]]?\s*'), '');
    s = s.replaceFirst(RegExp(r'^\d{1,2}\s*[.、)\]]\s*'), '');
    // 去掉开头的纯数字课程编号（如 `010203 高等数学`）
    s = s.replaceFirst(RegExp(r'^[A-Za-z]?\d{4,}\s+'), '');
    // 去掉尾部字段标签（如 `时间：`、`考试日期：`）
    s = s.replaceFirst(RegExp(r'\s*(?:考试)?(?:时间|日期)\s*[:：]?\s*$'), '');
    s = s.replaceFirst(RegExp(r'^(?:课程名?称?|科目)\s*[:：]\s*'), '');
    s = s.replaceAll(RegExp(r'^[\s,，;；:：\-—|]+|[\s,，;；:：\-—|]+$'), '');
    return s.trim();
  }
}

@immutable
class ExamState {
  const ExamState({
    this.exams = const [],
    this.isLoading = false,
  });

  final List<ExamEntry> exams;
  final bool isLoading;

  /// 未结束考试（包含正在进行中），按开考时间由近及远排序
  List<ExamEntry> upcomingExams({DateTime? now}) {
    final current = now ?? DateTime.now();
    final list = exams.where((e) => !e.isEnded(now: current)).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    return list;
  }

  /// 已结束考试，按最近结束在前排序
  List<ExamEntry> endedExams({DateTime? now}) {
    final current = now ?? DateTime.now();
    final list = exams.where((e) => e.isEnded(now: current)).toList()
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
    return list;
  }

  ExamState copyWith({
    List<ExamEntry>? exams,
    bool? isLoading,
  }) {
    return ExamState(
      exams: exams ?? this.exams,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class ExamNotifier extends Notifier<ExamState> {
  final ExamRepository _repo = const ExamRepository();
  late Future<void> _initialLoad;
  int _mutationSeq = 0;

  @override
  ExamState build() {
    _initialLoad = _loadInitial();
    return const ExamState(isLoading: true);
  }

  Future<void> _loadInitial() async {
    final loadSeq = _mutationSeq;
    final loaded = await _repo.loadExams();
    // 若加载期间用户已发生增删改操作，放弃陈旧加载结果避免覆写
    if (loadSeq != _mutationSeq) return;
    state = ExamState(exams: loaded, isLoading: false);
  }

  Future<void> reload() async {
    await _initialLoad;
    final seq = ++_mutationSeq;
    state = state.copyWith(isLoading: true);
    final loaded = await _repo.loadExams();
    if (seq != _mutationSeq) return;
    state = ExamState(exams: loaded, isLoading: false);
  }

  Future<void> addOrUpdateExam(ExamEntry entry) async {
    await _initialLoad;
    _mutationSeq++;
    final exists = state.exams.any((e) => e.id == entry.id);
    final updated = exists
        ? state.exams.map((e) => e.id == entry.id ? entry : e).toList()
        : [...state.exams, entry];
    state = state.copyWith(exams: updated, isLoading: false);
    await _repo.saveExams(updated);
  }

  /// 批量导入考试，按「课程名 + 开考时间戳」去重，返回实际新增条数
  Future<int> addBatchExams(List<ExamEntry> entries) async {
    if (entries.isEmpty) return 0;
    await _initialLoad;
    final existingKeys = state.exams
        .map(
          (e) =>
              '${e.courseName.trim().toLowerCase()}|${e.startTime.millisecondsSinceEpoch}',
        )
        .toSet();

    final ids = state.exams.map((e) => e.id).toSet();
    final toAdd = <ExamEntry>[];
    for (final item in entries) {
      final key =
          '${item.courseName.trim().toLowerCase()}|${item.startTime.millisecondsSinceEpoch}';
      if (existingKeys.add(key)) {
        toAdd.add(item.withUniqueId(ids));
      }
    }
    if (toAdd.isEmpty) return 0;

    _mutationSeq++;
    final updated = [...state.exams, ...toAdd];
    state = state.copyWith(exams: updated, isLoading: false);
    await _repo.saveExams(updated);
    return toAdd.length;
  }

  Future<void> deleteExam(String id) async {
    await _initialLoad;
    _mutationSeq++;
    final updated = state.exams.where((e) => e.id != id).toList();
    state = state.copyWith(exams: updated, isLoading: false);
    await _repo.saveExams(updated);
  }

  Future<void> clearEndedExams({DateTime? now}) async {
    await _initialLoad;
    _mutationSeq++;
    final current = now ?? DateTime.now();
    final updated = state.exams.where((e) => !e.isEnded(now: current)).toList();
    state = state.copyWith(exams: updated, isLoading: false);
    await _repo.saveExams(updated);
  }
}

final examProvider =
    NotifierProvider<ExamNotifier, ExamState>(ExamNotifier.new);
