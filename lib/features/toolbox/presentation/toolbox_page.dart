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
import '../../../core/widgets/liquid_glass_controls.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../../core/widgets/update_dialog.dart';
import '../../../core/widgets/whats_new_dialog.dart';
import '../../automation/data/class_automation_service.dart';
import '../../automation/presentation/class_assistant.dart';
import '../../backup/presentation/backup_sheet.dart';
import '../../campus_map/data/sgu_campus_pois.dart';
import '../../identity_code/data/pickup_collector_service.dart';
import '../../identity_code/data/pickup_code_extractor.dart';
import '../../timetable/presentation/timetable_controller.dart';

class ToolboxPage extends ConsumerStatefulWidget {
  const ToolboxPage({super.key});

  @override
  ConsumerState<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends ConsumerState<ToolboxPage>
    with WidgetsBindingObserver {
  bool _checkingUpdate = false;
  bool _notifEnabled = false;
  bool _scanningSms = false;

  static const _themeModes = [
    ThemeMode.system,
    ThemeMode.light,
    ThemeMode.dark,
  ];

  static const _themeLabels = ['跟随系统', '浅色', '深色'];
  static const _atmosphereModes = [
    PrismAtmosphere.obsidianCaustics,
    PrismAtmosphere.liquidMica,
    PrismAtmosphere.warmAlabaster,
  ];
  static const _atmosphereLabels = ['黑曜焦散', '液态云母', '暖玉宣纸'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshCollectorStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshCollectorStatus();
    }
  }

  Future<void> _refreshCollectorStatus() async {
    final enabled =
        await PickupCollectorService.isNotificationListenerEnabled();
    if (!mounted) return;
    setState(() => _notifEnabled = enabled);
    if (enabled) {
      await ref.read(pickupRecordsProvider.notifier).syncFromNotifications();
    }
  }

  Future<void> _handleScanSms() async {
    if (_scanningSms) return;
    setState(() => _scanningSms = true);
    try {
      var granted = await PickupCollectorService.hasSmsPermission();
      if (!granted) {
        granted = await PickupCollectorService.requestSmsPermission();
      }
      if (!mounted) return;
      if (!granted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('未获得短信读取权限，可在系统设置中开启或改用通知栏监听'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        return;
      }
      final added = await ref
          .read(pickupRecordsProvider.notifier)
          .syncFromRecentSms(days: 7);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              added > 0
                  ? '已从近 7 天短信识别并新增 $added 条取件码（可在「身份码」页查看）'
                  : '近 7 天短信中未发现新的未记录取件码',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) setState(() => _scanningSms = false);
    }
  }

  Future<void> _openYindiandianPrint() async {
    await LaunchService.openWeChatScan(
      context,
      sceneHint: SguCampusPois.printMiniProgramName,
    );
  }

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
    final automation = ref.watch(classAutomationProvider);
    final themeMode = ref.watch(themeModeProvider);
    final liquidGlass = ref.watch(liquidGlassProvider);
    final atmosphere = ref.watch(prismAtmosphereProvider);
    final selectedThemeIdx = _themeModes.indexOf(themeMode).clamp(0, 2);
    final selectedAtmosphereIdx =
        _atmosphereModes.indexOf(atmosphere).clamp(0, 2);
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
          const _SectionHeader(title: '课堂智能助手'),
          const SizedBox(height: 8),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ToolListRow(
                  icon: Icons.do_not_disturb_on_outlined,
                  iconBg: isDark
                      ? const Color(0xFF2B204A)
                      : AppColors.purpleSoft,
                  iconFg: isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
                  title: '上课自动勿扰 / 下课恢复',
                  subtitle: automation.autoMuteEnabled
                      ? '已开启 · 按学期课表执行，遵循系统勿扰规则'
                      : '仅在上课时开启，下课后退出课堂勿扰',
                  trailing: LiquidGlassSwitch(
                    semanticLabel: '上课自动勿扰与下课恢复',
                    value: automation.autoMuteEnabled,
                    onChanged: (v) async {
                      final ok = await ref
                          .read(classAutomationProvider.notifier)
                          .setAutoMute(v);
                      if (!ok && v && context.mounted) {
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(
                              content: Text('请先在系统设置中授予「勿扰权限」，返回后再次开启'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                      }
                    },
                  ),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.notifications_paused_outlined,
                  iconBg: p.primarySoft,
                  iconFg: p.primary,
                  title: '锁屏课程提醒',
                  subtitle: automation.nextClassNotifyEnabled
                      ? '已开启 · 锁屏与状态栏安静展示下节课教室与倒计时'
                      : '锁屏一眼看下节课教室、节次与时间，课毕自动收起',
                  trailing: LiquidGlassSwitch(
                    semanticLabel: '锁屏课程提醒',
                    value: automation.nextClassNotifyEnabled,
                    onChanged: (v) async {
                      final ok = await ref
                          .read(classAutomationProvider.notifier)
                          .setNextClassNotify(v);
                      if (!ok && v && context.mounted) {
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(
                              content: Text('请授予通知权限以在锁屏展示下节课提醒'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          const AssistantSummary(),
          const SizedBox(height: 20),
          const _SectionHeader(title: '校园速查与换机备份'),
          const SizedBox(height: 8),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ToolListRow(
                  icon: Icons.map_outlined,
                  iconBg: p.primarySoft,
                  iconFg: p.primary,
                  title: '韶院校园地图',
                  subtitle: '120fps 高清矢量/卫星切换、官方四大片区与全量精准地标',
                  onTap: () => context.push('/campus-map'),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.shower_outlined,
                  iconBg: isDark
                      ? const Color(0xFF123434)
                      : AppColors.accentSoft,
                  iconFg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  title: '宿舍热水（塔内生活 / 趣智校园）',
                  subtitle: '绑定宿舍水表一键开停，支持余额与供水时段实时查询',
                  onTap: () => context.push('/water'),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.print_outlined,
                  iconBg: isDark
                      ? const Color(0xFF0E2F44)
                      : const Color(0xFFE0F2FE),
                  iconFg: isDark
                      ? const Color(0xFF38BDF8)
                      : const Color(0xFF0284C7),
                  title: '宿舍楼下打印（印点点云快印）',
                  subtitle: '一键唤起微信扫一扫，宿舍楼下扫码自助出纸',
                  onTap: _openYindiandianPrint,
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.menu_book_outlined,
                  iconBg: isDark
                      ? const Color(0xFF123434)
                      : AppColors.accentSoft,
                  iconFg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  title: '韶院离线速查卡片',
                  subtitle: 'Dixiu 报修、教务/后勤电话、官方作息表与楼宇分布',
                  onTap: () => context.push('/campus-guide'),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.backup_outlined,
                  iconBg: p.primarySoft,
                  iconFg: p.primary,
                  title: '本地配置导出 / 换机恢复',
                  subtitle: '纯离线 JSON 备份课表、待办与洗衣楼层（不含账号凭证）',
                  onTap: () => showBackupRestoreSheet(context, ref),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          const _SectionHeader(title: '智能取件码采集（淘宝 / 拼多多 / 抖音 / 京东）'),
          const SizedBox(height: 8),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ToolListRow(
                  icon: Icons.notifications_active_outlined,
                  iconBg: _notifEnabled
                      ? (isDark ? const Color(0xFF123434) : AppColors.accentSoft)
                      : p.primarySoft,
                  iconFg: _notifEnabled
                      ? (isDark ? const Color(0xFF5EEAD4) : AppColors.accent)
                      : p.primary,
                  title: '通知栏自动捕获取件码',
                  subtitle: _notifEnabled
                      ? '已开启 · 纯离线监听四平台与驿站取件推送'
                      : '点击前往系统开启「通知使用权」，自动收集新取件码',
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: _notifEnabled
                          ? (isDark
                              ? const Color(0xFF123434)
                              : AppColors.accentSoft)
                          : p.surfaceMuted,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      _notifEnabled ? '已开启' : '去开启',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _notifEnabled
                            ? (isDark
                                ? const Color(0xFF5EEAD4)
                                : AppColors.accent)
                            : p.textSecondary,
                      ),
                    ),
                  ),
                  onTap: () =>
                      PickupCollectorService.openNotificationListenerSettings(),
                ),
                const Divider(height: 0.5, indent: 68),
                _ToolListRow(
                  icon: Icons.sms_outlined,
                  iconBg: isDark
                      ? const Color(0xFF3C2B16)
                      : const Color(0xFFFFF4E5),
                  iconFg: isDark ? const Color(0xFFFCD34D) : AppColors.warning,
                  title: '扫描近 7 天快递短信（可选）',
                  subtitle: _scanningSms
                      ? '正在离线扫描短信提取取件码…'
                      : '仅本机解析历史取件码，不上传任何短信内容',
                  onTap: _scanningSms ? null : _handleScanSms,
                  trailing: _scanningSms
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
                const SizedBox(height: 14),
                const Divider(height: 0.5),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      Icons.blur_on_rounded,
                      size: 19,
                      color: p.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '液态玻璃质感（iOS 风格）',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            liquidGlass
                                ? '已开启 · 柔光氛围背板、方向高光棱边与通透玻璃层'
                                : '已关闭 · 使用经典纯色卡片与高对比分组层次',
                            style: TextStyle(
                              fontSize: 12,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    LiquidGlassSwitch(
                      semanticLabel: '液态玻璃质感开关',
                      value: liquidGlass,
                      onChanged: (v) {
                        ref.read(liquidGlassProvider.notifier).setEnabled(v);
                      },
                    ),
                  ],
                ),
                if (liquidGlass) ...[
                  const SizedBox(height: 12),
                  IosSlidingSegmentedControl(
                    labels: _atmosphereLabels,
                    selectedIndex: selectedAtmosphereIdx,
                    height: 38,
                    onSelected: (idx) {
                      ref
                          .read(prismAtmosphereProvider.notifier)
                          .setAtmosphere(_atmosphereModes[idx]);
                    },
                  ),
                ],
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
