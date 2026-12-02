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
    return Course(
      id: map['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: map['name'] as String? ?? '未命名课程',
      teacher: map['teacher'] as String? ?? '',
      location: map['location'] as String? ?? '',
      weekday: (map['weekday'] as num?)?.toInt().clamp(1, 7) ?? 1,
      startSection: (map['startSection'] as num?)?.toInt().clamp(1, 12) ?? 1,
      endSection: (map['endSection'] as num?)?.toInt().clamp(1, 12) ?? 2,
      startWeek: (map['startWeek'] as num?)?.toInt().clamp(1, 25) ?? 1,
      endWeek: (map['endWeek'] as num?)?.toInt().clamp(1, 25) ?? 16,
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

/// 节次作息时间表（默认高校通用作息，可在后续支持自定义）
class SectionTime {
  const SectionTime(this.section, this.start, this.end);

  final int section;
  final String start;
  final String end;

  static const List<SectionTime> defaults = [
    SectionTime(1, '08:20', '09:05'),
    SectionTime(2, '09:15', '10:00'),
    SectionTime(3, '10:20', '11:05'),
    SectionTime(4, '11:15', '12:00'),
    SectionTime(5, '14:30', '15:15'),
    SectionTime(6, '15:25', '16:10'),
    SectionTime(7, '16:30', '17:15'),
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

  /// 根据开学第一周周一日期计算当前属于第几周（最小为 1，最大 25）
  static int computeWeekNumber(DateTime semesterStart, DateTime targetDate) {
    final startMonday = DateTime(
      semesterStart.year,
      semesterStart.month,
      semesterStart.day,
    ).subtract(Duration(days: semesterStart.weekday - 1));
    final targetDay = DateTime(targetDate.year, targetDate.month, targetDate.day);
    final diffDays = targetDay.difference(startMonday).inDays;
    if (diffDays < 0) return 1;
    return (diffDays ~/ 7 + 1).clamp(1, 25);
  }
}
