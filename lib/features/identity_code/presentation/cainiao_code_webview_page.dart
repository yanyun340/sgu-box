import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';

/// 淘宝内置菜鸟驿站动态身份码（横屏亮码 + 免重登持久化 WebView）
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
  late bool _landscape;
  bool _brightnessBoosted = true;
  bool _userManualOrientation = false;

  static bool _isLoginUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('login.m.taobao.com') ||
        lower.contains('login.taobao.com') ||
        lower.contains('passport.taobao.com');
  }

  @override
  void initState() {
    super.initState();
    _landscape = !widget.initialOpenLogin;
    _applyOrientation(landscape: _landscape);
    _boostBrightness();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_mobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted || _userManualOrientation) return;
            final shouldLandscape = !_isLoginUrl(url);
            if (shouldLandscape != _landscape) {
              setState(() => _landscape = shouldLandscape);
              _applyOrientation(landscape: shouldLandscape);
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

  Future<void> _toggleLandscape() async {
    HapticFeedback.selectionClick();
    final next = !_landscape;
    _userManualOrientation = true;
    setState(() => _landscape = next);
    await _applyOrientation(landscape: next);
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
    _userManualOrientation = false;
    if (_landscape) {
      setState(() => _landscape = false);
      await _applyOrientation(landscape: false);
    }
    await _controller.loadRequest(
      Uri.parse(CainiaoCodeWebViewPage.taobaoLoginUrl),
    );
  }

  Future<void> _openCodePage() async {
    _userManualOrientation = false;
    if (!_landscape) {
      setState(() => _landscape = true);
      await _applyOrientation(landscape: true);
    }
    await _controller.loadRequest(
      Uri.parse(CainiaoCodeWebViewPage.identityCodeUrl),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: _landscape ? 44 : kToolbarHeight,
        title: const Text('淘宝驿站身份码'),
        actions: [
          IconButton(
            tooltip: _landscape ? '切回竖屏' : '横屏显示',
            icon: Icon(
              _landscape
                  ? Icons.stay_current_portrait_rounded
                  : Icons.stay_current_landscape_rounded,
            ),
            onPressed: _toggleLandscape,
          ),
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
          TextButton(
            onPressed: _openLoginPage,
            child: const Text('登录'),
          ),
          IconButton(
            tooltip: '回到身份码',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: _openCodePage,
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _controller.reload(),
          ),
          IconButton(
            tooltip: '直达淘宝驿站身份码',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () => LaunchService.openTaobaoIdentityCode(context),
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
