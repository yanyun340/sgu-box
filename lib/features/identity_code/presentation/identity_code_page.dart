import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:screen_brightness/screen_brightness.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../domain/code_entry.dart';
import 'identity_code_controller.dart';
import 'pickup_codes_section.dart';

class IdentityCodePage extends ConsumerStatefulWidget {
  const IdentityCodePage({super.key});

  @override
  ConsumerState<IdentityCodePage> createState() => _IdentityCodePageState();
}

class _IdentityCodePageState extends ConsumerState<IdentityCodePage> {
  @override
  void initState() {
    super.initState();
    _boostBrightness();
  }

  @override
  void dispose() {
    _restoreBrightness();
    super.dispose();
  }

  Future<void> _boostBrightness() async {
    try {
      await ScreenBrightness.instance.setApplicationScreenBrightness(0.95);
    } catch (_) {}
  }

  Future<void> _restoreBrightness() async {
    try {
      await ScreenBrightness.instance.resetApplicationScreenBrightness();
    } catch (_) {}
  }

  void _openOriginalApp(IdentityCodeEntry entry) {
    switch (entry.platform) {
      case CodePlatform.pinduoduo:
        LaunchService.openPinduoduo(context);
      case CodePlatform.cainiao:
        LaunchService.openTaobao(context);
      case CodePlatform.campus:
        LaunchService.openWeChatScan(context, sceneHint: '校园身份码');
    }
  }

  void _openFullScreen(IdentityCodeEntry entry) {
    if (!entry.hasValue) {
      _showEditDialog(entry);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenCodePage(entry: entry),
      ),
    );
  }

  void _openAllCodesSheet(List<IdentityCodeEntry> entries) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: p.canvas,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          maxChildSize: 0.92,
          builder: (_, controller) {
            return ListView.separated(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              itemCount: entries.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (_, index) {
                final item = entries[index];
                return TactileCard(
                  onTap: () {
                    Navigator.pop(ctx);
                    _openFullScreen(item);
                  },
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: item.dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            item.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openOriginalApp(item);
                            },
                            child: const Text('跳原 App'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (item.hasValue)
                        _CodeRenderBox(entry: item, compact: true)
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Text(
                            '暂未配置码值，点击配置或直接跳原 App 亮码',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: p.textTertiary,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showEditDialog(IdentityCodeEntry entry) {
    final codeCtrl = TextEditingController(text: entry.codeValue);
    final noteCtrl = TextEditingController(text: entry.pickupNote);
    CodeFormat format = entry.format;
    final p = context.palette;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: p.surface,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '配置 ${entry.title}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '填入静态身份码/条码串即可在卡片直接高清亮码；若为动态刷新码，可直接点下方一键跳转原 App。',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: '条形码 / 二维码内容',
                      hintText: '例如：学号、驿站身份码编号或静态码串',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: '待取快递备注（可选）',
                      hintText: '例如：菜鸟 12-3-4056 / 丰巢 882194',
                    ),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<CodeFormat>(
                    segments: const [
                      ButtonSegment(
                        value: CodeFormat.barcode128,
                        label: Text('条形码 (Code128)'),
                      ),
                      ButtonSegment(
                        value: CodeFormat.qrCode,
                        label: Text('二维码 (QR)'),
                      ),
                    ],
                    selected: {format},
                    onSelectionChanged: (s) => setModalState(() => format = s.first),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        ref.read(identityCodeProvider.notifier).updateEntry(
                              entry.copyWith(
                                codeValue: codeCtrl.text.trim(),
                                pickupNote: noteCtrl.text.trim(),
                                format: format,
                              ),
                            );
                        Navigator.pop(ctx);
                      },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('保存配置'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(identityCodeProvider);
    final notifier = ref.read(identityCodeProvider.notifier);
    final current = state.current;
    final refreshStr = DateFormat('HH:mm:ss').format(state.lastRefreshedAt);

    return Scaffold(
      appBar: AppBar(
        title: const Text('身份码'),
        actions: [
          IconButton(
            tooltip: '编辑当前码',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _showEditDialog(current),
          ),
          IconButton(
            tooltip: '刷新状态',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: notifier.markRefreshed,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 108),
        children: [
          // 顶部平台胶囊切换栏
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: p.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: List.generate(state.entries.length, (index) {
                final item = state.entries[index];
                final active = index == state.selectedIndex;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => notifier.selectIndex(index),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: active ? p.surface : Colors.transparent,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: active
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          item.title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? p.textPrimary : p.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 20),

          // 核心亮码大卡片
          TactileCard(
            onTap: notifier.markRefreshed,
            onDoubleTap: () => _openFullScreen(current),
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
            borderRadius: 24,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: current.dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      current.title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (current.hasValue)
                  _CodeRenderBox(entry: current)
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 16),
                    decoration: BoxDecoration(
                      color: p.canvas,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: p.border),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 38,
                          color: p.textTertiary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '尚未配置「${current.title}」本地码值',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '可直接一键跳转原 App 亮码，或录入静态码串',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          children: [
                            FilledButton.tonal(
                              onPressed: () => _showEditDialog(current),
                              child: const Text('录入码值'),
                            ),
                            FilledButton(
                              onPressed: () => _openOriginalApp(current),
                              child: Text('一键打开${current.title}'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 18),
                // 底部双状态胶囊
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                        decoration: BoxDecoration(
                          color: p.surfaceMuted,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Center(
                          child: Text(
                            '更新于 $refreshStr',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                        decoration: BoxDecoration(
                          color: p.surfaceMuted,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Center(
                          child: Text(
                            '单击刷新 · 双击全屏',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 双主按钮：全屏亮码 & 全部平台码
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openFullScreen(current),
                  icon: const Icon(Icons.fullscreen_rounded, size: 20),
                  label: const Text('全屏亮码'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openAllCodesSheet(state.entries),
                  icon: const Icon(Icons.grid_view_rounded, size: 19),
                  label: const Text('全部平台码'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.purple,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // 待取快递备注卡片
          const SizedBox(height: 14),
          TactileCard(
            onTap: () => _showEditDialog(current),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  Icons.local_shipping_outlined,
                  size: 20,
                  color: p.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '取件码备忘',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textTertiary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        current.pickupNote.isEmpty
                            ? '点击记录货架取件码（如 12-3-4056）'
                            : current.pickupNote,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: current.pickupNote.isEmpty
                              ? FontWeight.w400
                              : FontWeight.w600,
                          color: current.pickupNote.isEmpty
                              ? p.textSecondary
                              : p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _openOriginalApp(current),
                  child: const Text('跳原 App'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // 剪贴板智能识别快递取件码 & 待取列表
          const PickupCodesSection(),
        ],
      ),
    );
  }
}

/// 条码区在深色模式下依然保持纯白静区底色，保证扫码枪 100% 识别
class _CodeRenderBox extends StatelessWidget {
  const _CodeRenderBox({required this.entry, this.compact = false});

  final IdentityCodeEntry entry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isQr = entry.format == CodeFormat.qrCode;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        vertical: compact ? 12 : 16,
        horizontal: 16,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          BarcodeWidget(
            barcode: isQr ? Barcode.qrCode() : Barcode.code128(),
            data: entry.codeValue,
            width: isQr ? (compact ? 140 : 190) : double.infinity,
            height: isQr ? (compact ? 140 : 190) : (compact ? 78 : 112),
            drawText: false,
            color: Colors.black,
          ),
          const SizedBox(height: 10),
          SelectableText(
            entry.codeValue,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.4,
              color: Color(0xFF141824),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullScreenCodePage extends StatelessWidget {
  const _FullScreenCodePage({required this.entry});

  final IdentityCodeEntry entry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF141824),
        title: Text(
          '${entry.title} · 全屏亮码',
          style: const TextStyle(color: Color(0xFF141824)),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CodeRenderBox(entry: entry),
              const SizedBox(height: 24),
              const Text(
                '屏幕已自动调至最高亮度，请对准驿站扫码枪',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF8C94A6)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
