import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../chaoxing/presentation/chaoxing_dashboard_card.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../../water/domain/water_models.dart';
import '../../water/presentation/water_controller.dart';

class _WaterShortcut extends ConsumerWidget {
  const _WaterShortcut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final (active, title, summary) = ref.watch(
      waterProvider.select(
        (s) => (s.isAnyWaterActive, s.homeTitleText, s.homeSummaryText),
      ),
    );
    return GestureDetector(
      onLongPress: () => _showWaterQuickSheet(
        context,
        ref,
        ref.read(waterProvider).preferredVendor,
      ),
      child: _QuickActionTile(
        icon: active ? Icons.water_drop_rounded : Icons.shower_outlined,
        label: title,
        sublabel: summary,
        bg: active
            ? AppColors.danger.withValues(alpha: isDark ? 0.22 : 0.12)
            : (isDark ? const Color(0xFF123434) : AppColors.accentSoft),
        fg: active
            ? AppColors.danger
            : (isDark ? const Color(0xFF5EEAD4) : AppColors.accent),
        onTap: () {
          final water = ref.read(waterProvider);
          final target = water.activeVendor ?? water.preferredVendor;
          ref.read(waterProvider.notifier).selectVendor(target);
          context.push('/water');
        },
      ),
    );
  }

  Future<void> _showWaterQuickSheet(
    BuildContext context,
    WidgetRef ref,
    WaterVendor current,
  ) async {
    HapticFeedback.mediumImpact();
    final p = context.palette;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '切换默认宿舍热水服务商',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '按你所在宿舍苑区切换首页默认显示，或直接使用应急扫码/直达',
                style: TextStyle(fontSize: 12.5, color: p.textSecondary),
              ),
              const SizedBox(height: 14),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.water_drop_outlined, color: p.primary),
                title: const Text('塔内生活（设为首页默认）'),
                subtitle: const Text('纯云端控水，登录后一键开停'),
                trailing: current == WaterVendor.tanei
                    ? Icon(Icons.check_circle_rounded, color: p.primary)
                    : null,
                onTap: () {
                  ref
                      .read(waterProvider.notifier)
                      .setPreferredVendor(WaterVendor.tanei);
                  Navigator.pop(ctx);
                  context.push('/water');
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.shower_outlined, color: p.primary),
                title: const Text('趣智校园（设为首页默认）'),
                subtitle: const Text('支持云端控水，蓝牙水表可直达支付宝'),
                trailing: current == WaterVendor.quzhi
                    ? Icon(Icons.check_circle_rounded, color: p.primary)
                    : null,
                onTap: () {
                  ref
                      .read(waterProvider.notifier)
                      .setPreferredVendor(WaterVendor.quzhi);
                  Navigator.pop(ctx);
                  context.push('/water');
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.account_balance_wallet_outlined,
                  color: p.textSecondary,
                ),
                title: const Text('充值 / 换绑：跳转塔内生活小程序'),
                onTap: () {
                  Navigator.pop(ctx);
                  LaunchService.openWeChatMiniProgram(
                    context,
                    appId: 'wx84732f48e1b8578f',
                    miniProgramName: '塔内生活',
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.bolt_rounded, color: p.textSecondary),
                title: const Text('充值 / 蓝牙：跳转趣智支付宝小程序'),
                onTap: () {
                  Navigator.pop(ctx);
                  LaunchService.openQuzhiAlipay(context);
                },
              ),
            ],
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
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '第 $week 教学周',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.primary,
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
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String sublabel;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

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
