import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 外部 App / 微信扫一扫 / 校园 H5 统一唤起服务
class LaunchService {
  LaunchService._();

  static const MethodChannel _channel = MethodChannel('sgu_box/app_launcher');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 一键调起微信扫一扫（用于塔内生活洗澡、C+服务端洗衣机等扫码直达）
  static Future<void> openWeChatScan(
    BuildContext context, {
    String? sceneHint,
  }) async {
    if (_isAndroid) {
      try {
        final status = await _channel.invokeMethod<String>('openWeChatScan');
        if (status == 'scan') return;
        if (status == 'app') {
          if (context.mounted && sceneHint != null) {
            _showHint(context, '已打开微信，请使用扫一扫进入「$sceneHint」');
          }
          return;
        }
      } catch (_) {
        // 通道异常时回退到 URL Scheme
      }
    }

    final scanUri = Uri.parse('weixin://scanqrcode');
    final fallbackWeChat = Uri.parse('weixin://');

    if (await _tryLaunch(scanUri)) {
      return;
    }
    if (await _tryLaunch(fallbackWeChat)) {
      if (context.mounted && sceneHint != null) {
        _showHint(context, '已打开微信，请使用扫一扫进入「$sceneHint」');
      }
      return;
    }
    if (context.mounted) {
      _showHint(context, '未检测到微信客户端，请先安装微信');
    }
  }

  /// 构造微信明文 URL Scheme；若 appId 或 path 不合法返回 null。
  /// 注意：微信明文 Scheme 要求 path 中的 `/` 保持原样（不可百分号编码为 `%2F`），
  /// 否则微信会落入 MMWebViewUI 报错页。
  @visibleForTesting
  static Uri? buildWeChatMiniProgramUri({
    required String appId,
    String path = 'pages/index/index',
  }) {
    final safeAppId = appId.trim();
    final safePath = path.trim().replaceAll(RegExp(r'^/+'), '');
    final validAppId = RegExp(r'^wx[a-zA-Z0-9]{10,32}$').hasMatch(safeAppId);
    final validPath = RegExp(r'^[a-zA-Z0-9_/\-]+$').hasMatch(safePath);
    if (!validAppId || !validPath) return null;
    return Uri.parse(
      'weixin://dl/business/?appid=$safeAppId&path=$safePath',
    );
  }

  /// 复制小程序名并打开微信（用于未开启明文 URL Scheme 白名单的第三方小程序，避免落入微信报错页）
  static Future<void> openWeChatMiniProgramBySearch(
    BuildContext context, {
    required String miniProgramName,
    String? hint,
  }) async {
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: miniProgramName));
      copied = true;
    } catch (_) {
      // 剪贴板写入偶发失败时仍继续拉起微信
    }
    if (!context.mounted) return;
    _showHint(
      context,
      copied
          ? (hint ?? '已复制「$miniProgramName」，请在微信顶部搜索进入')
          : '未能自动复制名称，请在微信搜索「$miniProgramName」进入',
    );
    await openAppByPackages(
      context,
      packages: const ['com.tencent.mm'],
      appName: '微信',
      fallbackScheme: 'weixin://',
      notFoundHint: copied
          ? '未检测到微信客户端，已复制「$miniProgramName」'
          : '未检测到微信客户端，请先安装',
    );
  }

  /// 通过微信明文 URL Scheme 直接跳转指定微信小程序；失败时降级为复制名称 + 打开微信
  static Future<void> openWeChatMiniProgram(
    BuildContext context, {
    required String appId,
    required String miniProgramName,
    String path = 'pages/index/index',
  }) async {
    final uri = buildWeChatMiniProgramUri(appId: appId, path: path);
    if (uri != null && await _tryLaunch(uri)) {
      return;
    }
    if (!context.mounted) return;

    await openWeChatMiniProgramBySearch(
      context,
      miniProgramName: miniProgramName,
      hint: '未能直接跳转，已复制「$miniProgramName」，请在微信搜索进入',
    );
  }

  /// 通用按 Android 包名 + URL Scheme 唤起外部 App
  static Future<void> openAppByPackages(
    BuildContext context, {
    required List<String> packages,
    required String appName,
    String? fallbackScheme,
    String? notFoundHint,
  }) async {
    if (_isAndroid) {
      final opened = await _openAndroidPackages(packages);
      if (opened) return;
    }
    if (fallbackScheme != null && fallbackScheme.isNotEmpty) {
      if (await _tryLaunch(Uri.parse(fallbackScheme))) return;
    }
    if (context.mounted) {
      _showHint(context, notFoundHint ?? '未检测到 $appName 客户端，请先安装');
    }
  }

  /// 淘宝内置菜鸟驿站身份码 H5 地址（生成淘宝 XN 身份码，替代旧版独立菜鸟页）
  static const String taobaoStationIdentityCodeUrl =
      'https://pages-fast.m.taobao.com/wow/z/uniapp/1011717/last-mile-fe/end-collect-platform/identity-code';

  /// 淘宝 H5 登录并自动回跳淘宝内置菜鸟驿站身份码页
  static const String taobaoStationLoginUrl =
      'https://login.m.taobao.com/login.htm?redirectURL=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code';

  /// 淘宝内置菜鸟驿站身份码 DeepLink（直达淘宝 App 内的菜鸟驿站身份码页）
  static const String taobaoIdentityCodeScheme =
      'taobao://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code';

  /// 淘宝内置菜鸟驿站身份码备用直达 Scheme
  static const String taobaoIdentityCodeDirectScheme =
      'taobao://pages-fast.m.taobao.com/wow/z/uniapp/1011717/last-mile-fe/end-collect-platform/identity-code';

  /// 一键直达淘宝 App 内置菜鸟驿站身份码页（仅拉起淘宝，不再唤起独立菜鸟 App）
  static Future<void> openTaobaoIdentityCode(BuildContext context) async {
    final uris = [
      Uri.parse(taobaoIdentityCodeScheme),
      Uri.parse(taobaoIdentityCodeDirectScheme),
    ];
    for (final uri in uris) {
      if (await _tryLaunch(uri)) return;
    }
    if (context.mounted) {
      await openTaobao(context);
    }
  }

  /// 一键唤起淘宝客户端（优先包名直达 com.taobao.taobao）
  static Future<void> openTaobao(BuildContext context) async {
    if (_isAndroid) {
      final opened = await _openAndroidPackages(const [
        'com.taobao.taobao',
      ]);
      if (opened) return;
    }

    final uris = [
      Uri.parse('taobao://'),
      Uri.parse('taobao://m.taobao.com'),
    ];
    for (final uri in uris) {
      if (await _tryLaunch(uri)) return;
    }
    if (context.mounted) {
      _showHint(context, '未检测到淘宝客户端');
    }
  }

  /// 拼多多官方「桌面身份码快捷方式」同款 DeepLink（直达快递身份码页）
  static const String pddIdentityCodeScheme =
      'pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&needs_login=1';

  /// 拼多多快递包裹 / 取件页 DeepLink（二级兜底）
  static const String pddPackageScheme =
      'pinduoduo://com.xunmeng.pinduoduo/mdkd/package';

  /// 一键直达拼多多 App「快递身份码」页（零配置，跳过首页）
  static Future<void> openPinduoduoIdentityCode(BuildContext context) async {
    final uris = [
      Uri.parse(pddIdentityCodeScheme),
      Uri.parse(pddPackageScheme),
    ];
    for (final uri in uris) {
      if (await _tryLaunch(uri)) return;
    }
    if (context.mounted) {
      await openPinduoduo(context);
    }
  }

  /// 一键唤起拼多多
  static Future<void> openPinduoduo(BuildContext context) async {
    if (_isAndroid) {
      final opened = await _openAndroidPackages(const [
        'com.xunmeng.pinduoduo',
      ]);
      if (opened) return;
    }

    final uris = [
      Uri.parse('pinduoduo://'),
      Uri.parse('pinduoduo://com.xunmeng.pinduoduo/'),
    ];
    for (final uri in uris) {
      if (await _tryLaunch(uri)) return;
    }
    if (context.mounted) {
      _showHint(context, '未检测到拼多多客户端');
    }
  }

  /// 兔喜生活官方微信小程序 AppID
  static const String tuxiWeChatAppId = 'wx1da66276970981e8';

  /// 一键直达微信「兔喜生活」小程序（失败时自动降级为复制名称并打开微信）
  static Future<void> openTuxiWeChat(BuildContext context) async {
    await openWeChatMiniProgram(
      context,
      appId: tuxiWeChatAppId,
      miniProgramName: '兔喜生活',
      path: 'pages/index/index',
    );
  }

  /// 一键直达支付宝「兔喜生活+」小程序签收码 / 身份码页（面向大众，零抓包）
  static Future<void> openTuxiAlipay(BuildContext context) async {
    final tuxiPickerCodeUri = Uri.parse(
      'alipays://platformapi/startapp'
      '?appId=2021002175698278'
      '&page=alipay%2Fpages%2Fmy%2Fpicker-code%2Fpicker-code',
    );
    final tuxiHomeUri = Uri.parse(
      'alipays://platformapi/startapp?appId=2021002175698278',
    );

    if (await _tryLaunch(tuxiPickerCodeUri)) return;
    if (await _tryLaunch(tuxiHomeUri)) return;

    if (context.mounted) {
      _showHint(context, '未检测到支付宝客户端，请安装支付宝或改用微信打开兔喜');
    }
  }

  /// 一键直达支付宝「趣智校园」小程序（跳过趣智校园 App 开屏广告与弹窗）
  static const String quzhiAlipayAppId = '2018090661238647';

  static Future<void> openQuzhiAlipay(BuildContext context) async {
    final uri = Uri.parse(
      'alipays://platformapi/startapp?appId=$quzhiAlipayAppId',
    );
    if (await _tryLaunch(uri)) return;

    if (context.mounted) {
      _showHint(context, '未检测到支付宝客户端，请先安装支付宝');
    }
  }

  /// 一键唤起学习通 App（优先包名直达，其次 cxstudy:// 与 chaoxing:// Scheme）
  static Future<bool> openChaoxingApp() async {
    if (_isAndroid) {
      final opened = await _openAndroidPackages(const [
        'com.chaoxing.mobile',
      ]);
      if (opened) return true;
    }
    if (await _tryLaunch(Uri.parse('cxstudy://'))) return true;
    return _tryLaunch(Uri.parse('chaoxing://'));
  }

  /// 通用外部链接唤起
  static Future<void> openExternalUrl(BuildContext context, String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) {
      if (context.mounted) _showHint(context, '链接格式不正确');
      return;
    }
    if (await _tryLaunch(uri)) return;
    if (context.mounted) {
      _showHint(context, '无法打开链接：$rawUrl');
    }
  }

  static Future<bool> _openAndroidPackages(List<String> packages) async {
    try {
      final openedPkg = await _channel.invokeMethod<String>(
        'openPackages',
        {'packages': packages},
      );
      return openedPkg != null && openedPkg.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _tryLaunch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  static void _showHint(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }
}
