import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/motion/app_page_transitions.dart';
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
import '../../exam/data/exam_repository.dart';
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
  final ScrollController _scrollController = ScrollController();
  bool _isScrolled = false;
  bool _checkingUpdate = false;
  bool _notifEnabled = false;
  bool _scanningSms = false;
  bool _pinningWidget = false;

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
    _scrollController.addListener(_onScroll);
    _refreshCollectorStatus();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onScroll() {
    final scrolled = _scrollController.hasClients && _scrollController.offset > 6;
    if (scrolled != _isScrolled) {
      setState(() => _isScrolled = scrolled);
    }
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

  Future<void> _handlePinTodayTimetableWidget() async {
    if (_pinningWidget) return;
    setState(() => _pinningWidget = true);
    String status = 'unsupported';
    try {
      status = await ref
          .read(classAutomationProvider.notifier)
          .pinTodayTimetableWidget();
    } finally {
      if (mounted) setState(() => _pinningWidget = false);
    }
    if (!mounted) return;
    if (status == 'requested') {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('已向系统桌面发起添加请求；若未弹出确认窗可查看手动添加路径'),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: '手动路径',
              onPressed: () {
                if (mounted) _showManualWidgetGuideDialog();
              },
            ),
          ),
        );
    } else {
      await _showManualWidgetGuideDialog();
    }
  }

  Future<void> _showManualWidgetGuideDialog() async {
    final p = context.palette;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('手动添加桌面小组件'),
        content: Text(
          '1. 返回手机桌面，双指捏合或长按空白处，点击「小部件」；\n'
          '2. 小米澎湃OS / MIUI：在「支持小部件应用」页滑到最底部，点击「安卓小部件」；\n'
          '3. 找到「韶院盒子」→ 选择「韶院今日课表（4×2）」添加到桌面即可。\n\n'
          '若一键添加未弹窗，也可在系统应用权限中开启「桌面快捷方式」后再试。',
          style: TextStyle(fontSize: 13.5, height: 1.55, color: p.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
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
    final examState = ref.watch(examProvider);
    final upcomingExams = examState.upcomingExams();
    final themeMode = ref.watch(themeModeProvider);
    final liquidGlass = ref.watch(liquidGlassProvider);
    final atmosphere = ref.watch(prismAtmosphereProvider);
    final selectedThemeIdx = _themeModes.indexOf(themeMode).clamp(0, 2);
    final selectedAtmosphereIdx =
        _atmosphereModes.indexOf(atmosphere).clamp(0, 2);
    final startStr = DateFormat('yyyy-MM-dd').format(timetable.semesterStart);

    final examSubtitle = upcomingExams.isEmpty
        ? '记录期末、四六级与教资考场，支持课表选课与批量导入'
        : '下一场：${upcomingExams.first.courseName} · ${upcomingExams.first.countdownBadge()}（共 ${upcomingExams.length} 场）';

    return Scaffold(
      appBar: AppBar(
        title: const Text('校园工具箱'),
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.6),
          child: AnimatedOpacity(
            opacity: _isScrolled ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 160),
            curve: const Cubic(0.23, 1.0, 0.32, 1.0),
            child: Container(height: 0.6, color: p.border),
          ),
        ),
      ),
      body: Stack(
        children: [
          ListView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              16,
              10,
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
                      iconFg:
                          isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
                      title: '上课自动勿扰 / 下课恢复',
                      subtitle: automation.autoMuteEnabled
                          ? '已开启 · 按学期课表自动切换勿扰状态'
                          : '上课时自动静音勿扰，下课后及时恢复',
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
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.widgets_outlined,
                      iconBg: isDark
                          ? const Color(0xFF123434)
                          : AppColors.accentSoft,
                      iconFg:
                          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      title: '今日课表桌面小组件',
                      subtitle: '4×2 桌面实时看今日剩余课程，一键固定到主屏幕',
                      onTap: _pinningWidget
                          ? null
                          : _handlePinTodayTimetableWidget,
                      trailing: _pinningWidget
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: p.primary,
                              ),
                            )
                          : Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: p.primarySoft,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '添加到桌面',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.primary,
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              const AssistantSummary(),
              const SizedBox(height: 20),
              const _SectionHeader(title: '学业日程与校园速查'),
              const SizedBox(height: 8),
              TactileCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    _ToolListRow(
                      icon: Icons.event_note_rounded,
                      iconBg: isDark
                          ? const Color(0xFF3E222A)
                          : const Color(0xFFFDECF2),
                      iconFg: isDark
                          ? const Color(0xFFF9A8D4)
                          : const Color(0xFFE11D48),
                      title: '期末考试倒计时',
                      subtitle: examSubtitle,
                      onTap: () => context.push('/exams'),
                    ),
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.map_outlined,
                      iconBg: p.primarySoft,
                      iconFg: p.primary,
                      title: '韶院校园地图',
                      subtitle: '四校区矢量与卫星切换、教学楼地标与步行导航',
                      onTap: () => context.push('/campus-map'),
                    ),
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.shower_outlined,
                      iconBg: isDark
                          ? const Color(0xFF123434)
                          : AppColors.accentSoft,
                      iconFg:
                          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      title: '宿舍热水（塔内生活 / 趣智校园）',
                      subtitle: '绑定宿舍水表一键开停，随时查看余额与供水时段',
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
                      iconFg:
                          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      title: '韶院离线速查卡片',
                      subtitle: 'Dixiu 报修、教务后勤电话、作息表与楼宇分布',
                      onTap: () => context.push('/campus-guide'),
                    ),
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.backup_outlined,
                      iconBg: p.primarySoft,
                      iconFg: p.primary,
                      title: '本地配置导出 / 换机恢复',
                      subtitle: '导出课表、考试与待办配置，换机一键恢复（不含账号凭证）',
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
                          ? (isDark
                              ? const Color(0xFF123434)
                              : AppColors.accentSoft)
                          : p.primarySoft,
                      iconFg: _notifEnabled
                          ? (isDark
                              ? const Color(0xFF5EEAD4)
                              : AppColors.accent)
                          : p.primary,
                      title: '通知栏自动捕获取件码',
                      subtitle: _notifEnabled
                          ? '已开启 · 本地自动收集四平台与驿站取件通知'
                          : '点击开启「通知使用权」，自动记录新到的取件码',
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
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
                      onTap: () => PickupCollectorService
                          .openNotificationListenerSettings(),
                    ),
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.sms_outlined,
                      iconBg: isDark
                          ? const Color(0xFF3C2B16)
                          : const Color(0xFFFFF4E5),
                      iconFg:
                          isDark ? const Color(0xFFFCD34D) : AppColors.warning,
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
                            ref
                                .read(liquidGlassProvider.notifier)
                                .setEnabled(v);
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
                          ? '正在检查最新版本…'
                          : '检测最新版本并应用内更新',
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
                      subtitle: '查看各版本新增功能与体验改进记录',
                      onTap: () => WhatsNewDialog.showHistorySheet(context),
                    ),
                    const Divider(height: 0.5, indent: 68),
                    _ToolListRow(
                      icon: Icons.verified_user_outlined,
                      iconBg: isDark
                          ? const Color(0xFF123434)
                          : AppColors.accentSoft,
                      iconFg:
                          isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      title: '数据仅保存在本机',
                      subtitle: '教务与学习通登录态均存本地，不上传第三方服务器',
                    ),
                  ],
                ),
              ),
            ],
          ),
          // 顶部滚入柔和渐隐边缘，消除卡片上滑时在 AppBar 下沿被直线硬截断的生硬感
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _isScrolled ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 160),
                curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                child: Container(
                  height: 14,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        p.canvas.withValues(alpha: 0.86),
                        p.canvas.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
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
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: interactive ? (_) => setState(() => _pressed = true) : null,
      onTapUp: interactive ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: interactive ? () => setState(() => _pressed = false) : null,
      onTap: interactive
          ? () {
              AppRouteOriginRegistry.recordFromContext(context);
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: (_pressed && interactive && !reduceMotion) ? 0.982 : 1.0,
        duration: Duration(milliseconds: _pressed ? 85 : 170),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 80 : 160),
          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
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
      ),
    );
  }
}
