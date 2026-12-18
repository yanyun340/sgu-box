import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../domain/laundry_machine.dart';
import 'laundry_controller.dart';

/// 洗衣机 / 烘干机实时状态看板（数据源：C+服务端公开设备列表）
class LaundryPage extends ConsumerWidget {
  const LaundryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final state = ref.watch(laundryProvider);
    final ctrl = ref.read(laundryProvider.notifier);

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
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          physics: const AlwaysScrollableScrollPhysics(),
          // 顶部控制区（1 项）+ 洗衣房卡片（或状态占位 1 项）+ 底部说明（1 项）
          itemCount: 1 + (roomEntries.isEmpty ? 1 : roomEntries.length) + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _HeaderControls(
                state: state,
                ctrl: ctrl,
                isDark: isDark,
              );
            }

            final contentCount = roomEntries.isEmpty ? 1 : roomEntries.length;
            if (index == 1 + contentCount) {
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '数据实时来自 C+服务端公开接口；选中常用苑区后会自动同步到首页摘要，点击空闲设备可直接唤起微信扫一扫。',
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
                return _ErrorCard(
                  message: state.error!,
                  onRetry: () => ctrl.refresh(),
                );
              }
              return TactileCard(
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
              );
            }

            final entry = roomEntries[index - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _RoomMachineCard(
                roomTitle: entry.key,
                machines: entry.value,
                isDark: isDark,
              ),
            );
          },
        ),
      ),
    );
  }

  Map<String, List<LaundryMachine>> _groupByRoom(List<LaundryMachine> list) {
    final map = <String, List<LaundryMachine>>{};
    for (final m in list) {
      map.putIfAbsent(m.roomGroupTitle, () => []).add(m);
    }
    return map;
  }
}

class _HeaderControls extends StatelessWidget {
  const _HeaderControls({
    required this.state,
    required this.ctrl,
    required this.isDark,
  });

  final LaundryState state;
  final LaundryController ctrl;
  final bool isDark;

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
        _OverviewBanner(
          state: state,
          counts: counts,
          isDark: isDark,
          onSelectCampus: ctrl.selectCampus,
          onToggleIdleOnly: ctrl.toggleIdleOnly,
        ),
        const SizedBox(height: 12),

        // 苑区筛选条（点击即记住常用苑区，同步回首页摘要）
        if (buildings.length > 1) ...[
          SizedBox(
            height: 36,
            child: ListView.separated(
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

        // 二级楼栋 / 楼层洗衣房精确筛选（选中具体苑区且含多个洗衣房时显示）
        if (rooms.length > 2) ...[
          SizedBox(
            height: 32,
            child: ListView.separated(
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
        Row(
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
              // 校区切换胶囊
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: p.surfaceMuted,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: LaundryCampus.values.map((c) {
                    final active = state.campus == c;
                    return GestureDetector(
                      onTap: () => onSelectCampus(c),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOut,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: active ? p.surface : Colors.transparent,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          c.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? p.textPrimary : p.textSecondary,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(width: 8),
              // 仅空闲快速切换胶囊
              GestureDetector(
                onTap: onToggleIdleOnly,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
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
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: state.idleOnly ? washerColor : p.textSecondary,
                    ),
                  ),
                ),
              ),
              const Spacer(),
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
          const SizedBox(height: 12),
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

class _RoomMachineCard extends StatelessWidget {
  const _RoomMachineCard({
    required this.roomTitle,
    required this.machines,
    required this.isDark,
  });

  final String roomTitle;
  final List<LaundryMachine> machines;
  final bool isDark;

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
                        child: _MachineTile(machine: m, isDark: isDark),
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
  const _MachineTile({required this.machine, required this.isDark});

  final LaundryMachine machine;
  final bool isDark;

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
              color: accentColor.withValues(alpha: isDark ? 0.28 : 0.22),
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
