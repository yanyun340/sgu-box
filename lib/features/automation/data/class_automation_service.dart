import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';

/// 单节即将到来的课程时间事件（下发给 Android 原生调度器）
@immutable
class ScheduledClassEvent {
  const ScheduledClassEvent({
    required this.title,
    required this.location,
    required this.sectionLabel,
    required this.startMs,
    required this.endMs,
  });

  final String title;
  final String location;
  final String sectionLabel;
  final int startMs;
  final int endMs;

  Map<String, dynamic> toMap() => {
        'title': title,
        'location': location,
        'sectionLabel': sectionLabel,
        'startMs': startMs,
        'endMs': endMs,
      };
}

@immutable
class ClassAutomationState {
  const ClassAutomationState({
    this.autoMuteEnabled = false,
    this.nextClassNotifyEnabled = false,
    this.hasDndAccess = false,
    this.hasNotificationPermission = false,
    this.scheduledCount = 0,
  });

  final bool autoMuteEnabled;
  final bool nextClassNotifyEnabled;
  final bool hasDndAccess;
  final bool hasNotificationPermission;
  final int scheduledCount;

  ClassAutomationState copyWith({
    bool? autoMuteEnabled,
    bool? nextClassNotifyEnabled,
    bool? hasDndAccess,
    bool? hasNotificationPermission,
    int? scheduledCount,
  }) {
    return ClassAutomationState(
      autoMuteEnabled: autoMuteEnabled ?? this.autoMuteEnabled,
      nextClassNotifyEnabled:
          nextClassNotifyEnabled ?? this.nextClassNotifyEnabled,
      hasDndAccess: hasDndAccess ?? this.hasDndAccess,
      hasNotificationPermission:
          hasNotificationPermission ?? this.hasNotificationPermission,
      scheduledCount: scheduledCount ?? this.scheduledCount,
    );
  }
}

/// 课堂智能助手（上课自动静音 / 下课恢复 + 锁屏下节课常驻通知）
class ClassAutomationController extends StateNotifier<ClassAutomationState> {
  ClassAutomationController(this._ref) : super(const ClassAutomationState()) {
    _init();
  }

  static const _channel = MethodChannel('sgu_box/class_automation');
  static const _kAutoMute = 'sgu_box_auto_mute_enabled_v1';
  static const _kNextNotify = 'sgu_box_next_class_notify_enabled_v1';

  final Ref _ref;
  bool _initialized = false;

  /// 纯函数：将课表按当前学期周次与单双周展开为未来 [days] 天的精确课程时间事件
  static List<ScheduledClassEvent> expandUpcomingClassEvents({
    required List<Course> courses,
    required DateTime semesterStart,
    required DateTime now,
    int days = 7,
  }) {
    if (courses.isEmpty) return const [];
    final results = <ScheduledClassEvent>[];
    final todayBase = DateTime(now.year, now.month, now.day);

    for (var d = 0; d < days; d++) {
      final dayDate = todayBase.add(Duration(days: d));
      final week = SemesterCalendar.computeWeekNumber(semesterStart, dayDate);
      final weekday = dayDate.weekday;

      for (final course in courses) {
        if (course.weekday != weekday) continue;
        if (!course.isActiveInWeek(week)) continue;
        final startIdx = (course.startSection - 1)
            .clamp(0, SectionTime.defaults.length - 1);
        final endIdx = (course.endSection - 1)
            .clamp(startIdx, SectionTime.defaults.length - 1);
        final startClock = SectionTime.defaults[startIdx].start.split(':');
        final endClock = SectionTime.defaults[endIdx].end.split(':');

        final startDt = DateTime(
          dayDate.year,
          dayDate.month,
          dayDate.day,
          int.parse(startClock[0]),
          int.parse(startClock[1]),
        );
        final endDt = DateTime(
          dayDate.year,
          dayDate.month,
          dayDate.day,
          int.parse(endClock[0]),
          int.parse(endClock[1]),
        );

        // 跳过今天已经下课的课程
        if (!endDt.isAfter(now)) continue;

        final secLabel = course.startSection == course.endSection
            ? '第${course.startSection}节'
            : '第${course.startSection}-${course.endSection}节';

        results.add(
          ScheduledClassEvent(
            title: course.name,
            location: course.location,
            sectionLabel: secLabel,
            startMs: startDt.millisecondsSinceEpoch,
            endMs: endDt.millisecondsSinceEpoch,
          ),
        );
      }
    }

    results.sort((a, b) => a.startMs.compareTo(b.startMs));
    return results;
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final autoMute = prefs.getBool(_kAutoMute) ?? false;
    final nextNotify = prefs.getBool(_kNextNotify) ?? false;
    final dnd = await _hasDndAccess();
    final notif = await _hasNotificationPermission();
    if (!mounted) return;
    state = state.copyWith(
      autoMuteEnabled: autoMute,
      nextClassNotifyEnabled: nextNotify,
      hasDndAccess: dnd,
      hasNotificationPermission: notif,
    );
    _initialized = true;
    await syncWithTimetable();
  }

  Future<void> refreshPermissions() async {
    final dnd = await _hasDndAccess();
    final notif = await _hasNotificationPermission();
    if (!mounted) return;
    state = state.copyWith(
      hasDndAccess: dnd,
      hasNotificationPermission: notif,
    );
    await syncWithTimetable();
  }

  Future<bool> setAutoMute(bool enabled) async {
    if (enabled && Platform.isAndroid) {
      final hasAccess = await _hasDndAccess();
      if (!hasAccess) {
        await openDndSettings();
        return false;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoMute, enabled);
    if (!mounted) return false;
    state = state.copyWith(autoMuteEnabled: enabled);
    await syncWithTimetable();
    return true;
  }

  Future<bool> setNextClassNotify(bool enabled) async {
    if (enabled && Platform.isAndroid) {
      var hasPerm = await _hasNotificationPermission();
      if (!hasPerm) {
        hasPerm = await _requestNotificationPermission();
      }
      if (!mounted) return false;
      state = state.copyWith(hasNotificationPermission: hasPerm);
      if (!hasPerm) return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNextNotify, enabled);
    if (!mounted) return false;
    state = state.copyWith(nextClassNotifyEnabled: enabled);
    await syncWithTimetable();
    return true;
  }

  Future<void> syncWithTimetable() async {
    if (!_initialized) return;
    final timetable = _ref.read(timetableProvider);
    final events = expandUpcomingClassEvents(
      courses: timetable.courses,
      semesterStart: timetable.semesterStart,
      now: DateTime.now(),
      days: 7,
    );
    if (mounted) {
      state = state.copyWith(scheduledCount: events.length);
    }
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('syncSchedule', {
        'autoMute': state.autoMuteEnabled,
        'nextClassNotify': state.nextClassNotifyEnabled,
        'events': events.map((e) => e.toMap()).toList(growable: false),
      });
    } catch (_) {
      // 非 Android 或原生通道不可用时安全忽略
    }
  }

  Future<bool> _hasDndAccess() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hasDndAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openDndSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openDndSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _hasNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hasNotificationPermission') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('requestNotificationPermission') ??
          false;
    } catch (_) {
      return false;
    }
  }
}

final classAutomationProvider =
    StateNotifierProvider<ClassAutomationController, ClassAutomationState>(
  (ref) {
    final ctrl = ClassAutomationController(ref);
    // 课表或开学日期变动时自动重排未来 7 天闹钟与常驻通知
    ref.listen(timetableProvider, (_, __) {
      ctrl.syncWithTimetable();
    });
    return ctrl;
  },
);
