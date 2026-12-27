import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../timetable/data/timetable_repository.dart';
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
    this.lead = 10,
    this.keepBreak = false,
    this.alarmClock = false,
    this.keepLiveInClass = true,
    this.islandMode = 'system',
    this.islandOffsetX = 0,
    this.islandOffsetY = 0,
    this.islandScale = 92,
    this.islandPreview = false,
    this.status = const {},
  });

  final bool autoMuteEnabled;
  final bool nextClassNotifyEnabled;
  final int lead;
  final bool keepBreak;
  final bool alarmClock;
  final bool keepLiveInClass;
  final String islandMode;
  final int islandOffsetX;
  final int islandOffsetY;
  final int islandScale;
  final bool islandPreview;
  final Map<String, dynamic> status;
  bool get enabled => autoMuteEnabled || nextClassNotifyEnabled;
  bool get liveUpdateSupported => status['liveUpdateSupported'] == true;
  bool get liveUpdateAllowed => status['liveUpdateAllowed'] == true;
  bool get overlayAllowed => status['overlayAllowed'] == true;
  bool get isLiquidIslandMode => islandMode == 'liquid_overlay';
  bool get limited =>
      status['failed'] == true ||
      status['delayed'] == true ||
      (enabled && status['exact'] != true) ||
      (autoMuteEnabled && status['dnd'] != true) ||
      (nextClassNotifyEnabled && status['notifications'] != true);

  ClassAutomationState copyWith({
    bool? autoMuteEnabled,
    bool? nextClassNotifyEnabled,
    int? lead,
    bool? keepBreak,
    bool? alarmClock,
    bool? keepLiveInClass,
    String? islandMode,
    int? islandOffsetX,
    int? islandOffsetY,
    int? islandScale,
    bool? islandPreview,
    Map<String, dynamic>? status,
  }) =>
      ClassAutomationState(
        autoMuteEnabled: autoMuteEnabled ?? this.autoMuteEnabled,
        nextClassNotifyEnabled:
            nextClassNotifyEnabled ?? this.nextClassNotifyEnabled,
        lead: lead ?? this.lead,
        keepBreak: keepBreak ?? this.keepBreak,
        alarmClock: alarmClock ?? this.alarmClock,
        keepLiveInClass: keepLiveInClass ?? this.keepLiveInClass,
        islandMode: islandMode ?? this.islandMode,
        islandOffsetX: islandOffsetX ?? this.islandOffsetX,
        islandOffsetY: islandOffsetY ?? this.islandOffsetY,
        islandScale: islandScale ?? this.islandScale,
        islandPreview: islandPreview ?? this.islandPreview,
        status: status ?? this.status,
      );
}

class ClassAutomationController extends StateNotifier<ClassAutomationState> {
  ClassAutomationController(this._ref) : super(const ClassAutomationState()) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'status' && mounted) {
        final next = Map<String, dynamic>.from(call.arguments as Map);
        state = state.copyWith(
          status: next,
          islandMode: next['islandMode'] as String? ?? state.islandMode,
          islandOffsetX:
              (next['islandOffsetX'] as num?)?.toInt() ?? state.islandOffsetX,
          islandOffsetY:
              (next['islandOffsetY'] as num?)?.toInt() ?? state.islandOffsetY,
          islandScale:
              (next['islandScale'] as num?)?.toInt() ?? state.islandScale,
          islandPreview: next['islandPreview'] is bool
              ? next['islandPreview'] as bool
              : state.islandPreview,
        );
      }
    });
    _lifecycle = AppLifecycleListener(onResume: refreshPermissions);
    _init();
  }

  static const _channel = MethodChannel('sgu_box/class_automation');
  static const _kAutoMute = 'sgu_box_auto_mute_enabled_v1';
  static const _kNextNotify = 'sgu_box_next_class_notify_enabled_v1';
  static const _kLead = 'sgu_box_class_lead';
  static const _kBreak = 'sgu_box_class_keep_break';
  static const _kClock = 'sgu_box_class_alarm_clock';
  static const _kKeepLiveInClass = 'sgu_box_class_keep_live_in_class_v1';
  static const _kIslandMode = 'sgu_box_island_mode_v1';
  static const _kIslandOffsetX = 'sgu_box_island_offset_x_v1';
  static const _kIslandOffsetY = 'sgu_box_island_offset_y_v1';
  static const _kIslandScale = 'sgu_box_island_scale_v1';
  static const leadOptions = [0, 5, 10, 15, 20, 30];
  final Ref _ref;
  late final AppLifecycleListener _lifecycle;
  bool _initialized = false;
  Future<void>? _prefsLoadFuture;
  int _mutationEpoch = 0;

  @override
  void dispose() {
    _lifecycle.dispose();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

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

    final startDay = DateTime.utc(
        semesterStart.year, semesterStart.month, semesterStart.day);
    final realCourses =
        courses.where((c) => !TimetableRepository.isSample(c)).toList();
    for (var d = 0; d < days; d++) {
      final dayDate =
          DateTime(todayBase.year, todayBase.month, todayBase.day + d);
      final offset = DateTime.utc(dayDate.year, dayDate.month, dayDate.day)
          .difference(startDay)
          .inDays;
      if (offset < 0 || offset >= 25 * 7) continue;
      final week = offset ~/ 7 + 1;
      final weekday = dayDate.weekday;

      for (final course in realCourses) {
        if (course.weekday != weekday) continue;
        if (!course.isActiveInWeek(week)) continue;
        final startIdx =
            (course.startSection - 1).clamp(0, SectionTime.defaults.length - 1);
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
    _prefsLoadFuture = _loadPrefs();
    await _prefsLoadFuture;
    if (!mounted) return;
    await syncWithTimetable();
  }

  Future<void> _loadPrefs() async {
    final startEpoch = _mutationEpoch;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (startEpoch != _mutationEpoch) {
      _initialized = true;
      return;
    }
    final lead = prefs.getInt(_kLead);
    state = ClassAutomationState(
      autoMuteEnabled: prefs.getBool(_kAutoMute) ?? false,
      nextClassNotifyEnabled: prefs.getBool(_kNextNotify) ?? false,
      lead: leadOptions.contains(lead) ? lead! : 10,
      keepBreak: prefs.getBool(_kBreak) ?? false,
      alarmClock: prefs.getBool(_kClock) ?? false,
      keepLiveInClass: prefs.getBool(_kKeepLiveInClass) ?? true,
      islandMode: prefs.getString(_kIslandMode) ?? 'system',
      islandOffsetX: (prefs.getInt(_kIslandOffsetX) ?? 0).clamp(-40, 60),
      islandOffsetY: (prefs.getInt(_kIslandOffsetY) ?? 0).clamp(-12, 24),
      islandScale: (prefs.getInt(_kIslandScale) ?? 92).clamp(80, 120),
    );
    _initialized = true;
  }

  Future<void> _ensurePrefsLoaded() async {
    if (!_initialized && _prefsLoadFuture != null) {
      await _prefsLoadFuture;
    }
  }

  Future<void> setLead(int minutes) async {
    if (!leadOptions.contains(minutes)) return;
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLead, minutes);
    if (!mounted) return;
    state = state.copyWith(lead: minutes);
    await syncWithTimetable();
  }

  Future<void> setAlarmClock(bool value) async {
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kClock, value);
    if (!mounted) return;
    state = state.copyWith(alarmClock: value);
    await syncWithTimetable();
  }

  Future<void> setKeepBreak(bool value) async {
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBreak, value);
    if (!mounted) return;
    state = state.copyWith(keepBreak: value);
    await syncWithTimetable();
  }

  Future<void> setKeepLiveInClass(bool value) async {
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKeepLiveInClass, value);
    if (!mounted) return;
    state = state.copyWith(keepLiveInClass: value);
    await syncWithTimetable();
  }

  Future<bool> setAutoMute(bool enabled) async {
    await _ensurePrefsLoaded();
    if (enabled && Platform.isAndroid) {
      final hasAccess = await _hasDndAccess();
      if (!hasAccess) {
        await openDndSettings();
        return false;
      }
    }
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoMute, enabled);
    if (!mounted) return false;
    state = state.copyWith(autoMuteEnabled: enabled);
    await syncWithTimetable();
    return true;
  }

  Future<bool> setNextClassNotify(bool enabled) async {
    await _ensurePrefsLoaded();
    if (enabled && Platform.isAndroid) {
      var hasPerm = await _hasNotificationPermission();
      if (!hasPerm) {
        hasPerm = await _requestNotificationPermission();
      }
      if (!mounted) return false;
      if (!hasPerm) return false;
    }
    _mutationEpoch++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNextNotify, enabled);
    if (!mounted) return false;
    state = state.copyWith(nextClassNotifyEnabled: enabled);
    await syncWithTimetable();
    return true;
  }

  Future<void> syncWithTimetable() async {
    if (!_initialized || !mounted || !Platform.isAndroid) return;
    final timetable = _ref.read(timetableProvider);
    if (timetable.isLoading) return;
    final start = timetable.semesterStart;
    // 同步完整学期，保留已经开始的相邻课间，并支持系统时间回拨。
    final events = state.enabled
        ? expandUpcomingClassEvents(
            courses: timetable.courses,
            semesterStart: start,
            now: DateTime(start.year, start.month, start.day),
            days: 25 * 7,
          )
        : const <ScheduledClassEvent>[];
    await _send('syncSchedule', {
      'autoMute': state.autoMuteEnabled,
      'nextClassNotify': state.nextClassNotifyEnabled,
      'lead': state.lead,
      'keepBreak': state.keepBreak,
      'alarmClock': state.alarmClock,
      'keepLiveInClass': state.keepLiveInClass,
      'events': events.map((e) => e.toMap()).toList(growable: false),
    });
  }

  Future<void> refreshPermissions() async {
    if (_initialized && mounted && Platform.isAndroid) {
      if (state.status['failed'] == true) {
        await syncWithTimetable();
      } else {
        await _send('refresh');
      }
    }
  }

  Future<void> _send(String action, [Map<String, dynamic>? input]) async {
    try {
      await _channel.invokeMethod<bool>(action, input);
    } on PlatformException {
      if (mounted) {
        state = state.copyWith(status: {...state.status, 'failed': true});
      }
    } on MissingPluginException {
      if (mounted) state = state.copyWith(status: const {'failed': true});
    }
  }

  Future<void> skip() => _send('skip', {'start': state.status['start']});
  Future<void> pause() => _send('pause', {'start': state.status['start']});
  Future<void> resumeToday() => _send('resumeToday');
  Future<void> openSettings({bool exact = false}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel
          .invokeMethod<bool>(exact ? 'openExactSettings' : 'openAppSettings');
    } catch (_) {}
  }

  Future<bool> openLiveUpdateSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openLiveUpdateSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 一键请求系统桌面固定「韶院今日课表」4×2 桌面小组件。
  /// 返回 `'requested'`（已唤起系统弹窗）或 `'unsupported'`（桌面不支持，需手动添加）。
  Future<String> pinTodayTimetableWidget({
    @visibleForTesting bool? isAndroidOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    if (!isAndroid) return 'unsupported';
    try {
      final status = await _channel.invokeMethod<String>(
        'pinTodayTimetableWidget',
      );
      return status == 'requested' ? 'requested' : 'unsupported';
    } on PlatformException {
      return 'unsupported';
    } on MissingPluginException {
      return 'unsupported';
    }
  }

  Future<bool> ensureNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    var granted = await _hasNotificationPermission();
    if (!granted) {
      granted = await _requestNotificationPermission();
    }
    return granted;
  }

  Future<bool> sendTestLiveUpdate() async {
    if (!Platform.isAndroid) return false;
    final hasPerm = await ensureNotificationPermission();
    if (!hasPerm || !mounted) return false;
    try {
      return await _channel.invokeMethod<bool>('sendTestLiveUpdate') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openOverlaySettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openOverlaySettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setIslandMode(String mode) async {
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final normalized = mode == 'liquid_overlay' ? 'liquid_overlay' : 'system';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kIslandMode, normalized);
    if (!mounted) return;
    state = state.copyWith(
      islandMode: normalized,
      islandPreview: normalized == 'system' ? false : state.islandPreview,
    );
    await _pushIslandConfig(
      mode: normalized,
      preview: normalized == 'system' ? false : null,
    );
  }

  Future<void> updateIslandLayout({
    int? offsetX,
    int? offsetY,
    int? scale,
    bool? preview,
    bool persist = true,
  }) async {
    await _ensurePrefsLoaded();
    _mutationEpoch++;
    final nextX = (offsetX ?? state.islandOffsetX).clamp(-40, 60);
    final nextY = (offsetY ?? state.islandOffsetY).clamp(-12, 24);
    final nextScale = (scale ?? state.islandScale).clamp(80, 120);
    final nextPreview = preview ?? state.islandPreview;
    if (mounted) {
      state = state.copyWith(
        islandOffsetX: nextX,
        islandOffsetY: nextY,
        islandScale: nextScale,
        islandPreview: nextPreview,
      );
    }
    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      if (offsetX != null) await prefs.setInt(_kIslandOffsetX, nextX);
      if (offsetY != null) await prefs.setInt(_kIslandOffsetY, nextY);
      if (scale != null) await prefs.setInt(_kIslandScale, nextScale);
    }
    await _pushIslandConfig(
      offsetX: offsetX != null ? nextX : null,
      offsetY: offsetY != null ? nextY : null,
      scale: scale != null ? nextScale : null,
      preview: preview,
    );
  }

  Future<void> resetIslandLayout() => updateIslandLayout(
        offsetX: 0,
        offsetY: 0,
        scale: 92,
      );

  Future<void> _pushIslandConfig({
    String? mode,
    int? offsetX,
    int? offsetY,
    int? scale,
    bool? preview,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMethod<dynamic>('updateIslandConfig', {
        if (mode != null) 'mode': mode,
        if (offsetX != null) 'offsetX': offsetX,
        if (offsetY != null) 'offsetY': offsetY,
        if (scale != null) 'scale': scale,
        if (preview != null) 'preview': preview,
      });
      if (raw is Map && mounted) {
        final merged = Map<String, dynamic>.from(state.status)
          ..addAll(Map<String, dynamic>.from(raw));
        state = state.copyWith(status: merged);
      }
    } catch (e) {
      debugPrint('updateIslandConfig failed: $e');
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
    ref.listen(
        timetableProvider
            .select((s) => (s.courses, s.semesterStart, s.isLoading)), (_, __) {
      ctrl.syncWithTimetable();
    });
    return ctrl;
  },
);
