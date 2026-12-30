import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/chaoxing_homework_models.dart';
import '../domain/chaoxing_models.dart';

/// 从学习通 WebView 导出的只读 JSON 解析结果
class ChaoxingImportResult {
  const ChaoxingImportResult({
    this.addedTasks = 0,
    this.addedNotices = 0,
    this.error,
  });

  final int addedTasks;
  final int addedNotices;
  final String? error;

  bool get isSuccess => error == null && (addedTasks > 0 || addedNotices > 0);
}

/// 学习通只读看板状态（严格只读聚合，不含任何自动签到或违规功能）
class ChaoxingDashboardState {
  const ChaoxingDashboardState({
    required this.tasks,
    required this.notices,
    this.manualStatusOverrides = const {},
    this.lastSyncedAt,
    this.isLoaded = false,
    this.isConnected = false,
  });

  final List<ChaoxingTask> tasks;
  final List<ChaoxingNotice> notices;

  /// 用户手动标记的作业状态覆盖（taskId -> isCompleted），重新同步学习通状态时绝不覆盖
  final Map<String, bool> manualStatusOverrides;
  final DateTime? lastSyncedAt;
  final bool isLoaded;

  /// 是否已登录/连接学习通或已存在真实用户数据（与未登录引导态完全隔离）
  final bool isConnected;

  bool hasManualOverride(String taskId) =>
      manualStatusOverrides.containsKey(taskId);

  /// 未完成的任务，按截止时间升序排列
  List<ChaoxingTask> get pendingTasks {
    final list = tasks.where((t) => !t.isCompleted && !t.isDemo).toList()
      ..sort((a, b) => a.deadline.compareTo(b.deadline));
    return list;
  }

  /// 已完成的任务，按截止时间降序排列
  List<ChaoxingTask> get completedTasks {
    final list = tasks.where((t) => t.isCompleted && !t.isDemo).toList()
      ..sort((a, b) => b.deadline.compareTo(a.deadline));
    return list;
  }

  int get pendingCount => pendingTasks.length;

  int get overdueCount => pendingTasks.where((t) => t.isOverdue()).length;

  bool get hasDemoItems =>
      tasks.any((t) => t.isDemo) || notices.any((n) => n.isDemo);

  /// 是否有任何真实数据或已连接学习通
  bool get hasActiveSession =>
      isConnected ||
      tasks.any((t) => !t.isDemo) ||
      notices.any((n) => !n.isDemo);

  /// 最新一条真实课程通知
  ChaoxingNotice? get latestNotice {
    final realNotices = notices.where((n) => !n.isDemo).toList();
    if (realNotices.isEmpty) return null;
    realNotices.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return realNotices.first;
  }

  ChaoxingDashboardState copyWith({
    List<ChaoxingTask>? tasks,
    List<ChaoxingNotice>? notices,
    Map<String, bool>? manualStatusOverrides,
    DateTime? lastSyncedAt,
    bool? isLoaded,
    bool? isConnected,
  }) {
    return ChaoxingDashboardState(
      tasks: tasks ?? this.tasks,
      notices: notices ?? this.notices,
      manualStatusOverrides:
          manualStatusOverrides ?? this.manualStatusOverrides,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isLoaded: isLoaded ?? this.isLoaded,
      isConnected: isConnected ?? this.isConnected,
    );
  }
}

/// 学习通只读任务与通知本地仓储 Notifier
class ChaoxingDashboardNotifier extends Notifier<ChaoxingDashboardState> {
  static const _tasksKey = 'sgu_box_chaoxing_tasks_v1';
  static const _noticesKey = 'sgu_box_chaoxing_notices_v1';
  static const _overridesKey = 'sgu_box_chaoxing_manual_overrides_v1';
  static const _syncedAtKey = 'sgu_box_chaoxing_synced_at_v1';
  static const _connectedKey = 'sgu_box_chaoxing_connected_v1';

  Future<void>? _loadFuture;
  int _mutationEpoch = 0;
  bool _disposed = false;

  @override
  ChaoxingDashboardState build() {
    _disposed = false;
    _mutationEpoch = 0;
    ref.onDispose(() => _disposed = true);
    _loadFuture = _load();
    return const ChaoxingDashboardState(
      tasks: [],
      notices: [],
      manualStatusOverrides: {},
      isLoaded: false,
      isConnected: false,
    );
  }

  Future<void> _ensureLoaded() async {
    await _loadFuture;
  }

  Future<void> _load() async {
    final startEpoch = _mutationEpoch;
    final prefs = await SharedPreferences.getInstance();
    if (_disposed || startEpoch != _mutationEpoch) return;
    final rawTasks = prefs.getString(_tasksKey);
    final rawNotices = prefs.getString(_noticesKey);
    final rawOverrides = prefs.getString(_overridesKey);
    final rawSynced = prefs.getString(_syncedAtKey);
    final savedConnected = prefs.getBool(_connectedKey) ?? false;

    List<ChaoxingTask> tasks = const [];
    List<ChaoxingNotice> notices = const [];
    final overrides = <String, bool>{};
    DateTime? syncedAt;

    if (rawTasks != null) {
      try {
        // 自动过滤旧版本遗留的 demo 示例项，防止与登录态混入
        tasks = ChaoxingTask.decodeList(rawTasks)
            .where((t) => !t.isDemo)
            .toList();
      } catch (_) {}
    }

    if (rawNotices != null) {
      try {
        notices = ChaoxingNotice.decodeList(rawNotices)
            .where((n) => !n.isDemo)
            .toList();
      } catch (_) {}
    }

    if (rawOverrides != null && rawOverrides.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOverrides);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is bool) {
              overrides[k] = v;
            }
          });
        }
      } catch (_) {}
    }

    if (rawSynced != null) {
      syncedAt = DateTime.tryParse(rawSynced);
    }

    final isConnected =
        savedConnected || syncedAt != null || tasks.isNotEmpty || notices.isNotEmpty;

    final cleaned = _cleanupLegacyDuplicates(tasks, overrides);

    state = state.copyWith(
      tasks: cleaned.tasks,
      notices: notices,
      manualStatusOverrides: Map.unmodifiable(cleaned.overrides),
      lastSyncedAt: syncedAt,
      isLoaded: true,
      isConnected: isConnected,
    );
    if (cleaned.changed) {
      await _persist();
    }
  }

  /// 判断某条任务是否为旧版 WebView DOM 抓取产生的遗留任务（已被原生聚合同步 `cx_hw_` 取代）
  static bool _isLegacyWebViewSyncedTask(ChaoxingTask task) {
    if (task.id.startsWith('cx_sync_')) return true;
    final course = task.courseName.trim();
    if (!task.id.startsWith('cx_hw_') &&
        (course.startsWith('开始时间:') || course.startsWith('开始时间：'))) {
      return true;
    }
    return false;
  }

  /// 当原生同步作业存在时，自动清理旧版 WebView DOM 抓取遗留条目及其孤立覆盖记录，避免首页重复
  static ({List<ChaoxingTask> tasks, Map<String, bool> overrides, bool changed})
      _cleanupLegacyDuplicates(
    List<ChaoxingTask> tasks,
    Map<String, bool> overrides,
  ) {
    final hasNativeTasks = tasks.any((t) => t.id.startsWith('cx_hw_'));
    if (!hasNativeTasks) {
      return (tasks: tasks, overrides: overrides, changed: false);
    }

    final nativeTitles = tasks
        .where((t) => t.id.startsWith('cx_hw_'))
        .map((t) => t.title.trim())
        .where((s) => s.isNotEmpty)
        .toSet();

    final cleanedTasks = <ChaoxingTask>[];
    final removedIds = <String>{};
    for (final t in tasks) {
      final isLegacy = _isLegacyWebViewSyncedTask(t);
      final course = t.courseName.trim();
      final isShadowDuplicate = !t.id.startsWith('cx_hw_') &&
          nativeTitles.contains(t.title.trim()) &&
          (course.isEmpty || course == '学习通课程' || course.startsWith('截止'));
      if (isLegacy || isShadowDuplicate) {
        removedIds.add(t.id);
        continue;
      }
      cleanedTasks.add(t);
    }

    final validIds = cleanedTasks.map((t) => t.id).toSet();
    final cleanedOverrides = <String, bool>{};
    var overridesChanged = false;
    overrides.forEach((k, v) {
      if (removedIds.contains(k) ||
          k.startsWith('cx_sync_') ||
          (!k.startsWith('cx_hw_') && !validIds.contains(k))) {
        overridesChanged = true;
      } else {
        cleanedOverrides[k] = v;
      }
    });

    return (
      tasks: cleanedTasks,
      overrides: cleanedOverrides,
      changed: removedIds.isNotEmpty || overridesChanged,
    );
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tasksKey, ChaoxingTask.encodeList(state.tasks));
    await prefs.setString(
      _noticesKey,
      ChaoxingNotice.encodeList(state.notices),
    );
    await prefs.setString(
      _overridesKey,
      jsonEncode(state.manualStatusOverrides),
    );
    await prefs.setBool(_connectedKey, state.isConnected);
    if (state.lastSyncedAt != null) {
      await prefs.setString(
        _syncedAtKey,
        state.lastSyncedAt!.toIso8601String(),
      );
    }
  }

  /// 学习通 WebView 登录成功后调用：标记已连接并彻底清除所有遗留示例数据
  Future<void> markConnectedAndClearDemo() async {
    await _ensureLoaded();
    if (_disposed) return;
    final nextTasks = state.tasks.where((t) => !t.isDemo).toList();
    final nextNotices = state.notices.where((n) => !n.isDemo).toList();
    final changed = !state.isConnected ||
        nextTasks.length != state.tasks.length ||
        nextNotices.length != state.notices.length;
    if (!changed) return;

    _mutationEpoch++;
    state = state.copyWith(
      tasks: nextTasks,
      notices: nextNotices,
      isConnected: true,
    );
    await _persist();
  }

  /// 换号或退出时仅移除服务端同步内容，保留用户手动录入的日程。
  Future<void> clearSyncedContent() async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final tasks = state.tasks.where((t) =>
        !t.id.startsWith('cx_hw_') && !_isLegacyWebViewSyncedTask(t)).toList();
    final manualIds = tasks.map((t) => t.id).toSet();
    state = ChaoxingDashboardState(
      tasks: tasks,
      notices: state.notices.where((n) => !n.id.startsWith('cxn_sync_')).toList(),
      manualStatusOverrides: {
        for (final e in state.manualStatusOverrides.entries)
          if (manualIds.contains(e.key)) e.key: e.value,
      },
      isLoaded: true,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_syncedAtKey);
    if (!_disposed) await _persist();
  }

  /// 手动新增一条作业 / 考试 DDL（同时彻底清除任何遗留示例任务与示例通知）
  Future<void> addTask(ChaoxingTask task) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextTasks = [
      ...state.tasks.where((t) => !t.isDemo),
      task.copyWith(isDemo: false),
    ];
    final nextNotices = state.notices.where((n) => !n.isDemo).toList();
    state = state.copyWith(
      tasks: nextTasks,
      notices: nextNotices,
      isConnected: true,
    );
    await _persist();
  }

  /// 手动标记某条 DDL 的完成状态（写入手动覆盖记录，后续同步绝不覆盖）
  Future<void> setTaskManualCompleted(String taskId, bool completed) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextTasks = state.tasks
        .map((t) => t.id == taskId ? t.copyWith(isCompleted: completed) : t)
        .toList();
    final nextOverrides = Map<String, bool>.from(state.manualStatusOverrides)
      ..[taskId] = completed;
    state = state.copyWith(
      tasks: nextTasks,
      manualStatusOverrides: Map.unmodifiable(nextOverrides),
    );
    await _persist();
  }

  /// 撤销/回退某条作业的手动状态覆盖，使其恢复跟随学习通云端状态（手动添加项则直接恢复待办）
  Future<void> revertManualStatusOverride(
    String taskId, {
    bool? cloudCompleted,
  }) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextOverrides = Map<String, bool>.from(state.manualStatusOverrides)
      ..remove(taskId);
    final restoredCompleted = cloudCompleted ?? false;
    final nextTasks = state.tasks
        .map(
          (t) =>
              t.id == taskId ? t.copyWith(isCompleted: restoredCompleted) : t,
        )
        .toList();
    state = state.copyWith(
      tasks: nextTasks,
      manualStatusOverrides: Map.unmodifiable(nextOverrides),
    );
    await _persist();
  }

  /// 勾选或取消完成某条 DDL（同时持久化保护手动状态不被学习通刷新覆盖）
  Future<void> toggleTaskCompleted(String taskId) async {
    await _ensureLoaded();
    if (_disposed) return;
    ChaoxingTask? target;
    for (final t in state.tasks) {
      if (t.id == taskId) {
        target = t;
        break;
      }
    }
    if (target == null) return;
    await setTaskManualCompleted(taskId, !target.isCompleted);
  }

  /// 删除单条 DDL
  Future<void> removeTask(String taskId) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextTasks = state.tasks.where((t) => t.id != taskId).toList();
    final nextOverrides = Map<String, bool>.from(state.manualStatusOverrides)
      ..remove(taskId);
    state = state.copyWith(
      tasks: nextTasks,
      manualStatusOverrides: Map.unmodifiable(nextOverrides),
    );
    await _persist();
  }

  /// 新增一条课程通知
  Future<void> addNotice(ChaoxingNotice notice) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextNotices = [
      notice.copyWith(isDemo: false),
      ...state.notices.where((n) => !n.isDemo),
    ];
    final nextTasks = state.tasks.where((t) => !t.isDemo).toList();
    state = state.copyWith(
      tasks: nextTasks,
      notices: nextNotices,
      isConnected: true,
    );
    await _persist();
  }

  /// 删除单条课程通知
  Future<void> removeNotice(String noticeId) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final nextNotices = state.notices.where((n) => n.id != noticeId).toList();
    state = state.copyWith(notices: nextNotices);
    await _persist();
  }

  /// 清除示例数据
  Future<void> clearDemoItems() async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    state = state.copyWith(
      tasks: state.tasks.where((t) => !t.isDemo).toList(),
      notices: state.notices.where((n) => !n.isDemo).toList(),
    );
    await _persist();
  }

  /// 解析从学习通 WebView 复制或桥接的只读 JSON 数据
  Future<ChaoxingImportResult> importFromWebViewJson(String rawJson) async {
    await _ensureLoaded();
    if (_disposed) return const ChaoxingImportResult(error: '状态已释放');
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      return const ChaoxingImportResult(error: '导入内容为空');
    }

    try {
      final decoded = jsonDecode(trimmed);
      final incomingTasks = <ChaoxingTask>[];
      final incomingNotices = <ChaoxingNotice>[];

      if (decoded is List) {
        for (final item in decoded.whereType<Map<String, dynamic>>()) {
          incomingTasks.add(ChaoxingTask.fromMap(item).copyWith(isDemo: false));
        }
      } else if (decoded is Map<String, dynamic>) {
        final rawTasks = decoded['tasks'];
        if (rawTasks is List) {
          for (final item in rawTasks.whereType<Map<String, dynamic>>()) {
            incomingTasks
                .add(ChaoxingTask.fromMap(item).copyWith(isDemo: false));
          }
        }
        final rawNotices = decoded['notices'];
        if (rawNotices is List) {
          for (final item in rawNotices.whereType<Map<String, dynamic>>()) {
            incomingNotices
                .add(ChaoxingNotice.fromMap(item).copyWith(isDemo: false));
          }
        }
      } else {
        return const ChaoxingImportResult(error: 'JSON 顶层需为数组或对象');
      }

      if (incomingTasks.isEmpty && incomingNotices.isEmpty) {
        return const ChaoxingImportResult(error: '未在 JSON 中解析到作业或通知');
      }

      final existingTasks = state.tasks.where((t) => !t.isDemo).toList();
      final existingTaskKeys = existingTasks
          .map((t) => '${t.courseName}::${t.title}')
          .toSet();
      final nativeTaskTitles = existingTasks
          .where((t) => t.id.startsWith('cx_hw_'))
          .map((t) => t.title.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      var addedTasks = 0;
      for (final task in incomingTasks) {
        if (nativeTaskTitles.isNotEmpty &&
            nativeTaskTitles.contains(task.title.trim())) {
          continue;
        }
        final key = '${task.courseName}::${task.title}';
        if (!existingTaskKeys.contains(key)) {
          existingTasks.add(task);
          existingTaskKeys.add(key);
          addedTasks++;
        }
      }

      final existingNotices = state.notices.where((n) => !n.isDemo).toList();
      final existingNoticeKeys = existingNotices
          .map((n) => '${n.courseName}::${n.title}')
          .toSet();
      var addedNotices = 0;
      for (final notice in incomingNotices) {
        final key = '${notice.courseName}::${notice.title}';
        if (!existingNoticeKeys.contains(key)) {
          existingNotices.add(notice);
          existingNoticeKeys.add(key);
          addedNotices++;
        }
      }

      _mutationEpoch++;
      state = state.copyWith(
        tasks: existingTasks,
        notices: existingNotices,
        lastSyncedAt: DateTime.now(),
        isConnected: true,
      );
      await _persist();

      return ChaoxingImportResult(
        addedTasks: addedTasks,
        addedNotices: addedNotices,
      );
    } catch (_) {
      return const ChaoxingImportResult(error: 'JSON 格式无效，请检查粘贴内容');
    }
  }

  /// 将原生只读作业列表同步合并到首页 DDL 看板：
  /// - 完整保留用户手动添加的自定义 DDL 及其完成状态；
  /// - 对已有原生同步条目以稳定 ID `cx_hw_<key>` 更新截止倒计时与云端状态；
  /// - 严格尊重 `manualStatusOverrides`，绝不覆盖用户手动标记的状态（完成或未完成），
  ///   直到用户主动回退/撤销该手动标记。
  Future<void> syncFromNativeHomework(
    List<ChaoxingHomeworkItem> items, {
    DateTime? now,
  }) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final refNow = now ?? DateTime.now();
    final nativeTitles = items
        .map((e) => e.name.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    // 仅保留用户真正手动添加的任务，自动淘汰旧版 WebView DOM 抓取遗留条目（cx_sync_*）
    final manualTasks = state.tasks.where((t) {
      if (t.isDemo ||
          t.id.startsWith('cx_hw_') ||
          _isLegacyWebViewSyncedTask(t)) {
        return false;
      }
      final course = t.courseName.trim();
      if (nativeTitles.contains(t.title.trim()) &&
          (course.isEmpty || course == '学习通课程' || course.startsWith('截止'))) {
        return false;
      }
      return true;
    }).toList();
    final manualKeys =
        manualTasks.map((t) => '${t.courseName}::${t.title}').toSet();

    final manualIds = manualTasks.map((t) => t.id).toSet();
    final overrides = <String, bool>{};
    state.manualStatusOverrides.forEach((k, v) {
      if (k.startsWith('cx_hw_') || manualIds.contains(k)) {
        overrides[k] = v;
      }
    });

    final syncedTasks = <ChaoxingTask>[];
    for (final item in items) {
      if (item.key.isEmpty) continue;
      // 已截止且未交的历史实训作业若没有有效剩余时间，避免刷屏污染首页待办
      if (item.isExpired && item.leftText.isEmpty) continue;
      final course = item.courseName.isNotEmpty ? item.courseName : '学习通课程';
      final title = item.name.isNotEmpty ? item.name : '学习通作业';
      final pairKey = '$course::$title';
      if (manualKeys.contains(pairKey)) continue;

      final taskId = 'cx_hw_${item.key}';
      final resolvedCompleted =
          overrides.containsKey(taskId) ? overrides[taskId]! : item.isDone;

      syncedTasks.add(
        ChaoxingTask(
          id: taskId,
          title: title,
          courseName: course,
          deadline: item.estimatedDeadline(now: refNow),
          isCompleted: resolvedCompleted,
          isExam: item.kind == ChaoxingHomeworkKind.exam,
          isDemo: false,
        ),
      );
    }

    state = state.copyWith(
      tasks: [...manualTasks, ...syncedTasks],
      notices: state.notices.where((n) => !n.isDemo).toList(),
      manualStatusOverrides: Map.unmodifiable(overrides),
      lastSyncedAt: refNow,
      isConnected: true,
    );
    await _persist();
  }
}

final chaoxingDashboardProvider =
    NotifierProvider<ChaoxingDashboardNotifier, ChaoxingDashboardState>(
  ChaoxingDashboardNotifier.new,
);
