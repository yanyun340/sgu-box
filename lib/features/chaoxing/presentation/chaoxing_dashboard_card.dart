import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/chaoxing_homework_repository.dart';
import '../data/chaoxing_repository.dart';
import '../domain/chaoxing_homework_models.dart';
import '../domain/chaoxing_models.dart';

/// 首页学习通只读 DDL 与课程通知看板卡片（未登录引导态与已登录真实态完全隔离）
class ChaoxingDashboardCard extends ConsumerStatefulWidget {
  const ChaoxingDashboardCard({
    super.key,
    this.onOpenChaoxing,
    this.maxVisibleTasks = 3,
  });

  /// 自定义跳转回调；已连接时默认导航至 `/chaoxing/homework`，未登录时跳转 `/chaoxing`
  final VoidCallback? onOpenChaoxing;
  final int maxVisibleTasks;

  @override
  ConsumerState<ChaoxingDashboardCard> createState() =>
      _ChaoxingDashboardCardState();
}

class _ChaoxingDashboardCardState extends ConsumerState<ChaoxingDashboardCard> {
  bool _silentSyncAttempted = false;
  bool _showManualRollbackList = false;

  void _maybeSilentSync(bool hasSession) {
    if (_silentSyncAttempted || !hasSession) return;
    _silentSyncAttempted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(chaoxingHomeworkProvider.notifier).refresh(force: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final dashboard = ref.watch(chaoxingDashboardProvider);
    final homeworkState = ref.watch(chaoxingHomeworkProvider);
    final pending = dashboard.pendingTasks;
    final latestNotice = dashboard.latestNotice;
    final hasSession = dashboard.hasActiveSession;

    _maybeSilentSync(hasSession);

    void handleOpen({bool forceWebView = false}) {
      if (widget.onOpenChaoxing != null) {
        widget.onOpenChaoxing!();
      } else if (forceWebView || !hasSession) {
        context.push('/chaoxing');
      } else {
        context.push('/chaoxing/homework');
      }
    }

    ChaoxingHomeworkItem? findMatchingHomework(ChaoxingTask task) {
      final items = homeworkState.snapshot.items;
      if (items.isEmpty) return null;
      if (task.id.startsWith('cx_hw_')) {
        final key = task.id.substring('cx_hw_'.length);
        for (final item in items) {
          if (item.key == key) return item;
        }
      }
      final titleNorm = task.title.trim();
      final courseNorm = task.courseName.trim();
      for (final item in items) {
        if (item.name.trim() == titleNorm &&
            (item.courseName.trim().isEmpty ||
                item.courseName.trim() == courseNorm)) {
          return item;
        }
      }
      return null;
    }

    void handleTaskTap(ChaoxingTask task) {
      HapticFeedback.selectionClick();
      final matched = findMatchingHomework(task);
      if (matched != null && matched.canOpen) {
        context.push('/chaoxing/homework/detail', extra: matched);
      } else {
        handleOpen();
      }
    }

    Future<void> handleManualMarkDone(ChaoxingTask task) async {
      HapticFeedback.mediumImpact();
      final matched = findMatchingHomework(task);
      final notifier = ref.read(chaoxingDashboardProvider.notifier);
      await notifier.setTaskManualCompleted(task.id, true);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('已手动标记「${task.title}」为已完成（刷新不会被覆盖）'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () {
                notifier.revertManualStatusOverride(
                  task.id,
                  cloudCompleted: matched?.isDone ?? false,
                );
              },
            ),
          ),
        );
    }

    Future<void> handleRevertTask(ChaoxingTask task) async {
      HapticFeedback.selectionClick();
      final matched = findMatchingHomework(task);
      await ref
          .read(chaoxingDashboardProvider.notifier)
          .revertManualStatusOverride(
            task.id,
            cloudCompleted: matched?.isDone ?? false,
          );
    }

    // 仅展示真正被用户手动标记完成的条目，避免旧版遗留或云端已交条目误入回退栏
    final revertibleTasks = dashboard.completedTasks
        .where((t) => dashboard.hasManualOverride(t.id))
        .toList();

    // 未登录且无任何真实 DDL/通知时，整卡替换为清晰的连接引导态（杜绝假示例混入）
    if (!hasSession) {
      return TactileCard(
        onTap: handleOpen,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.school_outlined,
                    size: 18,
                    color: p.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '学习通 DDL',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '登录后同步作业与考试倒计时',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: handleOpen,
                    icon: const Icon(Icons.login_rounded, size: 17),
                    label: const Text('前往学习通同步'),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => _showQuickAddSheet(context, ref),
                  icon: const Icon(Icons.edit_calendar_outlined, size: 17),
                  label: const Text('手动添加'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return TactileCard(
      onTap: handleOpen,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题栏：学习通 DDL 与操作入口
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.school_outlined,
                  size: 18,
                  color: p.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '学习通 DDL',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      pending.isEmpty
                          ? (dashboard.lastSyncedAt != null
                              ? '近期作业均已完成 · ${DateFormat('HH:mm').format(dashboard.lastSyncedAt!)} 同步'
                              : '近期作业与考试均已完成')
                          : '${pending.length} 项待提交 · 原生只读聚合',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新学习通作业',
                visualDensity: VisualDensity.compact,
                onPressed: homeworkState.isLoading
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        ref
                            .read(chaoxingHomeworkProvider.notifier)
                            .refresh(force: true);
                      },
                icon: homeworkState.isLoading
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.primary,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: p.primary,
                      ),
              ),
              IconButton(
                tooltip: '添加或导入 DDL',
                visualDensity: VisualDensity.compact,
                onPressed: () => _showQuickAddSheet(context, ref),
                icon: Icon(
                  Icons.add_circle_outline_rounded,
                  size: 20,
                  color: p.primary,
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: p.textTertiary,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 待办 DDL 列表（超过 maxVisibleTasks 条时卡片内可上下滑动浏览全部）
          if (pending.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 18,
                    color: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '暂无紧迫作业或考试，点击进入学习通查看详情',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (pending.length <= widget.maxVisibleTasks)
            Column(
              children: [
                for (var i = 0; i < pending.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _TaskRow(
                    task: pending[i],
                    isManualOverride: dashboard.hasManualOverride(pending[i].id),
                    onTap: () => handleTaskTap(pending[i]),
                    onLongPress: () => handleManualMarkDone(pending[i]),
                  ),
                ],
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ScrollableTaskList(
                  tasks: pending,
                  isManualOverride: dashboard.hasManualOverride,
                  onTapTask: handleTaskTap,
                  onLongPressTask: handleManualMarkDone,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '共 ${pending.length} 项待办，点击直达详情 · 长按可手动标完',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.textTertiary,
                    ),
                  ),
                ),
              ],
            ),

          if (revertibleTasks.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(
                  () => _showManualRollbackList = !_showManualRollbackList,
                );
              },
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 14,
                      color: p.textTertiary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '已手动标记完成 ${revertibleTasks.length} 项（不受刷新覆盖）',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: p.textSecondary,
                        ),
                      ),
                    ),
                    Text(
                      _showManualRollbackList ? '收起' : '查看/回退',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: p.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_showManualRollbackList) ...[
              const SizedBox(height: 6),
              for (var i = 0; i < revertibleTasks.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: p.surfaceMuted.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (dashboard.hasManualOverride(
                                  revertibleTasks[i].id,
                                )) ...[
                                  _ManualOverrideBadge(),
                                  const SizedBox(width: 6),
                                ],
                                Expanded(
                                  child: Text(
                                    revertibleTasks[i].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: p.textSecondary,
                                      decoration: TextDecoration.lineThrough,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              revertibleTasks[i].courseName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: p.textTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => handleRevertTask(revertibleTasks[i]),
                        child: const Text(
                          '回退',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],

          // 最新真实课程通知预览条
          if (latestNotice != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.campaign_outlined,
                    size: 16,
                    color: p.primary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '[${latestNotice.courseName}] ${latestNotice.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    DateFormat('M/d HH:mm').format(latestNotice.publishedAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: p.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showQuickAddSheet(BuildContext context, WidgetRef ref) async {
    await showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) => _QuickAddChaoxingSheet(ref: ref),
    );
  }
}

class _ScrollableTaskList extends StatefulWidget {
  const _ScrollableTaskList({
    required this.tasks,
    required this.isManualOverride,
    required this.onTapTask,
    required this.onLongPressTask,
  });

  final List<ChaoxingTask> tasks;
  final bool Function(String taskId) isManualOverride;
  final ValueChanged<ChaoxingTask> onTapTask;
  final ValueChanged<ChaoxingTask> onLongPressTask;

  @override
  State<_ScrollableTaskList> createState() => _ScrollableTaskListState();
}

class _ScrollableTaskListState extends State<_ScrollableTaskList> {
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 228,
      child: RawScrollbar(
        controller: _scrollController,
        thumbColor: context.palette.textTertiary.withValues(alpha: 0.36),
        thumbVisibility: true,
        thickness: 2.5,
        radius: const Radius.circular(3),
        child: ListView.separated(
          controller: _scrollController,
          primary: false,
          padding: const EdgeInsets.only(right: 6),
          physics: const ClampingScrollPhysics(),
          itemCount: widget.tasks.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final task = widget.tasks[index];
            return _TaskRow(
              task: task,
              isManualOverride: widget.isManualOverride(task.id),
              onTap: () => widget.onTapTask(task),
              onLongPress: () => widget.onLongPressTask(task),
            );
          },
        ),
      ),
    );
  }
}

class _ManualOverrideBadge extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF3C2B16) : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: (isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706))
              .withValues(alpha: 0.35),
          width: 0.7,
        ),
      ),
      child: Text(
        '手动标记',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.isManualOverride,
    required this.onTap,
    this.onLongPress,
  });

  final ChaoxingTask task;
  final bool isManualOverride;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final urgency = task.urgency();

    final (Color badgeBg, Color badgeFg) = switch (urgency) {
      ChaoxingUrgency.overdue || ChaoxingUrgency.critical => (
          isDark ? const Color(0xFF3F1D24) : const Color(0xFFFEE2E2),
          isDark ? const Color(0xFFFCA5A5) : AppColors.danger,
        ),
      ChaoxingUrgency.today => (
          isDark ? const Color(0xFF3C2B16) : const Color(0xFFFEF3C7),
          isDark ? const Color(0xFFFCD34D) : AppColors.warning,
        ),
      ChaoxingUrgency.upcoming => (
          p.primarySoft,
          p.primary,
        ),
      ChaoxingUrgency.completed => (
          p.surfaceMuted,
          p.textTertiary,
        ),
    };

    return Material(
      color: isDark ? p.surfaceMuted : const Color(0xFFF6F8FC),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 30,
                decoration: BoxDecoration(
                  color: badgeFg.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (task.isExam) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            margin: const EdgeInsets.only(right: 5),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF2B204A)
                                  : AppColors.purpleSoft,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '考试',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFC4B5FD)
                                    : AppColors.purple,
                              ),
                            ),
                          ),
                        ],
                        if (isManualOverride) ...[
                          _ManualOverrideBadge(),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${task.courseName} · 截止 ${DateFormat('M/d HH:mm').format(task.deadline)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  task.remainingLabel(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAddChaoxingSheet extends StatefulWidget {
  const _QuickAddChaoxingSheet({required this.ref});

  final WidgetRef ref;

  @override
  State<_QuickAddChaoxingSheet> createState() => _QuickAddChaoxingSheetState();
}

class _QuickAddChaoxingSheetState extends State<_QuickAddChaoxingSheet> {
  final _manualFormKey = GlobalKey<FormState>();
  final _jsonFormKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _courseCtrl = TextEditingController();
  final _jsonCtrl = TextEditingController();
  bool _isExam = false;
  bool _jsonMode = false;
  late DateTime _deadline;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _deadline = DateTime(now.year, now.month, now.day, 23, 59)
        .add(const Duration(days: 1));
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _courseCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return AppBottomSheetScaffold(
      horizontalPadding: 18,
      header: Row(
        children: [
          Expanded(
            child: Text(
              _jsonMode ? '粘贴学习通任务 JSON' : '快速添加学习通 DDL',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _jsonMode = !_jsonMode),
            child: Text(_jsonMode ? '切换手动录入' : '粘贴 JSON 导入'),
          ),
        ],
      ),
      body: _jsonMode
          ? Form(
              key: _jsonFormKey,
              child: TextFormField(
                controller: _jsonCtrl,
                maxLines: 5,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                style: TextStyle(fontSize: 13, color: p.textPrimary),
                decoration: const InputDecoration(
                  hintText:
                      '粘贴从学习通 WebView 导出的 JSON（支持 {"tasks":[...],"notices":[...]} 或任务数组）',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return '请先粘贴 JSON 内容';
                  }
                  return null;
                },
              ),
            )
          : Form(
              key: _manualFormKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: _titleCtrl,
                    textInputAction: TextInputAction.next,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    style: TextStyle(color: p.textPrimary),
                    decoration: const InputDecoration(
                      labelText: '作业 / 考试名称（必填）',
                      hintText: '例如：第 4 章课后作业',
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return '请输入作业或考试名称';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _courseCtrl,
                    style: TextStyle(color: p.textPrimary),
                    decoration: const InputDecoration(
                      labelText: '课程名称',
                      hintText: '例如：高等数学',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pickDeadline,
                          icon: const Icon(Icons.schedule_rounded, size: 17),
                          label: Text(
                            '截止 ${DateFormat('M月d日 HH:mm').format(_deadline)}',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilterChip(
                        label: const Text('考试'),
                        selected: _isExam,
                        onSelected: (v) => setState(() => _isExam = v),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      footer: SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _jsonMode ? _submitJson : _submitManual,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          child: Text(_jsonMode ? '解析并导入' : '保存 DDL'),
        ),
      ),
    );
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDate: _deadline,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_deadline),
    );
    if (!mounted) return;
    setState(() {
      _deadline = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? 23,
        time?.minute ?? 59,
      );
    });
  }

  Future<void> _submitManual() async {
    if (!(_manualFormKey.currentState?.validate() ?? false)) return;
    final title = _titleCtrl.text.trim();
    final course = _courseCtrl.text.trim().isEmpty
        ? '学习通课程'
        : _courseCtrl.text.trim();
    final task = ChaoxingTask(
      id: 'cx_${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      courseName: course,
      deadline: _deadline,
      isExam: _isExam,
    );
    await widget.ref.read(chaoxingDashboardProvider.notifier).addTask(task);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _submitJson() async {
    if (!(_jsonFormKey.currentState?.validate() ?? false)) return;
    final res = await widget.ref
        .read(chaoxingDashboardProvider.notifier)
        .importFromWebViewJson(_jsonCtrl.text);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          res.error ??
              '已导入 ${res.addedTasks} 条 DDL、${res.addedNotices} 条通知',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
