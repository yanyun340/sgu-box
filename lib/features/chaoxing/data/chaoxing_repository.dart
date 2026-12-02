import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  });

  final List<ChaoxingTask> tasks;
  final List<ChaoxingNotice> notices;
  final DateTime? lastSyncedAt;
  final bool isLoaded;

  /// 未完成的任务，按截止时间升序排列
  List<ChaoxingTask> get pendingTasks {
    final list = tasks.where((t) => !t.isCompleted).toList()
      ..sort((a, b) => a.deadline.compareTo(b.deadline));
    return list;
  }

  /// 已完成的任务，按截止时间降序排列
  List<ChaoxingTask> get completedTasks {
    final list = tasks.where((t) => t.isCompleted).toList()
      ..sort((a, b) => b.deadline.compareTo(a.deadline));
    return list;
  }

  int get pendingCount => pendingTasks.length;

  int get overdueCount =>
      pendingTasks.where((t) => t.isOverdue()).length;

  bool get hasDemoItems =>
      tasks.any((t) => t.isDemo) || notices.any((n) => n.isDemo);

  /// 最新一条课程通知
  ChaoxingNotice? get latestNotice {
    if (notices.isEmpty) return null;
    final sorted = [...notices]
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return sorted.first;
  }

  ChaoxingDashboardState copyWith({
    List<ChaoxingTask>? tasks,
    List<ChaoxingNotice>? notices,
    DateTime? lastSyncedAt,
    bool? isLoaded,
  }) {
    return ChaoxingDashboardState(
      tasks: tasks ?? this.tasks,
      notices: notices ?? this.notices,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

/// 学习通只读任务与通知本地仓储 Notifier
class ChaoxingDashboardNotifier extends Notifier<ChaoxingDashboardState> {
  static const _tasksKey = 'sgu_box_chaoxing_tasks_v1';
  static const _noticesKey = 'sgu_box_chaoxing_notices_v1';
  static const _syncedAtKey = 'sgu_box_chaoxing_synced_at_v1';

  @override
  ChaoxingDashboardState build() {
    _load();
    return ChaoxingDashboardState(
      tasks: _defaultDemoTasks(),
      notices: _defaultDemoNotices(),
      isLoaded: false,
    );
  }

  static List<ChaoxingTask> _defaultDemoTasks() {
    final now = DateTime.now();
    return [
      ChaoxingTask(
        id: 'demo_task_1',
        title: '实验三：线性表与链表实现',
        courseName: '数据结构',
        deadline: now.add(const Duration(hours: 5)),
        isDemo: true,
      ),
      ChaoxingTask(
        id: 'demo_task_2',
        title: '第 6 章在线测验',
        courseName: '计算机网络',
        deadline: now.add(const Duration(days: 2, hours: 3)),
        isExam: true,
        isDemo: true,
      ),
    ];
  }

  static List<ChaoxingNotice> _defaultDemoNotices() {
    final now = DateTime.now();
    return [
      ChaoxingNotice(
        id: 'demo_notice_1',
        title: '本周实验课调整至实训楼 B304，请提前预习讲义',
        courseName: '数据结构',
        content: '示例通知：在学习通页面复制或导入任务 JSON 后将自动替换为真实课程数据。',
        publishedAt: now.subtract(const Duration(hours: 2)),
        isDemo: true,
      ),
    ];
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawTasks = prefs.getString(_tasksKey);
    final rawNotices = prefs.getString(_noticesKey);
    final rawSynced = prefs.getString(_syncedAtKey);

    List<ChaoxingTask> tasks = state.tasks;
    List<ChaoxingNotice> notices = state.notices;
    DateTime? syncedAt;

    if (rawTasks != null) {
      try {
        tasks = ChaoxingTask.decodeList(rawTasks);
      } catch (_) {
        // 忽略损坏缓存，保持默认值
      }
    }

    if (rawNotices != null) {
      try {
        notices = ChaoxingNotice.decodeList(rawNotices);
      } catch (_) {
        // 忽略损坏缓存
      }
    }

    if (rawSynced != null) {
      syncedAt = DateTime.tryParse(rawSynced);
    }

    state = state.copyWith(
      tasks: tasks,
      notices: notices,
      lastSyncedAt: syncedAt,
      isLoaded: true,
    );
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tasksKey, ChaoxingTask.encodeList(state.tasks));
    await prefs.setString(
      _noticesKey,
      ChaoxingNotice.encodeList(state.notices),
    );
    if (state.lastSyncedAt != null) {
      await prefs.setString(
        _syncedAtKey,
        state.lastSyncedAt!.toIso8601String(),
      );
    }
  }

  /// 手动新增一条作业 / 考试 DDL
  Future<void> addTask(ChaoxingTask task) async {
    final nextTasks = [
      ...state.tasks.where((t) => !t.isDemo),
      task.copyWith(isDemo: false),
    ];
    state = state.copyWith(tasks: nextTasks);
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
    state = state.copyWith(notices: nextNotices);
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
  /// 支持格式：
  /// 1) `{ "tasks": [...], "notices": [...] }`
  /// 2) `[ { "title": "...", "courseName": "...", "deadline": "..." }, ... ]`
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
}

final chaoxingDashboardProvider =
    NotifierProvider<ChaoxingDashboardNotifier, ChaoxingDashboardState>(
  ChaoxingDashboardNotifier.new,
);
