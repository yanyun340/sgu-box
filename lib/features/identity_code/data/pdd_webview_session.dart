import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// 拼多多 H5 身份码 WebView 会话与跨域名 Cookie 协调器
///
/// 解决核心问题：
/// `https://m.pinduoduo.net/mdkd/identificationCode` 页面内校验登录态与拉取身份码时，
/// 会向 `https://api.pinduoduo.com` 发起跨站 `POST` 请求（`withCredentials: true`）。
/// Android WebView 默认关闭第三方 Cookie，且跨站 `POST` 要求 Cookie 携带 `SameSite=None; Secure`，
/// 若未开启第三方 Cookie 并将登录态镜像同步至 `.pinduoduo.com`，接口会返回 `40001` 并立即把页面
/// 重定向回 `login.html`（响应头又会清空 `PDDAccessToken`），导致登录后自动回退登录页的死循环。
class PddWebViewSession {
  PddWebViewSession._();

  static const String identityCodeUrl =
      'https://m.pinduoduo.net/mdkd/identificationCode';
  static const String loginUrl =
      'https://m.pinduoduo.net/login.html?from=https%3A%2F%2Fm.pinduoduo.net%2Fmdkd%2FidentificationCode';

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const List<String> cookieDomains = [
    'https://m.pinduoduo.net/',
    'https://api.pinduoduo.com/',
    'https://mdkd.pinduoduo.com/',
    'https://mobile.yangkeduo.com/',
  ];

  static const _nativeChannel = MethodChannel('sgu_box/app_launcher');

  static const _authCookieKeys = <String>[
    'PDDAccessToken',
    'pdd_user_id',
    'pdd_user_uin',
    'api_uid',
    'ETag',
  ];

  /// 判断 URL 是否为拼多多登录 / 风控验证页
  static bool isLoginOrVerifyUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    return path.contains('login.html') ||
        path.contains('native_login') ||
        path.contains('psnl_verification') ||
        path.contains('login_verification') ||
        path.contains('login_error');
  }

  /// 判断 URL 是否为拼多多官方身份码页
  static bool isIdentityCodeUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    return uri.path.toLowerCase().contains('/mdkd/identificationcode');
  }

  /// 判断登录/风控页结束后是否误跳回了拼多多商城首页（丢失 `from` 参数时常见）
  static bool isPddHomeRedirectAfterLogin(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    final isPddHost = host == 'm.pinduoduo.net' ||
        host == 'mobile.yangkeduo.com' ||
        host == 'm.yangkeduo.com' ||
        host == 'm.pinduoduo.com';
    if (!isPddHost) return false;
    final path = uri.path.toLowerCase();
    return path.isEmpty || path == '/' || path == '/index.html';
  }

  /// 解析 `k=v; k2=v2` 形式 Cookie 字符串并过滤空值 / 无效字面量
  static Map<String, String> parseCookiePairs(String raw) {
    final result = <String, String>{};
    if (raw.trim().isEmpty) return result;
    for (final segment in raw.split(';')) {
      final idx = segment.indexOf('=');
      if (idx <= 0) continue;
      final key = segment.substring(0, idx).trim();
      final value = segment.substring(idx + 1).trim();
      if (key.isEmpty ||
          value.isEmpty ||
          value == 'null' ||
          value == 'undefined') {
        continue;
      }
      result[key] = value;
    }
    return result;
  }

  /// 仅提取拼多多登录态关键字段（过滤其他无关 Cookie）
  static Map<String, String> extractAuthCookies(
    String cookieString, {
    String? localStorageAccessToken,
    String? localStorageUid,
    String? localStorageUin,
  }) {
    final parsed = parseCookiePairs(cookieString);
    final out = <String, String>{};
    for (final key in _authCookieKeys) {
      final v = parsed[key];
      if (v != null && v.isNotEmpty) {
        out[key] = v;
      }
    }
    void putIfMissing(String key, String? raw) {
      if (out.containsKey(key)) return;
      final v = raw?.trim() ?? '';
      if (v.isNotEmpty && v != 'null' && v != 'undefined') {
        out[key] = v;
      }
    }

    putIfMissing('PDDAccessToken', localStorageAccessToken);
    putIfMissing('pdd_user_uin', localStorageUin);
    return out;
  }

  /// 构造拼多多身份码页的「单码区横向正常展示」注入脚本。
  ///
  /// 拼多多官方 H5 的 `.identification-code-content` 默认硬编码了 `transform: rotate(90deg)`，
  /// 导致在竖屏页面里条形码竖着挤在一侧。注入此样式后仅将显示码区域还原为横向正立展示
  /// （与淘宝驿站风格一致），同时保持页面其余 UI 与整机屏幕为正常竖屏，不破坏「切换灯条身份码」等功能。
  static String buildHorizontalCodeLayoutJs({
    bool horizontal = true,
    bool enlarged = false,
  }) {
    if (!horizontal) {
      return "(function(){var el=document.getElementById('sgu-pdd-horizontal-fix');if(el)el.remove();})();";
    }
    final minBarHeight = enlarged ? '168px' : '138px';
    final codeFontSize = enlarged ? '16px' : '13.5px';
    final mobileFontSize = enlarged ? '14.5px' : '13px';
    final css = '''
html,body{background:#fff !important;overflow-x:hidden !important;}
.index_identification-code-container__Nyu_t,
[class*="identification-code-container"]{
  background:#fff !important;
  padding:0 !important;
}
.identification-code-tips{
  height:2.35rem !important;
  line-height:2.35rem !important;
  font-size:0.84rem !important;
  background:#f5f6f8 !important;
  width:100% !important;
}
.identification-code-wrapper{
  display:flex !important;
  align-items:center !important;
  justify-content:center !important;
  width:100% !important;
  padding:12px 8px !important;
  box-sizing:border-box !important;
  overflow:hidden !important;
  background:#fff !important;
}
.identification-code-wrapper .identification-code-content{
  position:static !important;
  inset:auto !important;
  left:auto !important;
  top:auto !important;
  right:auto !important;
  bottom:auto !important;
  transform:none !important;
  -webkit-transform:none !important;
  width:100% !important;
  max-width:100% !important;
  height:auto !important;
  min-height:0 !important;
  overflow:visible !important;
  padding:4px 2px !important;
  box-sizing:border-box !important;
}
.identification-code-wrapper .identification-code-content .identification-code-img{
  width:100% !important;
  max-width:100% !important;
  height:auto !important;
  min-height:$minBarHeight !important;
  object-fit:contain !important;
}
.identification-code-wrapper .identification-code-content .identification-code-content-code{
  margin:12px 0 0 !important;
  font-size:$codeFontSize !important;
  line-height:1.4 !important;
  white-space:nowrap !important;
  overflow:hidden !important;
  text-overflow:ellipsis !important;
  letter-spacing:0.3px !important;
}
.identification-code-wrapper .identification-code-content .identification-code-mobile-info{
  margin-top:10px !important;
  font-size:$mobileFontSize !important;
}
.identification-code-wrapper .identification-code-content .identification-code-content-text{
  margin-top:4px !important;
  font-size:11.5px !important;
}
''';
    final encodedCss = jsonEncode(css);
    return "(function(){try{var id='sgu-pdd-horizontal-fix';"
        "var s=document.getElementById(id);"
        "if(!s){s=document.createElement('style');s.id=id;"
        "(document.head||document.documentElement).appendChild(s);}"
        "s.textContent=$encodedCss;}catch(e){}})();";
  }

  /// 在拼多多身份码 WebView 中应用或撤回「单码区横向正常展示」样式
  static Future<void> applyHorizontalCodeLayout(
    WebViewController controller, {
    bool horizontal = true,
    bool enlarged = false,
  }) async {
    try {
      await controller.runJavaScript(
        buildHorizontalCodeLayoutJs(
          horizontal: horizontal,
          enlarged: enlarged,
        ),
      );
    } catch (_) {
      // 忽略页面销毁或测试环境异常
    }
  }

  /// 开启 Android WebView 第三方 Cookie 支持（允许 m.pinduoduo.net 与 api.pinduoduo.com 跨站携带凭证）
  static Future<void> configureController(WebViewController controller) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final platformController = controller.platform;
      final cookiePlatform = WebViewCookieManager().platform;
      if (platformController is AndroidWebViewController &&
          cookiePlatform is AndroidWebViewCookieManager) {
        await cookiePlatform.setAcceptThirdPartyCookies(
          platformController,
          true,
        );
      }
    } catch (_) {
      // 忽略测试环境或非标准平台实现
    }
  }

  /// 同步跨域名拼多多登录态 Cookie（含 SameSite=None; Secure）并刷盘持久化
  ///
  /// 返回当前本地 CookieStore 中是否存在有效的 `PDDAccessToken`。
  static Future<bool> syncCookiesAndFlush({
    WebViewController? controller,
  }) async {
    Map<String, String> extraCookies = const {};
    if (controller != null) {
      extraCookies = await _readJsAuthHints(controller);
    }

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return extraCookies.containsKey('PDDAccessToken');
    }

    try {
      final res = await _nativeChannel.invokeMapMethod<Object?, Object?>(
        'syncPddCookies',
        {'extraCookies': extraCookies},
      );
      return res?['hasToken'] == true;
    } catch (_) {
      return extraCookies.containsKey('PDDAccessToken');
    }
  }

  static Future<Map<String, String>> _readJsAuthHints(
    WebViewController controller,
  ) async {
    try {
      final raw = await controller.runJavaScriptReturningResult(
        '(function(){try{return JSON.stringify({'
        'cookie:document.cookie||"",'
        'token:(window.localStorage&&localStorage.getItem("AccessToken"))||"",'
        'uin:(window.localStorage&&localStorage.getItem("830d7c3797f9909d"))||""'
        '});}catch(e){return "{}";}})();',
      );
      var jsonStr = raw.toString().trim();
      if (jsonStr.startsWith('"') && jsonStr.endsWith('"')) {
        jsonStr = jsonDecode(jsonStr) as String;
      }
      final decoded = jsonDecode(jsonStr);
      if (decoded is! Map<String, dynamic>) return const {};
      return extractAuthCookies(
        decoded['cookie']?.toString() ?? '',
        localStorageAccessToken: decoded['token']?.toString(),
        localStorageUin: decoded['uin']?.toString(),
      );
    } catch (_) {
      return const {};
    }
  }
}

/// 拼多多 WebView 导航防回退状态机（纯 Dart 逻辑，便于单测）
class PddLoginGuardState {
  bool _wasInLoginFlow = false;
  bool _usedPostLoginRecovery = false;
  DateTime? _lastLoginCompletedAt;

  bool get wasInLoginFlow => _wasInLoginFlow;

  /// 用户主动点击「手机登录」时重置状态
  void markManualLoginStart() {
    _wasInLoginFlow = true;
    _usedPostLoginRecovery = false;
    _lastLoginCompletedAt = null;
  }

  /// 页面开始或请求导航时的决策结果
  PddNavigationAction evaluateNavigation({
    required String targetUrl,
    required bool hasSyncedToken,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();

    if (PddWebViewSession.isLoginOrVerifyUrl(targetUrl)) {
      // 若刚刚完成登录（6 秒内）且本地 Cookie 中已有有效 Token，拦截一次误触发的回跳登录页，
      // 避免 login.html 响应头清空刚获取到的 PDDAccessToken。
      final justLoggedIn = _lastLoginCompletedAt != null &&
          ts.difference(_lastLoginCompletedAt!).inSeconds <= 6;
      if (justLoggedIn && hasSyncedToken && !_usedPostLoginRecovery) {
        _usedPostLoginRecovery = true;
        return PddNavigationAction.recoverToIdentityCode;
      }
      _wasInLoginFlow = true;
      return PddNavigationAction.allow;
    }

    if (_wasInLoginFlow) {
      _wasInLoginFlow = false;
      _usedPostLoginRecovery = false;
      _lastLoginCompletedAt = ts;
      if (PddWebViewSession.isPddHomeRedirectAfterLogin(targetUrl)) {
        return PddNavigationAction.redirectToIdentityCode;
      }
    }

    return PddNavigationAction.allow;
  }
}

enum PddNavigationAction {
  allow,
  redirectToIdentityCode,
  recoverToIdentityCode,
}
