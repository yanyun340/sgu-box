import 'dart:async';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:screen_brightness/screen_brightness.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';
import 'identity_code_controller.dart';
import 'pickup_codes_section.dart';

class IdentityCodePage extends ConsumerStatefulWidget {
  const IdentityCodePage({super.key});

  @override
  ConsumerState<IdentityCodePage> createState() => _IdentityCodePageState();
}

class _IdentityCodePageState extends ConsumerState<IdentityCodePage> {
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _boostBrightness();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final state = ref.read(identityCodeProvider);
      final token = state.tokenFor(state.current.platform);
      if (token == null) return;
      if (token.shouldRefresh(leadSeconds: 8) &&
          !state.isLoadingFor(state.current.platform)) {
        ref
            .read(identityCodeProvider.notifier)
            .refreshDynamicCode(state.current.platform);
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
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

  void _openFullScreen(IdentityCodeEntry effectiveEntry) {
    if (!effectiveEntry.hasValue) {
      if (effectiveEntry.platform == CodePlatform.pinduoduo) {
        _showPddCredentialSheet();
      } else if (effectiveEntry.platform == CodePlatform.cainiao) {
        context.push('/cainiao-code');
      } else {
        _showEditDialog(effectiveEntry);
      }
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenCodePage(entry: effectiveEntry),
      ),
    );
  }

  void _showPddCredentialSheet() {
    final state = ref.read(identityCodeProvider);
    final p = context.palette;
    final ctrl = TextEditingController();
    bool saving = false;
    String? feedback;
    bool feedbackOk = false;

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
                  Row(
                    children: [
                      Text(
                        '拼多多动态身份码凭证',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      if (state.pddConfigured)
                        TextButton(
                          onPressed: saving
                              ? null
                              : () async {
                                  await ref
                                      .read(identityCodeProvider.notifier)
                                      .clearPddCredentials();
                                  if (ctx.mounted) Navigator.pop(ctx);
                                },
                          child: const Text(
                            '清除凭证',
                            style: TextStyle(color: AppColors.danger),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '推荐直接点击下方按钮在软件内用手机号验证码登录，登录成功后自动抓取凭证；也支持手动粘贴 Reqable 复制的 cURL 或纯 accesstoken（仅加密存在本机）。',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: saving
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              context.push('/pdd-login');
                            },
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('软件内手机号登录（自动获取凭证）'),
                    ),
                  ),
                  if (state.pddConfigured) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: p.surfaceMuted,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.verified_user_outlined,
                            size: 16,
                            color: AppColors.accent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '当前已加密保存：${state.pddMaskedToken}',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    maxLines: 4,
                    minLines: 2,
                    decoration: const InputDecoration(
                      labelText: '粘贴 cURL 或 AccessToken',
                      hintText:
                          "例如：curl -X POST 'https://mobile.yangkeduo.com/...' -H 'accesstoken: ...'",
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final clip = await Clipboard.getData('text/plain');
                              final text = clip?.text?.trim() ?? '';
                              if (text.isNotEmpty) {
                                ctrl.text = text;
                              }
                            },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('从剪贴板粘贴'),
                    ),
                  ),
                  if (feedback != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      feedback!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: feedbackOk ? AppColors.accent : AppColors.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              setModalState(() {
                                saving = true;
                                feedback = null;
                              });
                              final res = await ref
                                  .read(identityCodeProvider.notifier)
                                  .savePddRawCredentials(ctrl.text);
                              if (!ctx.mounted) return;
                              if (res.ok) {
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text(res.message),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                              } else {
                                setModalState(() {
                                  saving = false;
                                  feedback = res.message;
                                  feedbackOk = false;
                                });
                              }
                            },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('保存并立即获取动态码'),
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

  void _openAllCodesSheet(IdentityCodeState state) {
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
              itemCount: state.entries.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (_, index) {
                final rawItem = state.entries[index];
                final item = state.effectiveEntry(rawItem);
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
                    '可切换条形码/二维码制式、记录待取备注，或录入静态码串。',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: '静态条形码 / 二维码内容（可选）',
                      hintText: '例如：学号、校园身份码编号或静态码串',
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
                    onSelectionChanged: (s) =>
                        setModalState(() => format = s.first),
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

  String _formatRemaining(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(identityCodeProvider);
    final notifier = ref.read(identityCodeProvider.notifier);
    final rawCurrent = state.current;
    final current = state.effectiveEntry(rawCurrent);
    final dynamicToken = state.tokenFor(rawCurrent.platform);
    final isLoadingDynamic = state.isLoadingFor(rawCurrent.platform);
    final dynamicError = state.errorFor(rawCurrent.platform);
    final refreshStr = DateFormat('HH:mm:ss').format(state.lastRefreshedAt);

    return Scaffold(
      appBar: AppBar(
        title: const Text('身份码'),
        actions: [
          if (rawCurrent.platform == CodePlatform.pinduoduo)
            IconButton(
              tooltip: '配置拼多多动态码凭证',
              icon: const Icon(Icons.key_outlined),
              onPressed: _showPddCredentialSheet,
            ),
          IconButton(
            tooltip: '编辑当前码',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _showEditDialog(rawCurrent),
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
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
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
                    if (dynamicToken != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accentSoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: const Text(
                          '实时动态码',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 18),
                if (isLoadingDynamic && !current.hasValue)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 42),
                    child: Column(
                      children: [
                        CircularProgressIndicator(strokeWidth: 2.5),
                        SizedBox(height: 12),
                        Text('正在拉取实时动态身份码…'),
                      ],
                    ),
                  )
                else if (current.hasValue)
                  Column(
                    children: [
                      _CodeRenderBox(entry: current),
                      if (dynamicToken != null) ...[
                        const SizedBox(height: 12),
                        _DynamicCountdownBar(
                          token: dynamicToken,
                          isRefreshing: isLoadingDynamic,
                          remainingText:
                              _formatRemaining(dynamicToken.remainingSeconds()),
                          mobileDesc: state.pddMobileDesc,
                        ),
                      ],
                    ],
                  )
                else
                  _EmptyCodeArea(
                    entry: rawCurrent,
                    pddConfigured: state.pddConfigured,
                    onLoginPddInApp: () => context.push('/pdd-login'),
                    onConfigurePdd: _showPddCredentialSheet,
                    onOpenCainiaoWeb: () => context.push('/cainiao-code'),
                    onEditStatic: () => _showEditDialog(rawCurrent),
                    onOpenOriginalApp: () => _openOriginalApp(rawCurrent),
                  ),
                if (dynamicError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 16,
                          color: AppColors.danger,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            dynamicError,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                        if (rawCurrent.platform == CodePlatform.pinduoduo)
                          TextButton(
                            onPressed: _showPddCredentialSheet,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('更新凭证'),
                          ),
                      ],
                    ),
                  ),
                ],
                if (rawCurrent.platform == CodePlatform.cainiao &&
                    current.hasValue) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => context.push('/cainiao-code'),
                      icon: const Icon(Icons.bolt_rounded, size: 18),
                      label: const Text('打开内置官方动态身份码（免重登）'),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                // 底部双状态胶囊
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 10,
                        ),
                        decoration: BoxDecoration(
                          color: p.surfaceMuted,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Center(
                          child: Text(
                            isLoadingDynamic
                                ? '正在刷新…'
                                : '更新于 $refreshStr',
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
                        padding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 10,
                        ),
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
                  label: Text(
                    !current.hasValue &&
                            rawCurrent.platform == CodePlatform.cainiao
                        ? '网页动态亮码'
                        : '全屏亮码',
                  ),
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
                  onPressed: () => _openAllCodesSheet(state),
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
            onTap: () => _showEditDialog(rawCurrent),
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
                        rawCurrent.pickupNote.isEmpty
                            ? '点击记录货架取件码（如 12-3-4056）'
                            : rawCurrent.pickupNote,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: rawCurrent.pickupNote.isEmpty
                              ? FontWeight.w400
                              : FontWeight.w600,
                          color: rawCurrent.pickupNote.isEmpty
                              ? p.textSecondary
                              : p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _openOriginalApp(rawCurrent),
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

class _DynamicCountdownBar extends StatelessWidget {
  const _DynamicCountdownBar({
    required this.token,
    required this.isRefreshing,
    required this.remainingText,
    required this.mobileDesc,
  });

  final DynamicCodeToken token;
  final bool isRefreshing;
  final String remainingText;
  final String mobileDesc;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = token.remainingProgress();
    final isLow = token.remainingSeconds() <= 30;
    final barColor = isLow ? AppColors.warning : AppColors.accent;

    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: isRefreshing ? null : progress,
            minHeight: 4,
            backgroundColor: p.surfaceMuted,
            color: barColor,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              isRefreshing ? '正在自动续期…' : '动态码剩余有效 $remainingText',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isLow ? AppColors.warning : p.textSecondary,
              ),
            ),
            const Spacer(),
            if (mobileDesc.isNotEmpty)
              Flexible(
                child: Text(
                  mobileDesc,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: p.textTertiary,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _EmptyCodeArea extends StatelessWidget {
  const _EmptyCodeArea({
    required this.entry,
    required this.pddConfigured,
    required this.onLoginPddInApp,
    required this.onConfigurePdd,
    required this.onOpenCainiaoWeb,
    required this.onEditStatic,
    required this.onOpenOriginalApp,
  });

  final IdentityCodeEntry entry;
  final bool pddConfigured;
  final VoidCallback onLoginPddInApp;
  final VoidCallback onConfigurePdd;
  final VoidCallback onOpenCainiaoWeb;
  final VoidCallback onEditStatic;
  final VoidCallback onOpenOriginalApp;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    String title = '尚未配置「${entry.title}」本地码值';
    String subtitle = '可直接一键跳转原 App 亮码，或录入静态码串';
    if (entry.platform == CodePlatform.pinduoduo) {
      title = pddConfigured ? '点击卡片刷新拼多多动态码' : '支持软件内直接出拼多多动态码';
      subtitle = '软件内手机号登录一次自动提取凭证（仅存本机），每 10 分钟自动刷新';
    } else if (entry.platform == CodePlatform.cainiao) {
      title = '支持内置官方网页版动态身份码';
      subtitle = '首次登录淘宝后免重登直接亮码，也可一键跳菜鸟 / 淘宝 App';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      decoration: BoxDecoration(
        color: p.canvas,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        children: [
          Icon(
            Icons.qr_code_scanner_rounded,
            size: 36,
            color: p.textTertiary,
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (entry.platform == CodePlatform.pinduoduo) ...[
                FilledButton.icon(
                  onPressed: onLoginPddInApp,
                  icon: const Icon(Icons.login_rounded, size: 17),
                  label: const Text('软件内登录获取'),
                ),
                FilledButton.tonalIcon(
                  onPressed: onConfigurePdd,
                  icon: const Icon(Icons.key_rounded, size: 16),
                  label: Text(pddConfigured ? '更新凭证' : '粘贴 cURL'),
                ),
              ] else if (entry.platform == CodePlatform.cainiao)
                FilledButton.icon(
                  onPressed: onOpenCainiaoWeb,
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('打开动态身份码'),
                )
              else
                FilledButton(
                  onPressed: onEditStatic,
                  child: const Text('录入码值'),
                ),
              FilledButton.tonal(
                onPressed: onOpenOriginalApp,
                child: Text('跳${entry.title}'),
              ),
            ],
          ),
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
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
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
