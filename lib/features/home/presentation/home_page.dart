import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/anchored_blur_menu.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../chaoxing/presentation/chaoxing_dashboard_card.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../../water/domain/water_models.dart';
import '../../water/presentation/water_controller.dart';

enum _WaterMenuAction {
  selectTanei,
  selectQuzhi,
  rechargeTanei,
  rechargeQuzhi,
}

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
      final isDark = context.isDark;
      setState(() => _menuOpen = true);
      final chosen = await showAnchoredBlurMenu<WaterVendor>(
        context: context,
        anchorKey: _cardKey,
        menuWidth: 256,
        headerTitle: '选择你宿舍的热水服务商',
        anchorPreviewBuilder: (_) => _buildTile(
          isDark: isDark,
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
      final isDark = context.isDark;
      final current = water.preferredVendor;
      setState(() => _menuOpen = true);

      final action = await showAnchoredBlurMenu<_WaterMenuAction>(
        context: context,
        anchorKey: _cardKey,
        menuWidth: 268,
        headerTitle: '切换默认宿舍热水服务商',
        anchorPreviewBuilder: (_) => _buildTile(
          isDark: isDark,
          active: water.isAnyWaterActive,
          title: water.homeTitleText,
          summary: water.homeSummaryText,
        ),
        items: [
          AnchoredBlurMenuItem<_WaterMenuAction>(
            value: _WaterMenuAction.selectTanei,
            icon: Icons.water_drop_outlined,
            iconColor: p.primary,
            title: '塔内生活',
            subtitle: '设为首页默认 · 纯云端控水',
            selected: current == WaterVendor.tanei,
          ),
          AnchoredBlurMenuItem<_WaterMenuAction>(
            value: _WaterMenuAction.selectQuzhi,
            icon: Icons.shower_outlined,
            iconColor: p.primary,
            title: '趣智校园',
            subtitle: '设为首页默认 · 云端 / 蓝牙直达',
            selected: current == WaterVendor.quzhi,
          ),
          AnchoredBlurMenuItem<_WaterMenuAction>(
            value: _WaterMenuAction.rechargeTanei,
            icon: Icons.account_balance_wallet_outlined,
            iconColor: p.textSecondary,
            title: '塔内生活 · 充值 / 换绑',
            subtitle: '复制名称并前往微信搜索打开',
            dividerBefore: true,
          ),
          AnchoredBlurMenuItem<_WaterMenuAction>(
            value: _WaterMenuAction.rechargeQuzhi,
            icon: Icons.bolt_rounded,
            iconColor: p.textSecondary,
            title: '趣智校园 · 充值 / 蓝牙',
            subtitle: '直达支付宝趣智免广告小程序',
          ),
        ],
      );
      if (mounted) setState(() => _menuOpen = false);
      if (action == null || !mounted) return;

      switch (action) {
        case _WaterMenuAction.selectTanei:
          await ref
              .read(waterProvider.notifier)
              .setPreferredVendor(WaterVendor.tanei);
        case _WaterMenuAction.selectQuzhi:
          await ref
              .read(waterProvider.notifier)
              .setPreferredVendor(WaterVendor.quzhi);
        case _WaterMenuAction.rechargeTanei:
          await LaunchService.openWeChatMiniProgramBySearch(
            context,
            miniProgramName: '塔内生活',
          );
        case _WaterMenuAction.rechargeQuzhi:
          await LaunchService.openQuzhiAlipay(context);
      }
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
    );
  }
}

class _LaundryShortcut extends ConsumerWidget {
  const _LaundryShortcut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final (title, summary) = ref.watch(
      laundryProvider.select((s) => (s.homeTitleText, s.homeSummaryText)),
    );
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

// 首页常驻导航栈，跨天时独立更新日期与课程，不依赖其他卡片刷新。
final _todayProvider = Provider.autoDispose<DateTime>((ref) {
  final now = DateTime.now();
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(tomorrow.difference(now), ref.invalidateSelf);
  final lifecycle = AppLifecycleListener(onResume: () {
    if (!DateUtils.isSameDay(now, DateTime.now())) ref.invalidateSelf();
  });
  ref.onDispose(timer.cancel);
  ref.onDispose(lifecycle.dispose);
  return DateUtils.dateOnly(now);
});

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const _weekDayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final timetable = ref.watch(timetableProvider);
    final now = ref.watch(_todayProvider);
    final week =
        SemesterCalendar.computeWeekNumber(timetable.semesterStart, now);
    final todayCourses = timetable.coursesForDay(now.weekday, week: week);
    final dateStr = DateFormat('M月d日').format(now);
    final weekdayStr = _weekDayNames[now.weekday - 1];

    final bgPalette =
        isDark ? AppColors.courseDarkBgPalette : AppColors.courseBgPalette;
    final fgPalette =
        isDark ? AppColors.courseDarkFgPalette : AppColors.courseFgPalette;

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
                    '第 $week 教学周',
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

            // 高频宿舍与校园出行直达区（3 格并排：洗澡扫码 / 洗衣烘干 / 学院小白）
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
                    sublabel: '青程 · 碰一碰',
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

            // 学习通原生只读聚合看板（DDL 倒计时 + 课程公告）
            const ChaoxingDashboardCard(),
            const SizedBox(height: 22),

            // 今日课程区块标题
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
                  '${todayCourses.length} 节',
                  style: TextStyle(
                    fontSize: 13,
                    color: p.textTertiary,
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

            if (todayCourses.isEmpty)
              TactileCard(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
                child: Column(
                  children: [
                    Icon(
                      Icons.wb_sunny_outlined,
                      size: 30,
                      color: p.textTertiary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '今天没有排课，好好休息或去图书馆充个电吧',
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
              )
            else
              ...todayCourses.map((course) {
                final idx = course.colorIndex % bgPalette.length;
                final fg = fgPalette[idx];
                final bg = bgPalette[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TactileCard(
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
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${course.location.isEmpty ? "待定教室" : course.location}${course.teacher.isEmpty ? "" : " · ${course.teacher}"}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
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
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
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
