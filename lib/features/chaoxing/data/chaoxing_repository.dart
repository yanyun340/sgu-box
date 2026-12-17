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
    this.lastSyncedAt,
    this.isLoaded = false,
    this.isConnected = false,
  });

  final List<ChaoxingTask> tasks;
  final List<ChaoxingNotice> notices;
  final DateTime? lastSyncedAt;
  final bool isLoaded;

  /// 是否已登录/连接学习通或已存在真实用户数据（与未登录引导态完全隔离）
  final bool isConnected;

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
    DateTime? lastSyncedAt,
    bool? isLoaded,
    bool? isConnected,
  }) {
    return ChaoxingDashboardState(
      tasks: tasks ?? this.tasks,
      notices: notices ?? this.notices,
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
  static const _syncedAtKey = 'sgu_box_chaoxing_synced_at_v1';
  static const _connectedKey = 'sgu_box_chaoxing_connected_v1';

  @override
  ChaoxingDashboardState build() {
    _load();
    return const ChaoxingDashboardState(
      tasks: [],
      notices: [],
      isLoaded: false,
      isConnected: false,
    );
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawTasks = prefs.getString(_tasksKey);
    final rawNotices = prefs.getString(_noticesKey);
    final rawSynced = prefs.getString(_syncedAtKey);
    final savedConnected = prefs.getBool(_connectedKey) ?? false;

    List<ChaoxingTask> tasks = const [];
    List<ChaoxingNotice> notices = const [];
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

    if (rawSynced != null) {
      syncedAt = DateTime.tryParse(rawSynced);
    }

    final isConnected =
        savedConnected || syncedAt != null || tasks.isNotEmpty || notices.isNotEmpty;

    state = state.copyWith(
      tasks: tasks,
      notices: notices,
      lastSyncedAt: syncedAt,
      isLoaded: true,
      isConnected: isConnected,
    );
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tasksKey, ChaoxingTask.encodeList(state.tasks));
    await prefs.setString(
      _noticesKey,
      ChaoxingNotice.encodeList(state.notices),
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
    final nextTasks = state.tasks.where((t) => !t.isDemo).toList();
    final nextNotices = state.notices.where((n) => !n.isDemo).toList();
    final changed = !state.isConnected ||
        nextTasks.length != state.tasks.length ||
        nextNotices.length != state.notices.length;
    if (!changed) return;

    state = state.copyWith(
      tasks: nextTasks,
      notices: nextNotices,
      isConnected: true,
    );
    await _persist();
  }

  /// 手动新增一条作业 / 考试 DDL（同时彻底清除任何遗留示例任务与示例通知）
  Future<void> addTask(ChaoxingTask task) async {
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

  /// 勾选或取消完成某条 DDL
  Future<void> toggleTaskCompleted(String taskId) async {
    final nextTasks = state.tasks
        .map((t) => t.id == taskId ? t.copyWith(isCompleted: !t.isCompleted) : t)
        .toList();
    state = state.copyWith(tasks: nextTasks);
    await _persist();
  }

  /// 删除单条 DDL
  Future<void> removeTask(String taskId) async {
    final nextTasks = state.tasks.where((t) => t.id != taskId).toList();
    state = state.copyWith(tasks: nextTasks);
    await _persist();
  }

  /// 新增一条课程通知
  Future<void> addNotice(ChaoxingNotice notice) async {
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
    final nextNotices = state.notices.where((n) => n.id != noticeId).toList();
    state = state.copyWith(notices: nextNotices);
    await _persist();
  }

  /// 清除示例数据
  Future<void> clearDemoItems() async {
    state = state.copyWith(
      tasks: state.tasks.where((t) => !t.isDemo).toList(),
      notices: state.notices.where((n) => !n.isDemo).toList(),
    );
    await _persist();
  }

  /// 解析从学习通 WebView 复制或桥接的只读 JSON 数据
  Future<ChaoxingImportResult> importFromWebViewJson(String rawJson) async {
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
      var addedTasks = 0;
      for (final task in incomingTasks) {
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
  /// - 保留用户手动添加的自定义 DDL；
  /// - 以稳定 ID `cx_hw_<key>` 更新或新增原生同步的未交/已交作业状态与截止倒计时。
  Future<void> syncFromNativeHomework(
    List<ChaoxingHomeworkItem> items, {
    DateTime? now,
  }) async {
    final refNow = now ?? DateTime.now();
    // 保留非 demo 且非旧版原生同步的任务（手动添加或 WebView 提取）
    final manualTasks = state.tasks
        .where((t) => !t.isDemo && !t.id.startsWith('cx_hw_'))
        .toList();
    final manualKeys =
        manualTasks.map((t) => '${t.courseName}::${t.title}').toSet();

    final syncedTasks = <ChaoxingTask>[];
    for (final item in items) {
      if (item.key.isEmpty) continue;
      // 已截止且未交的历史实训作业若没有有效剩余时间，避免刷屏污染首页待办
      if (item.isExpired && item.leftText.isEmpty) continue;
      final course = item.courseName.isNotEmpty ? item.courseName : '学习通课程';
      final title = item.name.isNotEmpty ? item.name : '学习通作业';
      final pairKey = '$course::$title';
      if (manualKeys.contains(pairKey)) continue;

      syncedTasks.add(
        ChaoxingTask(
          id: 'cx_hw_${item.key}',
          title: title,
          courseName: course,
          deadline: item.estimatedDeadline(now: refNow),
          isCompleted: item.isDone,
          isExam: item.kind == ChaoxingHomeworkKind.exam,
          isDemo: false,
        ),
      );
    }

    state = state.copyWith(
      tasks: [...manualTasks, ...syncedTasks],
      notices: state.notices.where((n) => !n.isDemo).toList(),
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
