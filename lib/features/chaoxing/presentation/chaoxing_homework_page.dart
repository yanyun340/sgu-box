import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/chaoxing_homework_repository.dart';
import '../data/chaoxing_repository.dart';
import '../domain/chaoxing_homework_models.dart';

enum _HomeworkTab {
  todo,
  today,
  done,
  expired,
}

/// 学习通原生只读作业中心（四态分组 + 6h 离线缓存 + 无白屏错误保底）
class ChaoxingHomeworkPage extends ConsumerStatefulWidget {
  const ChaoxingHomeworkPage({super.key});

  @override
  ConsumerState<ChaoxingHomeworkPage> createState() =>
      _ChaoxingHomeworkPageState();
}

class _ChaoxingHomeworkPageState extends ConsumerState<ChaoxingHomeworkPage> {
  _HomeworkTab _tab = _HomeworkTab.todo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(chaoxingHomeworkProvider.notifier).refresh(force: false);
    });
  }

  Future<void> _openWebViewAndRefresh({String? initialUrl}) async {
    final route = initialUrl != null && initialUrl.isNotEmpty
        ? '/chaoxing?url=${Uri.encodeQueryComponent(initialUrl)}'
        : '/chaoxing';
    await context.push(route);
    if (!mounted) return;
    await ref.read(chaoxingHomeworkProvider.notifier).refresh(force: true);
  }

  List<ChaoxingHomeworkItem> _applyManualOverrides(
    List<ChaoxingHomeworkItem> items,
    Map<String, bool> overrides,
  ) {
    if (overrides.isEmpty) return items;
    return items.map((item) {
      final override = overrides['cx_hw_${item.key}'];
      if (override == null) return item;
      return item.copyWith(
        isDone: override,
        statusText: override ? '手动标完' : '手动待办',
      );
    }).toList(growable: false);
  }

  Future<void> _showManualOverrideActions(
    ChaoxingHomeworkItem rawItem,
    bool hasOverride,
    bool currentDone,
  ) async {
    HapticFeedback.mediumImpact();
    final taskId = 'cx_hw_${rawItem.key}';
    final notifier = ref.read(chaoxingDashboardProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                rawItem.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: Icon(
                  currentDone
                      ? Icons.radio_button_unchecked_rounded
                      : Icons.check_circle_outline_rounded,
                ),
                title: Text(currentDone ? '手动标记为未完成' : '手动标记为已完成'),
                subtitle: const Text('不受学习通刷新覆盖，将显示「手动标记」角标'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await notifier.setTaskManualCompleted(taskId, !currentDone);
                },
              ),
              if (hasOverride)
                ListTile(
                  leading: const Icon(Icons.restore_rounded),
                  title: const Text('回退并恢复跟随学习通状态'),
                  subtitle: Text(
                    '恢复为学习通当前状态（${rawItem.isDone ? '已提交' : '未提交'}）',
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await notifier.revertManualStatusOverride(
                      taskId,
                      cloudCompleted: rawItem.isDone,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<ChaoxingHomeworkItem> _filteredItems(List<ChaoxingHomeworkItem> items) {
    final list = switch (_tab) {
      _HomeworkTab.todo => items.where((it) => it.isTodo).toList(),
      _HomeworkTab.today => items.where((it) => it.isDueToday).toList(),
      _HomeworkTab.done => items.where((it) => it.isDone).toList(),
      _HomeworkTab.expired => items.where((it) => it.isExpired).toList(),
    };
    if (_tab == _HomeworkTab.todo || _tab == _HomeworkTab.today) {
      list.sort((a, b) => a.leftMinutes.compareTo(b.leftMinutes));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(chaoxingHomeworkProvider);
    final dashboard = ref.watch(chaoxingDashboardProvider);
    final snap = state.snapshot;
    final rawByKey = <String, ChaoxingHomeworkItem>{
      for (final it in snap.items) it.key: it,
    };
    final effectiveItems = _applyManualOverrides(
      snap.items,
      dashboard.manualStatusOverrides,
    );
    final summary = ChaoxingHomeworkSummary.fromItems(effectiveItems);
    final items = _filteredItems(effectiveItems);

    return Scaffold(
      appBar: AppBar(
        title: const Text('学习通作业'),
        actions: [
          IconButton(
            tooltip: '强制刷新',
            onPressed: state.isLoading
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    ref
                        .read(chaoxingHomeworkProvider.notifier)
                        .refresh(force: true);
                  },
            icon: state.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.primary,
                    ),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          TextButton.icon(
            onPressed: () => _openWebViewAndRefresh(),
            icon: const Icon(Icons.language_rounded, size: 17),
            label: const Text('网页版'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            ref.read(chaoxingHomeworkProvider.notifier).refresh(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
          children: [
            _SummaryCard(
              summary: summary,
              snapshot: snap,
              isLoading: state.isLoading,
              selectedTab: _tab,
              onSelectTab: (next) {
                HapticFeedback.selectionClick();
                setState(() => _tab = next);
              },
            ),
            if (snap.error != ChaoxingHomeworkError.none &&
                snap.message.isNotEmpty) ...[
              const SizedBox(height: 12),
              _ErrorBanner(
                error: snap.error,
                message: snap.message,
                onOpenWebView: () => _openWebViewAndRefresh(),
                onRetry: () => ref
                    .read(chaoxingHomeworkProvider.notifier)
                    .refresh(force: true),
              ),
            ],
            const SizedBox(height: 14),
            _TabFilterBar(
              selected: _tab,
              summary: summary,
              onChanged: (next) {
                HapticFeedback.selectionClick();
                setState(() => _tab = next);
              },
            ),
            const SizedBox(height: 12),
            if (state.isLoading && !snap.hasItems)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 56),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (!snap.hasItems &&
                snap.error == ChaoxingHomeworkError.needLogin)
              _NeedLoginPlaceholder(
                onLogin: () => _openWebViewAndRefresh(),
              )
            else if (items.isEmpty)
              _EmptyTabCard(tab: _tab)
            else
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _HomeworkItemCard(
                  item: items[i],
                  isManualOverride:
                      dashboard.hasManualOverride('cx_hw_${items[i].key}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    context.push(
                      '/chaoxing/homework/detail',
                      extra: rawByKey[items[i].key] ?? items[i],
                    );
                  },
                  onLongPress: () {
                    final rawItem = rawByKey[items[i].key] ?? items[i];
                    _showManualOverrideActions(
                      rawItem,
                      dashboard.hasManualOverride('cx_hw_${items[i].key}'),
                      items[i].isDone,
                    );
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.summary,
    required this.snapshot,
    required this.isLoading,
    required this.selectedTab,
    required this.onSelectTab,
  });

  final ChaoxingHomeworkSummary summary;
  final ChaoxingHomeworkSnapshot snapshot;
  final bool isLoading;
  final _HomeworkTab selectedTab;
  final ValueChanged<_HomeworkTab> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final nearest = summary.nearestText();
    final fetchedAt = snapshot.fetchedAt;
    final timeStr = fetchedAt != null
        ? DateFormat('HH:mm:ss').format(fetchedAt)
        : '尚未同步';

    return TactileCard(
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
                  Icons.assignment_outlined,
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
                      summary.courseCount > 0
                          ? '进行中 ${summary.courseCount} 门课程 · 只读聚合'
                          : '学习通作业总览 · 只读聚合',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLoading
                          ? '正在静默同步最新作业…'
                          : '${snapshot.fromCache ? '本地缓存' : '联网同步'} · $timeStr',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (nearest.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: summary.nearestMinutes <= 24 * 60
                        ? (isDark
                            ? const Color(0xFF3F1D24)
                            : const Color(0xFFFEE2E2))
                        : p.primarySoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    nearest,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: summary.nearestMinutes <= 24 * 60
                          ? (isDark
                              ? const Color(0xFFFCA5A5)
                              : AppColors.danger)
                          : p.primary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _StatCell(
                label: '待交',
                count: summary.todoCount,
                color: p.primary,
                selected: selectedTab == _HomeworkTab.todo,
                onTap: () => onSelectTab(_HomeworkTab.todo),
              ),
              const SizedBox(width: 8),
              _StatCell(
                label: '24h内',
                count: summary.todayCount,
                color: isDark ? const Color(0xFFFCA5A5) : AppColors.danger,
                selected: selectedTab == _HomeworkTab.today,
                onTap: () => onSelectTab(_HomeworkTab.today),
              ),
              const SizedBox(width: 8),
              _StatCell(
                label: '已交',
                count: summary.doneCount,
                color: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                selected: selectedTab == _HomeworkTab.done,
                onTap: () => onSelectTab(_HomeworkTab.done),
              ),
              const SizedBox(width: 8),
              _StatCell(
                label: '已截止',
                count: summary.expiredCount,
                color: p.textSecondary,
                selected: selectedTab == _HomeworkTab.expired,
                onTap: () => onSelectTab(_HomeworkTab.expired),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.12) : p.surfaceMuted,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? color.withValues(alpha: 0.45) : Colors.transparent,
            ),
          ),
          child: Column(
            children: [
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabFilterBar extends StatelessWidget {
  const _TabFilterBar({
    required this.selected,
    required this.summary,
    required this.onChanged,
  });

  final _HomeworkTab selected;
  final ChaoxingHomeworkSummary summary;
  final ValueChanged<_HomeworkTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final entries = [
      (_HomeworkTab.todo, '待交 (${summary.todoCount})'),
      (_HomeworkTab.today, '今日 (${summary.todayCount})'),
      (_HomeworkTab.done, '已交 (${summary.doneCount})'),
      (_HomeworkTab.expired, '已截止 (${summary.expiredCount})'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            ChoiceChip(
              label: Text(entries[i].$2),
              selected: selected == entries[i].$1,
              onSelected: (_) => onChanged(entries[i].$1),
              showCheckmark: false,
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected == entries[i].$1 ? p.primary : p.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.error,
    required this.message,
    required this.onOpenWebView,
    required this.onRetry,
  });

  final ChaoxingHomeworkError error;
  final String message;
  final VoidCallback onOpenWebView;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final bg = isDark ? const Color(0xFF3C2B16) : const Color(0xFFFEF3C7);
    final fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E);
    final needWeb = error == ChaoxingHomeworkError.needLogin ||
        error == ChaoxingHomeworkError.captcha ||
        error == ChaoxingHomeworkError.forbidden ||
        error == ChaoxingHomeworkError.face;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: needWeb ? p.primary : fg,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: needWeb ? onOpenWebView : onRetry,
            child: Text(
              error == ChaoxingHomeworkError.needLogin
                  ? '去登录'
                  : (needWeb ? '打开网页' : '重试'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeworkItemCard extends StatelessWidget {
  const _HomeworkItemCard({
    required this.item,
    required this.isManualOverride,
    required this.onTap,
    this.onLongPress,
  });

  final ChaoxingHomeworkItem item;
  final bool isManualOverride;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;

    final (Color badgeBg, Color badgeFg, String badgeText) = () {
      if (item.isDone) {
        return (
          isDark ? const Color(0xFF133834) : const Color(0xFFCCFBF1),
          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
          item.statusText.isNotEmpty ? item.statusText : '已提交',
        );
      }
      if (item.isExpired) {
        return (
          p.surfaceMuted,
          p.textTertiary,
          item.leftText.isNotEmpty ? item.leftText : '已截止',
        );
      }
      if (item.isDueToday) {
        return (
          isDark ? const Color(0xFF3F1D24) : const Color(0xFFFEE2E2),
          isDark ? const Color(0xFFFCA5A5) : AppColors.danger,
          item.leftText.isNotEmpty ? item.leftText : '24h内截止',
        );
      }
      return (
        p.primarySoft,
        p.primary,
        item.leftText.isNotEmpty
            ? item.leftText
            : (item.statusText.isNotEmpty ? item.statusText : '未提交'),
      );
    }();

    return GestureDetector(
      onLongPress: onLongPress,
      child: TactileCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: item.kind == ChaoxingHomeworkKind.exam
                    ? (isDark
                        ? const Color(0xFF3C2B16)
                        : const Color(0xFFFEF3C7))
                    : p.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                item.kind == ChaoxingHomeworkKind.exam
                    ? Icons.quiz_outlined
                    : Icons.description_outlined,
                size: 18,
                color: item.kind == ChaoxingHomeworkKind.exam
                    ? (isDark ? const Color(0xFFFCD34D) : AppColors.warning)
                    : p.primary,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                      color: item.isExpired ? p.textSecondary : p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isManualOverride)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF3C2B16)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: (isDark
                                      ? const Color(0xFFFCD34D)
                                      : const Color(0xFFD97706))
                                  .withValues(alpha: 0.35),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            '手动标记',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? const Color(0xFFFCD34D)
                                  : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                      if (item.courseName.isNotEmpty)
                        Text(
                          item.courseName,
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      if (item.statusText.isNotEmpty &&
                          item.statusText != badgeText)
                        Text(
                          '· ${item.statusText}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeFg,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: p.textTertiary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NeedLoginPlaceholder extends StatelessWidget {
  const _NeedLoginPlaceholder({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactileCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        children: [
          Icon(Icons.lock_open_rounded, size: 40, color: p.primary),
          const SizedBox(height: 12),
          Text(
            '先登录一次学习通',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '在内置学习通网页完成登录后，返回此页将自动复用会话同步全课程待交作业与倒计时。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onLogin,
            icon: const Icon(Icons.login_rounded, size: 18),
            label: const Text('前往内置学习通登录'),
          ),
        ],
      ),
    );
  }
}

class _EmptyTabCard extends StatelessWidget {
  const _EmptyTabCard({required this.tab});

  final _HomeworkTab tab;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = switch (tab) {
      _HomeworkTab.todo => '当前没有待提交的作业，太棒了',
      _HomeworkTab.today => '未来 24 小时内没有即将截止的作业',
      _HomeworkTab.done => '暂无已提交的作业记录',
      _HomeworkTab.expired => '暂无未交已截止的作业',
    };
    return TactileCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
      child: Column(
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 36,
            color: p.textTertiary,
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: TextStyle(fontSize: 13.5, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}
