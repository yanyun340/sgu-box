import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';

/// 学习通内置移动端页面
/// 登录态 Cookie 仅保留在用户手机本地 WebView 容器内，不上传任何第三方服务器
class ChaoxingWebViewPage extends StatefulWidget {
  const ChaoxingWebViewPage({super.key});

  @override
  State<ChaoxingWebViewPage> createState() => _ChaoxingWebViewPageState();
}

class _ChaoxingWebViewPageState extends State<ChaoxingWebViewPage> {
  static const _homeUrl = 'https://i.chaoxing.com/';
  static const _courseUrl = 'https://mooc2-ans.chaoxing.com/mooc2-ans/visit/interaction';

  late final WebViewController _controller;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
        ),
      )
      ..loadRequest(Uri.parse(_homeUrl));
  }

  void _navigate(String url) {
    _controller.loadRequest(Uri.parse(url));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('学习通'),
        actions: [
          IconButton(
            tooltip: '返回主页',
            icon: const Icon(Icons.home_outlined),
            onPressed: () => _navigate(_homeUrl),
          ),
          IconButton(
            tooltip: '课程列表',
            icon: const Icon(Icons.class_outlined),
            onPressed: () => _navigate(_courseUrl),
          ),
          IconButton(
            tooltip: '打开学习通 App',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () async {
              final ok = await LaunchService.openChaoxingApp();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('未检测到学习通客户端，可直接在当前页使用'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _controller.reload(),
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
