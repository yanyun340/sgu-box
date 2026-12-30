import 'dart:convert';

/// 单双周类型
enum WeekParity {
  all, // 每周
  odd, // 单周
  even, // 双周
}

/// 课程数据模型
class Course {
  const Course({
    required this.id,
    required this.name,
    required this.teacher,
    required this.location,
    required this.weekday, // 1=周一 ... 7=周日
    required this.startSection, // 1..12
    required this.endSection, // 1..12
    required this.startWeek,
    required this.endWeek,
    this.parity = WeekParity.all,
    this.colorIndex = 0,
  });

  final String id;
  final String name;
  final String teacher;
  final String location;
  final int weekday;
  final int startSection;
  final int endSection;
  final int startWeek;
  final int endWeek;
  final WeekParity parity;
  final int colorIndex;

  int get span => (endSection - startSection + 1).clamp(1, 12);

  /// 判断课程在指定教学周是否有课
  bool isActiveInWeek(int week) {
    if (week < startWeek || week > endWeek) return false;
    switch (parity) {
      case WeekParity.all:
        return true;
      case WeekParity.odd:
        return week.isOdd;
      case WeekParity.even:
        return week.isEven;
    }
  }

  Course copyWith({
    String? id,
    String? name,
    String? teacher,
    String? location,
    int? weekday,
    int? startSection,
    int? endSection,
    int? startWeek,
    int? endWeek,
    WeekParity? parity,
    int? colorIndex,
  }) {
    return Course(
      id: id ?? this.id,
      name: name ?? this.name,
      teacher: teacher ?? this.teacher,
      location: location ?? this.location,
      weekday: weekday ?? this.weekday,
      startSection: startSection ?? this.startSection,
      endSection: endSection ?? this.endSection,
      startWeek: startWeek ?? this.startWeek,
      endWeek: endWeek ?? this.endWeek,
      parity: parity ?? this.parity,
      colorIndex: colorIndex ?? this.colorIndex,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'teacher': teacher,
      'location': location,
      'weekday': weekday,
      'startSection': startSection,
      'endSection': endSection,
      'startWeek': startWeek,
      'endWeek': endWeek,
      'parity': parity.name,
      'colorIndex': colorIndex,
    };
  }

  factory Course.fromMap(Map<String, dynamic> map) {
    final startSection =
        (map['startSection'] as num?)?.toInt().clamp(1, 12) ?? 1;
    final endSection =
        ((map['endSection'] as num?)?.toInt() ?? (startSection + 1))
            .clamp(startSection, 12);
    final startWeek = (map['startWeek'] as num?)?.toInt().clamp(1, 25) ?? 1;
    final endWeek =
        ((map['endWeek'] as num?)?.toInt() ?? 16).clamp(startWeek, 25);
    return Course(
      id: map['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: map['name'] as String? ?? '未命名课程',
      teacher: map['teacher'] as String? ?? '',
      location: map['location'] as String? ?? '',
      weekday: (map['weekday'] as num?)?.toInt().clamp(1, 7) ?? 1,
      startSection: startSection,
      endSection: endSection,
      startWeek: startWeek,
      endWeek: endWeek,
      parity: WeekParity.values.firstWhere(
        (e) => e.name == map['parity'],
        orElse: () => WeekParity.all,
      ),
      colorIndex: (map['colorIndex'] as num?)?.toInt() ?? 0,
    );
  }

  static String encodeList(List<Course> courses) =>
      jsonEncode(courses.map((c) => c.toMap()).toList());

  static List<Course> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(Course.fromMap)
        .toList();
  }
}

/// 节次作息时间表（韶关学院官方作息时间，11-12 节保留兼容晚间选修）
class SectionTime {
  const SectionTime(this.section, this.start, this.end);

  final int section;
  final String start;
  final String end;

  static const List<SectionTime> defaults = [
    SectionTime(1, '08:00', '08:45'),
    SectionTime(2, '08:55', '09:40'),
    SectionTime(3, '10:00', '10:45'),
    SectionTime(4, '10:55', '11:40'),
    SectionTime(5, '14:40', '15:25'),
    SectionTime(6, '15:35', '16:20'),
    SectionTime(7, '16:40', '17:25'),
    SectionTime(8, '17:25', '18:10'),
    SectionTime(9, '19:30', '20:15'),
    SectionTime(10, '20:25', '21:10'),
    SectionTime(11, '21:20', '22:05'),
    SectionTime(12, '22:10', '22:55'),
  ];

  static String rangeText(int startSection, int endSection) {
    final s = defaults[(startSection - 1).clamp(0, defaults.length - 1)].start;
    final e = defaults[(endSection - 1).clamp(0, defaults.length - 1)].end;
    return '$s - $e';
  }
}

/// 教学周计算工具
class SemesterCalendar {
  SemesterCalendar._();

  /// 返回指定年月的第一个周一
  static DateTime firstMondayOfMonth(int year, int month) {
    final first = DateTime(year, month, 1);
    final offset = (DateTime.monday - first.weekday + 7) % 7;
    return first.add(Duration(days: offset));
  }

  /// 韶关学院默认学期第一周周一：
  /// - 秋季学期（8月–次年1月）：9 月第 1 个周一（如 2026-09-07，2026-12-09 对应第 14 周）
  /// - 春季学期（2月–7月）：3 月第 1 个周一
  static DateTime defaultSemesterStart(DateTime reference) {
    if (reference.month >= 8) {
      return firstMondayOfMonth(reference.year, 9);
    }
    if (reference.month == 1) {
      return firstMondayOfMonth(reference.year - 1, 9);
    }
    return firstMondayOfMonth(reference.year, 3);
  }

  /// 根据开学第一天日期直接按 7 天一周期计算所属教学周（最小为 1，最大 25）
  /// 不再强行对齐到周一，避免周日开学时将前一个自然周计为第 1 周导致全局偏大 1 周。
  static int computeWeekNumber(DateTime semesterStart, DateTime targetDate) {
    return weekForDate(semesterStart, targetDate).clamp(1, 25);
  }

  /// 首页和提醒需要识别学期外日期，只有周选择器应将周次限制在 1..25。
  static int weekForDate(DateTime semesterStart, DateTime targetDate) {
    final startDay = DateTime.utc(
      semesterStart.year,
      semesterStart.month,
      semesterStart.day,
    );
    final targetDay = DateTime.utc(
      targetDate.year,
      targetDate.month,
      targetDate.day,
    );
    final diffDays = targetDay.difference(startDay).inDays;
    return diffDays < 0 ? 0 : diffDays ~/ 7 + 1;
  }
}
