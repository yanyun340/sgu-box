import 'package:flutter/material.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';

/// 淘宝 / 菜鸟驿站官方 H5 动态身份码（内置免重登持久化 WebView）
/// 登录态 Cookie 仅保留在用户手机本地 WebView 容器中，不经过任何第三方服务器
class CainiaoCodeWebViewPage extends StatefulWidget {
  const CainiaoCodeWebViewPage({super.key});

  @override
  State<CainiaoCodeWebViewPage> createState() => _CainiaoCodeWebViewPageState();
}

class _CainiaoCodeWebViewPageState extends State<CainiaoCodeWebViewPage> {
  static const _identityCodeUrl =
      'https://page.cainiao.com/cn-app-web/identity-code/index.html#/?source=&bizEntry=TAOBAO_GUOGUO';
  static const _taobaoLoginUrl =
      'https://login.m.taobao.com/login.htm?redirectURL=https%3A%2F%2Fpage.cainiao.com%2Fcn-app-web%2Fidentity-code%2Findex.html%23%2F%3Fsource%3D%26bizEntry%3DTAOBAO_GUOGUO';

  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _boostBrightness();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_mobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 阻止 H5 强行拉起外部 App 导致中断网页亮码，仅允许 http/https
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(_identityCodeUrl));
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('菜鸟动态身份码'),
        actions: [
          TextButton(
            onPressed: () =>
                _controller.loadRequest(Uri.parse(_taobaoLoginUrl)),
            child: const Text('登录淘宝'),
          ),
          IconButton(
            tooltip: '回到身份码页',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: () =>
                _controller.loadRequest(Uri.parse(_identityCodeUrl)),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _controller.reload(),
          ),
          IconButton(
            tooltip: '打开菜鸟 / 淘宝 App',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () => LaunchService.openTaobao(context),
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
