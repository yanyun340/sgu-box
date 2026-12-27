import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/pdd_webview_session.dart';

/// 拼多多官方 H5 动态身份码（内置免重登持久化 WebView）
/// 登录态 Cookie 仅保留在用户手机本地 WebView 容器中，不经过任何第三方服务器
class PddCodeWebViewPage extends StatefulWidget {
  const PddCodeWebViewPage({
    super.key,
    this.initialOpenLogin = false,
  });

  final bool initialOpenLogin;

  static const String identityCodeUrl = PddWebViewSession.identityCodeUrl;
  static const String loginUrl = PddWebViewSession.loginUrl;

  @override
  State<PddCodeWebViewPage> createState() => _PddCodeWebViewPageState();
}

class _PddCodeWebViewPageState extends State<PddCodeWebViewPage> {
  late final WebViewController _controller;
  final PddLoginGuardState _loginGuard = PddLoginGuardState();
  double _progress = 0;
  bool _rotateCodeOnly = false;
  late bool _brightnessBoosted;

  @override
  void initState() {
    super.initState();
    _brightnessBoosted = !widget.initialOpenLogin;
    if (_brightnessBoosted) {
      _boostBrightness();
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(PddWebViewSession.mobileUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onNavigationRequest: (req) async {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 阻止 H5 自动拉起外部拼多多客户端中断网页亮码，仅允许 http/https
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }
            // 仅主框架导航参与登录守卫与 Cookie 跨域名同步，避免子 iframe 误触回跳
            if (!req.isMainFrame) {
              return NavigationDecision.navigate;
            }

            final isTargetLogin = PddWebViewSession.isLoginOrVerifyUrl(req.url);
            // 离开登录页前往目标页前，或登录刚完成疑似被回跳登录页前，先同步跨域名 Cookie 至 api.pinduoduo.com
            bool hasToken = false;
            if (!isTargetLogin || _loginGuard.wasInLoginFlow) {
              hasToken = await PddWebViewSession.syncCookiesAndFlush(
                controller: _controller,
              );
            } else {
              hasToken = await PddWebViewSession.syncCookiesAndFlush();
            }

            final action = _loginGuard.evaluateNavigation(
              targetUrl: req.url,
              hasSyncedToken: hasToken,
            );
            if (action == PddNavigationAction.redirectToIdentityCode ||
                action == PddNavigationAction.recoverToIdentityCode) {
              await _controller.loadRequest(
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
                controller: _controller,
              );
              await _applyCodeOrientation();
              Future<void>.delayed(const Duration(milliseconds: 450), () {
                if (!mounted) return;
                _applyCodeOrientation();
              });
            }
          },
        ),
      );

    _initAndLoad();
  }

  Future<void> _initAndLoad() async {
    await PddWebViewSession.configureController(_controller);
    await PddWebViewSession.syncCookiesAndFlush();
    if (!mounted) return;
    if (widget.initialOpenLogin) {
      _loginGuard.markManualLoginStart();
      await _controller.loadRequest(Uri.parse(PddCodeWebViewPage.loginUrl));
    } else {
      await _controller
          .loadRequest(Uri.parse(PddCodeWebViewPage.identityCodeUrl));
    }
  }

  Future<void> _applyCodeOrientation() async {
    await PddWebViewSession.applyHorizontalCodeLayout(
      _controller,
      horizontal: !_rotateCodeOnly,
      enlarged: true,
    );
  }

  Future<void> _openLoginPage() async {
    _loginGuard.markManualLoginStart();
    await _controller.loadRequest(Uri.parse(PddCodeWebViewPage.loginUrl));
  }

  Future<void> _openIdentityCodePage() async {
    await PddWebViewSession.syncCookiesAndFlush(controller: _controller);
    await _controller.loadRequest(
      Uri.parse(PddCodeWebViewPage.identityCodeUrl),
    );
  }

  Future<void> _refreshSmart() async {
    final currentUrl = await _controller.currentUrl() ?? '';
    final hasToken =
        await PddWebViewSession.syncCookiesAndFlush(controller: _controller);
    if (hasToken && PddWebViewSession.isLoginOrVerifyUrl(currentUrl)) {
      await _controller.loadRequest(
        Uri.parse(PddCodeWebViewPage.identityCodeUrl),
      );
      return;
    }
    await _controller.reload();
  }

  @override
  void dispose() {
    _restoreBrightness();
    super.dispose();
  }

  Future<void> _toggleCodeRotation() async {
    HapticFeedback.selectionClick();
    setState(() => _rotateCodeOnly = !_rotateCodeOnly);
    await _applyCodeOrientation();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('拼多多身份码'),
        actions: [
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
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshSmart,
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            onSelected: (action) {
              switch (action) {
                case 'rotate':
                  _toggleCodeRotation();
                case 'login':
                  _openLoginPage();
                case 'code':
                  _openIdentityCodePage();
                case 'open_app':
                  LaunchService.openPinduoduoIdentityCode(context);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'rotate',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.screen_rotation_alt_rounded,
                    size: 20,
                    color: _rotateCodeOnly ? AppColors.primary : null,
                  ),
                  title: Text(_rotateCodeOnly ? '还原横向码区' : '仅旋转码区'),
                ),
              ),
              const PopupMenuItem(
                value: 'login',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.login_rounded, size: 20),
                  title: Text('登录拼多多账号'),
                ),
              ),
              const PopupMenuItem(
                value: 'code',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.qr_code_2_rounded, size: 20),
                  title: Text('回到身份码页'),
                ),
              ),
              const PopupMenuItem(
                value: 'open_app',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.open_in_new_rounded, size: 20),
                  title: Text('直达拼多多 App'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_progress < 1.0)
            LinearProgressIndicator(
              value: _progress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: AppColors.primary,
            ),
          Expanded(
            child: WebViewWidget(controller: _controller),
          ),
        ],
      ),
    );
  }
}
