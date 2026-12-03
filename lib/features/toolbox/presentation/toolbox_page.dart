import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/services/update_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/ios_segmented_control.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../../core/widgets/update_dialog.dart';
import '../../../core/widgets/whats_new_dialog.dart';
import '../../timetable/presentation/timetable_controller.dart';

class ToolboxPage extends ConsumerStatefulWidget {
  const ToolboxPage({super.key});

  @override
  ConsumerState<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends ConsumerState<ToolboxPage> {
  bool _checkingUpdate = false;

  static const _themeModes = [
    ThemeMode.system,
    ThemeMode.light,
    ThemeMode.dark,
  ];

  static const _themeLabels = ['跟随系统', '浅色', '深色'];

  Future<void> _handleCheckUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final res = await UpdateService.checkForUpdate(ignoreSkipped: true);
      if (!mounted) return;
      if (res.hasUpdate) {
        UpdateDialog.show(
          context,
          currentVersion: res.currentVersion,
          release: res.release!,
        );
      } else {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(res.message ?? '当前已是最新版本'),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final timetable = ref.watch(timetableProvider);
    final themeMode = ref.watch(themeModeProvider);
    final selectedThemeIdx = _themeModes.indexOf(themeMode).clamp(0, 2);
    final startStr = DateFormat('yyyy-MM-dd').format(timetable.semesterStart);

    return Scaffold(
      appBar: AppBar(
        title: const Text('校园工具箱'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          6,
          16,
          TelegramFloatingNavBar.totalBottomInset(context, extra: 28),
        ),
        children: [
          const _SectionHeader(title: '宿舍扫码直达'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _ToolGridCard(
                  icon: Icons.shower_outlined,
                  title: '塔内生活',
                  subtitle: '洗澡扫码',
                  bg: isDark ? const Color(0xFF123434) : AppColors.accentSoft,
                  fg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  onTap: () => LaunchService.openWeChatScan(
                    context,
                    sceneHint: '塔内生活',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ToolGridCard(
                  icon: Icons.local_laundry_service_outlined,
                  title: 'C+服务端',
                  subtitle: '洗衣机扫码',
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
          const SizedBox(height: 20),

          const _SectionHeader(title: '快递与学习服务'),
          const SizedBox(height: 8),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ToolListRow(
                  icon: Icons.menu_book_rounded,
                  iconBg: isDark
                      ? const Color(0xFF3C2B16)
                      : const Color(0xFFFFF4E5),
                  iconFg: isDark ? const Color(0xFFFCD34D) : AppColors.warning,
                  title: '学习通（内置免重登）',
                  subtitle: '课程、作业与通知集中查看',
                  onTap: () => context.push('/chaoxing'),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.cloud_download_outlined,
                  iconBg: p.primarySoft,
                  iconFg: p.primary,
                  title: '多渠道课表导入中心',
                  subtitle: '教务、ICS、WakeUp、OCR 与学习通',
                  onTap: () => context.push('/import-hub'),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.inventory_2_outlined,
                  iconBg: isDark
                      ? const Color(0xFF3A2212)
                      : const Color(0xFFFFF1E6),
                  iconFg: const Color(0xFFFB923C),
                  title: '淘宝菜鸟驿站',
                  subtitle: '一键拉起淘宝 / 菜鸟客户端',
                  onTap: () => LaunchService.openTaobao(context),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.shopping_bag_outlined,
                  iconBg: isDark
                      ? const Color(0xFF3D1D2E)
                      : const Color(0xFFFFEBF0),
                  iconFg: const Color(0xFFF43F5E),
                  title: '拼多多快递',
                  subtitle: '一键拉起拼多多客户端',
                  onTap: () => LaunchService.openPinduoduo(context),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.local_shipping_outlined,
                  iconBg: isDark
                      ? const Color(0xFF102A43)
                      : const Color(0xFFE0F2FE),
                  iconFg: const Color(0xFF0EA5E9),
                  title: '兔喜生活驿站',
                  subtitle: '一键直达支付宝兔喜签收码',
                  onTap: () => LaunchService.openTuxiAlipay(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          const _SectionHeader(title: '外观与校历设置'),
          const SizedBox(height: 8),
          TactileCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.moon_stars,
                      size: 18,
                      color: p.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '外观主题',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                IosSlidingSegmentedControl(
                  labels: _themeLabels,
                  selectedIndex: selectedThemeIdx,
                  onSelected: (idx) {
                    ref
                        .read(themeModeProvider.notifier)
                        .setThemeMode(_themeModes[idx]);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ToolListRow(
                  icon: Icons.calendar_month_outlined,
                  iconBg: p.surfaceMuted,
                  iconFg: p.textPrimary,
                  title: '学期第一周开学日期',
                  subtitle: '当前 $startStr（第 ${timetable.currentWeek} 周）',
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      locale: const Locale('zh', 'CN'),
                      initialDate: timetable.semesterStart,
                      firstDate: DateTime(2024, 1, 1),
                      lastDate: DateTime(2030, 12, 31),
                      helpText: '选择本学期开学第一天',
                      cancelText: '取消',
                      confirmText: '确定',
                    );
                    if (picked != null) {
                      await ref
                          .read(timetableProvider.notifier)
                          .updateSemesterStart(picked);
                    }
                  },
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.system_update_rounded,
                  iconBg: p.primarySoft,
                  iconFg: p.primary,
                  title: '检查新版本',
                  subtitle: _checkingUpdate
                      ? '正在连接 GitHub 检查最新版本…'
                      : '自动检测 GitHub 新版本并覆盖安装',
                  onTap: _checkingUpdate ? null : _handleCheckUpdate,
                  trailing: _checkingUpdate
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.primary,
                          ),
                        )
                      : null,
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.history_edu_rounded,
                  iconBg: p.surfaceMuted,
                  iconFg: p.textPrimary,
                  title: '更新日志',
                  subtitle: '查看各版本新增功能与修复记录',
                  onTap: () => WhatsNewDialog.showHistorySheet(context),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.verified_user_outlined,
                  iconBg: isDark ? const Color(0xFF123434) : AppColors.accentSoft,
                  iconFg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  title: '纯本地运行，零服务器架构',
                  subtitle: '教务与学习通登录态仅保存在本机',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: context.palette.textSecondary,
        ),
      ),
    );
  }
}

class _ToolGridCard extends StatelessWidget {
  const _ToolGridCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactileCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: fg, size: 22),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12.5,
              color: p.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolListRow extends StatefulWidget {
  const _ToolListRow({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  State<_ToolListRow> createState() => _ToolListRowState();
}

class _ToolListRowState extends State<_ToolListRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final interactive = widget.onTap != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: interactive ? (_) => setState(() => _pressed = true) : null,
      onTapUp: interactive ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: interactive ? () => setState(() => _pressed = false) : null,
      onTap: interactive
          ? () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedContainer(
        duration: Duration(milliseconds: _pressed ? 80 : 160),
        color: _pressed
            ? (isDark ? Colors.white : Colors.black).withValues(alpha: 0.05)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: widget.iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(widget.icon, color: widget.iconFg, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            widget.trailing ??
                (interactive
                    ? Icon(
                        CupertinoIcons.chevron_forward,
                        size: 16,
                        color: p.textTertiary,
                      )
                    : const SizedBox.shrink()),
          ],
        ),
      ),
    );
  }
}
