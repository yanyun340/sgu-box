import 'dart:convert';

/// 学习通待办任务紧急程度
enum ChaoxingUrgency {
  overdue,
  critical,
  today,
  upcoming,
  completed,
}

/// 学习通只读作业 / 考试 DDL 模型
class ChaoxingTask {
  const ChaoxingTask({
    required this.id,
    required this.title,
    required this.courseName,
    required this.deadline,
    this.isCompleted = false,
    this.isExam = false,
    this.isDemo = false,
  });

  final String id;
  final String title;
  final String courseName;
  final DateTime deadline;
  final bool isCompleted;
  final bool isExam;
  final bool isDemo;

  /// 计算当前任务是否已逾期
  bool isOverdue({DateTime? now}) {
    if (isCompleted) return false;
    final refNow = now ?? DateTime.now();
    return deadline.isBefore(refNow);
  }

  /// 计算任务紧急程度分级
  ChaoxingUrgency urgency({DateTime? now}) {
    if (isCompleted) return ChaoxingUrgency.completed;
    final refNow = now ?? DateTime.now();
    final diff = deadline.difference(refNow);
    if (diff.isNegative) return ChaoxingUrgency.overdue;
    if (diff.inHours < 6) return ChaoxingUrgency.critical;
    final isSameDay = deadline.year == refNow.year &&
        deadline.month == refNow.month &&
        deadline.day == refNow.day;
    if (isSameDay || diff.inHours < 24) return ChaoxingUrgency.today;
    return ChaoxingUrgency.upcoming;
  }

  /// 计算人类可读的截止倒计时标签
  String remainingLabel({DateTime? now}) {
    if (isCompleted) return '已完成';
    final refNow = now ?? DateTime.now();
    final diff = deadline.difference(refNow);
    if (diff.isNegative) return '已逾期';

    if (diff.inMinutes < 60) {
      final mins = diff.inMinutes <= 0 ? 1 : diff.inMinutes;
      return '剩余 $mins 分钟';
    }

    final isSameDay = deadline.year == refNow.year &&
        deadline.month == refNow.month &&
        deadline.day == refNow.day;

    if (diff.inHours < 12) {
      return '剩余 ${diff.inHours} 小时';
    }
    if (isSameDay) {
      return '今天截止';
    }
    if (diff.inHours < 24) {
      return '剩余 ${diff.inHours} 小时';
    }
    return '剩余 ${diff.inDays} 天';
  }

  ChaoxingTask copyWith({
    String? id,
    String? title,
    String? courseName,
    DateTime? deadline,
    bool? isCompleted,
    bool? isExam,
    bool? isDemo,
  }) {
    return ChaoxingTask(
      id: id ?? this.id,
      title: title ?? this.title,
      courseName: courseName ?? this.courseName,
      deadline: deadline ?? this.deadline,
      isCompleted: isCompleted ?? this.isCompleted,
      isExam: isExam ?? this.isExam,
      isDemo: isDemo ?? this.isDemo,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'courseName': courseName,
      'deadline': deadline.toIso8601String(),
      'isCompleted': isCompleted,
      'isExam': isExam,
      'isDemo': isDemo,
    };
  }

  factory ChaoxingTask.fromMap(Map<String, dynamic> map) {
    final rawDeadline = map['deadline'];
    DateTime parsedDeadline;
    if (rawDeadline is int) {
      parsedDeadline = DateTime.fromMillisecondsSinceEpoch(rawDeadline);
    } else if (rawDeadline is String) {
      parsedDeadline = DateTime.tryParse(rawDeadline) ??
          DateTime.now().add(const Duration(days: 1));
    } else {
      parsedDeadline = DateTime.now().add(const Duration(days: 1));
    }

    return ChaoxingTask(
      id: map['id']?.toString() ??
          'cx_${DateTime.now().microsecondsSinceEpoch}',
      title: (map['title'] ?? map['name'] ?? '未命名任务').toString(),
      courseName: (map['courseName'] ?? map['course'] ?? '学习通课程').toString(),
      deadline: parsedDeadline,
      isCompleted: map['isCompleted'] == true || map['completed'] == true,
      isExam: map['isExam'] == true ||
          map['type']?.toString().toLowerCase() == 'exam',
      isDemo: map['isDemo'] == true,
    );
  }

  static String encodeList(List<ChaoxingTask> list) =>
      jsonEncode(list.map((e) => e.toMap()).toList());

  static List<ChaoxingTask> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(ChaoxingTask.fromMap)
        .toList();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChaoxingTask &&
        other.id == id &&
        other.title == title &&
        other.courseName == courseName &&
        other.deadline == deadline &&
        other.isCompleted == isCompleted &&
        other.isExam == isExam &&
        other.isDemo == isDemo;
  }

  @override
  int get hashCode =>
      Object.hash(id, title, courseName, deadline, isCompleted, isExam, isDemo);
}

/// 学习通只读课程通知模型
class ChaoxingNotice {
  const ChaoxingNotice({
    required this.id,
    required this.title,
    required this.courseName,
    required this.content,
    required this.publishedAt,
    this.isDemo = false,
  });

  final String id;
  final String title;
  final String courseName;
  final String content;
  final DateTime publishedAt;
  final bool isDemo;

  ChaoxingNotice copyWith({
    String? id,
    String? title,
    String? courseName,
    String? content,
    DateTime? publishedAt,
    bool? isDemo,
  }) {
    return ChaoxingNotice(
      id: id ?? this.id,
      title: title ?? this.title,
      courseName: courseName ?? this.courseName,
      content: content ?? this.content,
      publishedAt: publishedAt ?? this.publishedAt,
      isDemo: isDemo ?? this.isDemo,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'courseName': courseName,
      'content': content,
      'publishedAt': publishedAt.toIso8601String(),
      'isDemo': isDemo,
    };
  }

  factory ChaoxingNotice.fromMap(Map<String, dynamic> map) {
    final rawTime = map['publishedAt'] ?? map['time'];
    DateTime parsedTime;
    if (rawTime is int) {
      parsedTime = DateTime.fromMillisecondsSinceEpoch(rawTime);
    } else if (rawTime is String) {
      parsedTime = DateTime.tryParse(rawTime) ?? DateTime.now();
    } else {
      parsedTime = DateTime.now();
    }

    return ChaoxingNotice(
      id: map['id']?.toString() ??
          'cxn_${DateTime.now().microsecondsSinceEpoch}',
      title: (map['title'] ?? '课程通知').toString(),
      courseName: (map['courseName'] ?? map['course'] ?? '学习通').toString(),
      content: (map['content'] ?? '').toString(),
      publishedAt: parsedTime,
      isDemo: map['isDemo'] == true,
    );
  }

  static String encodeList(List<ChaoxingNotice> list) =>
      jsonEncode(list.map((e) => e.toMap()).toList());

  static List<ChaoxingNotice> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(ChaoxingNotice.fromMap)
        .toList();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChaoxingNotice &&
        other.id == id &&
        other.title == title &&
        other.courseName == courseName &&
        other.content == content &&
        other.publishedAt == publishedAt &&
        other.isDemo == isDemo;
  }

  @override
  int get hashCode =>
      Object.hash(id, title, courseName, content, publishedAt, isDemo);
}
