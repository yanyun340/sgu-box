import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../chaoxing/presentation/chaoxing_dashboard_card.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';

/// 宿舍热水服务商偏好（长按首页「洗澡」卡片可随时切换）
enum ShowerMode {
  tanei('洗澡扫码', '塔内生活 · 长按切换'),
  quzhi('趣智洗澡', '支付宝免广告');

  const ShowerMode(this.title, this.subtitle);
  final String title;
  final String subtitle;
}

class ShowerModeNotifier extends StateNotifier<ShowerMode> {
  ShowerModeNotifier() : super(ShowerMode.tanei) {
    _load();
  }

  static const _prefsKey = 'sgu_box_shower_mode_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    if (saved == ShowerMode.quzhi.name && mounted) {
      state = ShowerMode.quzhi;
    }
  }

  Future<void> setMode(ShowerMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, mode.name);
  }
}

final showerModeProvider =
    StateNotifierProvider<ShowerModeNotifier, ShowerMode>(
  (ref) => ShowerModeNotifier(),
);

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const _weekDayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  Future<void> _showShowerModeSheet(
    BuildContext context,
    WidgetRef ref,
    ShowerMode current,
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
              '切换首页默认洗澡入口',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '根据你所在宿舍苑区选择，后续点击首页即可一键直达',
              style: TextStyle(fontSize: 12.5, color: p.textSecondary),
            ),
            const SizedBox(height: 14),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.water_drop_outlined, color: p.primary),
              title: const Text('趣智校园（支付宝免广告直达）'),
              subtitle: const Text('跳过趣智校园 App 开屏广告，直达支付宝小程序'),
              trailing: current == ShowerMode.quzhi
                  ? Icon(Icons.check_circle_rounded, color: p.primary)
                  : null,
              onTap: () {
                ref.read(showerModeProvider.notifier).setMode(ShowerMode.quzhi);
                Navigator.pop(ctx);
                LaunchService.openQuzhiAlipay(context);
              },
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.qr_code_scanner_rounded, color: p.primary),
              title: const Text('塔内生活（微信扫一扫）'),
              subtitle: const Text('一键拉起微信扫一扫，扫码开启水控器'),
              trailing: current == ShowerMode.tanei
                  ? Icon(Icons.check_circle_rounded, color: p.primary)
                  : null,
              onTap: () {
                ref.read(showerModeProvider.notifier).setMode(ShowerMode.tanei);
                Navigator.pop(ctx);
                LaunchService.openWeChatScan(context, sceneHint: '塔内生活');
              },
            ),
          ],
        ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final timetable = ref.watch(timetableProvider);
    final laundry = ref.watch(laundryProvider);
    final showerMode = ref.watch(showerModeProvider);
    final now = DateTime.now();
    final todayCourses = timetable.coursesForDay(now.weekday);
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
                    '第 ${timetable.currentWeek} 教学周',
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
                Expanded(
                  child: GestureDetector(
                    onLongPress: () =>
                        _showShowerModeSheet(context, ref, showerMode),
                    child: _QuickActionTile(
                      icon: Icons.shower_outlined,
                      label: showerMode.title,
                      sublabel: showerMode.subtitle,
                      bg: isDark
                          ? const Color(0xFF123434)
                          : AppColors.accentSoft,
                      fg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      onTap: () {
                        if (showerMode == ShowerMode.quzhi) {
                          LaunchService.openQuzhiAlipay(context);
                        } else {
                          LaunchService.openWeChatScan(
                            context,
                            sceneHint: '塔内生活',
                          );
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickActionTile(
                    icon: Icons.local_laundry_service_outlined,
                    label: laundry.homeTitleText,
                    sublabel: laundry.homeSummaryText,
                    bg: isDark ? const Color(0xFF2B204A) : AppColors.purpleSoft,
                    fg: isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
                    onTap: () => context.push('/laundry'),
                  ),
                ),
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
