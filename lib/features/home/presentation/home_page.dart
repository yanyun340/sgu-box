import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const _weekDayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final timetable = ref.watch(timetableProvider);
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
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 108),
          children: [
            // 顶部日期与教学周问候
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$dateStr · $weekdayStr',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: p.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '韶院盒子',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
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

            // 高频一秒直达区
            Row(
              children: [
                Expanded(
                  child: _QuickActionTile(
                    icon: Icons.qr_code_2_rounded,
                    label: '快递身份码',
                    sublabel: '菜鸟 / 拼多多',
                    bg: p.primarySoft,
                    fg: p.primary,
                    onTap: () => context.go('/code'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickActionTile(
                    icon: Icons.shower_outlined,
                    label: '洗澡扫码',
                    sublabel: '塔内生活',
                    bg: isDark ? const Color(0xFF123434) : AppColors.accentSoft,
                    fg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                    onTap: () => LaunchService.openWeChatScan(
                      context,
                      sceneHint: '塔内生活',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickActionTile(
                    icon: Icons.local_laundry_service_outlined,
                    label: '洗衣扫码',
                    sublabel: 'C+服务端',
                    bg: isDark ? const Color(0xFF2B204A) : AppColors.purpleSoft,
                    fg: isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
                    onTap: () => LaunchService.openWeChatScan(
                      context,
                      sceneHint: 'C+服务端',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 学习通快捷卡片
            TactileCard(
              onTap: () => context.push('/chaoxing'),
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF3C2B16)
                          : const Color(0xFFFFF4E5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.menu_book_rounded,
                      color: isDark ? const Color(0xFFFCD34D) : AppColors.warning,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '学习通课程与待办',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '本地保持登录态 · 一键查看作业与通知',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: p.textTertiary,
                  ),
                ],
              ),
            ),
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
                  child: const Text('完整课表'),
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
                      onPressed: () => context.push('/jw-import'),
                      child: const Text('从教务导入课表'),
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
                                  fontSize: 10.5,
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
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: fg, size: 21),
          ),
          const SizedBox(height: 10),
          Text(
            label,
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
