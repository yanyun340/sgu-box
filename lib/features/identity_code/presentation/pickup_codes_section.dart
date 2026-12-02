import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/pickup_code_extractor.dart';

/// 快递取件码智能提取与待取列表区块（亮/暗双模式自适应）
class PickupCodesSection extends ConsumerWidget {
  const PickupCodesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final records = ref.watch(pickupRecordsProvider);
    final pendingCount = records.where((r) => !r.isPickedUp).length;
    final pickedCount = records.length - pendingCount;

    // 待取件优先置顶，已取件排在下方
    final sorted = [...records]..sort((a, b) {
        if (a.isPickedUp != b.isPickedUp) {
          return a.isPickedUp ? 1 : -1;
        }
        return b.createdAt.compareTo(a.createdAt);
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 区块标题行
        Row(
          children: [
            Text(
              '快递取件码',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: pendingCount > 0 ? p.primarySoft : p.surfaceMuted,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                pendingCount > 0 ? '$pendingCount 件待取' : '全部已取',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: pendingCount > 0 ? p.primary : p.textTertiary,
                ),
              ),
            ),
            const Spacer(),
            if (pickedCount > 0)
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  HapticFeedback.lightImpact();
                  ref.read(pickupRecordsProvider.notifier).clearPickedUp();
                },
                child: Text(
                  '清除已取',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),

        // 一键从剪贴板识别按钮 + 手动粘贴入口
        Row(
          children: [
            Expanded(
              child: TactileCard(
                onTap: () => _extractFromClipboard(context, ref),
                color: p.primarySoft,
                borderColor: p.primary.withAlpha(isDark ? 90 : 50),
                borderRadius: 14,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.content_paste_search_rounded,
                      size: 18,
                      color: p.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '从剪贴板智能识别取件码',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            TactileCard(
              onTap: () => _showManualPasteDialog(context, ref),
              borderRadius: 14,
              padding: const EdgeInsets.all(12),
              child: Icon(
                Icons.edit_note_rounded,
                size: 20,
                color: p.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 取件码列表或空状态
        if (sorted.isEmpty)
          TactileCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: p.surfaceMuted,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.local_shipping_outlined,
                    size: 20,
                    color: p.textTertiary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '复制快递短信后一键提取',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '支持菜鸟驿站、多多买菜、拼多多、兔喜、丰巢、顺丰等',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          Column(
            children: [
              for (var i = 0; i < sorted.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _PickupRecordTile(
                  record: sorted[i],
                  onToggle: () {
                    HapticFeedback.selectionClick();
                    ref
                        .read(pickupRecordsProvider.notifier)
                        .togglePickedUp(sorted[i].id);
                  },
                  onDelete: () {
                    HapticFeedback.lightImpact();
                    ref
                        .read(pickupRecordsProvider.notifier)
                        .removeRecord(sorted[i].id);
                  },
                  onCopy: () async {
                    await Clipboard.setData(
                      ClipboardData(text: sorted[i].code),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('已复制取件码 ${sorted[i].code}'),
                        duration: const Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
      ],
    );
  }

  Future<void> _extractFromClipboard(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (!context.mounted) return;

    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('剪贴板为空，请先复制快递取件短信')),
      );
      return;
    }

    final added =
        await ref.read(pickupRecordsProvider.notifier).importFromText(raw);
    if (!context.mounted) return;

    if (added > 0) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已智能识别并添加 $added 条取件码')),
      );
    } else {
      final parsed = PickupCodeExtractor.extract(raw);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            parsed.isEmpty
                ? '剪贴板中未检测到快递取件码，可点击右侧按钮手动粘贴'
                : '取件码已存在待取列表中，无需重复添加',
          ),
        ),
      );
    }
  }

  Future<void> _showManualPasteDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ctrl = TextEditingController();
    final p = context.palette;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          '粘贴取件短信',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          autofocus: true,
          style: TextStyle(fontSize: 13.5, color: p.textPrimary),
          decoration: const InputDecoration(
            hintText: '粘贴一条或多条快递短信，自动识别驿站与取件码',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final text = ctrl.text.trim();
              Navigator.of(ctx).pop();
              if (text.isEmpty) return;
              final added = await ref
                  .read(pickupRecordsProvider.notifier)
                  .importFromText(text);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    added > 0
                        ? '已识别并添加 $added 条取件码'
                        : '未检测到新的快递取件码',
                  ),
                ),
              );
            },
            child: const Text('智能识别'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }
}

class _PickupRecordTile extends StatelessWidget {
  const _PickupRecordTile({
    required this.record,
    required this.onToggle,
    required this.onDelete,
    required this.onCopy,
  });

  final PickupRecord record;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final (chipBg, chipFg) = _stationColors(record.station, isDark, p);

    return Dismissible(
      key: ValueKey(record.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 18),
        decoration: BoxDecoration(
          color: AppColors.danger.withAlpha(isDark ? 180 : 220),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Icon(
          Icons.delete_outline_rounded,
          color: Colors.white,
          size: 22,
        ),
      ),
      child: TactileCard(
        onTap: onCopy,
        borderRadius: 16,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            // 一键勾选已取件
            GestureDetector(
              onTap: onToggle,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  record.isPickedUp
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 23,
                  color: record.isPickedUp
                      ? (isDark ? const Color(0xFF5EEAD4) : AppColors.accent)
                      : p.textTertiary,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          record.code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            decoration: record.isPickedUp
                                ? TextDecoration.lineThrough
                                : null,
                            color: record.isPickedUp
                                ? p.textTertiary
                                : p.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: chipBg,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          record.station,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: chipFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${DateFormat('M/d HH:mm').format(record.createdAt)} · ${record.rawSnippet}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '删除取件码',
              visualDensity: VisualDensity.compact,
              onPressed: onDelete,
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: p.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  (Color, Color) _stationColors(
    String station,
    bool isDark,
    AppSurfacePalette p,
  ) {
    if (station.contains('菜鸟')) {
      return (
        isDark ? const Color(0xFF3C2B16) : const Color(0xFFFFF4E5),
        isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
      );
    }
    if (station.contains('多多') || station.contains('拼多多')) {
      return (
        isDark ? const Color(0xFF3D1D2E) : const Color(0xFFFCEEF3),
        isDark ? const Color(0xFFF9A8D4) : const Color(0xFFBE185D),
      );
    }
    if (station.contains('丰巢')) {
      return (
        isDark ? const Color(0xFF123434) : AppColors.accentSoft,
        isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
      );
    }
    if (station.contains('兔喜')) {
      return (
        isDark ? const Color(0xFF2B204A) : AppColors.purpleSoft,
        isDark ? const Color(0xFFC4B5FD) : AppColors.purple,
      );
    }
    return (p.primarySoft, p.primary);
  }
}
