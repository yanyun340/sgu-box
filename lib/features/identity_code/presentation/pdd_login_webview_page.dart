import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/theme/app_theme.dart';
import '../data/pdd_webview_session.dart';
import 'identity_code_controller.dart';

/// 拼多多手机网页版内置登录页
/// 用户完成手机号短信验证码登录后，自动从本地 WebView Cookie 提取 `PDDAccessToken`
/// 并加密保存在本机，无需电脑抓包，登录态绝不上传任何第三方服务器。
class PddLoginWebViewPage extends ConsumerStatefulWidget {
  const PddLoginWebViewPage({super.key});

  /// 从 Cookie 串中安全提取 `PDDAccessToken`（容忍非法百分号编码）
  @visibleForTesting
  static String extractAccessToken(String cookieStr) {
    final match = RegExp(
      r'(?:^|[;\s])PDDAccessToken=([^;\s]+)',
      caseSensitive: false,
    ).firstMatch(cookieStr);
    if (match == null) return '';
    final raw = match.group(1)!.trim();
    String val;
    try {
      val = Uri.decodeComponent(raw);
    } catch (_) {
      val = raw;
    }
    if (val.isEmpty || val == 'null' || val == 'undefined') return '';
    return val;
  }

  @override
  ConsumerState<PddLoginWebViewPage> createState() =>
      _PddLoginWebViewPageState();
}

class _PddLoginWebViewPageState extends ConsumerState<PddLoginWebViewPage> {
  static const _loginUrl =
      'https://mobile.yangkeduo.com/login.html?from=https%3A%2F%2Fmobile.yangkeduo.com%2F';
  static const _nativeChannel = MethodChannel('sgu_box/app_launcher');

  late final WebViewController _controller;
  Timer? _pollTimer;
  double _progress = 0;
  bool _captured = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(PddWebViewSession.mobileUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 屏蔽强制拉起拼多多客户端的 scheme，保证停留在网页完成登录
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (_) => _checkAndExtractToken(),
        ),
      );
    _initAndLoad();

    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkAndExtractToken(),
    );
  }

  Future<void> _initAndLoad() async {
    await PddWebViewSession.configureController(_controller);
    if (!mounted) return;
    await _controller.loadRequest(Uri.parse(_loginUrl));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<String> _readCookieString() async {
    final buffer = StringBuffer();

    // 1. Android 优先用系统 CookieManager 读取（支持 HttpOnly Cookie）
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      for (final domain in PddWebViewSession.cookieDomains) {
        try {
          final c = await _nativeChannel.invokeMethod<String>(
            'getWebViewCookies',
            {'url': domain},
          );
          if (c != null && c.isNotEmpty) {
            buffer.write('$c; ');
          }
        } catch (_) {}
      }
    }

    // 2. 兜底读取当前页面 document.cookie
    try {
      final rawJs =
          await _controller.runJavaScriptReturningResult('document.cookie');
      final text = rawJs.toString().replaceAll('"', '').trim();
      if (text.isNotEmpty && text != 'null') {
        buffer.write(text);
      }
    } catch (_) {}

    return buffer.toString();
  }

  Future<void> _checkAndExtractToken({bool manual = false}) async {
    if (_captured || _checking || !mounted) return;
    _checking = true;
    try {
      final cookies = await _readCookieString();
      final token = PddLoginWebViewPage.extractAccessToken(cookies);
      if (token.isEmpty) {
        if (manual && mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('暂未检测到登录凭证，请先完成手机号验证码登录'),
                behavior: SnackBarBehavior.floating,
              ),
            );
        }
        return;
      }

      _captured = true;
      _pollTimer?.cancel();
      await PddWebViewSession.syncCookiesAndFlush(controller: _controller);

      final res = await ref
          .read(identityCodeProvider.notifier)
          .savePddRawCredentials(token);

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(res.message),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
      Navigator.of(context).pop(res.ok);
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录拼多多获取动态码'),
        actions: [
          TextButton(
            onPressed: () => _checkAndExtractToken(manual: true),
            child: const Text('提取凭证'),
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
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: p.primarySoft,
            child: Text(
              '请使用手机号+验证码登录拼多多，登录成功后会自动提取凭证并回到卡片亮码（凭证仅存本机）。',
              style: TextStyle(fontSize: 12, color: p.primary),
            ),
          ),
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
