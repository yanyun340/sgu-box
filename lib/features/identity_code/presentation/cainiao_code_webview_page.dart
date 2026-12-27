import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';

/// 淘宝内置菜鸟驿站动态身份码（竖屏大码展示 + 可选仅旋转码区 + 免重登持久化 WebView）
/// 登录态 Cookie 仅保留在用户手机本地 WebView 容器中，不经过任何第三方服务器
class CainiaoCodeWebViewPage extends StatefulWidget {
  const CainiaoCodeWebViewPage({
    super.key,
    this.initialOpenLogin = false,
  });

  final bool initialOpenLogin;

  static const String identityCodeUrl =
      LaunchService.taobaoStationIdentityCodeUrl;
  static const String taobaoLoginUrl = LaunchService.taobaoStationLoginUrl;

  @override
  State<CainiaoCodeWebViewPage> createState() => _CainiaoCodeWebViewPageState();
}

class _CainiaoCodeWebViewPageState extends State<CainiaoCodeWebViewPage> {
  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  double _progress = 0;
  bool _rotateCodeOnly = false;
  bool _onLoginPage = false;
  late bool _brightnessBoosted;

  static bool _isLoginUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('login.m.taobao.com') ||
        lower.contains('login.taobao.com') ||
        lower.contains('passport.taobao.com');
  }

  @override
  void initState() {
    super.initState();
    _onLoginPage = widget.initialOpenLogin;
    _brightnessBoosted = !widget.initialOpenLogin;
    if (_brightnessBoosted) {
      _boostBrightness();
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_mobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted) return;
            final isLogin = _isLoginUrl(url);
            if (isLogin != _onLoginPage) {
              setState(() => _onLoginPage = isLogin);
            }
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 阻止 H5 强行拉起外部 App 中断网页亮码，仅允许 http/https
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );
    _initAndLoad();
  }

  Future<void> _initAndLoad() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final platform = _controller.platform;
      if (platform is AndroidWebViewController) {
        final cookiePlatform = WebViewCookieManager().platform;
        if (cookiePlatform is AndroidWebViewCookieManager) {
          await cookiePlatform.setAcceptThirdPartyCookies(platform, true);
        }
        await platform.setUseWideViewPort(true);
      }
    }
    if (!mounted) return;
    await _controller.loadRequest(
      Uri.parse(
        widget.initialOpenLogin
            ? CainiaoCodeWebViewPage.taobaoLoginUrl
            : CainiaoCodeWebViewPage.identityCodeUrl,
      ),
    );
  }

  @override
  void dispose() {
    _restoreBrightness();
    super.dispose();
  }

  void _toggleCodeRotation() {
    HapticFeedback.selectionClick();
    setState(() => _rotateCodeOnly = !_rotateCodeOnly);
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

  Future<void> _openLoginPage() async {
    if (_rotateCodeOnly || !_onLoginPage) {
      setState(() {
        _rotateCodeOnly = false;
        _onLoginPage = true;
      });
    }
    await _controller.loadRequest(
      Uri.parse(CainiaoCodeWebViewPage.taobaoLoginUrl),
    );
  }

  Future<void> _openCodePage() async {
    if (_onLoginPage) {
      setState(() => _onLoginPage = false);
    }
    await _controller.loadRequest(
      Uri.parse(CainiaoCodeWebViewPage.identityCodeUrl),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveRotate = _rotateCodeOnly && !_onLoginPage;
    return Scaffold(
      appBar: AppBar(
        title: const Text('淘宝驿站身份码'),
        actions: [
          IconButton(
            tooltip: _brightnessBoosted ? '恢复亮度' : '高亮屏幕',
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
            onPressed: () => _controller.reload(),
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            onSelected: (action) {
              switch (action) {
                case 'rotate':
                  if (!_onLoginPage) _toggleCodeRotation();
                case 'login':
                  _openLoginPage();
                case 'code':
                  _openCodePage();
                case 'open_app':
                  LaunchService.openTaobaoIdentityCode(context);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'rotate',
                enabled: !_onLoginPage,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.screen_rotation_alt_rounded,
                    size: 20,
                    color: effectiveRotate ? AppColors.primary : null,
                  ),
                  title: Text(effectiveRotate ? '还原横向码区' : '仅旋转码区'),
                ),
              ),
              const PopupMenuItem(
                value: 'login',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.login_rounded, size: 20),
                  title: Text('登录淘宝账号'),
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
                  title: Text('直达淘宝 App'),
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
            child: RotatedBox(
              quarterTurns: effectiveRotate ? 1 : 0,
              child: WebViewWidget(controller: _controller),
            ),
          ),
        ],
      ),
    );
  }
}
