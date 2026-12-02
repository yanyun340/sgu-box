import 'dart:async';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';
import 'identity_code_controller.dart';

class IdentityCodePage extends ConsumerStatefulWidget {
  const IdentityCodePage({super.key});

  @override
  ConsumerState<IdentityCodePage> createState() => _IdentityCodePageState();
}

class _IdentityCodePageState extends ConsumerState<IdentityCodePage> {
  static const _cainiaoUrl =
      'https://page.cainiao.com/cn-app-web/identity-code/index.html#/?source=&bizEntry=TAOBAO_GUOGUO';
  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  Timer? _countdownTimer;
  WebViewController? _cainiaoWebController;
  double _cainiaoProgress = 0;

  @override
  void initState() {
    super.initState();
    _boostBrightness();
    if (!kIsWeb) {
      _cainiaoWebController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(_mobileUa)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (p) {
              if (mounted) setState(() => _cainiaoProgress = p / 100);
            },
            onNavigationRequest: (req) {
              final uri = Uri.tryParse(req.url);
              if (uri == null) return NavigationDecision.navigate;
              if (uri.scheme != 'http' && uri.scheme != 'https') {
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            },
          ),
        )
        ..loadRequest(Uri.parse(_cainiaoUrl));
    }

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final state = ref.read(identityCodeProvider);
      final platform = state.current.platform;
      final token = state.tokenFor(platform);
      if (token == null) return;
      if (token.shouldRefresh(leadSeconds: 8) &&
          !state.isLoadingFor(platform)) {
        ref.read(identityCodeProvider.notifier).refreshDynamicCode(platform);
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

  void _openOriginalApp(CodePlatform platform) {
    switch (platform) {
      case CodePlatform.pinduoduo:
        LaunchService.openPinduoduo(context);
      case CodePlatform.cainiao:
        LaunchService.openTaobao(context);
      case CodePlatform.tuxi:
        LaunchService.openWeChatScan(context, sceneHint: '兔喜生活小程序');
    }
  }

  void _openFullScreen(IdentityCodeEntry effectiveEntry) {
    if (effectiveEntry.platform == CodePlatform.cainiao) {
      context.push('/cainiao-code');
      return;
    }
    if (!effectiveEntry.hasValue) {
      if (effectiveEntry.platform == CodePlatform.pinduoduo) {
        _showPddCredentialSheet();
      } else {
        _showTuxiCredentialSheet();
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
                    '推荐直接在软件内用手机号验证码登录自动提取；也可粘贴 Reqable 复制的 cURL 或纯 accesstoken（仅加密保存在本机）。',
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
                    _SavedBadge(text: '当前已加密保存：${state.pddMaskedToken}'),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    maxLines: 4,
                    minLines: 2,
                    decoration: const InputDecoration(
                      labelText: '粘贴 cURL 或 AccessToken',
                      hintText:
                          "curl -X POST 'https://mobile.yangkeduo.com/...' -H 'accesstoken: ...'",
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final clip = await Clipboard.getData('text/plain');
                              final text = clip?.text?.trim() ?? '';
                              if (text.isNotEmpty) ctrl.text = text;
                            },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('从剪贴板粘贴'),
                    ),
                  ),
                  if (feedback != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      feedback!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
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
                                _showSnack(res.message);
                              } else {
                                setModalState(() {
                                  saving = false;
                                  feedback = res.message;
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

  void _showTuxiCredentialSheet() {
    final state = ref.read(identityCodeProvider);
    final p = context.palette;
    final ctrl = TextEditingController();
    bool saving = false;
    String? feedback;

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
                        '兔喜动态身份码凭证',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      if (state.tuxiConfigured)
                        TextButton(
                          onPressed: saving
                              ? null
                              : () async {
                                  await ref
                                      .read(identityCodeProvider.notifier)
                                      .clearTuxiCredentials();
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
                    '粘贴 Reqable 抓到的兔喜 getSignCode 完整 cURL（或纯 unionId），长期有效且仅加密存在本机，每 20 分钟自动刷新。',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                  if (state.tuxiConfigured) ...[
                    const SizedBox(height: 10),
                    _SavedBadge(text: '当前已加密保存：${state.tuxiMaskedUnionId}'),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    maxLines: 4,
                    minLines: 2,
                    decoration: const InputDecoration(
                      labelText: '粘贴 getSignCode cURL 或 unionId',
                      hintText:
                          "curl -X POST 'https://ztwjgateway.zto.com/gateway.do' -H 'x-small-unionid: ...'",
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final clip = await Clipboard.getData('text/plain');
                              final text = clip?.text?.trim() ?? '';
                              if (text.isNotEmpty) ctrl.text = text;
                            },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('从剪贴板粘贴'),
                    ),
                  ),
                  if (feedback != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      feedback!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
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
                                  .saveTuxiRawCredentials(ctrl.text);
                              if (!ctx.mounted) return;
                              if (res.ok) {
                                Navigator.pop(ctx);
                                _showSnack(res.message);
                              } else {
                                setModalState(() {
                                  saving = false;
                                  feedback = res.message;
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

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
        ),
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
    final platform = rawCurrent.platform;
    final current = state.effectiveEntry(rawCurrent);
    final dynamicToken = state.tokenFor(platform);
    final isLoadingDynamic = state.isLoadingFor(platform);
    final dynamicError = state.errorFor(platform);
    final refreshStr = DateFormat('HH:mm:ss').format(state.lastRefreshedAt);

    return Scaffold(
      appBar: AppBar(
        title: const Text('动态身份码'),
        actions: [
          if (platform != CodePlatform.cainiao)
            IconButton(
              tooltip: rawCurrent.format == CodeFormat.barcode128
                  ? '切换为二维码'
                  : '切换为条形码',
              icon: Icon(
                rawCurrent.format == CodeFormat.barcode128
                    ? Icons.qr_code_2_rounded
                    : Icons.view_week_rounded,
              ),
              onPressed: () => notifier.toggleFormat(platform),
            ),
          if (platform == CodePlatform.pinduoduo)
            IconButton(
              tooltip: '拼多多凭证设置',
              icon: const Icon(Icons.key_outlined),
              onPressed: _showPddCredentialSheet,
            ),
          if (platform == CodePlatform.tuxi)
            IconButton(
              tooltip: '兔喜凭证设置',
              icon: const Icon(Icons.key_outlined),
              onPressed: _showTuxiCredentialSheet,
            ),
          IconButton(
            tooltip: '刷新动态码',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              if (platform == CodePlatform.cainiao) {
                _cainiaoWebController?.reload();
              } else {
                notifier.markRefreshed();
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 108),
        children: [
          // 顶部 3 平台胶囊切换栏：拼多多 / 淘宝菜鸟 / 兔喜快递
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
          const SizedBox(height: 18),

          // 核心卡片：淘宝菜鸟内嵌官方 H5 动态码，拼多多 & 兔喜原生动态条码
          if (platform == CodePlatform.cainiao)
            _buildEmbeddedCainiaoCard(p)
          else
            _buildNativeDynamicCard(
              p: p,
              state: state,
              notifier: notifier,
              rawCurrent: rawCurrent,
              current: current,
              dynamicToken: dynamicToken,
              isLoadingDynamic: isLoadingDynamic,
              dynamicError: dynamicError,
              refreshStr: refreshStr,
            ),

          const SizedBox(height: 14),
          // 底部双操作按钮：全屏亮码 + 跳原 App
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
                child: FilledButton.tonalIcon(
                  onPressed: () => _openOriginalApp(platform),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text('打开${rawCurrent.title}'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 淘宝 / 菜鸟官方 H5 动态码直接内嵌在卡片里
  Widget _buildEmbeddedCainiaoCard(AppSurfacePalette p) {
    return TactileCard(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      borderRadius: 24,
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: const BoxDecoration(
                  color: Color(0xFFF97316),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                '淘宝菜鸟 · 内置动态身份码',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    _cainiaoWebController?.loadRequest(Uri.parse(_cainiaoUrl)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('重置码页'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (kIsWeb || _cainiaoWebController == null)
            Container(
              height: 360,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: p.canvas,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.border),
              ),
              child: Text(
                '淘宝菜鸟内置动态身份码需在手机端 App（Android / iOS）中加载展示',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: p.textSecondary),
              ),
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Container(
                height: 430,
                color: Colors.white,
                child: Column(
                  children: [
                    if (_cainiaoProgress < 1.0)
                      LinearProgressIndicator(
                        value: _cainiaoProgress,
                        minHeight: 2,
                        backgroundColor: Colors.transparent,
                        color: AppColors.primary,
                      ),
                    Expanded(
                      child: WebViewWidget(
                        controller: _cainiaoWebController!,
                        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                          Factory<VerticalDragGestureRecognizer>(
                            () => VerticalDragGestureRecognizer(),
                          ),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            '首次登录淘宝后免重登，点下方「全屏亮码」可放大全屏展示',
            style: TextStyle(fontSize: 11.5, color: p.textTertiary),
          ),
        ],
      ),
    );
  }

  /// 拼多多 & 兔喜原生动态条码卡片
  Widget _buildNativeDynamicCard({
    required AppSurfacePalette p,
    required IdentityCodeState state,
    required IdentityCodeNotifier notifier,
    required IdentityCodeEntry rawCurrent,
    required IdentityCodeEntry current,
    required DynamicCodeToken? dynamicToken,
    required bool isLoadingDynamic,
    required String? dynamicError,
    required String refreshStr,
  }) {
    final platform = rawCurrent.platform;
    return TactileCard(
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
                    subtitle: platform == CodePlatform.pinduoduo
                        ? state.pddMobileDesc
                        : '兔喜生活实时签发',
                  ),
                ],
              ],
            )
          else
            _EmptyDynamicArea(
              platform: platform,
              configured: state.isConfiguredFor(platform),
              onLoginPddInApp: () => context.push('/pdd-login'),
              onConfigureCredential: platform == CodePlatform.pinduoduo
                  ? _showPddCredentialSheet
                  : _showTuxiCredentialSheet,
            ),
          if (dynamicError != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                  TextButton(
                    onPressed: platform == CodePlatform.pinduoduo
                        ? _showPddCredentialSheet
                        : _showTuxiCredentialSheet,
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
          const SizedBox(height: 18),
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
                      isLoadingDynamic ? '正在刷新…' : '更新于 $refreshStr',
                      style: TextStyle(fontSize: 11.5, color: p.textSecondary),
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
                      style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                    ),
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

class _SavedBadge extends StatelessWidget {
  const _SavedBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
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
              text,
              style: TextStyle(fontSize: 12, color: p.textSecondary),
            ),
          ),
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
    required this.subtitle,
  });

  final DynamicCodeToken token;
  final bool isRefreshing;
  final String remainingText;
  final String subtitle;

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
            if (subtitle.isNotEmpty)
              Flexible(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _EmptyDynamicArea extends StatelessWidget {
  const _EmptyDynamicArea({
    required this.platform,
    required this.configured,
    required this.onLoginPddInApp,
    required this.onConfigureCredential,
  });

  final CodePlatform platform;
  final bool configured;
  final VoidCallback onLoginPddInApp;
  final VoidCallback onConfigureCredential;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isPdd = platform == CodePlatform.pinduoduo;

    final title = isPdd
        ? (configured ? '点击卡片刷新拼多多动态码' : '绑定拼多多动态身份码')
        : (configured ? '点击卡片刷新兔喜动态码' : '绑定兔喜快递动态身份码');
    final subtitle = isPdd
        ? '软件内手机号登录一次自动提取凭证（仅存本机），每 10 分钟自动刷新'
        : '粘贴一次 Reqable 抓到的 getSignCode cURL（长期有效、仅存本机），每 20 分钟自动刷新';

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
            style: TextStyle(fontSize: 12, color: p.textSecondary),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (isPdd) ...[
                FilledButton.icon(
                  onPressed: onLoginPddInApp,
                  icon: const Icon(Icons.login_rounded, size: 17),
                  label: const Text('软件内登录获取'),
                ),
                FilledButton.tonalIcon(
                  onPressed: onConfigureCredential,
                  icon: const Icon(Icons.key_rounded, size: 16),
                  label: Text(configured ? '更新凭证' : '粘贴 cURL'),
                ),
              ] else
                FilledButton.icon(
                  onPressed: onConfigureCredential,
                  icon: const Icon(Icons.key_rounded, size: 17),
                  label: Text(configured ? '更新凭证' : '粘贴 cURL 绑定'),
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
  const _CodeRenderBox({required this.entry});

  final IdentityCodeEntry entry;

  @override
  Widget build(BuildContext context) {
    final isQr = entry.format == CodeFormat.qrCode;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          BarcodeWidget(
            barcode: isQr ? Barcode.qrCode() : Barcode.code128(),
            data: entry.codeValue,
            width: isQr ? 190 : double.infinity,
            height: isQr ? 190 : 112,
            drawText: false,
            color: Colors.black,
          ),
          const SizedBox(height: 10),
          SelectableText(
            entry.codeValue,
            style: const TextStyle(
              fontSize: 13.5,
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
