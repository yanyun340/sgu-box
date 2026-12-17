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
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/ios_segmented_control.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../data/pdd_webview_session.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';
import 'identity_code_controller.dart';
import 'pdd_code_webview_page.dart';
import 'pickup_codes_card.dart';

class IdentityCodePage extends ConsumerStatefulWidget {
  const IdentityCodePage({super.key});

  @override
  ConsumerState<IdentityCodePage> createState() => _IdentityCodePageState();
}

class _IdentityCodePageState extends ConsumerState<IdentityCodePage> {
  static const _cainiaoUrl =
      'https://page.cainiao.com/cn-app-web/identity-code/index.html#/?source=&bizEntry=TAOBAO_GUOGUO';
  static const _taobaoLoginUrl =
      'https://login.m.taobao.com/login.htm?redirectURL=https%3A%2F%2Fpage.cainiao.com%2Fcn-app-web%2Fidentity-code%2Findex.html%23%2F%3Fsource%3D%26bizEntry%3DTAOBAO_GUOGUO';
  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// 三个平台共享同一视觉舞台高度，左右滑动切换时保持完全平行、零高度跳动
  static const double _cardStageHeight = 384;

  late final PageController _pageController;
  Timer? _countdownTimer;
  WebViewController? _cainiaoWebController;
  double _cainiaoProgress = 0;
  bool _cainiaoNeedsLogin = false;
  WebViewController? _pddWebController;
  final PddLoginGuardState _pddLoginGuard = PddLoginGuardState();
  double _pddProgress = 0;
  bool _brightnessBoosted = false;

  @override
  void initState() {
    super.initState();
    final initialIdx = ref.read(identityCodeProvider).selectedIndex;
    _pageController = PageController(initialPage: initialIdx);

    if (!kIsWeb) {
      _cainiaoWebController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(_mobileUa)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (url) {
              if (!mounted) return;
              if (url.contains('login.m.taobao.com') ||
                  url.contains('login.taobao.com')) {
                setState(() => _cainiaoNeedsLogin = false);
              }
            },
            onProgress: (p) {
              if (mounted) setState(() => _cainiaoProgress = p / 100);
            },
            onPageFinished: (url) async {
              if (!mounted) return;
              if (url.contains('login.m.taobao.com') ||
                  url.contains('login.taobao.com')) {
                setState(() => _cainiaoNeedsLogin = false);
                return;
              }
              await _checkCainiaoLoginPrompt();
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

      final pddController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(PddWebViewSession.mobileUserAgent);
      pddController.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _pddProgress = p / 100);
          },
          onNavigationRequest: (req) async {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 阻止拼多多网页里的「打开拼多多APP」或自动唤端脚本打断内置亮码
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }

            final isTargetLogin = PddWebViewSession.isLoginOrVerifyUrl(req.url);
            final bool hasToken;
            if (!isTargetLogin || _pddLoginGuard.wasInLoginFlow) {
              hasToken = await PddWebViewSession.syncCookiesAndFlush(
                controller: pddController,
              );
            } else {
              hasToken = await PddWebViewSession.syncCookiesAndFlush();
            }

            final action = _pddLoginGuard.evaluateNavigation(
              targetUrl: req.url,
              hasSyncedToken: hasToken,
            );
            if (action == PddNavigationAction.redirectToIdentityCode ||
                action == PddNavigationAction.recoverToIdentityCode) {
              await pddController.loadRequest(
                Uri.parse(PddCodeWebViewPage.identityCodeUrl),
              );
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            if (!PddWebViewSession.isLoginOrVerifyUrl(url)) {
              await PddWebViewSession.syncCookiesAndFlush(
                controller: pddController,
              );
            }
          },
        ),
      );
      _pddWebController = pddController;
      _initPddWebView(pddController);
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
    _pageController.dispose();
    _restoreBrightness();
    super.dispose();
  }

  Future<void> _toggleBrightness() async {
    HapticFeedback.selectionClick();
    final next = !_brightnessBoosted;
    setState(() => _brightnessBoosted = next);
    if (next) {
      await _boostBrightness();
    } else {
      await _restoreBrightness();
    }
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

  void _animateToTab(int index) {
    ref.read(identityCodeProvider.notifier).selectIndex(index);
    if (!_pageController.hasClients) return;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _pageController.jumpToPage(index);
    } else {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 240),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
      );
    }
  }

  void _openOriginalApp(CodePlatform platform) {
    switch (platform) {
      case CodePlatform.pinduoduo:
        LaunchService.openPinduoduoIdentityCode(context);
      case CodePlatform.cainiao:
        LaunchService.openTaobao(context);
      case CodePlatform.tuxi:
        LaunchService.openWeChatScan(context, sceneHint: '兔喜生活小程序');
    }
  }

  Future<void> _checkCainiaoLoginPrompt() async {
    final controller = _cainiaoWebController;
    if (controller == null || !mounted) return;
    Future<void>.delayed(const Duration(milliseconds: 600), () async {
      if (!mounted) return;
      try {
        final raw = await controller.runJavaScriptReturningResult(
          "(function(){var t=(document.body&&document.body.innerText)||'';return (t.indexOf('您需要登录才能继续访问')>=0||t.indexOf('请先登录')>=0)?'1':'0';})();",
        );
        final needs = raw.toString().replaceAll('"', '').trim() == '1';
        if (mounted && needs != _cainiaoNeedsLogin) {
          setState(() => _cainiaoNeedsLogin = needs);
        }
      } catch (_) {}
    });
  }

  void _openCainiaoLogin() {
    setState(() => _cainiaoNeedsLogin = false);
    _cainiaoWebController?.loadRequest(Uri.parse(_taobaoLoginUrl));
  }

  Future<void> _initPddWebView(WebViewController controller) async {
    await PddWebViewSession.configureController(controller);
    await PddWebViewSession.syncCookiesAndFlush();
    if (!mounted) return;
    await controller.loadRequest(Uri.parse(PddCodeWebViewPage.identityCodeUrl));
  }

  Future<void> _reloadPddCardToIdentityCode() async {
    final controller = _pddWebController;
    if (controller == null) return;
    await PddWebViewSession.syncCookiesAndFlush(controller: controller);
    if (!mounted) return;
    await controller.loadRequest(Uri.parse(PddCodeWebViewPage.identityCodeUrl));
  }

  Future<void> _openFullScreen(IdentityCodeEntry effectiveEntry) async {
    if (effectiveEntry.platform == CodePlatform.cainiao) {
      context.push('/cainiao-code');
      return;
    }
    if (effectiveEntry.platform == CodePlatform.pinduoduo &&
        !effectiveEntry.hasValue) {
      await context.push('/pdd-code');
      if (!mounted) return;
      await _reloadPddCardToIdentityCode();
      return;
    }
    if (!effectiveEntry.hasValue) {
      LaunchService.openTuxiAlipay(context);
      return;
    }
    Navigator.of(context, rootNavigator: true).push(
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

    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AppBottomSheetScaffold(
              header: Row(
                children: [
                  Expanded(
                    child: Text(
                      '拼多多身份码凭证',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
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
              body: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                          : () async {
                              Navigator.pop(ctx);
                              await context.push('/pdd-login');
                              if (mounted) {
                                await _reloadPddCardToIdentityCode();
                              }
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
                    onChanged: (_) {
                      if (feedback != null) {
                        setModalState(() => feedback = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: '粘贴 cURL 或 AccessToken',
                      hintText:
                          "curl -X POST 'https://mobile.yangkeduo.com/...' -H 'accesstoken: ...'",
                      alignLabelWithHint: true,
                      errorText: feedback,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final clip =
                                  await Clipboard.getData('text/plain');
                              final text = clip?.text?.trim() ?? '';
                              if (text.isNotEmpty) {
                                ctrl.text = text;
                                if (feedback != null) {
                                  setModalState(() => feedback = null);
                                }
                              }
                            },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('从剪贴板粘贴'),
                    ),
                  ),
                ],
              ),
              footer: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (ctrl.text.trim().isEmpty) {
                            setModalState(
                              () => feedback = '请先粘贴 cURL 或 AccessToken',
                            );
                            return;
                          }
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
                      : const Text('保存并立即获取身份码'),
                ),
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

    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AppBottomSheetScaffold(
              header: Row(
                children: [
                  Expanded(
                    child: Text(
                      '兔喜原生动态码（可选）',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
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
              body: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '普通使用推荐直接用「支付宝一键亮兔喜码」（零配置）。若希望在软件内离线风格原生渲染动态码，可粘贴一次 Reqable 抓到的 getSignCode cURL 或纯 unionId。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: p.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '极客绑定步骤：\n1. 微信打开「兔喜生活」小程序进入身份码页\n2. Reqable 抓取 ztwjgateway.zto.com 的 getSignCode 请求并复制 cURL\n3. 粘贴到下方并保存（仅加密存本机，每 20 分钟自动续期）',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: p.textSecondary,
                      ),
                    ),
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
                    onChanged: (_) {
                      if (feedback != null) {
                        setModalState(() => feedback = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: '粘贴 getSignCode cURL 或 unionId',
                      hintText:
                          "curl -X POST 'https://ztwjgateway.zto.com/gateway.do' -H 'x-small-unionid: ...'",
                      alignLabelWithHint: true,
                      errorText: feedback,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final clip =
                                  await Clipboard.getData('text/plain');
                              final text = clip?.text?.trim() ?? '';
                              if (text.isNotEmpty) {
                                ctrl.text = text;
                                if (feedback != null) {
                                  setModalState(() => feedback = null);
                                }
                              }
                            },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('从剪贴板粘贴'),
                    ),
                  ),
                ],
              ),
              footer: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (ctrl.text.trim().isEmpty) {
                            setModalState(
                              () => feedback = '请先粘贴 getSignCode cURL 或 unionId',
                            );
                            return;
                          }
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
    final hasNativeCode = platform != CodePlatform.cainiao && current.hasValue;
    final canRefreshCurrent = platform == CodePlatform.cainiao ||
        platform == CodePlatform.pinduoduo ||
        state.isConfiguredFor(platform);

    return Scaffold(
      appBar: AppBar(
        title: const Text('动态身份码'),
        actions: [
          IconButton(
            tooltip: _brightnessBoosted ? '恢复默认亮度' : '高亮屏幕（便于扫码）',
            icon: Icon(
              _brightnessBoosted
                  ? Icons.brightness_high_rounded
                  : Icons.brightness_medium_outlined,
              color: _brightnessBoosted ? AppColors.warning : null,
            ),
            onPressed: _toggleBrightness,
          ),
          if (hasNativeCode)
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
              tooltip: '兔喜高级绑定',
              icon: const Icon(Icons.key_outlined),
              onPressed: _showTuxiCredentialSheet,
            ),
          if (canRefreshCurrent)
            IconButton(
              tooltip: '刷新身份码',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () async {
                if (platform == CodePlatform.cainiao) {
                  setState(() => _cainiaoNeedsLogin = false);
                  _cainiaoWebController?.reload();
                } else if (platform == CodePlatform.pinduoduo &&
                    !current.hasValue) {
                  final pddCtrl = _pddWebController;
                  if (pddCtrl != null) {
                    final currentUrl = await pddCtrl.currentUrl() ?? '';
                    final hasToken = await PddWebViewSession.syncCookiesAndFlush(
                      controller: pddCtrl,
                    );
                    if (hasToken &&
                        PddWebViewSession.isLoginOrVerifyUrl(currentUrl)) {
                      await pddCtrl.loadRequest(
                        Uri.parse(PddCodeWebViewPage.identityCodeUrl),
                      );
                    } else {
                      await pddCtrl.reload();
                    }
                  }
                } else {
                  final res = await notifier.markRefreshed();
                  if (mounted && res.ok && res.message.isNotEmpty) {
                    _showSnack(res.message);
                  }
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          // 顶部 3 平台 iOS 跟手滑动分段条
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: IosSlidingSegmentedControl(
              labels: state.entries.map((e) => e.title).toList(),
              selectedIndex: state.selectedIndex,
              pageController: _pageController,
              onSelected: _animateToTab,
            ),
          ),

          // 三个平行身份码页：统一卡片框架与等高舞台，支持平滑左右手势滑动切换
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              itemCount: state.entries.length,
              onPageChanged: (index) {
                if (ref.read(identityCodeProvider).selectedIndex != index) {
                  notifier.selectIndex(index);
                }
              },
              itemBuilder: (context, index) {
                final entry = state.entries[index];
                return _buildParallelPlatformPage(
                  p: p,
                  state: state,
                  notifier: notifier,
                  rawEntry: entry,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 拼多多 / 淘宝菜鸟 / 兔喜快递 统一平行页面骨架
  Widget _buildParallelPlatformPage({
    required AppSurfacePalette p,
    required IdentityCodeState state,
    required IdentityCodeNotifier notifier,
    required IdentityCodeEntry rawEntry,
  }) {
    final platform = rawEntry.platform;
    final effective = state.effectiveEntry(rawEntry);
    final token = state.tokenFor(platform);
    final isLoading = state.isLoadingFor(platform);
    final error = state.errorFor(platform);
    final refreshStr = DateFormat('HH:mm:ss')
        .format(token?.issuedAt ?? state.lastRefreshedAt);

    final Widget card;
    if (platform == CodePlatform.cainiao) {
      card = _buildUnifiedCainiaoCard(p: p, rawEntry: rawEntry);
    } else if (platform == CodePlatform.pinduoduo &&
        !effective.hasValue &&
        !isLoading) {
      card = _buildUnifiedPddWebCard(p: p, rawEntry: rawEntry);
    } else if (platform == CodePlatform.tuxi &&
        !effective.hasValue &&
        !isLoading) {
      card = _buildUnifiedTuxiQuickCard(
        p: p,
        rawEntry: rawEntry,
        configured: state.tuxiConfigured,
        error: error,
      );
    } else {
      card = _buildUnifiedNativeCodeCard(
        p: p,
        state: state,
        notifier: notifier,
        rawEntry: rawEntry,
        effective: effective,
        token: token,
        isLoading: isLoading,
        error: error,
        refreshStr: refreshStr,
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        2,
        16,
        TelegramFloatingNavBar.totalBottomInset(context),
      ),
      children: [
        card,
        const SizedBox(height: 14),
        _buildUnifiedActionRow(
          rawEntry: rawEntry,
          effective: effective,
        ),
        const SizedBox(height: 16),
        const PickupCodesCard(),
      ],
    );
  }

  /// 统一顶部标题条 + 等高舞台 + 底部双胶囊骨架
  Widget _buildParallelCardShell({
    required AppSurfacePalette p,
    required Color dotColor,
    required String title,
    required String badgeText,
    required Widget? trailing,
    required Widget stage,
    required String footerLeft,
    required String footerRight,
    VoidCallback? onTap,
    VoidCallback? onDoubleTap,
  }) {
    final isDark = context.isDark;
    return TactileCard(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      borderRadius: 24,
      child: Column(
        children: [
          // 统一高度 Header 行（40px，保证操作按钮舒适热区）
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF123434)
                        : AppColors.accentSoft,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? const Color(0xFF5EEAD4)
                          : AppColors.accent,
                    ),
                  ),
                ),
                const Spacer(),
                if (trailing != null) trailing,
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 统一等高主视觉舞台（384px），左右切换时卡片外框完全齐平
          SizedBox(
            height: _cardStageHeight,
            width: double.infinity,
            child: stage,
          ),
          const SizedBox(height: 12),

          // 统一底部双信息胶囊（34px）
          Row(
            children: [
              Expanded(
                child: _CardMetaPill(text: footerLeft),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _CardMetaPill(text: footerRight),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 卡片 1 & 3（已绑定态）：拼多多 / 兔喜 原生动态身份码
  Widget _buildUnifiedNativeCodeCard({
    required AppSurfacePalette p,
    required IdentityCodeState state,
    required IdentityCodeNotifier notifier,
    required IdentityCodeEntry rawEntry,
    required IdentityCodeEntry effective,
    required DynamicCodeToken? token,
    required bool isLoading,
    required String? error,
    required String refreshStr,
  }) {
    final platform = rawEntry.platform;
    final isPdd = platform == CodePlatform.pinduoduo;

    Widget stageContent;
    if (isLoading && !effective.hasValue) {
      stageContent = Container(
        decoration: BoxDecoration(
          color: context.isDark ? const Color(0xFF111113) : p.canvas,
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 12),
            Text('正在拉取动态身份码…'),
          ],
        ),
      );
    } else if (effective.hasValue) {
      stageContent = Column(
        children: [
          Expanded(
            child: _CodeRenderBox(
              entry: effective,
              onToggleFormat: () => notifier.toggleFormat(platform),
              onCopied: () => _showSnack('已复制身份码'),
            ),
          ),
          if (token != null) ...[
            const SizedBox(height: 10),
            _DynamicCountdownBar(
              token: token,
              isRefreshing: isLoading,
              labelPrefix: isPdd ? '本码有效剩余' : '动态码剩余有效',
              remainingText: _formatRemaining(token.remainingSeconds()),
              subtitle: isPdd ? state.pddMobileDesc : '兔喜生活实时签发',
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            _InlineErrorStrip(
              message: error,
              onAction:
                  isPdd ? _showPddCredentialSheet : _showTuxiCredentialSheet,
            ),
          ],
        ],
      );
    } else {
      stageContent = _UnifiedEmptyStage(
        icon: Icons.qr_code_scanner_rounded,
        iconBg: context.isDark
            ? const Color(0xFF3D1D2E)
            : const Color(0xFFFFEBF0),
        iconColor: const Color(0xFFF43F5E),
        title: state.pddConfigured ? '点击卡片刷新拼多多动态码' : '登录拼多多获取动态身份码',
        subtitle: '软件内手机号验证码登录一次即可自动提取凭证，仅加密存本机',
        primaryLabel: '软件内手机号登录',
        primaryIcon: Icons.login_rounded,
        onPrimary: () => context.push('/pdd-login'),
        secondaryLabel: state.pddConfigured ? '更新凭证' : '或粘贴 cURL',
        onSecondary: _showPddCredentialSheet,
        errorText: error,
      );
    }

    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      badgeText: effective.hasValue
          ? (isPdd ? '实时身份码' : '原生动态码')
          : '待登录',
      trailing: TextButton(
        onPressed: isPdd ? _showPddCredentialSheet : _showTuxiCredentialSheet,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(44, 44),
        ),
        child: Text(
          state.isConfiguredFor(platform) ? '凭证' : '绑定',
          style: const TextStyle(fontSize: 14),
        ),
      ),
      stage: stageContent,
      footerLeft: effective.hasValue
          ? (isLoading ? '正在刷新…' : '更新于 $refreshStr')
          : '仅本机加密保存',
      footerRight: effective.hasValue
          ? '单击刷新 · 双击全屏'
          : (isPdd ? '每 10 分钟自动刷新' : '每 20 分钟自动刷新'),
      onTap: effective.hasValue
          ? () async {
              final res = await notifier.markRefreshed();
              if (mounted && res.ok && res.message.isNotEmpty) {
                _showSnack(res.message);
              }
            }
          : null,
      onDoubleTap: effective.hasValue ? () => _openFullScreen(effective) : null,
    );
  }

  /// 卡片 2：淘宝菜鸟 官方内置 H5 动态身份码（与拼多多/兔喜完全等高平行）
  Widget _buildUnifiedCainiaoCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
  }) {
    final Widget stage;
    if (kIsWeb || _cainiaoWebController == null) {
      stage = Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.isDark ? const Color(0xFF111113) : p.canvas,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          '淘宝菜鸟内置动态身份码需在手机端 App（Android / iOS）中加载展示',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: p.textSecondary),
        ),
      );
    } else {
      stage = ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          color: Colors.white,
          child: Stack(
            children: [
              Column(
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
                      // 仅接管纵向滑动，横向手势留给外层 PageView 平滑切换平台
                      gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                        Factory<VerticalDragGestureRecognizer>(
                          () => VerticalDragGestureRecognizer(),
                        ),
                      },
                    ),
                  ),
                ],
              ),
              if (_cainiaoNeedsLogin)
                Positioned.fill(
                  child: Container(
                    color: Colors.white.withValues(alpha: 0.96),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1E6),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.login_rounded,
                            color: Color(0xFFF97316),
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '登录淘宝后即可展示菜鸟动态身份码',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF141824),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '首次登录后 Cookie 仅加密保存在本机，后续打开免重登',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF5C6475),
                          ),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: _openCainiaoLogin,
                          icon: const Icon(Icons.login_rounded, size: 18),
                          label: const Text('去登录淘宝账号'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      badgeText: '官方内置',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: _openCainiaoLogin,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 44),
            ),
            child: const Text('登录淘宝', style: TextStyle(fontSize: 13.5)),
          ),
          TextButton(
            onPressed: () {
              setState(() => _cainiaoNeedsLogin = false);
              _cainiaoWebController?.loadRequest(Uri.parse(_cainiaoUrl));
            },
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 44),
            ),
            child: const Text('重置', style: TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
      stage: stage,
      footerLeft: 'Cookie 仅存本机',
      footerRight: '登录后免重登 · 支持全屏',
    );
  }

  /// 卡片 1（默认官方内置态）：拼多多官方 H5 动态身份码（与淘宝菜鸟完全等高平行）
  Widget _buildUnifiedPddWebCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
  }) {
    final Widget stage;
    if (kIsWeb || _pddWebController == null) {
      stage = Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.isDark ? const Color(0xFF111113) : p.canvas,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          '拼多多内置动态身份码需在手机端 App（Android / iOS）中加载展示',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: p.textSecondary),
        ),
      );
    } else {
      stage = ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          color: Colors.white,
          child: Column(
            children: [
              if (_pddProgress < 1.0)
                LinearProgressIndicator(
                  value: _pddProgress,
                  minHeight: 2,
                  backgroundColor: Colors.transparent,
                  color: AppColors.primary,
                ),
              Expanded(
                child: WebViewWidget(
                  controller: _pddWebController!,
                  // 仅接管纵向滑动，横向手势留给外层 PageView 平滑切换平台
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
      );
    }

    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      badgeText: '官方内置',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () {
              _pddLoginGuard.markManualLoginStart();
              _pddWebController
                  ?.loadRequest(Uri.parse(PddCodeWebViewPage.loginUrl));
            },
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 44),
            ),
            child: const Text('手机登录', style: TextStyle(fontSize: 13.5)),
          ),
          TextButton(
            onPressed: _reloadPddCardToIdentityCode,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 44),
            ),
            child: const Text('重置', style: TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
      stage: stage,
      footerLeft: 'Cookie 仅存本机',
      footerRight: '登录后免重登 · 支持全屏',
    );
  }

  /// 卡片 3（大众默认零配置态）：兔喜快递 支付宝一秒直达签收码（与前两页完全等高平行）
  Widget _buildUnifiedTuxiQuickCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
    required bool configured,
    required String? error,
  }) {
    final isDark = context.isDark;
    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      badgeText: '支付宝直达',
      trailing: TextButton(
        onPressed: _showTuxiCredentialSheet,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(44, 44),
        ),
        child: Text(
          configured ? '凭证' : '高级绑定',
          style: const TextStyle(fontSize: 14),
        ),
      ),
      stage: _UnifiedEmptyStage(
        icon: Icons.qr_code_2_rounded,
        iconBg: isDark ? const Color(0xFF102A43) : const Color(0xFFE0F2FE),
        iconColor: const Color(0xFF0EA5E9),
        title: '支付宝一键直达兔喜签收码',
        subtitle: '无需抓包与复杂配置，点一下直接拉起支付宝「兔喜生活+」身份码页',
        primaryLabel: '支付宝一键亮兔喜码',
        primaryIcon: Icons.flash_on_rounded,
        onPrimary: () => LaunchService.openTuxiAlipay(context),
        secondaryLabel: configured ? '刷新原生动态码 / 更新凭证' : '极客可选：绑定原生动态码',
        onSecondary: _showTuxiCredentialSheet,
        errorText: error,
      ),
      footerLeft: '零配置 · 开箱即用',
      footerRight: '直达官方签收码页',
    );
  }

  /// 统一底部双操作按钮：
  /// - 已有码 / 菜鸟内置态：左主「全屏亮码」+ 右次「打开原 App」
  /// - 空态 / 直达态（卡片舞台内已含主 CTA）：底部自动降级为双次级辅助入口，消除同屏双主 CTA 冲突
  Widget _buildUnifiedActionRow({
    required IdentityCodeEntry rawEntry,
    required IdentityCodeEntry effective,
  }) {
    final p = context.palette;
    final platform = rawEntry.platform;
    final bool primaryIsFullscreen = platform == CodePlatform.cainiao ||
        platform == CodePlatform.pinduoduo ||
        effective.hasValue;

    final String secondaryLabel = switch (platform) {
      CodePlatform.tuxi => '微信打开兔喜',
      CodePlatform.pinduoduo => '拼多多直达',
      CodePlatform.cainiao => '打开${rawEntry.title}',
    };

    if (primaryIsFullscreen) {
      return Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () => _openFullScreen(effective),
              icon: const Icon(Icons.fullscreen_rounded, size: 19),
              label: const Text('全屏亮码'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: () => _openOriginalApp(platform),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(secondaryLabel),
              style: FilledButton.styleFrom(
                backgroundColor: p.surface,
                foregroundColor: p.textPrimary,
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: () => _openOriginalApp(platform),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(secondaryLabel),
            style: FilledButton.styleFrom(
              backgroundColor: p.surface,
              foregroundColor: p.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: platform == CodePlatform.tuxi
                ? _showTuxiCredentialSheet
                : _showPddCredentialSheet,
            icon: const Icon(Icons.key_rounded, size: 18),
            label: const Text('绑定原生动态码'),
            style: FilledButton.styleFrom(
              backgroundColor: p.surface,
              foregroundColor: p.primary,
            ),
          ),
        ),
      ],
    );
  }
}

class _CardMetaPill extends StatelessWidget {
  const _CardMetaPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(99),
      ),
      alignment: Alignment.center,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: p.textSecondary),
      ),
    );
  }
}

class _UnifiedEmptyStage extends StatelessWidget {
  const _UnifiedEmptyStage({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.errorText,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: BoxDecoration(
        color: context.isDark ? const Color(0xFF111113) : p.canvas,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 28, color: iconColor),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onPrimary,
            icon: Icon(primaryIcon, size: 18),
            label: Text(primaryLabel),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            ),
          ),
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: onSecondary,
              child: Text(
                secondaryLabel!,
                style: TextStyle(fontSize: 12.5, color: p.textSecondary),
              ),
            ),
          ],
          if (errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              errorText!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
            ),
          ],
        ],
      ),
    );
  }
}

class _InlineErrorStrip extends StatelessWidget {
  const _InlineErrorStrip({
    required this.message,
    required this.onAction,
  });

  final String message;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 15,
            color: AppColors.danger,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
            ),
          ),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 36),
            ),
            child: const Text('更新凭证', style: TextStyle(fontSize: 12)),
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
    this.labelPrefix = '动态码剩余有效',
  });

  final DynamicCodeToken token;
  final bool isRefreshing;
  final String remainingText;
  final String subtitle;
  final String labelPrefix;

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
        const SizedBox(height: 5),
        Row(
          children: [
            Text(
              isRefreshing ? '正在自动续期…' : '$labelPrefix $remainingText',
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

/// 条码区在深色模式下依然保持纯白静区底色，保证扫码枪 100% 识别
class _CodeRenderBox extends StatelessWidget {
  const _CodeRenderBox({
    required this.entry,
    this.onToggleFormat,
    this.onCopied,
    this.fullScreen = false,
  });

  final IdentityCodeEntry entry;
  final VoidCallback? onToggleFormat;
  final VoidCallback? onCopied;
  final bool fullScreen;

  static String _formatGrouped(String raw) {
    final cleaned = raw.trim();
    if (cleaned.length <= 12) return cleaned;
    final buf = StringBuffer();
    for (var i = 0; i < cleaned.length; i++) {
      if (i > 0 && i % 4 == 0) buf.write(' ');
      buf.write(cleaned[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final isQr = entry.format == CodeFormat.qrCode;
    final formattedCode = _formatGrouped(entry.codeValue);
    final screenW = MediaQuery.sizeOf(context).width;
    final qrSize = fullScreen ? (screenW * 0.70).clamp(240.0, 310.0) : 188.0;
    final barHeight = fullScreen ? 132.0 : 108.0;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        vertical: fullScreen ? 22 : 14,
        horizontal: 16,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          BarcodeWidget(
            barcode: isQr ? Barcode.qrCode() : Barcode.code128(),
            data: entry.codeValue,
            width: isQr ? qrSize : double.infinity,
            height: isQr ? qrSize : barHeight,
            drawText: false,
            color: Colors.black,
          ),
          const SizedBox(height: 12),
          // 使用 FittedBox 自适应缩放 + 等宽分组显示，避免长码值两端裁切
          GestureDetector(
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: entry.codeValue));
              onCopied?.call();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formattedCode,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    letterSpacing: 0.4,
                    color: Color(0xFF141824),
                  ),
                ),
              ),
            ),
          ),
          if (onToggleFormat != null) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: onToggleFormat,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF5C6475),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(
                isQr ? Icons.view_week_rounded : Icons.qr_code_2_rounded,
                size: 16,
              ),
              label: Text(
                isQr ? '切换为条形码' : '切换为二维码（推荐）',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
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
              _CodeRenderBox(entry: entry, fullScreen: true),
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
