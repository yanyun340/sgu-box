import 'dart:convert';
import 'package:flutter/material.dart';

/// 考试类型分类
enum ExamType {
  finalExam('期末', Color(0xFF2563EB)),
  midterm('期中', Color(0xFF7C3AED)),
  makeup('补考', Color(0xFFD97706)),
  cet('四六级', Color(0xFF0D9488)),
  teacherCert('教资', Color(0xFFE11D48)),
  other('其他', Color(0xFF64748B));

  const ExamType(this.label, this.color);

  final String label;
  final Color color;

  static ExamType fromName(String? raw) {
    if (raw == null || raw.isEmpty) return ExamType.finalExam;
    for (final item in ExamType.values) {
      if (item.name == raw || item.label == raw) return item;
    }
    return ExamType.finalExam;
  }
}

/// 单场考试安排模型（纯本地存储，兼容离线备份与校园地图考场导航）
@immutable
class ExamEntry {
  const ExamEntry({
    required this.id,
    required this.courseName,
    this.type = ExamType.finalExam,
    required this.startTime,
    this.durationMinutes = 120,
    this.location = '',
    this.seatNumber = '',
    this.note = '',
  });

  final String id;
  final String courseName;
  final ExamType type;
  final DateTime startTime;
  final int durationMinutes;
  final String location;
  final String seatNumber;
  final String note;

  DateTime get endTime => startTime.add(Duration(minutes: durationMinutes));

  bool isEnded({DateTime? now}) {
    final current = now ?? DateTime.now();
    return current.isAfter(endTime);
  }

  bool isOngoing({DateTime? now}) {
    final current = now ?? DateTime.now();
    return !current.isBefore(startTime) && !current.isAfter(endTime);
  }

  /// 距离开考 24 小时内（或正在开考）进入紧迫提醒态
  bool isUrgent({DateTime? now}) {
    final current = now ?? DateTime.now();
    if (isEnded(now: current)) return false;
    return startTime.difference(current) <= const Duration(hours: 24);
  }

  /// 简洁倒计时徽章文案（适配卡片角标与首页快览）
  String countdownBadge({DateTime? now}) {
    final current = now ?? DateTime.now();
    if (isEnded(now: current)) return '已结束';
    if (isOngoing(now: current)) {
      final remainMins = endTime.difference(current).inMinutes.clamp(1, 999);
      return '考试中 · 剩$remainMins分';
    }
    final diff = startTime.difference(current);
    if (diff.inMinutes < 1) return '即将开考';
    if (diff.inHours < 1) return '${diff.inMinutes}分钟后';
    if (diff.inHours < 24) {
      final h = diff.inHours;
      final m = diff.inMinutes % 60;
      return m == 0 ? '$h小时后' : '$h小时$m分';
    }
    final days = diff.inDays;
    return '$days天后';
  }

  /// 距离开考的精确主数值与单位（供考试页 Hero 倒计时使用）
  ({String value, String unit}) countdownHeroParts({DateTime? now}) {
    final current = now ?? DateTime.now();
    if (isEnded(now: current)) return (value: '0', unit: '已结束');
    if (isOngoing(now: current)) {
      final remainMins = endTime.difference(current).inMinutes.clamp(1, 999);
      return (value: '$remainMins', unit: '分钟后交卷');
    }
    final diff = startTime.difference(current);
    if (diff.inHours < 1) {
      return (value: '${diff.inMinutes.clamp(1, 59)}', unit: '分钟后开考');
    }
    if (diff.inHours < 24) {
      return (value: '${diff.inHours}', unit: '小时后开考');
    }
    return (value: '${diff.inDays}', unit: '天后开考');
  }

  String get timeRangeText {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(startTime.hour)}:${two(startTime.minute)}–'
        '${two(endTime.hour)}:${two(endTime.minute)}';
  }

  ExamEntry copyWith({
    String? id,
    String? courseName,
    ExamType? type,
    DateTime? startTime,
    int? durationMinutes,
    String? location,
    String? seatNumber,
    String? note,
  }) {
    return ExamEntry(
      id: id ?? this.id,
      courseName: courseName ?? this.courseName,
      type: type ?? this.type,
      startTime: startTime ?? this.startTime,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      location: location ?? this.location,
      seatNumber: seatNumber ?? this.seatNumber,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'courseName': courseName,
      'type': type.name,
      'startTimeMs': startTime.millisecondsSinceEpoch,
      'durationMinutes': durationMinutes,
      'location': location,
      'seatNumber': seatNumber,
      'note': note,
    };
  }

  static const int _maxEpochMs = 8640000000000000;

  static ExamEntry? tryFromMap(Map<String, dynamic> map) {
    final rawId = map['id'];
    if (rawId is! String) return null;
    final id = rawId.trim();
    if (id.isEmpty) return null;

    final rawName = map['courseName'];
    if (rawName is! String) return null;
    final name = rawName.trim();
    if (name.isEmpty) return null;

    final rawMs = map['startTimeMs'];
    if (rawMs is! num || !rawMs.isFinite) return null;
    final ms = rawMs.toInt();
    if (ms < -_maxEpochMs || ms > _maxEpochMs) return null;
    final start = DateTime.fromMillisecondsSinceEpoch(ms);

    final rawDuration = map['durationMinutes'];
    if (rawDuration != null && (rawDuration is! num || !rawDuration.isFinite)) {
      return null;
    }
    final duration = ((rawDuration as num?)?.toInt() ?? 120).clamp(15, 480);

    final rawType = map['type'];
    if (rawType != null && rawType is! String) return null;

    final rawLocation = map['location'];
    if (rawLocation != null && rawLocation is! String) return null;

    final rawSeat = map['seatNumber'];
    if (rawSeat != null && rawSeat is! String) return null;

    final rawNote = map['note'];
    if (rawNote != null && rawNote is! String) return null;

    return ExamEntry(
      id: id,
      courseName: name,
      type: ExamType.fromName(rawType as String?),
      startTime: start,
      durationMinutes: duration,
      location: (rawLocation as String?)?.trim() ?? '',
      seatNumber: (rawSeat as String?)?.trim() ?? '',
      note: (rawNote as String?)?.trim() ?? '',
    );
  }

  static String encodeList(List<ExamEntry> entries) {
    return jsonEncode(entries.map((e) => e.toMap()).toList(growable: false));
  }

  // 改期后再次导入原始行会复用解析器生成的 ID。旧存档也需要消除冲突。
  ExamEntry withUniqueId(Set<String> ids) {
    if (ids.add(id)) return this;
    var suffix = 1;
    while (!ids.add('${id}_$suffix')) {
      suffix++;
    }
    return copyWith(id: '${id}_$suffix');
  }

  static List<ExamEntry> decodeList(String raw) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const [];
    }
    if (decoded is! List) return const [];
    final out = <ExamEntry>[];
    final ids = <String>{};
    for (final item in decoded) {
      try {
        if (item is Map<String, dynamic>) {
          final parsed = tryFromMap(item);
          if (parsed != null) out.add(parsed.withUniqueId(ids));
        } else if (item is Map) {
          final mapped = <String, dynamic>{};
          var allStringKeys = true;
          for (final entry in item.entries) {
            if (entry.key is! String) {
              allStringKeys = false;
              break;
            }
            mapped[entry.key as String] = entry.value;
          }
          if (allStringKeys) {
            final parsed = tryFromMap(mapped);
            if (parsed != null) out.add(parsed.withUniqueId(ids));
          }
        }
      } catch (_) {
        // 单条损坏数据跳过，不清空同列表其余正常考试
      }
    }
    return out;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ExamEntry &&
        other.id == id &&
        other.courseName == courseName &&
        other.type == type &&
        other.startTime == startTime &&
        other.durationMinutes == durationMinutes &&
        other.location == location &&
        other.seatNumber == seatNumber &&
        other.note == note;
  }

  @override
  int get hashCode => Object.hash(
        id,
        courseName,
        type,
        startTime,
        durationMinutes,
        location,
        seatNumber,
        note,
      );
}
