import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../exam/domain/exam_model.dart';
import '../../identity_code/data/pickup_code_extractor.dart';
import '../../laundry/domain/laundry_machine.dart';
import '../../timetable/domain/course_model.dart';

/// 本地配置纯离线 JSON 导出与换机恢复服务
///
/// 安全红线：仅备份课表、开学日期、学习通待办与手动状态覆盖、考试倒计时、
/// 待取快递、洗衣常用楼层、自定义校园电话与外观主题；
/// 严格不导出任何账号密码、Cookie 或动态身份码凭证。
class BackupService {
  BackupService._();

  static const int currentSchemaVersion = 1;
  static const String magicMarker = 'sgu_box_backup';
  static const int _maxExamEntries = 500;

  /// 允许导出与恢复的纯本地非敏感 SharedPreferences 键白名单
  static const List<String> allowedKeys = [
    'sgu_box_courses_v1',
    'sgu_box_semester_start_v1',
    'sgu_box_jw_url_v1',
    'sgu_box_chaoxing_tasks_v1',
    'sgu_box_chaoxing_notices_v1',
    'sgu_box_chaoxing_manual_overrides_v1',
    'sgu_box_exams_v1',
    'sgu_box_pickup_records_v1',
    'sgu_box_laundry_preferred_campus_v1',
    'sgu_box_laundry_preferred_building_v1',
    'sgu_box_laundry_preferred_room_v1',
    'sgu_box_custom_campus_contacts_v1',
    'sgu_box_theme_mode_v1',
  ];

  /// 导出当前非敏感本地配置为格式化 JSON 字符串
  static Future<BackupExportResult> exportToJson({bool includePickupCodes = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final data = <String, dynamic>{};
    for (final key in allowedKeys) {
      final val = prefs.get(key);
      if (val == null || val == '') continue;
      if (key == 'sgu_box_pickup_records_v1' && !includePickupCodes) continue;
      if (val is! String || !_isValidValueForKey(key, val)) {
        if (key == 'sgu_box_exams_v1' && _countJsonList(val) > _maxExamEntries) {
          throw const FormatException('考试超过 500 场，请先清理已结束的考试再备份');
        }
        throw FormatException('配置项 $key 格式异常或数量超限，未复制不完整的备份');
      }
      data[key] = _sanitize(key, val);
    }
    if (data.isEmpty) throw const FormatException('暂无可导出的配置');

    final payload = <String, dynamic>{
      'app': magicMarker,
      'schemaVersion': currentSchemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'data': data,
    };

    final courseCount = _countJsonList(data['sgu_box_courses_v1']);
    final taskCount = _countJsonList(data['sgu_box_chaoxing_tasks_v1']);

    return BackupExportResult(
      jsonString: const JsonEncoder.withIndent('  ').convert(payload),
      keyCount: data.length,
      courseCount: courseCount,
      taskCount: taskCount,
    );
  }

  // 旧备份也移除登录临时参数与短信原文。
  static String _sanitize(String key, String value) {
    if (key == 'sgu_box_jw_url_v1') {
      final uri = Uri.parse(value.trim());
      return uri.replace(userInfo: '').removeFragment().toString().split('?').first;
    }
    if (key == 'sgu_box_pickup_records_v1') {
      return jsonEncode(PickupRecord.decodeList(value)
          .map((r) => r.toMap()..remove('rawSnippet')).toList());
    }
    return value;
  }

  /// 纯函数校验并解析备份 JSON，返回仅包含白名单键的干净字典
  static Map<String, String> parseAndValidateBackup(String rawJson, {List<String>? skipped}) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('备份内容不能为空');
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份格式无效：根节点必须是 JSON 对象');
    }
    if (decoded['app'] != magicMarker) {
      throw const FormatException('不是有效的韶院盒子备份文件');
    }
    final version = decoded['schemaVersion'];
    if (version is! int || version < 1 || version > currentSchemaVersion) {
      throw FormatException('不支持的备份版本：$version');
    }
    final rawData = decoded['data'];
    if (rawData is! Map) {
      throw const FormatException('备份缺少 data 字段');
    }

    final allowedSet = allowedKeys.toSet();
    final filtered = <String, String>{};
    for (final entry in rawData.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      if (!allowedSet.contains(k)) continue;
      if (v is! String || !_isValidValueForKey(k, v)) {
        skipped?.add(k);
        continue;
      }
      filtered[k] = _sanitize(k, v);
    }
    if (filtered.isEmpty) {
      throw const FormatException('备份中未包含可恢复的有效配置项');
    }
    return filtered;
  }

  static bool _isValidValueForKey(String key, String value) {
    switch (key) {
      case 'sgu_box_courses_v1':
        try {
          final decoded = jsonDecode(value);
          if (decoded is! List || decoded.length > _maxListEntries) {
            return false;
          }
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) return false;
            Course.fromMap(item);
          }
          return true;
        } catch (_) {
          return false;
        }
      case 'sgu_box_semester_start_v1':
        return DateTime.tryParse(value.trim()) != null;
      case 'sgu_box_jw_url_v1':
        final uri = Uri.tryParse(value.trim());
        return uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.host.trim().isNotEmpty;
      case 'sgu_box_exams_v1':
        try {
          final decoded = jsonDecode(value);
          if (decoded is! List || decoded.length > _maxExamEntries) {
            return false;
          }
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) return false;
            if (ExamEntry.tryFromMap(item) == null) return false;
          }
          return true;
        } catch (_) {
          return false;
        }
      case 'sgu_box_chaoxing_tasks_v1':
      case 'sgu_box_chaoxing_notices_v1':
      case 'sgu_box_pickup_records_v1':
      case 'sgu_box_custom_campus_contacts_v1':
        return _isValidJsonMapList(value);
      case 'sgu_box_chaoxing_manual_overrides_v1':
        try {
          final decoded = jsonDecode(value);
          if (decoded is! Map) return false;
          return decoded.entries.every(
            (e) => e.key is String && e.value is bool,
          );
        } catch (_) {
          return false;
        }
      case 'sgu_box_laundry_preferred_campus_v1':
        return LaundryCampus.values.any((c) => c.id == value.trim());
      case 'sgu_box_laundry_preferred_building_v1':
      case 'sgu_box_laundry_preferred_room_v1':
        final trimmed = value.trim();
        return trimmed.isNotEmpty && trimmed.length <= 100;
      case 'sgu_box_theme_mode_v1':
        const allowedThemes = {'light', 'dark', 'system'};
        return allowedThemes.contains(value.trim());
      default:
        return false;
    }
  }

  static const int _maxListEntries = 1000;

  static bool _isValidJsonMapList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.length > _maxListEntries) return false;
      return decoded.every((item) => item is Map);
    } catch (_) {
      return false;
    }
  }

  /// 从 JSON 字符串恢复白名单内的非敏感本地配置
  static Future<BackupImportResult> importFromJson(String rawJson) async {
    final skipped = <String>[];
    final data = parseAndValidateBackup(rawJson, skipped: skipped);
    final prefs = await SharedPreferences.getInstance();

    var restoredKeys = 0;
    for (final entry in data.entries) {
      if (!await prefs.setString(entry.key, entry.value)) {
        throw FormatException('配置项 ${entry.key} 写入失败，已写入 $restoredKeys 项');
      }
      restoredKeys++;
    }

    return BackupImportResult(
      restoredKeys: restoredKeys,
      skippedKeys: List.unmodifiable(skipped),
      courseCount: _countJsonList(data['sgu_box_courses_v1']),
      taskCount: _countJsonList(data['sgu_box_chaoxing_tasks_v1']),
    );
  }

  static int _countJsonList(dynamic raw) {
    if (raw is! String || raw.isEmpty) return 0;
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.length : 0;
    } catch (_) {
      return 0;
    }
  }
}

@immutable
class BackupExportResult {
  const BackupExportResult({
    required this.jsonString,
    required this.keyCount,
    required this.courseCount,
    required this.taskCount,
  });

  final String jsonString;
  final int keyCount;
  final int courseCount;
  final int taskCount;
}

@immutable
class BackupImportResult {
  const BackupImportResult({
    required this.restoredKeys,
    this.skippedKeys = const [],
    required this.courseCount,
    required this.taskCount,
  });

  final int restoredKeys;
  final List<String> skippedKeys;
  final int courseCount;
  final int taskCount;
}
