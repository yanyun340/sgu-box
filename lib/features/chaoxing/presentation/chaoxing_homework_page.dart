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

/// 按课程聚合后的作业分组模型
class ChaoxingHomeworkCourseGroup {
  const ChaoxingHomeworkCourseGroup({
    required this.courseKey,
    required this.courseName,
    required this.items,
    required this.nearestMinutes,
    required this.nearestLeftText,
    required this.hasUrgentDue,
  });

  final String courseKey;
  final String courseName;
  final List<ChaoxingHomeworkItem> items;
  final int nearestMinutes;
  final String nearestLeftText;
  final bool hasUrgentDue;
}

/// 将筛选后的作业按课程聚合为收纳分组
List<ChaoxingHomeworkCourseGroup> groupHomeworkByCourse(
  List<ChaoxingHomeworkItem> items, {
  required bool sortByUrgency,
}) {
  if (items.isEmpty) return const [];

  final grouped = <String, List<ChaoxingHomeworkItem>>{};
  for (final item in items) {
    final normalizedCourse = item.courseName.trim();
    final key = normalizedCourse.isNotEmpty ? normalizedCourse : '未分类课程';
    grouped.putIfAbsent(key, () => <ChaoxingHomeworkItem>[]).add(item);
  }

  final groups = grouped.entries.map((entry) {
    final list = List<ChaoxingHomeworkItem>.from(entry.value);
    if (sortByUrgency) {
      list.sort((a, b) => a.leftMinutes.compareTo(b.leftMinutes));
    }
    var nearestMin = ChaoxingHomeworkItem.maxLeftMinutes;
    var nearestText = '';
    var hasUrgent = false;
    for (final it in list) {
      if (it.isDueToday) hasUrgent = true;
      if (!it.isDone && !it.isExpired && it.leftMinutes < nearestMin) {
        nearestMin = it.leftMinutes;
        nearestText = it.leftText;
      }
    }
    return ChaoxingHomeworkCourseGroup(
      courseKey: entry.key,
      courseName: entry.key,
      items: List.unmodifiable(list),
      nearestMinutes: nearestMin,
      nearestLeftText: nearestText,
      hasUrgentDue: hasUrgent,
    );
  }).toList();

  groups.sort((a, b) {
    if (sortByUrgency) {
      final byUrgency = a.nearestMinutes.compareTo(b.nearestMinutes);
      if (byUrgency != 0) return byUrgency;
    }
    final byCount = b.items.length.compareTo(a.items.length);
    if (byCount != 0) return byCount;
    return a.courseName.compareTo(b.courseName);
  });

  return groups;
}

/// 学习通原生只读作业中心（四态分组 + 按课程收纳分类 + 6h 离线缓存 + 无白屏错误保底）
class ChaoxingHomeworkPage extends ConsumerStatefulWidget {
  const ChaoxingHomeworkPage({super.key});

  @override
  ConsumerState<ChaoxingHomeworkPage> createState() =>
      _ChaoxingHomeworkPageState();
}

class _ChaoxingHomeworkPageState extends ConsumerState<ChaoxingHomeworkPage> {
  _HomeworkTab _tab = _HomeworkTab.todo;
  bool _groupByCourse = true;
  final Set<String> _expandedCourses = <String>{};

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
    final sortByUrgency =
        _tab == _HomeworkTab.todo || _tab == _HomeworkTab.today;
    final courseGroups = _groupByCourse
        ? groupHomeworkByCourse(items, sortByUrgency: sortByUrgency)
        : const <ChaoxingHomeworkCourseGroup>[];
    final allExpanded = courseGroups.isNotEmpty &&
        courseGroups.every((g) => _expandedCourses.contains(g.courseKey));

    void openDetail(ChaoxingHomeworkItem item) {
      HapticFeedback.selectionClick();
      context.push(
        '/chaoxing/homework/detail',
        extra: rawByKey[item.key] ?? item,
      );
    }

    void openManualActions(ChaoxingHomeworkItem item) {
      final rawItem = rawByKey[item.key] ?? item;
      _showManualOverrideActions(
        rawItem,
        dashboard.hasManualOverride('cx_hw_${item.key}'),
        item.isDone,
      );
    }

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
            if (items.isNotEmpty) ...[
              const SizedBox(height: 10),
              _ViewModeBar(
                groupByCourse: _groupByCourse,
                courseCount: courseGroups.length,
                allExpanded: allExpanded,
                onToggleGroupMode: (grouped) {
                  HapticFeedback.selectionClick();
                  setState(() => _groupByCourse = grouped);
                },
                onToggleExpandAll: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    if (allExpanded) {
                      for (final g in courseGroups) {
                        _expandedCourses.remove(g.courseKey);
                      }
                    } else {
                      for (final g in courseGroups) {
                        _expandedCourses.add(g.courseKey);
                      }
                    }
                  });
                },
              ),
            ],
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
            else if (_groupByCourse)
              for (var i = 0; i < courseGroups.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _CourseHomeworkFolderCard(
                  group: courseGroups[i],
                  tab: _tab,
                  expanded: _expandedCourses.contains(courseGroups[i].courseKey),
                  hasManualOverride: (item) =>
                      dashboard.hasManualOverride('cx_hw_${item.key}'),
                  onToggle: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      final key = courseGroups[i].courseKey;
                      if (_expandedCourses.contains(key)) {
                        _expandedCourses.remove(key);
                      } else {
                        _expandedCourses.add(key);
                      }
                    });
                  },
                  onTapItem: openDetail,
                  onLongPressItem: openManualActions,
                ),
              ]
            else
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _HomeworkItemCard(
                  item: items[i],
                  isManualOverride:
                      dashboard.hasManualOverride('cx_hw_${items[i].key}'),
                  onTap: () => openDetail(items[i]),
                  onLongPress: () => openManualActions(items[i]),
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

class _ViewModeBar extends StatelessWidget {
  const _ViewModeBar({
    required this.groupByCourse,
    required this.courseCount,
    required this.allExpanded,
    required this.onToggleGroupMode,
    required this.onToggleExpandAll,
  });

  final bool groupByCourse;
  final int courseCount;
  final bool allExpanded;
  final ValueChanged<bool> onToggleGroupMode;
  final VoidCallback onToggleExpandAll;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: p.surfaceMuted,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ViewModePill(
                label: '按课程',
                icon: Icons.folder_outlined,
                selected: groupByCourse,
                onTap: () => onToggleGroupMode(true),
              ),
              _ViewModePill(
                label: '平铺',
                icon: Icons.view_agenda_outlined,
                selected: !groupByCourse,
                onTap: () => onToggleGroupMode(false),
              ),
            ],
          ),
        ),
        const Spacer(),
        if (groupByCourse && courseCount > 0) ...[
          Text(
            '$courseCount 门课程',
            style: TextStyle(
              fontSize: 12,
              color: p.textTertiary,
            ),
          ),
          if (courseCount > 1) ...[
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onToggleExpandAll,
              child: Text(
                allExpanded ? '全部收起' : '全部展开',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.primary,
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _ViewModePill extends StatelessWidget {
  const _ViewModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? p.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? p.primary : p.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? p.primary : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CourseHomeworkFolderCard extends StatelessWidget {
  const _CourseHomeworkFolderCard({
    required this.group,
    required this.tab,
    required this.expanded,
    required this.hasManualOverride,
    required this.onToggle,
    required this.onTapItem,
    required this.onLongPressItem,
  });

  final ChaoxingHomeworkCourseGroup group;
  final _HomeworkTab tab;
  final bool expanded;
  final bool Function(ChaoxingHomeworkItem) hasManualOverride;
  final VoidCallback onToggle;
  final ValueChanged<ChaoxingHomeworkItem> onTapItem;
  final ValueChanged<ChaoxingHomeworkItem> onLongPressItem;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;

    final (Color accentBg, Color accentFg) = switch (tab) {
      _HomeworkTab.todo when group.hasUrgentDue => (
          isDark ? const Color(0xFF3F1D24) : const Color(0xFFFEE2E2),
          isDark ? const Color(0xFFFCA5A5) : AppColors.danger,
        ),
      _HomeworkTab.today => (
          isDark ? const Color(0xFF3F1D24) : const Color(0xFFFEE2E2),
          isDark ? const Color(0xFFFCA5A5) : AppColors.danger,
        ),
      _HomeworkTab.done => (
          isDark ? const Color(0xFF133834) : const Color(0xFFCCFBF1),
          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
        ),
      _HomeworkTab.expired => (p.surfaceMuted, p.textSecondary),
      _ => (p.primarySoft, p.primary),
    };

    final subtitle = () {
      final countPart = '${group.items.length} 项作业';
      if ((tab == _HomeworkTab.todo || tab == _HomeworkTab.today) &&
          group.nearestLeftText.isNotEmpty) {
        return '$countPart · 最近 ${group.nearestLeftText}';
      }
      return countPart;
    }();

    return TactileCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: expanded
                ? const BorderRadius.vertical(top: Radius.circular(18))
                : BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: accentBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      expanded
                          ? Icons.folder_open_rounded
                          : Icons.folder_rounded,
                      size: 19,
                      color: accentFg,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.courseName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: group.hasUrgentDue &&
                                    (tab == _HomeworkTab.todo ||
                                        tab == _HomeworkTab.today)
                                ? accentFg
                                : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accentBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${group.items.length}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: accentFg,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: p.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    children: [
                      Divider(
                        height: 1,
                        thickness: 0.7,
                        color: p.border.withValues(alpha: 0.75),
                      ),
                      for (var i = 0; i < group.items.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            thickness: 0.5,
                            indent: 14,
                            endIndent: 14,
                            color: p.border.withValues(alpha: 0.45),
                          ),
                        _CourseHomeworkRow(
                          item: group.items[i],
                          isManualOverride: hasManualOverride(group.items[i]),
                          onTap: () => onTapItem(group.items[i]),
                          onLongPress: () => onLongPressItem(group.items[i]),
                        ),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _CourseHomeworkRow extends StatelessWidget {
  const _CourseHomeworkRow({
    required this.item,
    required this.isManualOverride,
    required this.onTap,
    required this.onLongPress,
  });

  final ChaoxingHomeworkItem item;
  final bool isManualOverride;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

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

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(
              item.kind == ChaoxingHomeworkKind.exam
                  ? Icons.quiz_outlined
                  : Icons.description_outlined,
              size: 16,
              color: item.kind == ChaoxingHomeworkKind.exam
                  ? (isDark ? const Color(0xFFFCD34D) : AppColors.warning)
                  : p.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: item.isExpired ? p.textSecondary : p.textPrimary,
                    ),
                  ),
                  if (isManualOverride ||
                      (item.statusText.isNotEmpty &&
                          item.statusText != badgeText)) ...[
                    const SizedBox(height: 4),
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
                        if (item.statusText.isNotEmpty &&
                            item.statusText != badgeText)
                          Text(
                            item.statusText,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textTertiary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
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
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: p.textTertiary,
            ),
          ],
        ),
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
