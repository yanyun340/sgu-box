import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/pickup_code_extractor.dart';
import '../data/pickup_collector_service.dart';

/// 身份码页下方的「待取快递」取件码汇总卡片
/// 聚合通知栏监听 + 近 7 天短信扫描 + 剪贴板粘贴（淘宝/拼多多/抖音/京东/驿站）
class PickupCodesCard extends ConsumerStatefulWidget {
  const PickupCodesCard({
    super.key,
    this.collapsible = false,
    this.initiallyExpanded = true,
    this.onExpandedChanged,
  });

  final bool collapsible;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  ConsumerState<PickupCodesCard> createState() => _PickupCodesCardState();
}

class _PickupCodesCardState extends ConsumerState<PickupCodesCard>
    with WidgetsBindingObserver {
  bool _notifEnabled = false;
  bool _scanning = false;
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = !widget.collapsible || widget.initiallyExpanded;
    WidgetsBinding.instance.addObserver(this);
    _syncStatusAndInbox();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncStatusAndInbox();
    }
  }

  Future<void> _syncStatusAndInbox() async {
    final enabled =
        await PickupCollectorService.isNotificationListenerEnabled();
    if (!mounted) return;
    setState(() => _notifEnabled = enabled);
    if (enabled) {
      await ref.read(pickupRecordsProvider.notifier).syncFromNotifications();
    }
  }

  Future<void> _scanSms() async {
    if (_scanning) return;
    setState(() => _scanning = true);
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
              content: Text('未授予短信读取权限，可改用「通知监听」或「粘贴识别」'),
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
              added > 0 ? '已扫描并新增 $added 条取件码' : '近 7 天短信中未发现新的取件码',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _showPasteSheet() async {
    final added = await showAppModalBottomSheet<int>(
      context: context,
      builder: (_) => const _PastePickupSmsSheet(),
    );
    if (added == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            added > 0 ? '成功识别 $added 条取件码' : '未识别到有效取件码，请确认内容含快递信息',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final records = ref.watch(pickupRecordsProvider);
    final pending = records.where((r) => !r.isPickedUp).toList();
    final pickedCount = records.length - pending.length;

    if (widget.collapsible && !_expanded) {
      return TactileCard(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _expanded = true);
          widget.onExpandedChanged?.call(true);
        },
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: p.primarySoft,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                Icons.local_shipping_outlined,
                size: 16,
                color: p.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                pending.isEmpty ? '待取快递' : '待取快递 · ${pending.length} 件',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
            ),
            Text(
              '展开',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more_rounded,
              size: 18,
              color: p.textTertiary,
            ),
          ],
        ),
      );
    }

    return TactileCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.local_shipping_outlined,
                  size: 17,
                  color: p.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pending.isEmpty
                          ? '待取快递'
                          : '待取快递 · ${pending.length} 件',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      _notifEnabled
                          ? '通知监听已开启 · 淘宝/拼多多/抖音/京东'
                          : '支持通知自动捕获与近 7 天短信扫描',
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
              if (widget.collapsible)
                IconButton(
                  tooltip: '收起待取快递',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    setState(() => _expanded = false);
                    widget.onExpandedChanged?.call(false);
                  },
                  icon: Icon(
                    Icons.expand_less_rounded,
                    size: 20,
                    color: p.textSecondary,
                  ),
                ),
              IconButton(
                tooltip: '扫描近 7 天短信',
                visualDensity: VisualDensity.compact,
                onPressed: _scanning ? null : _scanSms,
                icon: _scanning
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.primary,
                        ),
                      )
                    : Icon(Icons.sms_outlined, size: 19, color: p.primary),
              ),
              IconButton(
                tooltip: '粘贴短信识别',
                visualDensity: VisualDensity.compact,
                onPressed: _showPasteSheet,
                icon: Icon(
                  Icons.add_circle_outline_rounded,
                  size: 20,
                  color: p.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (pending.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _notifEnabled
                        ? '暂无待取包裹，收到淘宝 / 拼多多 / 抖音 / 京东取件通知将自动出现在这里'
                        : '开启「通知使用权」后，收到四大平台与驿站取件通知会自动汇总，无需来回翻短信',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (!_notifEnabled) ...[
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () => PickupCollectorService
                                .openNotificationListenerSettings(),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            child: const Text(
                              '开启通知监听',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _scanning ? null : _scanSms,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          child: const Text(
                            '扫近 7 天短信',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < pending.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _PickupCodeRow(
                    record: pending[i],
                    isDark: isDark,
                    onCopy: () {
                      HapticFeedback.lightImpact();
                      Clipboard.setData(ClipboardData(text: pending[i].code));
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text('已复制取件码 ${pending[i].code}'),
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                    },
                    onTogglePicked: () {
                      HapticFeedback.selectionClick();
                      ref
                          .read(pickupRecordsProvider.notifier)
                          .togglePickedUp(pending[i].id);
                    },
                  ),
                ],
              ],
            ),
          if (pickedCount > 0) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  '已取 $pickedCount 件',
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () =>
                      ref.read(pickupRecordsProvider.notifier).clearPickedUp(),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('清空已取', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PickupCodeRow extends StatelessWidget {
  const _PickupCodeRow({
    required this.record,
    required this.isDark,
    required this.onCopy,
    required this.onTogglePicked,
  });

  final PickupRecord record;
  final bool isDark;
  final VoidCallback onCopy;
  final VoidCallback onTogglePicked;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surfaceMuted,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onCopy,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              GestureDetector(
                onTap: onTogglePicked,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: p.textTertiary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: p.primarySoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            record.station,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: p.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            record.code,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      record.rawSnippet,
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
              const SizedBox(width: 6),
              Icon(
                Icons.copy_rounded,
                size: 16,
                color: p.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PastePickupSmsSheet extends ConsumerStatefulWidget {
  const _PastePickupSmsSheet();

  @override
  ConsumerState<_PastePickupSmsSheet> createState() =>
      _PastePickupSmsSheetState();
}

class _PastePickupSmsSheetState extends ConsumerState<_PastePickupSmsSheet> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppBottomSheetScaffold(
      header: Text(
        '粘贴取件短信识别',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        ),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '支持批量粘贴淘宝、菜鸟、拼多多、抖音、京东、兔喜、丰巢短信，纯本机提取。',
            style: TextStyle(fontSize: 12.5, color: p.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            maxLines: 4,
            minLines: 2,
            decoration: const InputDecoration(
              hintText: '粘贴一条或多条快递短信…',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    if (!mounted) return;
                    if (data?.text != null && data!.text!.isNotEmpty) {
                      _ctrl.text = data.text!;
                    }
                  },
                  icon: const Icon(Icons.content_paste_rounded, size: 17),
                  label: const Text('粘贴剪贴板'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    final added = await ref
                        .read(pickupRecordsProvider.notifier)
                        .importFromText(_ctrl.text);
                    if (!context.mounted) return;
                    Navigator.pop(context, added);
                  },
                  child: const Text('立即识别'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
