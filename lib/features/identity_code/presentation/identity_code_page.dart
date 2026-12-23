import 'dart:async';
import 'dart:convert';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/ios_segmented_control.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../../timetable/data/importers/timetable_file_picker.dart';
import '../data/pdd_webview_session.dart';
import '../data/tuxi_dynamic_code_provider.dart';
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
  static const _taobaoStationUrl = LaunchService.taobaoStationIdentityCodeUrl;
  static const _taobaoLoginUrl = LaunchService.taobaoStationLoginUrl;
  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// 三个平台共享同一紧凑视觉舞台高度，左右滑动切换时保持完全平行、零高度跳动
  static const double _cardStageHeight = 356;

  late final PageController _pageController;
  final NativeTimetableFilePicker _filePicker =
      const NativeTimetableFilePicker();
  Timer? _countdownTimer;
  WebViewController? _cainiaoWebController;
  double _cainiaoProgress = 0;
  bool _cainiaoNeedsLogin = false;
  WebViewController? _pddWebController;
  final PddLoginGuardState _pddLoginGuard = PddLoginGuardState();
  double _pddProgress = 0;
  bool _brightnessBoosted = false;
  bool _manualLandscape = false;

  @override
  void initState() {
    super.initState();
    final initialIdx = ref.read(identityCodeProvider).selectedIndex;
    _pageController = PageController(initialPage: initialIdx);

    if (!kIsWeb) {
      final taobaoController = WebViewController()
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
        );
      _cainiaoWebController = taobaoController;
      _initTaobaoWebView(taobaoController);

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 切换底部导航离开身份码页时，自动恢复竖屏与默认亮度，避免影响其它页面
    if (!TickerMode.valuesOf(context).enabled) {
      if (_manualLandscape) {
        _manualLandscape = false;
        _restoreOrientation();
      }
      if (_brightnessBoosted) {
        _brightnessBoosted = false;
        _restoreBrightness();
      }
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _pageController.dispose();
    _restoreOrientation();
    _restoreBrightness();
    super.dispose();
  }

  Future<void> _initTaobaoWebView(WebViewController controller) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        final cookiePlatform = WebViewCookieManager().platform;
        if (cookiePlatform is AndroidWebViewCookieManager) {
          await cookiePlatform.setAcceptThirdPartyCookies(platform, true);
        }
        await platform.setUseWideViewPort(true);
      }
    }
    if (!mounted) return;
    await controller.loadRequest(Uri.parse(_taobaoStationUrl));
  }

  Future<void> _toggleManualLandscape() async {
    HapticFeedback.selectionClick();
    final next = !_manualLandscape;
    setState(() => _manualLandscape = next);
    try {
      await SystemChrome.setPreferredOrientations(
        next
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [DeviceOrientation.portraitUp],
      );
      if (!next) {
        await SystemChrome.setPreferredOrientations(const []);
      }
    } catch (_) {}
  }

  Future<void> _restoreOrientation() async {
    try {
      await SystemChrome.setPreferredOrientations(const []);
    } catch (_) {}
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
        LaunchService.openTaobaoIdentityCode(context);
      case CodePlatform.tuxi:
        LaunchService.openTuxiWeChat(context);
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
    bool importingFile = false;
    String? feedback;
    TuxiCredentials? previewCreds;

    void refreshPreview(String raw) {
      final parsed = TuxiCredentials.parseFromRawInput(raw);
      previewCreds = parsed.isValid ? parsed : null;
    }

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
                      '兔喜凭证提取助手',
                      style: TextStyle(
                        fontSize: 17.5,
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
                        '清除',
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
                    '1. 复制过滤域名并在抓包工具中捕获「兔喜生活」身份码页请求：',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionChip(
                        avatar: Icon(
                          Icons.copy_rounded,
                          size: 15,
                          color: p.primary,
                        ),
                        label: const Text(
                          TuxiCredentials.captureFilterHost,
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                        ),
                        onPressed: () async {
                          await Clipboard.setData(
                            const ClipboardData(
                              text: TuxiCredentials.captureFilterHost,
                            ),
                          );
                          if (mounted) _showSnack('已复制过滤域名，可粘贴到抓包工具过滤栏');
                        },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                        label: const Text('微信兔喜', style: TextStyle(fontSize: 12)),
                        onPressed: () => LaunchService.openTuxiWeChat(context),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.flash_on_rounded, size: 15),
                        label: const Text('支付宝兔喜', style: TextStyle(fontSize: 12)),
                        onPressed: () => LaunchService.openTuxiAlipay(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '2. 剪贴板一键识别或导入 .har / .txt 抓包文件（支持 cURL / Raw HTTP / HAR / JSON）：',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: saving || importingFile
                              ? null
                              : () async {
                                  final clip =
                                      await Clipboard.getData('text/plain');
                                  final text = clip?.text?.trim() ?? '';
                                  if (text.isEmpty) {
                                    setModalState(
                                      () => feedback = '剪贴板为空，请先复制抓包请求',
                                    );
                                    return;
                                  }
                                  ctrl.text = text;
                                  setModalState(() {
                                    feedback = null;
                                    refreshPreview(text);
                                    if (previewCreds == null) {
                                      feedback = '未在剪贴板中识别到 unionId，请确认已复制 getSignCode 请求';
                                    }
                                  });
                                },
                          icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                          label: const Text('识别剪贴板'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: saving || importingFile
                              ? null
                              : () async {
                                  setModalState(() {
                                    importingFile = true;
                                    feedback = null;
                                  });
                                  try {
                                    final picked = await _filePicker.pickFile(
                                      allowedExtensions: const [
                                        'har',
                                        'json',
                                        'txt',
                                        'log',
                                      ],
                                    );
                                    if (picked == null) return;
                                    final content = utf8.decode(
                                      picked.bytes,
                                      allowMalformed: true,
                                    );
                                    final parsed =
                                        TuxiCredentials.parseFromRawInput(
                                      content,
                                    );
                                    if (!ctx.mounted) return;
                                    if (parsed.isValid) {
                                      ctrl.text = content.length > 4000
                                          ? jsonEncode({
                                              'unionId': parsed.unionId,
                                              if (parsed.smallUnionId.isNotEmpty)
                                                'x-small-unionid':
                                                    parsed.smallUnionId,
                                            })
                                          : content;
                                      setModalState(() {
                                        previewCreds = parsed;
                                        feedback = null;
                                      });
                                    } else {
                                      setModalState(() {
                                        feedback =
                                            '文件「${picked.name}」中未找到 getSignCode / unionId';
                                      });
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setModalState(
                                        () => feedback = e.toString(),
                                      );
                                    }
                                  } finally {
                                    if (ctx.mounted) {
                                      setModalState(
                                        () => importingFile = false,
                                      );
                                    }
                                  }
                                },
                          icon: importingFile
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.file_open_outlined, size: 16),
                          label: const Text('导入 .har/.txt'),
                        ),
                      ),
                    ],
                  ),
                  if (previewCreds != null) ...[
                    const SizedBox(height: 10),
                    _SavedBadge(
                      text:
                          '已解析（${previewCreds!.detectedFormat}）：${previewCreds!.maskedUnionId}'
                          '${previewCreds!.smallUnionId.isNotEmpty ? ' · 含 x-small-unionid' : ''}',
                    ),
                  ] else if (state.tuxiConfigured) ...[
                    const SizedBox(height: 10),
                    _SavedBadge(text: '当前已绑定：${state.tuxiMaskedUnionId}'),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    maxLines: 3,
                    minLines: 2,
                    onChanged: (v) {
                      setModalState(() {
                        feedback = null;
                        refreshPreview(v);
                      });
                    },
                    decoration: InputDecoration(
                      labelText: '或手动粘贴 cURL / Raw HTTP / unionId',
                      alignLabelWithHint: true,
                      errorText: feedback,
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
                              () => feedback = '请先识别剪贴板、导入抓包文件或粘贴内容',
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
                      : const Text('保存并获取动态码'),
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

    Future<void> handleRefresh() async {
      if (platform == CodePlatform.cainiao) {
        setState(() => _cainiaoNeedsLogin = false);
        _cainiaoWebController?.reload();
      } else if (platform == CodePlatform.pinduoduo && !current.hasValue) {
        final pddCtrl = _pddWebController;
        if (pddCtrl != null) {
          final currentUrl = await pddCtrl.currentUrl() ?? '';
          final hasToken = await PddWebViewSession.syncCookiesAndFlush(
            controller: pddCtrl,
          );
          if (hasToken && PddWebViewSession.isLoginOrVerifyUrl(currentUrl)) {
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
    }

    return OrientationBuilder(
      builder: (context, orientation) {
        final isLandscape = orientation == Orientation.landscape;

        if (isLandscape) {
          return Scaffold(
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    // 左侧紧凑控制台：平台切换 + 极简常用操作
                    SizedBox(
                      width: 148,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < state.entries.length; i++) ...[
                            if (i > 0) const SizedBox(height: 6),
                            _LandscapePlatformButton(
                              entry: state.entries[i],
                              selected: state.selectedIndex == i,
                              onTap: () => notifier.selectIndex(i),
                            ),
                          ],
                          const Spacer(),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _LandscapeIconChip(
                                tooltip: '切回竖屏',
                                icon: Icons.stay_current_portrait_rounded,
                                active: _manualLandscape,
                                onTap: _toggleManualLandscape,
                              ),
                              _LandscapeIconChip(
                                tooltip: _brightnessBoosted ? '恢复亮度' : '高亮屏幕',
                                icon: _brightnessBoosted
                                    ? Icons.brightness_high_rounded
                                    : Icons.brightness_medium_outlined,
                                active: _brightnessBoosted,
                                onTap: _toggleBrightness,
                              ),
                              if (hasNativeCode)
                                _LandscapeIconChip(
                                  tooltip: rawCurrent.format ==
                                          CodeFormat.barcode128
                                      ? '切二维码'
                                      : '切条形码',
                                  icon: rawCurrent.format ==
                                          CodeFormat.barcode128
                                      ? Icons.qr_code_2_rounded
                                      : Icons.view_week_rounded,
                                  onTap: () => notifier.toggleFormat(platform),
                                ),
                              if (canRefreshCurrent)
                                _LandscapeIconChip(
                                  tooltip: '刷新',
                                  icon: Icons.refresh_rounded,
                                  onTap: handleRefresh,
                                ),
                              if (platform == CodePlatform.tuxi)
                                _LandscapeIconChip(
                                  tooltip: '凭证提取助手',
                                  icon: Icons.key_outlined,
                                  onTap: _showTuxiCredentialSheet,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => _openOriginalApp(platform),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 36),
                            ),
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: Text(
                              switch (platform) {
                                CodePlatform.pinduoduo => '拼多多直达',
                                CodePlatform.cainiao => '淘宝直达',
                                CodePlatform.tuxi => '微信兔喜',
                              },
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    // 右侧全宽纯码舞台：零多余文字干扰
                    Expanded(
                      child: _buildLandscapeStage(
                        p: p,
                        state: state,
                        notifier: notifier,
                        rawEntry: rawCurrent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text('身份码'),
            actions: [
              IconButton(
                tooltip: _manualLandscape ? '切回竖屏' : '横屏显示',
                icon: Icon(
                  _manualLandscape
                      ? Icons.stay_current_portrait_rounded
                      : Icons.stay_current_landscape_rounded,
                ),
                onPressed: _toggleManualLandscape,
              ),
              IconButton(
                tooltip: _brightnessBoosted ? '恢复默认亮度' : '高亮屏幕',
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
                  tooltip: '兔喜凭证提取助手',
                  icon: const Icon(Icons.key_outlined),
                  onPressed: _showTuxiCredentialSheet,
                ),
              if (canRefreshCurrent)
                IconButton(
                  tooltip: '刷新身份码',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: handleRefresh,
                ),
            ],
          ),
          body: Column(
            children: [
              // 顶部 3 平台 iOS 跟手滑动分段条
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: IosSlidingSegmentedControl(
                  labels: state.entries.map((e) => e.title).toList(),
                  selectedIndex: state.selectedIndex,
                  pageController: _pageController,
                  onSelected: _animateToTab,
                ),
              ),

              // 三个平行身份码页：统一极简卡片与等高舞台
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
      },
    );
  }

  /// 横屏专属全宽主舞台（零多余文字）
  Widget _buildLandscapeStage({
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

    if (platform == CodePlatform.cainiao) {
      return _buildTaobaoWebStage(p: p, compact: true);
    }
    if (platform == CodePlatform.pinduoduo && !effective.hasValue && !isLoading) {
      return _buildPddWebStage(p: p);
    }
    if (platform == CodePlatform.tuxi && !effective.hasValue && !isLoading) {
      return _buildTuxiQuickStage(
        p: p,
        configured: state.tuxiConfigured,
        error: error,
      );
    }
    if (isLoading && !effective.hasValue) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.center,
        child: const CircularProgressIndicator(strokeWidth: 2.5),
      );
    }
    return GestureDetector(
      onDoubleTap: effective.hasValue ? () => _openFullScreen(effective) : null,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Column(
          children: [
            Expanded(
              child: _CodeRenderBox(
                entry: effective,
                landscapeStage: true,
                onCopied: () => _showSnack('已复制身份码'),
              ),
            ),
            if (token != null) ...[
              const SizedBox(height: 6),
              _DynamicCountdownBar(
                token: token,
                isRefreshing: isLoading,
                labelPrefix: '剩余',
                remainingText: _formatRemaining(token.remainingSeconds()),
                subtitle: '',
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 拼多多 / 淘宝驿站 / 兔喜快递 统一极简页面骨架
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
        const SizedBox(height: 12),
        _buildUnifiedActionRow(
          rawEntry: rawEntry,
          effective: effective,
        ),
        const SizedBox(height: 12),
        const PickupCodesCard(
          collapsible: true,
          initiallyExpanded: false,
        ),
      ],
    );
  }

  /// 极简顶部标题条 + 等高码区舞台（去除角标与底部冗余提示胶囊）
  Widget _buildParallelCardShell({
    required AppSurfacePalette p,
    required Color dotColor,
    required String title,
    required Widget? trailing,
    required Widget stage,
    VoidCallback? onTap,
    VoidCallback? onDoubleTap,
  }) {
    return TactileCard(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      borderRadius: 22,
      child: Column(
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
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
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const Spacer(),
                if (trailing != null) trailing,
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: _cardStageHeight,
            width: double.infinity,
            child: stage,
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
        child: const CircularProgressIndicator(strokeWidth: 2.5),
      );
    } else if (effective.hasValue) {
      stageContent = Column(
        children: [
          Expanded(
            child: _CodeRenderBox(
              entry: effective,
              onCopied: () => _showSnack('已复制身份码'),
            ),
          ),
          if (token != null) ...[
            const SizedBox(height: 8),
            _DynamicCountdownBar(
              token: token,
              isRefreshing: isLoading,
              labelPrefix: '剩余',
              remainingText: _formatRemaining(token.remainingSeconds()),
              subtitle: isPdd ? state.pddMobileDesc : '',
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 6),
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
        title: '登录拼多多',
        subtitle: '',
        primaryLabel: '手机号登录',
        primaryIcon: Icons.login_rounded,
        onPrimary: () => context.push('/pdd-login'),
        secondaryLabel: '凭证设置',
        onSecondary: _showPddCredentialSheet,
        errorText: error,
      );
    }

    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      trailing: TextButton(
        onPressed: isPdd ? _showPddCredentialSheet : _showTuxiCredentialSheet,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(40, 36),
        ),
        child: Text(
          state.isConfiguredFor(platform) ? '凭证' : '绑定',
          style: const TextStyle(fontSize: 13.5),
        ),
      ),
      stage: stageContent,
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

  Widget _buildTaobaoWebStage({
    required AppSurfacePalette p,
    bool compact = false,
  }) {
    if (kIsWeb || _cainiaoWebController == null) {
      return Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.isDark ? const Color(0xFF111113) : p.canvas,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          '请在手机端查看淘宝驿站身份码',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: p.textSecondary),
        ),
      );
    }
    return ClipRRect(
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
                  padding: EdgeInsets.all(compact ? 14 : 20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        '登录淘宝后展示驿站身份码',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF141824),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: _openCainiaoLogin,
                        icon: const Icon(Icons.login_rounded, size: 17),
                        label: const Text('登录淘宝'),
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

  /// 卡片 2：淘宝内置菜鸟驿站身份码（彻底移除旧版独立菜鸟页）
  Widget _buildUnifiedCainiaoCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
  }) {
    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: _openCainiaoLogin,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(40, 36),
            ),
            child: const Text('登录', style: TextStyle(fontSize: 13.5)),
          ),
          TextButton(
            onPressed: () {
              setState(() => _cainiaoNeedsLogin = false);
              _cainiaoWebController?.loadRequest(Uri.parse(_taobaoStationUrl));
            },
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(40, 36),
            ),
            child: const Text('重置', style: TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
      stage: _buildTaobaoWebStage(p: p),
    );
  }

  Widget _buildPddWebStage({required AppSurfacePalette p}) {
    if (kIsWeb || _pddWebController == null) {
      return Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.isDark ? const Color(0xFF111113) : p.canvas,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          '请在手机端查看拼多多身份码',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: p.textSecondary),
        ),
      );
    }
    return ClipRRect(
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

  /// 卡片 1（默认官方内置态）：拼多多官方 H5 动态身份码
  Widget _buildUnifiedPddWebCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
  }) {
    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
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
              minimumSize: const Size(40, 36),
            ),
            child: const Text('登录', style: TextStyle(fontSize: 13.5)),
          ),
          TextButton(
            onPressed: _reloadPddCardToIdentityCode,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(40, 36),
            ),
            child: const Text('重置', style: TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
      stage: _buildPddWebStage(p: p),
    );
  }

  Widget _buildTuxiQuickStage({
    required AppSurfacePalette p,
    required bool configured,
    required String? error,
  }) {
    final isDark = context.isDark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111113) : p.canvas,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF102A43) : const Color(0xFFE0F2FE),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.qr_code_2_rounded,
              size: 26,
              color: Color(0xFF0EA5E9),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => LaunchService.openTuxiAlipay(context),
                  icon: const Icon(Icons.flash_on_rounded, size: 17),
                  label: const Text('支付宝直达'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => LaunchService.openTuxiWeChat(context),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                  label: const Text('微信直达'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _showTuxiCredentialSheet,
            icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
            label: Text(
              configured ? '凭证提取助手 / 刷新动态码' : '内置动态码（凭证提取助手）',
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 4),
            Text(
              error,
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

  /// 卡片 3（三通道一体）：兔喜快递（支付宝直达 + 微信直达 + 凭证提取助手绑定原生动态码）
  Widget _buildUnifiedTuxiQuickCard({
    required AppSurfacePalette p,
    required IdentityCodeEntry rawEntry,
    required bool configured,
    required String? error,
  }) {
    return _buildParallelCardShell(
      p: p,
      dotColor: rawEntry.dotColor,
      title: rawEntry.title,
      trailing: TextButton(
        onPressed: _showTuxiCredentialSheet,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(40, 36),
        ),
        child: Text(
          configured ? '凭证' : '提取助手',
          style: const TextStyle(fontSize: 13.5),
        ),
      ),
      stage: _buildTuxiQuickStage(
        p: p,
        configured: configured,
        error: error,
      ),
    );
  }

  /// 统一底部双操作按钮：左「横屏亮码」+ 右「原 App 直达」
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
      CodePlatform.tuxi => '微信兔喜',
      CodePlatform.pinduoduo => '拼多多直达',
      CodePlatform.cainiao => '淘宝直达',
    };

    if (primaryIsFullscreen) {
      return Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () => _openFullScreen(effective),
              icon: const Icon(Icons.stay_current_landscape_rounded, size: 18),
              label: const Text('横屏亮码'),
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
            onPressed: () => LaunchService.openTuxiAlipay(context),
            icon: const Icon(Icons.flash_on_rounded, size: 18),
            label: const Text('支付宝亮码'),
            style: FilledButton.styleFrom(
              backgroundColor: p.surface,
              foregroundColor: p.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: _showTuxiCredentialSheet,
            icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
            label: const Text('凭证提取助手'),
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

class _LandscapePlatformButton extends StatelessWidget {
  const _LandscapePlatformButton({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final IdentityCodeEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? p.primarySoft : p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? p.primary.withValues(alpha: 0.45) : p.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: entry.dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? p.primary : p.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LandscapeIconChip extends StatelessWidget {
  const _LandscapeIconChip({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 40,
          height: 36,
          decoration: BoxDecoration(
            color: active ? p.primarySoft : p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: Icon(
            icon,
            size: 18,
            color: active ? p.primary : p.textSecondary,
          ),
        ),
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
    this.onCopied,
    this.fullScreen = false,
    this.landscapeStage = false,
  });

  final IdentityCodeEntry entry;
  final VoidCallback? onCopied;
  final bool fullScreen;
  final bool landscapeStage;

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
    final size = MediaQuery.sizeOf(context);
    final shortSide = size.width < size.height ? size.width : size.height;
    final qrSize = fullScreen
        ? (shortSide * 0.62).clamp(180.0, 260.0)
        : (landscapeStage ? (shortSide * 0.48).clamp(140.0, 200.0) : 196.0);
    final barHeight = fullScreen
        ? (shortSide * 0.44).clamp(116.0, 176.0)
        : (landscapeStage ? 118.0 : 114.0);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        vertical: fullScreen ? 16 : 12,
        horizontal: fullScreen ? 28 : 16,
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
                  style: TextStyle(
                    fontSize: fullScreen ? 16 : 13.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    letterSpacing: 0.6,
                    color: const Color(0xFF141824),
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

/// 沉浸式横屏全屏亮码页（进入自动横屏 + 高亮，零多余文字干扰，退出自动恢复）
class _FullScreenCodePage extends StatefulWidget {
  const _FullScreenCodePage({required this.entry});

  final IdentityCodeEntry entry;

  @override
  State<_FullScreenCodePage> createState() => _FullScreenCodePageState();
}

class _FullScreenCodePageState extends State<_FullScreenCodePage> {
  late CodeFormat _format;
  bool _landscape = true;

  @override
  void initState() {
    super.initState();
    _format = widget.entry.format;
    _applyOrientation(landscape: true);
    _boostBrightness();
  }

  @override
  void dispose() {
    _restoreOrientation();
    _restoreBrightness();
    super.dispose();
  }

  Future<void> _applyOrientation({required bool landscape}) async {
    try {
      await SystemChrome.setPreferredOrientations(
        landscape
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [DeviceOrientation.portraitUp],
      );
    } catch (_) {}
  }

  Future<void> _restoreOrientation() async {
    try {
      await SystemChrome.setPreferredOrientations(const []);
    } catch (_) {}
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

  @override
  Widget build(BuildContext context) {
    final displayEntry = widget.entry.copyWith(format: _format);
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: _landscape ? 620 : 420,
                ),
                child: _CodeRenderBox(
                  entry: displayEntry,
                  fullScreen: true,
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                tooltip: '返回',
                icon: const Icon(
                  Icons.arrow_back_rounded,
                  color: Color(0xFF141824),
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _format == CodeFormat.barcode128
                        ? '切换为二维码'
                        : '切换为条形码',
                    icon: Icon(
                      _format == CodeFormat.barcode128
                          ? Icons.qr_code_2_rounded
                          : Icons.view_week_rounded,
                      color: const Color(0xFF141824),
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _format = _format == CodeFormat.barcode128
                            ? CodeFormat.qrCode
                            : CodeFormat.barcode128;
                      });
                    },
                  ),
                  IconButton(
                    tooltip: _landscape ? '切回竖屏' : '横屏显示',
                    icon: Icon(
                      _landscape
                          ? Icons.stay_current_portrait_rounded
                          : Icons.stay_current_landscape_rounded,
                      color: const Color(0xFF141824),
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      final next = !_landscape;
                      setState(() => _landscape = next);
                      _applyOrientation(landscape: next);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
