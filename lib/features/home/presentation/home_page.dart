import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/anchored_blur_menu.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../campus_map/data/campus_poi_matcher.dart';
import '../../chaoxing/presentation/chaoxing_dashboard_card.dart';
import '../../exam/presentation/exam_home_card.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../../water/domain/water_models.dart';
import '../../water/presentation/water_controller.dart';

class _WaterShortcut extends ConsumerStatefulWidget {
  const _WaterShortcut();

  @override
  ConsumerState<_WaterShortcut> createState() => _WaterShortcutState();
}

class _WaterShortcutState extends ConsumerState<_WaterShortcut> {
  final GlobalKey _cardKey = GlobalKey();
  bool _menuOpen = false;
  bool _actionBusy = false;

  Widget _buildTile({
    required bool isDark,
    required bool active,
    required String title,
    required String summary,
    VoidCallback? onTap,
  }) {
    return _QuickActionTile(
      icon: active ? Icons.water_drop_rounded : Icons.shower_outlined,
      label: title,
      sublabel: summary,
      bg: active
          ? AppColors.danger.withValues(alpha: isDark ? 0.22 : 0.12)
          : (isDark ? const Color(0xFF123434) : AppColors.accentSoft),
      fg: active
          ? AppColors.danger
          : (isDark ? const Color(0xFF5EEAD4) : AppColors.accent),
      onTap: onTap,
    );
  }

  /// 首次未选定服务商：单击触发全屏模糊 + 原位浮起 + 向下延展 2 项菜单，选完直达对应单一界面
  Future<void> _showFirstPickMenu() async {
    if (_menuOpen || _actionBusy) return;
    _actionBusy = true;
    try {
      await ref.read(waterProvider.notifier).ensureInitialized();
      if (!mounted) return;
      final water = ref.read(waterProvider);
      if (water.hasChosenVendor || water.isAnyWaterActive) {
        final target = water.activeVendor ?? water.preferredVendor;
        ref.read(waterProvider.notifier).selectVendor(target);
        context.push('/water');
        return;
      }

      HapticFeedback.selectionClick();
      final p = context.palette;
      final chosen = await showAnchoredBlurMenu<WaterVendor>(
        context: context,
        anchorKey: _cardKey,
        menuWidth: 256,
        headerTitle: '选择你宿舍的热水服务商',
        onOverlayOpened: () {
          if (mounted) setState(() => _menuOpen = true);
        },
        anchorPreviewBuilder: (ctx) => _buildTile(
          isDark: ctx.isDark,
          active: water.isAnyWaterActive,
          title: water.homeTitleText,
          summary: water.homeSummaryText,
        ),
        items: [
          AnchoredBlurMenuItem<WaterVendor>(
            value: WaterVendor.tanei,
            icon: Icons.water_drop_outlined,
            iconColor: p.primary,
            title: '塔内生活',
            subtitle: '纯云端控水，登录后一键开停',
          ),
          AnchoredBlurMenuItem<WaterVendor>(
            value: WaterVendor.quzhi,
            icon: Icons.shower_outlined,
            iconColor: p.primary,
            title: '趣智校园',
            subtitle: '支持云端控水，蓝牙表可直达支付宝',
          ),
        ],
      );
      if (mounted) setState(() => _menuOpen = false);
      if (chosen == null || !mounted) return;
      await ref.read(waterProvider.notifier).setPreferredVendor(chosen);
      if (!mounted) return;
      context.push('/water');
    } finally {
      if (mounted && _menuOpen) {
        setState(() => _menuOpen = false);
      }
      _actionBusy = false;
    }
  }

  /// 选定后长按卡片：弹出同款全屏模糊向下延展菜单，切换服务商时仅更新默认并收起，不跳页
  Future<void> _showLongPressMenu() async {
    if (_menuOpen || _actionBusy) return;
    _actionBusy = true;
    try {
      await ref.read(waterProvider.notifier).ensureInitialized();
      if (!mounted) return;
      final water = ref.read(waterProvider);
      if (!water.hasChosenVendor && !water.isAnyWaterActive) {
        _actionBusy = false;
        await _showFirstPickMenu();
        return;
      }

      HapticFeedback.mediumImpact();
      final p = context.palette;
      final current = water.preferredVendor;

      final chosen = await showAnchoredBlurMenu<WaterVendor>(
        context: context,
        anchorKey: _cardKey,
        menuWidth: 256,
        headerTitle: '切换默认宿舍热水服务商',
        onOverlayOpened: () {
          if (mounted) setState(() => _menuOpen = true);
        },
        anchorPreviewBuilder: (ctx) => _buildTile(
          isDark: ctx.isDark,
          active: water.isAnyWaterActive,
          title: water.homeTitleText,
          summary: water.homeSummaryText,
        ),
        items: [
          AnchoredBlurMenuItem<WaterVendor>(
            value: WaterVendor.tanei,
            icon: Icons.water_drop_outlined,
            iconColor: p.primary,
            title: '塔内生活',
            subtitle: '设为首页默认 · 纯云端控水',
            selected: current == WaterVendor.tanei,
          ),
          AnchoredBlurMenuItem<WaterVendor>(
            value: WaterVendor.quzhi,
            icon: Icons.shower_outlined,
            iconColor: p.primary,
            title: '趣智校园',
            subtitle: '设为首页默认 · 云端 / 蓝牙直达',
            selected: current == WaterVendor.quzhi,
          ),
        ],
      );
      if (mounted) setState(() => _menuOpen = false);
      if (chosen == null || !mounted) return;
      await ref.read(waterProvider.notifier).setPreferredVendor(chosen);
    } finally {
      if (mounted && _menuOpen) {
        setState(() => _menuOpen = false);
      }
      _actionBusy = false;
    }
  }

  Future<void> _handleTap() async {
    if (_menuOpen || _actionBusy) return;
    final water = ref.read(waterProvider);
    if (!water.initialized) {
      await _showFirstPickMenu();
      return;
    }
    if (!water.hasChosenVendor && !water.isAnyWaterActive) {
      await _showFirstPickMenu();
      return;
    }
    final target = water.activeVendor ?? water.preferredVendor;
    ref.read(waterProvider.notifier).selectVendor(target);
    context.push('/water');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final (active, title, summary) = ref.watch(
      waterProvider.select(
        (s) => (s.isAnyWaterActive, s.homeTitleText, s.homeSummaryText),
      ),
    );
    return Semantics(
      onLongPressHint: '切换默认宿舍热水服务商',
      child: GestureDetector(
        onLongPress: _showLongPressMenu,
        child: RepaintBoundary(
          child: KeyedSubtree(
            key: _cardKey,
            // 菜单打开期间隐藏底层原卡占位，消除半透明液态玻璃边缘双重重影
            child: Visibility(
              visible: !_menuOpen,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: _buildTile(
                isDark: isDark,
                active: active,
                title: title,
                summary: summary,
                onTap: _handleTap,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LaundryShortcut extends ConsumerWidget {
  const _LaundryShortcut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final (title, isEmpty, isLoading, counts) = ref.watch(
      laundryProvider.select(
        (s) => (s.homeTitleText, s.machines.isEmpty, s.isLoading, s.counts),
      ),
    );

    // 精简窄卡副文案（避免 `空 262洗 97烘 18鞋` 在 360dp 三格卡内拥挤贴边）
    final String summary;
    if (isEmpty) {
      summary = isLoading ? '查询中…' : '查看状态';
    } else if (counts.totalWashers > 0 && counts.totalDryers > 0) {
      summary = '${counts.idleWashers}洗 · ${counts.idleDryers}烘';
    } else if (counts.totalWashers > 0) {
      summary = '${counts.idleWashers}台空洗';
    } else if (counts.totalDryers > 0) {
      summary = '${counts.idleDryers}台空烘';
    } else if (counts.totalShoeWashers > 0) {
      summary = '${counts.idleShoeWashers}台洗鞋';
    } else {
      summary = '暂无设备';
    }

    return _QuickActionTile(
      icon: Icons.local_laundry_service_outlined,
      label: title,
      sublabel: summary,
      bg: isDark ? const Color(0xFF2B204A) : AppColors.purpleSoft,
      fg: isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
      onTap: () => context.push('/laundry'),
    );
  }
}

// 按分钟节点刷新当前时间（零高频重绘，且切回前台或跨天时立即同步）
final _nowMinuteProvider = Provider.autoDispose<DateTime>((ref) {
  final now = DateTime.now();
  final secondsUntilNextMinute = 60 - now.second;
  final timer = Timer(
    Duration(seconds: secondsUntilNextMinute.clamp(1, 60)),
    ref.invalidateSelf,
  );
  final lifecycle = AppLifecycleListener(
    onResume: () {
      final resumed = DateTime.now();
      if (resumed.minute != now.minute ||
          resumed.hour != now.hour ||
          !DateUtils.isSameDay(now, resumed)) {
        ref.invalidateSelf();
      }
    },
  );
  ref.onDispose(timer.cancel);
  ref.onDispose(lifecycle.dispose);
  return now;
});

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const _weekDayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final timetable = ref.watch(timetableProvider);
    final now = ref.watch(_nowMinuteProvider);
    final today = DateUtils.dateOnly(now);
    final week =
        SemesterCalendar.weekForDate(timetable.semesterStart, today);
    final todayCourses = timetable.coursesForDay(today.weekday, week: week);
    final dateStr = DateFormat('M月d日').format(today);
    final weekdayStr = _weekDayNames[today.weekday - 1];

    // 明日早八检测（仅在今日无课或已全部下课时展示暖心条）
    final tomorrow = today.add(const Duration(days: 1));
    final tomorrowWeek =
        SemesterCalendar.weekForDate(timetable.semesterStart, tomorrow);
    final tomorrowCourses =
        timetable.coursesForDay(tomorrow.weekday, week: tomorrowWeek);
    Course? tomorrowEarlyEight;
    for (final c in tomorrowCourses) {
      if (c.startSection == 1) {
        tomorrowEarlyEight = c;
        break;
      }
    }

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            TelegramFloatingNavBar.totalBottomInset(context),
          ),
          children: [
            // 顶部日期与教学周问候
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$dateStr $weekdayStr',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '韶院盒子',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.7,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                LiquidGlassPill(
                  onTap: () => context.go('/timetable'),
                  child: Text(
                    week == 0 ? '尚未开学' : week > 25 ? '学期已结束' : '第 $week 教学周',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.1,
                      color: isDark && p.liquidGlassEnabled
                          ? Color.lerp(p.primary, Colors.white, 0.24)
                          : p.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 高频宿舍与校园出行直达区（3 格并排：宿舍热水 / 洗衣烘干 / 学院小白）
            Row(
              children: [
                const Expanded(child: _WaterShortcut()),
                const SizedBox(width: 8),
                const Expanded(child: _LaundryShortcut()),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickActionTile(
                    icon: Icons.electric_car_rounded,
                    label: '学院小白',
                    sublabel: '实时车位 · ETA',
                    bg: isDark
                        ? const Color(0xFF102E24)
                        : const Color(0xFFE7F8F0),
                    fg: isDark
                        ? const Color(0xFF34D399)
                        : const Color(0xFF059669),
                    onTap: () => context.push('/shuttle'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 学习通作业 DDL 与课程公告看板
            const ChaoxingDashboardCard(),

            // 临考倒计时卡片（无未结束考试时完全隐藏不占版面）
            ExamHomeCard(now: now),
            const SizedBox(height: 22),

            // 今日课程区块（时间感知：正在上/下节高亮 Hero + 教室地图导航 + 明日早八提醒）
            _TodayCoursesSection(
              now: now,
              todayCourses: todayCourses,
              tomorrowEarlyEight: tomorrowEarlyEight,
            ),
          ],
        ),
      ),
    );
  }
}

class _TodayCoursesSection extends StatefulWidget {
  const _TodayCoursesSection({
    required this.now,
    required this.todayCourses,
    required this.tomorrowEarlyEight,
  });

  final DateTime now;
  final List<Course> todayCourses;
  final Course? tomorrowEarlyEight;

  @override
  State<_TodayCoursesSection> createState() => _TodayCoursesSectionState();
}

class _TodayCoursesSectionState extends State<_TodayCoursesSection> {
  bool _showFinished = false;

  static DateTime _parseSectionClock(DateTime day, String hhmm) {
    final parts = hhmm.split(':');
    final h = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 8) : 8;
    final m = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    return DateTime(day.year, day.month, day.day, h, m);
  }

  static (DateTime start, DateTime end) _courseTimeBounds(
    DateTime day,
    Course course,
  ) {
    final sIdx = (course.startSection - 1).clamp(0, SectionTime.defaults.length - 1);
    final eIdx = (course.endSection - 1).clamp(0, SectionTime.defaults.length - 1);
    final start = _parseSectionClock(day, SectionTime.defaults[sIdx].start);
    final end = _parseSectionClock(day, SectionTime.defaults[eIdx].end);
    return (start, end);
  }

  static String _formatCountdownMinutes(int totalMinutes) {
    final mins = totalMinutes.clamp(1, 24 * 60);
    if (mins < 60) return '$mins 分钟';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final bgPalette =
        isDark ? AppColors.courseDarkBgPalette : AppColors.courseBgPalette;
    final fgPalette =
        isDark ? AppColors.courseDarkFgPalette : AppColors.courseFgPalette;

    final now = widget.now;
    final ongoing = <({Course course, DateTime start, DateTime end})>[];
    final upcoming = <({Course course, DateTime start, DateTime end})>[];
    final finished = <({Course course, DateTime start, DateTime end})>[];

    for (final course in widget.todayCourses) {
      final (start, end) = _courseTimeBounds(now, course);
      if (!now.isBefore(end)) {
        finished.add((course: course, start: start, end: end));
      } else if (!now.isBefore(start)) {
        ongoing.add((course: course, start: start, end: end));
      } else {
        upcoming.add((course: course, start: start, end: end));
      }
    }

    final heroEntry = ongoing.isNotEmpty
        ? ongoing.first
        : (upcoming.isNotEmpty ? upcoming.first : null);
    final heroIsOngoing = ongoing.isNotEmpty;
    final remainingUpcoming = [
      ...ongoing.skip(heroIsOngoing ? 1 : 0),
      ...upcoming.skip(heroIsOngoing ? 0 : 1),
    ];
    final allDoneToday = ongoing.isEmpty && upcoming.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '今日课程',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              widget.todayCourses.isEmpty
                  ? '无排课'
                  : (allDoneToday
                      ? '已全部下课'
                      : '剩 ${ongoing.length + upcoming.length} / ${widget.todayCourses.length} 节'),
              style: TextStyle(
                fontSize: 13,
                color: p.textTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => context.go('/timetable'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: const Text('完整课表', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (widget.todayCourses.isEmpty) ...[
          SizedBox(
            width: double.infinity,
            child: TactileCard(
              padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.wb_sunny_outlined,
                      size: 30,
                      color: p.textTertiary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '今天没有排课，好好休息或去图书馆充个电吧',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: p.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => context.push('/import-hub'),
                      child: const Text('导入我的课表'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ] else ...[
          // 1. 正在上课 / 下一节课 Hero 高亮卡片
          if (heroEntry != null) ...[
            _buildHeroCourseCard(
              context,
              course: heroEntry.course,
              start: heroEntry.start,
              end: heroEntry.end,
              isOngoing: heroIsOngoing,
              bgPalette: bgPalette,
              fgPalette: fgPalette,
            ),
            const SizedBox(height: 10),
          ] else ...[
            TactileCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF102E24)
                          : const Color(0xFFE7F8F0),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.check_circle_outline_rounded,
                      size: 19,
                      color: isDark
                          ? const Color(0xFF34D399)
                          : const Color(0xFF059669),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      '今日 ${widget.todayCourses.length} 节课已全部结束，放松一下吧',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          // 2. 今日后续未开始课程
          for (final item in remainingUpcoming) ...[
            _buildRegularCourseCard(
              context,
              course: item.course,
              bgPalette: bgPalette,
              fgPalette: fgPalette,
              isFinished: false,
            ),
            const SizedBox(height: 10),
          ],

          // 3. 已下课课程柔和弱化收纳
          if (finished.isNotEmpty) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _showFinished = !_showFinished);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 15,
                      color: p.textTertiary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '已下课 ${finished.length} 节',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.textTertiary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _showFinished ? '收起' : '展开',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textTertiary,
                      ),
                    ),
                    Icon(
                      _showFinished
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 17,
                      color: p.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
            if (_showFinished) ...[
              const SizedBox(height: 6),
              for (final item in finished) ...[
                Opacity(
                  opacity: 0.62,
                  child: _buildRegularCourseCard(
                    context,
                    course: item.course,
                    bgPalette: bgPalette,
                    fgPalette: fgPalette,
                    isFinished: true,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ],

        // 4. 当日课毕且明日有早八时的暖心提醒条
        if (allDoneToday && widget.tomorrowEarlyEight != null) ...[
          const SizedBox(height: 10),
          _buildTomorrowEarlyEightBanner(context, widget.tomorrowEarlyEight!),
        ],
      ],
    );
  }

  Widget _buildHeroCourseCard(
    BuildContext context, {
    required Course course,
    required DateTime start,
    required DateTime end,
    required bool isOngoing,
    required List<Color> bgPalette,
    required List<Color> fgPalette,
  }) {
    final p = context.palette;
    final isDark = context.isDark;
    final idx = course.colorIndex % bgPalette.length;
    final fg = fgPalette[idx];
    final bg = bgPalette[idx];
    final matchedPoi = CampusPoiMatcher.match(course.location);

    final statusColor = isOngoing
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : p.primary;
    final statusText = isOngoing
        ? '正在上课 · 剩 ${end.difference(widget.now).inMinutes.clamp(1, 300)} 分钟'
        : '距上课 ${_formatCountdownMinutes(start.difference(widget.now).inMinutes.clamp(1, 1440))}';

    return TactileCard(
      onTap: () => context.go('/timetable'),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '第${course.startSection}-${course.endSection}节',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 4,
                height: 44,
                decoration: BoxDecoration(
                  color: fg,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      course.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${SectionTime.rangeText(course.startSection, course.endSection)}'
                      ' · ${course.location.isEmpty ? "待定教室" : course.location}'
                      '${course.teacher.isEmpty ? "" : " · ${course.teacher}"}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (matchedPoi != null) ...[
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    context.push('/campus-map?poiId=${matchedPoi.id}');
                  },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.near_me_rounded, size: 15),
                  label: const Text(
                    '去这里',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRegularCourseCard(
    BuildContext context, {
    required Course course,
    required List<Color> bgPalette,
    required List<Color> fgPalette,
    required bool isFinished,
  }) {
    final p = context.palette;
    final idx = course.colorIndex % bgPalette.length;
    final fg = isFinished ? p.textTertiary : fgPalette[idx];
    final bg = isFinished ? p.surfaceMuted : bgPalette[idx];
    final matchedPoi = isFinished ? null : CampusPoiMatcher.match(course.location);

    return TactileCard(
      onTap: () => context.go('/timetable'),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 44,
            decoration: BoxDecoration(
              color: fg,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${course.location.isEmpty ? "待定教室" : course.location}'
                  '${course.teacher.isEmpty ? "" : " · ${course.teacher}"}',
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
          if (matchedPoi != null) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: '导航到 ${CampusPoiMatcher.shortName(matchedPoi)}',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                HapticFeedback.selectionClick();
                context.push('/campus-map?poiId=${matchedPoi.id}');
              },
              style: IconButton.styleFrom(
                backgroundColor: p.primarySoft,
                foregroundColor: p.primary,
              ),
              icon: const Icon(Icons.near_me_rounded, size: 16),
            ),
          ],
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '第${course.startSection}-${course.endSection}节',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                Text(
                  SectionTime.rangeText(
                    course.startSection,
                    course.endSection,
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    color: fg.withValues(alpha: 0.85),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTomorrowEarlyEightBanner(BuildContext context, Course course) {
    final p = context.palette;
    final isDark = context.isDark;
    final matchedPoi = CampusPoiMatcher.match(course.location);
    final warmFg = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
    final warmBg = isDark ? const Color(0xFF3A2A14) : const Color(0xFFFFF4E0);
    final loc = course.location.isEmpty ? '待定教室' : course.location;

    return TactileCard(
      onTap: matchedPoi != null
          ? () => context.push('/campus-map?poiId=${matchedPoi.id}')
          : () => context.go('/timetable'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: warmBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.alarm_rounded, size: 18, color: warmFg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '明日早八 · 08:00 ${course.name} · $loc',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  matchedPoi != null ? '记得早点休息 · 点此预览教室路线' : '记得早点休息，提前设好闹钟',
                  style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                ),
              ],
            ),
          ),
          if (matchedPoi != null) ...[
            const SizedBox(width: 6),
            Icon(Icons.near_me_rounded, size: 16, color: warmFg),
          ],
        ],
      ),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.bg,
    required this.fg,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String sublabel;
  final Color bg;
  final Color fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactileCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, color: fg, size: 20),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sublabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              color: p.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
