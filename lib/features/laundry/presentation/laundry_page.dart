import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/ios_segmented_control.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../automation/data/class_automation_service.dart';
import '../data/laundry_tracker_service.dart';
import '../domain/laundry_machine.dart';
import 'laundry_controller.dart';

/// 洗衣机 / 烘干机实时状态看板（数据源：C+服务端公开设备列表）
class LaundryPage extends ConsumerStatefulWidget {
  const LaundryPage({super.key, this.highlightMachineSn, this.highlightKind});

  final int? highlightMachineSn;
  final LaundryMachineKind? highlightKind;

  bool _matchesHighlight(LaundryMachine machine) =>
      machine.machineSn == highlightMachineSn &&
      (highlightKind == null || machine.kind == highlightKind);

  @override
  ConsumerState<LaundryPage> createState() => _LaundryPageState();
}

class _LaundryPageState extends ConsumerState<LaundryPage> {
  Timer? _tickTimer;
  Timer? _deferredRefreshTimer;
  int? _appliedHighlightSn;

  @override
  void initState() {
    super.initState();
    _tickTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && ref.read(laundryTrackerProvider).isNotEmpty) {
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusHighlightedIfNeeded(ref.read(laundryProvider));
      // 错开 280ms 路由入场动效窗口后再刷新后台追踪状态，避免首帧并发重建抢占 UI 线程
      _deferredRefreshTimer?.cancel();
      _deferredRefreshTimer = Timer(const Duration(milliseconds: 280), () {
        if (!mounted) return;
        ref.read(laundryTrackerProvider.notifier).refresh();
      });
    });
  }

  @override
  void didUpdateWidget(covariant LaundryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlightMachineSn != oldWidget.highlightMachineSn ||
        widget.highlightKind != oldWidget.highlightKind) {
      _appliedHighlightSn = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusHighlightedIfNeeded(ref.read(laundryProvider));
      });
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _deferredRefreshTimer?.cancel();
    super.dispose();
  }

  void _focusHighlightedIfNeeded(LaundryState state) {
    final sn = widget.highlightMachineSn;
    if (sn == null || sn <= 0 || _appliedHighlightSn == sn) return;
    if (state.machines.isEmpty) return;

    LaundryMachine? target;
    for (final m in state.machines) {
      if (widget._matchesHighlight(m)) {
        target = m;
        break;
      }
    }
    if (target == null) return;
    _appliedHighlightSn = sn;
    ref.read(laundryProvider.notifier).focusMachineTemporarily(target);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final state = ref.watch(laundryProvider);
    final ctrl = ref.read(laundryProvider.notifier);
    final trackedItems = ref.watch(laundryTrackerProvider);
    final trackerCtrl = ref.read(laundryTrackerProvider.notifier);

    ref.listen<LaundryState>(laundryProvider, (_, next) {
      _focusHighlightedIfNeeded(next);
    });

    final trackedKeys = trackedItems
        .where((t) => t.machineSn > 0)
        .map((t) => (t.kind, t.machineSn))
        .toSet();
    final roomEntries = _groupByRoom(state.filteredMachines).entries.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('洗衣 / 烘干状态'),
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: state.isLoading ? null : () => ctrl.refresh(),
            icon: state.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.primary,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, size: 22),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: () => LaunchService.openWeChatScan(
                context,
                sceneHint: 'C+服务端',
              ),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
              label: const Text(
                '去扫码',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ctrl.refresh(),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 28),
          physics: const AlwaysScrollableScrollPhysics(),
          // 顶部控制区（1 项）+ 洗衣房卡片（或状态占位 1 项）+ 底部说明（1 项）
          itemCount: 1 + (roomEntries.isEmpty ? 1 : roomEntries.length) + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _HeaderControls(
                state: state,
                ctrl: ctrl,
                isDark: isDark,
                trackedItems: trackedItems,
                onOpenCustomTimer: () => _showCustomTimerSheet(context, state),
                onExtendTracker: (id) => trackerCtrl.extend(id),
                onStopTracker: (id) => trackerCtrl.stop(id),
              );
            }

            final contentCount = roomEntries.isEmpty ? 1 : roomEntries.length;
            if (index == 1 + contentCount) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  '数据实时来自 C+服务端公开接口；点击空闲设备可唤起微信扫一扫，点击运行中设备可开启实时胶囊倒计时（最多同时追踪 3 台）。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              );
            }

            if (roomEntries.isEmpty) {
              if (state.isLoading && state.machines.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 56),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (state.error != null && state.machines.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _ErrorCard(
                    message: state.error!,
                    onRetry: () => ctrl.refresh(),
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TactileCard(
                  padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
                  child: Column(
                    children: [
                      Icon(
                        Icons.local_laundry_service_outlined,
                        size: 32,
                        color: p.textTertiary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        state.idleOnly ? '当前筛选下暂无空闲设备' : '当前筛选条件下暂无设备',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        state.idleOnly
                            ? '可关闭「只看空闲」查看各机器剩余分钟'
                            : '可切换校区/苑区或直接点击右上角「去扫码」',
                        style: TextStyle(fontSize: 12.5, color: p.textTertiary),
                      ),
                    ],
                  ),
                ),
              );
            }

            final entry = roomEntries[index - 1];
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _RoomMachineCard(
                roomTitle: entry.key,
                machines: entry.value,
                isDark: isDark,
                trackedKeys: trackedKeys,
                matchesHighlight: widget._matchesHighlight,
                onTapRunningMachine: (m) => _showMachineTrackSheet(context, m),
              ),
            );
          },
        ),
      ),
    );
  }

  void _showTrackResultSnack(LaundryTrackStartResult result, String label) {
    if (!mounted) return;
    final msg = switch (result) {
      LaundryTrackStartResult.started => '已开启「$label」实时倒计时胶囊，洗好后将响铃提醒',
      LaundryTrackStartResult.limitReached =>
        '最多同时追踪 ${LaundryTrackerController.maxTrackers} 台设备，请先停止一台后再添加',
      LaundryTrackStartResult.permissionDenied => '请先授予通知权限后再开启实时追踪',
      LaundryTrackStartResult.unsupportedPlatform => '当前平台暂不支持系统通知追踪',
      LaundryTrackStartResult.failed => '开启追踪失败，请稍后重试',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 3),
      ));
  }

  Future<void> _showMachineTrackSheet(
    BuildContext context,
    LaundryMachine machine,
  ) async {
    final trackerCtrl = ref.read(laundryTrackerProvider.notifier);
    final existing = trackerCtrl.findByMachineSn(
      machine.machineSn,
      kind: machine.kind,
    );
    final autoState = ref.read(classAutomationProvider);
    final needLiveHint =
        autoState.liveUpdateSupported && !autoState.liveUpdateAllowed;

    await showAppModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        final mins = machine.remainderMins > 0 ? machine.remainderMins : 1;
        final eta = DateFormat('HH:mm')
            .format(DateTime.now().add(Duration(minutes: mins)));
        return AppBottomSheetScaffold(
          header: Row(
            children: [
              Expanded(
                child: Text(
                  '${machine.kind.label} #${machine.machineSn}',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  machine.displayStatusText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: p.primary,
                  ),
                ),
              ),
            ],
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${machine.roomGroupTitle} · 预计 $eta 完成',
                style: TextStyle(fontSize: 13, color: p.textSecondary),
              ),
              if (needLiveHint) ...[
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => ref
                      .read(classAutomationProvider.notifier)
                      .openLiveUpdateSettings(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline,
                            size: 16, color: p.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '未开启系统实时更新权限，将以降级常驻通知展示（点此授权）',
                            style: TextStyle(
                              fontSize: 12,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          footer: existing != null
              ? Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          Navigator.of(sheetCtx).pop();
                          await trackerCtrl.extend(existing.id);
                        },
                        icon: const Icon(Icons.more_time_rounded, size: 18),
                        label: const Text('+5 分钟'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          Navigator.of(sheetCtx).pop();
                          await trackerCtrl.stop(existing.id);
                        },
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: Text(
                          existing.isReadyAt(DateTime.now()) ? '已取衣' : '停止追踪',
                        ),
                      ),
                    ),
                  ],
                )
              : SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      Navigator.of(sheetCtx).pop();
                      final res = await trackerCtrl.startMachine(machine);
                      _showTrackResultSnack(
                        res,
                        '${machine.kind.label} #${machine.machineSn}',
                      );
                    },
                    icon: const Icon(Icons.notifications_active_outlined,
                        size: 18),
                    label: const Text('开启实时倒计时追踪'),
                  ),
                ),
        );
      },
    );
  }

  Future<void> _showCustomTimerSheet(
    BuildContext context,
    LaundryState laundryState,
  ) async {
    final defaultLocation = laundryState.selectedRoom != '全部'
        ? laundryState.selectedRoom
        : (laundryState.selectedBuilding != '全部'
            ? laundryState.selectedBuilding
            : '手动倒计时');

    final result = await showAppModalBottomSheet<
        ({LaundryMachineKind kind, int mins, String location})>(
      context: context,
      builder: (_) => _CustomTimerSheet(defaultLocation: defaultLocation),
    );
    if (result == null || !mounted) return;

    final startRes = await ref
        .read(laundryTrackerProvider.notifier)
        .startCustom(
          kind: result.kind,
          durationMins: result.mins,
          location: result.location,
        );
    _showTrackResultSnack(startRes, '${result.kind.label} ${result.mins}分钟');
  }

  Map<String, List<LaundryMachine>> _groupByRoom(List<LaundryMachine> list) {
    final map = <String, List<LaundryMachine>>{};
    for (final m in list) {
      map.putIfAbsent(m.roomGroupTitle, () => []).add(m);
    }
    return map;
  }
}

class _CustomTimerSheet extends StatefulWidget {
  const _CustomTimerSheet({required this.defaultLocation});

  final String defaultLocation;

  @override
  State<_CustomTimerSheet> createState() => _CustomTimerSheetState();
}

class _CustomTimerSheetState extends State<_CustomTimerSheet> {
  static const _presets = [15, 25, 35, 40, 50, 60];

  var _selectedKind = LaundryMachineKind.washer;
  var _durationMins = 40;
  late final TextEditingController _locationCtrl;

  @override
  void initState() {
    super.initState();
    _locationCtrl = TextEditingController(text: widget.defaultLocation);
  }

  @override
  void dispose() {
    _locationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;

    ChoiceChip buildStyledChip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      bool compact = false,
    }) {
      return ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        visualDensity: compact ? VisualDensity.compact : null,
        labelStyle: TextStyle(
          fontSize: compact ? 12.5 : 13,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? p.primary : p.textSecondary,
        ),
        selectedColor: p.primarySoft,
        backgroundColor: p.liquidGlassEnabled
            ? (isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.62))
            : p.surfaceMuted.withValues(alpha: 0.55),
        side: BorderSide(
          color: selected
              ? p.primary
              : (p.liquidGlassEnabled
                  ? (isDark
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.black.withValues(alpha: 0.08))
                  : p.border),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
        ),
        onSelected: (_) => onTap(),
      );
    }

    return AppBottomSheetScaffold(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '手动开启洗衣倒计时',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '刚扫码后接口状态若未及时更新，可先手动挂起实时胶囊（最多 3 台）',
            style: TextStyle(fontSize: 12.5, color: p.textSecondary),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: LaundryMachineKind.values.map((kind) {
              return buildStyledChip(
                label: kind.label,
                selected: kind == _selectedKind,
                onTap: () {
                  setState(() {
                    _selectedKind = kind;
                    _durationMins =
                        LaundryTrackerController.defaultTotalMinutes(kind);
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '倒计时时长',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.textSecondary,
                ),
              ),
              const Spacer(),
              IconButton.filledTonal(
                visualDensity: VisualDensity.compact,
                onPressed: _durationMins <= 5
                    ? null
                    : () => setState(() {
                          _durationMins = (_durationMins - 5).clamp(1, 240);
                        }),
                icon: const Icon(Icons.remove, size: 16),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  '$_durationMins 分钟',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton.filledTonal(
                visualDensity: VisualDensity.compact,
                onPressed: _durationMins >= 240
                    ? null
                    : () => setState(() {
                          _durationMins = (_durationMins + 5).clamp(1, 240);
                        }),
                icon: const Icon(Icons.add, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _presets.map((m) {
              return buildStyledChip(
                label: '$m 分钟',
                selected: _durationMins == m,
                compact: true,
                onTap: () => setState(() => _durationMins = m),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _locationCtrl,
            maxLength: 24,
            decoration: const InputDecoration(
              labelText: '位置备注（可选）',
              hintText: '例如：香樟苑41栋1楼',
              counterText: '',
              isDense: true,
            ),
          ),
        ],
      ),
      footer: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: () {
            final loc = _locationCtrl.text.trim();
            Navigator.of(context).pop((
              kind: _selectedKind,
              mins: _durationMins,
              location: loc.isEmpty ? '手动倒计时' : loc,
            ));
          },
          icon: const Icon(Icons.timer_outlined, size: 18),
          label: Text('开始 ${_selectedKind.label} $_durationMins 分钟倒计时'),
        ),
      ),
    );
  }
}

class _HeaderControls extends StatelessWidget {
  const _HeaderControls({
    required this.state,
    required this.ctrl,
    required this.isDark,
    required this.trackedItems,
    required this.onOpenCustomTimer,
    required this.onExtendTracker,
    required this.onStopTracker,
  });

  final LaundryState state;
  final LaundryController ctrl;
  final bool isDark;
  final List<TrackedLaundryItem> trackedItems;
  final VoidCallback onOpenCustomTimer;
  final ValueChanged<String> onExtendTracker;
  final ValueChanged<String> onStopTracker;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final buildings = state.buildings;
    final rooms = state.roomsInBuilding;
    final counts = state.counts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 顶部实时总览卡片（含本校区 / 黄田坝切换 + 仅空闲开关）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _OverviewBanner(
            state: state,
            counts: counts,
            isDark: isDark,
            onSelectCampus: ctrl.selectCampus,
            onToggleIdleOnly: ctrl.toggleIdleOnly,
          ),
        ),
        if (state.partialWarning != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF3C2B16)
                    : const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: isDark
                        ? const Color(0xFFFCD34D)
                        : const Color(0xFF92400E),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.partialWarning!,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? const Color(0xFFFCD34D)
                            : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _ActiveTrackersBanner(
            items: trackedItems,
            isDark: isDark,
            onAddCustom: onOpenCustomTimer,
            onExtend: onExtendTracker,
            onStop: onStopTracker,
          ),
        ),
        const SizedBox(height: 12),

        // 苑区筛选条（全宽边缘出血滚动，点击即记住常用苑区，同步回首页摘要）
        if (buildings.length > 1) ...[
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: buildings.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final building = buildings[index];
                final selected = state.selectedBuilding == building;
                final isPinnedDorm = selected && building != '全部';
                return ChoiceChip(
                  avatar: isPinnedDorm
                      ? Icon(
                          Icons.push_pin_rounded,
                          size: 14,
                          color: p.primary,
                        )
                      : null,
                  label: Text(building),
                  selected: selected,
                  onSelected: (_) => ctrl.selectBuilding(building),
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? p.primary : p.textSecondary,
                  ),
                  selectedColor: p.primarySoft,
                  backgroundColor: p.surface,
                  side: BorderSide(
                    color: selected
                        ? p.primary.withValues(alpha: 0.4)
                        : p.border,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(99),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
        ],

        // 二级楼栋 / 楼层洗衣房精确筛选（全宽边缘出血滚动）
        if (rooms.length > 2) ...[
          SizedBox(
            height: 32,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: rooms.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final room = rooms[index];
                final selected = state.selectedRoom == room;
                final isPinnedRoom = selected && room != '全部';
                return ChoiceChip(
                  avatar: isPinnedRoom
                      ? Icon(
                          Icons.push_pin_rounded,
                          size: 13,
                          color: p.primary,
                        )
                      : null,
                  label: Text(state.shortRoomLabel(room)),
                  selected: selected,
                  onSelected: (_) => ctrl.selectRoom(room),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? p.primary : p.textSecondary,
                  ),
                  selectedColor: p.primarySoft,
                  backgroundColor: p.surface,
                  side: BorderSide(
                    color: selected
                        ? p.primary.withValues(alpha: 0.4)
                        : p.border,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
        ],

        // 机型切换（全部 / 洗衣机 / 烘干机 / 洗鞋机）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _KindSegmentButton(
                label: '全部',
                selected: state.selectedKind == null,
                onTap: () => ctrl.selectKind(null),
              ),
              const SizedBox(width: 6),
              _KindSegmentButton(
                label: '洗衣机 ${counts.idleWashers}',
                selected: state.selectedKind == LaundryMachineKind.washer,
                onTap: () => ctrl.selectKind(LaundryMachineKind.washer),
              ),
              const SizedBox(width: 6),
              _KindSegmentButton(
                label: '烘干机 ${counts.idleDryers}',
                selected: state.selectedKind == LaundryMachineKind.dryer,
                onTap: () => ctrl.selectKind(LaundryMachineKind.dryer),
              ),
              const SizedBox(width: 6),
              _KindSegmentButton(
                label: '洗鞋机 ${counts.idleShoeWashers}',
                selected: state.selectedKind == LaundryMachineKind.shoeWasher,
                onTap: () => ctrl.selectKind(LaundryMachineKind.shoeWasher),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}

class _OverviewBanner extends StatelessWidget {
  const _OverviewBanner({
    required this.state,
    required this.counts,
    required this.isDark,
    required this.onSelectCampus,
    required this.onToggleIdleOnly,
  });

  final LaundryState state;
  final LaundryCounts counts;
  final bool isDark;
  final ValueChanged<LaundryCampus> onSelectCampus;
  final VoidCallback onToggleIdleOnly;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final updatedStr = state.lastUpdated == null
        ? '同步中'
        : '${DateFormat('HH:mm').format(state.lastUpdated!)} 更新';

    final washerColor = isDark ? const Color(0xFF34D399) : const Color(0xFF0F766E);
    final washerBg = isDark ? const Color(0xFF102E2A) : const Color(0xFFE8F7F4);
    final dryerColor = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    final dryerBg = isDark ? const Color(0xFF332410) : const Color(0xFFFFF4E5);
    final shoeColor = isDark ? const Color(0xFFA78BFA) : const Color(0xFF6D28D9);
    final shoeBg = isDark ? const Color(0xFF251A42) : const Color(0xFFF3EEFF);

    return TactileCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 校区切换采用统一 iOS 滑动分段控件，适配 360dp 窄屏不溢出
              Expanded(
                child: IosSlidingSegmentedControl(
                  labels: LaundryCampus.values.map((c) => c.label).toList(),
                  selectedIndex: LaundryCampus.values.indexOf(state.campus),
                  height: 36,
                  onSelected: (index) =>
                      onSelectCampus(LaundryCampus.values[index]),
                ),
              ),
              const SizedBox(width: 10),
              // 仅空闲快速切换胶囊
              GestureDetector(
                onTap: onToggleIdleOnly,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: state.idleOnly ? washerBg : p.surfaceMuted,
                    borderRadius: BorderRadius.circular(99),
                    border: state.idleOnly
                        ? Border.all(color: washerColor.withValues(alpha: 0.45))
                        : null,
                  ),
                  child: Text(
                    state.idleOnly ? '仅空闲 ✓' : '仅空闲',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: state.idleOnly ? washerColor : p.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  state.selectedRoom != '全部'
                      ? state.selectedRoom
                      : (state.selectedBuilding != '全部'
                          ? '${state.selectedBuilding} 实时空闲'
                          : '${state.campus.label}实时空闲'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: p.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                updatedStr,
                style: TextStyle(
                  fontSize: 11.5,
                  color: p.textTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.local_laundry_service_outlined,
                  title: '洗衣机',
                  idle: counts.idleWashers,
                  total: counts.totalWashers,
                  fg: washerColor,
                  bg: washerBg,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.air_rounded,
                  title: '烘干机',
                  idle: counts.idleDryers,
                  total: counts.totalDryers,
                  fg: dryerColor,
                  bg: dryerBg,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.cleaning_services_outlined,
                  title: '洗鞋机',
                  idle: counts.idleShoeWashers,
                  total: counts.totalShoeWashers,
                  fg: shoeColor,
                  bg: shoeBg,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.title,
    required this.idle,
    required this.total,
    required this.fg,
    required this.bg,
  });

  final IconData icon;
  final String title;
  final int idle;
  final int total;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$idle',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: fg,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Flexible(
                child: Text(
                  '/$total',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: p.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _KindSegmentButton extends StatelessWidget {
  const _KindSegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: Material(
        color: selected ? p.primary : p.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? p.primary : p.border,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : p.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActiveTrackersBanner extends StatelessWidget {
  const _ActiveTrackersBanner({
    required this.items,
    required this.isDark,
    required this.onAddCustom,
    required this.onExtend,
    required this.onStop,
  });

  final List<TrackedLaundryItem> items;
  final bool isDark;
  final VoidCallback onAddCustom;
  final ValueChanged<String> onExtend;
  final ValueChanged<String> onStop;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = DateTime.now();

    if (items.isEmpty) {
      return TactileCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.notifications_active_outlined,
                size: 18, color: p.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '点运行中机器可上岛追踪，或手动定时',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: p.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onAddCustom,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              child: const Text(
                '手动定时',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    return TactileCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined, size: 16, color: p.primary),
              const SizedBox(width: 6),
              Text(
                '实时追踪中 (${items.length}/${LaundryTrackerController.maxTrackers})',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const Spacer(),
              if (items.length < LaundryTrackerController.maxTrackers)
                TextButton.icon(
                  onPressed: onAddCustom,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('手动定时', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(height: 14, thickness: 0.5),
            _TrackedItemRow(
              item: items[i],
              now: now,
              isDark: isDark,
              onExtend: () => onExtend(items[i].id),
              onStop: () => onStop(items[i].id),
            ),
          ],
        ],
      ),
    );
  }
}

class _TrackedItemRow extends StatelessWidget {
  const _TrackedItemRow({
    required this.item,
    required this.now,
    required this.isDark,
    required this.onExtend,
    required this.onStop,
  });

  final TrackedLaundryItem item;
  final DateTime now;
  final bool isDark;
  final VoidCallback onExtend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ready = item.isReadyAt(now);
    final remMins = item.remainingMinutes(now);
    final accent = ready
        ? (isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A))
        : (switch (item.kind) {
            LaundryMachineKind.dryer =>
              isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
            LaundryMachineKind.shoeWasher =>
              isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
            LaundryMachineKind.washer =>
              isDark ? const Color(0xFF34D399) : const Color(0xFF0F766E),
          });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        ready ? '已洗好 · 待取衣' : '剩 $remMins 分钟',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  if (item.location.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.location,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: onExtend,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
              ),
              child: const Text('+5分', style: TextStyle(fontSize: 12)),
            ),
            TextButton(
              onPressed: onStop,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
              ),
              child: Text(
                ready ? '已取衣' : '停止',
                style: TextStyle(
                  fontSize: 12,
                  color: ready ? accent : p.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: item.progressAt(now),
            minHeight: 4,
            backgroundColor: accent.withValues(alpha: 0.16),
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
      ],
    );
  }
}

class _RoomMachineCard extends StatelessWidget {
  const _RoomMachineCard({
    required this.roomTitle,
    required this.machines,
    required this.isDark,
    required this.trackedKeys,
    required this.matchesHighlight,
    required this.onTapRunningMachine,
  });

  final String roomTitle;
  final List<LaundryMachine> machines;
  final bool isDark;
  final Set<(LaundryMachineKind, int)> trackedKeys;
  final bool Function(LaundryMachine) matchesHighlight;
  final ValueChanged<LaundryMachine> onTapRunningMachine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final idleCount = machines.where((m) => m.isIdle).length;

    return TactileCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.location_on_outlined, size: 16, color: p.primary),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  roomTitle,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: idleCount > 0
                      ? (isDark
                          ? const Color(0xFF102E2A)
                          : const Color(0xFFE8F7F4))
                      : p.surfaceMuted,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  idleCount > 0 ? '$idleCount/${machines.length} 空闲' : '暂无空闲',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: idleCount > 0
                        ? (isDark
                            ? const Color(0xFF34D399)
                            : const Color(0xFF0F766E))
                        : p.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 10.0;
              final tileWidth = (constraints.maxWidth - spacing) / 2;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: machines
                    .map(
                      (m) => SizedBox(
                        width: tileWidth,
                        child: _MachineTile(
                          machine: m,
                          isDark: isDark,
                          isTracked: trackedKeys.contains((m.kind, m.machineSn)),
                          isHighlighted: matchesHighlight(m),
                          onTapRunning: () => onTapRunningMachine(m),
                        ),
                      ),
                    )
                    .toList(growable: false),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MachineTile extends StatelessWidget {
  const _MachineTile({
    required this.machine,
    required this.isDark,
    required this.isTracked,
    required this.isHighlighted,
    required this.onTapRunning,
  });

  final LaundryMachine machine;
  final bool isDark;
  final bool isTracked;
  final bool isHighlighted;
  final VoidCallback onTapRunning;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final Color accentColor;
    final Color bgColor;
    if (machine.isIdle) {
      accentColor = isDark ? const Color(0xFF34D399) : const Color(0xFF0F766E);
      bgColor = isDark ? const Color(0xFF102B27) : const Color(0xFFEDF9F6);
    } else if (machine.isRunning) {
      accentColor = isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
      bgColor = isDark ? const Color(0xFF2D2212) : const Color(0xFFFFF6EB);
    } else {
      accentColor = p.textTertiary;
      bgColor = p.surfaceMuted;
    }

    final icon = switch (machine.kind) {
      LaundryMachineKind.dryer => Icons.air_rounded,
      LaundryMachineKind.shoeWasher => Icons.cleaning_services_outlined,
      LaundryMachineKind.washer => Icons.local_laundry_service_outlined,
    };

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (machine.isIdle) {
            LaunchService.openWeChatScan(context, sceneHint: 'C+服务端');
          } else if (machine.isRunning) {
            onTapRunning();
          } else {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    '${machine.kind.label} #${machine.machineSn} ${machine.displayStatusText}',
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
          }
        },
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              width: isHighlighted ? 1.8 : 1.0,
              color: isHighlighted
                  ? p.primary
                  : accentColor.withValues(alpha: isDark ? 0.28 : 0.22),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 17, color: accentColor),
                  const SizedBox(width: 5),
                  Text(
                    machine.kind.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  if (isTracked)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: p.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '追踪中',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: p.primary,
                        ),
                      ),
                    )
                  else
                    Text(
                      '#${machine.machineSn}',
                      style: TextStyle(
                        fontSize: 11,
                        color: p.textTertiary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accentColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      machine.displayStatusText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: accentColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              if (machine.isRunning)
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: machine.estimatedProgress,
                    minHeight: 4,
                    backgroundColor: accentColor.withValues(alpha: 0.16),
                    valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                  ),
                )
              else
                Text(
                  machine.isIdle ? '点此去微信扫码' : '设备暂不可用',
                  style: TextStyle(
                    fontSize: 11,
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

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactileCard(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 32, color: p.textTertiary),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: p.textSecondary),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('重试'),
              ),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: () => LaunchService.openWeChatScan(
                  context,
                  sceneHint: 'C+服务端',
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                label: const Text('直接去扫码'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
