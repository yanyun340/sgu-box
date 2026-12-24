import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/class_automation_service.dart';

String _time(int value, [String format = 'HH:mm']) =>
    DateFormat(format).format(DateTime.fromMillisecondsSinceEpoch(value));

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TactileCard(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: child,
        ),
      );
}

class AssistantSummary extends ConsumerWidget {
  const AssistantSummary({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(classAutomationProvider);
    final status = state.status;
    final next = status['nextWake'] as int?;
    final start = status['start'] as int?;
    final inClass = status['inClass'] == true;
    final paused = status['paused'] == true;
    final limited = state.enabled && state.limited;
    final palette = context.palette;
    final label = switch (true) {
      _ when !state.enabled => '提醒与运行设置',
      _ when status.isEmpty => '正在检查课表…',
      _ when paused => '今日已暂停',
      _ when limited => '运行受限 · 查看原因',
      _ when status['muted'] == true => '课堂勿扰中',
      _ when inClass => '上课中',
      _ when next == null => '暂无课程',
      _
          when !DateUtils.isSameDay(
              DateTime.fromMillisecondsSinceEpoch(next), DateTime.now()) =>
        '休息中',
      _ => '已按课表安排',
    };
    final details = [
      if (state.enabled && start != null && !paused)
        '${_time(start, 'M月d日 HH:mm')}  ${status['title']}  ${status['location'] ?? ''}'
            .trim(),
      if (state.enabled && next != null) '下次计划唤醒  ${_time(next, 'M月d日 HH:mm')}',
      if (!state.enabled) '课前提醒时间、课间勿扰与运行记录',
      if (state.enabled && next == null && !limited && !inClass && !paused)
        '仅按真实课表运行，示例课不参与',
      if (limited && !paused) '点此检查权限和运行记录',
    ];
    final isDark = context.isDark;
    final accentFg = limited
        ? (isDark ? const Color(0xFFFCD34D) : AppColors.warning)
        : palette.primary;
    final accentBg = limited
        ? (isDark ? const Color(0xFF3C2B16) : const Color(0xFFFFF4E5))
        : palette.primarySoft;
    return TactileCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const ClassAssistantPage(),
      )),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accentBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              limited ? Icons.info_outline : Icons.schedule_rounded,
              color: accentFg,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    color: palette.textPrimary,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details.join('\n'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            CupertinoIcons.chevron_forward,
            size: 16,
            color: palette.textTertiary,
          ),
        ],
      ),
    );
  }
}

String _guide(String brand) {
  switch (brand.toLowerCase()) {
    case 'xiaomi':
    case 'redmi':
    case 'poco':
      return '小米 / Redmi：手机管家 → 应用管理 → 权限 → 后台自启动。';
    case 'huawei':
    case 'honor':
      return '华为 / 荣耀：设置 → 应用启动管理 → 手动管理，检查允许自启动和后台活动。';
    case 'oppo':
    case 'realme':
    case 'oneplus':
      return 'OPPO / 一加 / 真我：长按应用图标 → 应用信息 → 耗电管理，允许后台活动。再到设置 → 应用 → 自启动管理，检查自启动权限。';
    case 'vivo':
    case 'iqoo':
      return 'vivo / iQOO：i 管家 → 应用管理 → 权限管理 → 自启动。';
    default:
      return '在手机设置中搜索「自启动」或「后台活动」，检查韶院盒子的限制。';
  }
}

class _LeadTimePicker extends StatelessWidget {
  const _LeadTimePicker({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final int value;
  final List<int> options;
  final ValueChanged<int> onChanged;

  String _label(int minutes) => minutes == 0 ? '上课时' : '提前 $minutes 分钟';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '课前提醒',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '仅在开启课程通知后生效',
                      style: TextStyle(color: p.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              LiquidGlassPill(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Text(
                  _label(value),
                  style: TextStyle(
                    color: p.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in options)
                ChoiceChip(
                  label: Text(_label(option)),
                  selected: option == value,
                  onSelected: (_) {
                    if (option != value) onChanged(option);
                  },
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    color: option == value ? p.primary : p.textSecondary,
                    fontSize: 12.5,
                    fontWeight:
                        option == value ? FontWeight.w600 : FontWeight.w400,
                  ),
                  selectedColor: p.primarySoft,
                  backgroundColor: p.liquidGlassEnabled
                      ? (context.isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.62))
                      : p.surfaceMuted.withValues(alpha: 0.55),
                  side: BorderSide(
                    color: option == value
                        ? p.primary
                        : (p.liquidGlassEnabled
                            ? (context.isDark
                                ? Colors.white.withValues(alpha: 0.18)
                                : Colors.black.withValues(alpha: 0.08))
                            : p.border),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class ClassAssistantPage extends ConsumerStatefulWidget {
  const ClassAssistantPage({super.key});

  @override
  ConsumerState<ClassAssistantPage> createState() => _ClassAssistantPageState();
}

class _ClassAssistantPageState extends ConsumerState<ClassAssistantPage> {
  final _vendorSectionKey = GlobalKey();

  void _revealVendorGuide() {
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      final target = _vendorSectionKey.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.12,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(classAutomationProvider);
    final ctrl = ref.read(classAutomationProvider.notifier);
    final status = state.status;
    final logs = (status['logs'] as List? ?? const []).cast<Map>();
    final paused = status['paused'] == true;
    final start = status['start'] as int?;
    final today = start != null &&
        DateUtils.isSameDay(
            DateTime.fromMillisecondsSinceEpoch(start), DateTime.now());
    final p = context.palette;
    Widget permission(String key, String name, String tip, VoidCallback tap) {
      final granted = status[key] == true;
      return ListTile(
        title: Text(name),
        subtitle: Text(granted ? '已允许' : tip),
        trailing: Icon(
            granted ? Icons.check_circle_outline : Icons.chevron_right,
            color: granted ? p.primary : p.textSecondary),
        onTap: tap,
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('课堂智能助手'), actions: [
        IconButton(
            tooltip: '重新检查',
            onPressed: ctrl.syncWithTimetable,
            icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(
          // 外层 Scaffold 的 extendBody 已把悬浮栏和系统安全区计入底部 padding。
          // 再留出渐变遮罩的空间，确保展开后的末行也能完整滚出。
          padding: EdgeInsets.fromLTRB(
              16, 8, 16, MediaQuery.paddingOf(context).bottom + 24),
          children: [
            if (state.enabled && (paused || today)) ...[
              _Panel(
                  child: Column(children: [
                if (paused)
                  ListTile(
                    title: const Text('今天已暂停，明天自动恢复'),
                    trailing: TextButton(
                        onPressed: ctrl.resumeToday, child: const Text('恢复')),
                  )
                else ...[
                  ListTile(
                      title: Text(status['title'] as String? ?? ''),
                      subtitle: Text(
                          '${_time(start!)}–${_time(status['end'] as int)}  ${status['location']}')),
                  Wrap(spacing: 12, children: [
                    if (status['canSkip'] == true)
                      TextButton(
                          onPressed: ctrl.skip,
                          child: Text(
                              status['inClass'] == true ? '本节结束勿扰' : '本节不勿扰')),
                    TextButton(
                        onPressed: ctrl.pause, child: const Text('今日暂停')),
                  ]),
                ],
              ])),
              const SizedBox(height: 16),
            ],
            _Panel(
                child: Column(children: [
              _LeadTimePicker(
                value: state.lead,
                options: ClassAutomationController.leadOptions,
                onChanged: ctrl.setLead,
              ),
              SwitchListTile.adaptive(
                  title: const Text('短课间保持勿扰'),
                  subtitle: const Text('相邻课程间隔不超过 30 分钟时保持勿扰，默认下课就恢复。'),
                  value: state.keepBreak,
                  onChanged: ctrl.setKeepBreak),
            ])),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                '后台运行保障',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: p.textSecondary,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 8),
            _Panel(
                child: Column(children: [
              if (status['failed'] == true)
                ListTile(
                    title: const Text('上次调度未完全成功'),
                    trailing: TextButton(
                        onPressed: ctrl.syncWithTimetable,
                        child: const Text('重试'))),
              permission('exact', '闹钟和提醒', '未允许时可能延迟上课或下课操作',
                  () => ctrl.openSettings(exact: true)),
              const Divider(height: 0.5, indent: 16),
              SwitchListTile.adaptive(
                  title: const Text('系统闹钟模式'),
                  subtitle: const Text(
                      '允许后台活动后仍有延迟时再开启。需允许闹钟和提醒，系统会显示下次闹钟，可能增加耗电。助手不播放铃声。'),
                  value: state.alarmClock,
                  onChanged: ctrl.setAlarmClock),
              const Divider(height: 0.5, indent: 16),
              permission(
                  'dnd', '勿扰权限', '仅自动勿扰需要，允许后请返回开启开关', ctrl.openDndSettings),
              const Divider(height: 0.5, indent: 16),
              permission('notifications', '课程通知', '检查应用通知及课堂通知类别',
                  () => ctrl.openSettings()),
              const Divider(height: 0.5, indent: 16),
              ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                  initiallyExpanded: status['delayed'] == true,
                  onExpansionChanged: (expanded) {
                    if (expanded) _revealVendorGuide();
                  },
                  title: const Text('厂商自启动与省电设置'),
                  subtitle: Text(status['delayed'] == true
                      ? '检测到延迟，请允许后台活动和自启动'
                      : '如有延迟，请手动检查后台活动与自启动'),
                  children: [
                    Padding(
                        key: _vendorSectionKey,
                        padding: const EdgeInsets.all(16),
                        child: Text(
                            '${_guide(status['manufacturer'] as String? ?? '')}\n不同系统菜单可能有差异。默认无需关闭省电优化。强行停止后需重新打开应用。')),
                    TextButton(
                        onPressed: () => ctrl.openSettings(),
                        child: const Text('打开应用设置')),
                  ]),
            ])),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                '运行记录 · 最近 7 天',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: p.textSecondary,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 8),
            _Panel(
                child: Column(children: [
              if (logs.isEmpty) const ListTile(title: Text('暂无运行记录')),
              for (final row in logs.take(8))
                ListTile(
                    dense: true,
                    leading: Text(_time(row['at'] as int, 'MM/dd HH:mm')),
                    title: Text(row['message'] as String)),
              if (logs.length > 8)
                ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: const Text('更早记录'),
                    children: [
                      for (final row in logs.skip(8))
                        ListTile(
                            dense: true,
                            leading:
                                Text(_time(row['at'] as int, 'MM/dd HH:mm')),
                            title: Text(row['message'] as String)),
                    ]),
            ])),
          ]),
    );
  }
}
