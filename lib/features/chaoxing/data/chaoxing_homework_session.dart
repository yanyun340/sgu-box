import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../domain/chaoxing_homework_models.dart';

/// 作业请求业务异常（错误分类清晰，便于 UI 给出精准引导）
class ChaoxingHomeworkException implements Exception {
  const ChaoxingHomeworkException(
    this.message, {
    this.kind = ChaoxingHomeworkError.structure,
    this.detail = '',
  });

  final String message;
  final ChaoxingHomeworkError kind;
  final String detail;

  @override
  String toString() => message;
}

/// 一次 HTTP 原始响应
class ChaoxingRawResponse {
  const ChaoxingRawResponse({
    required this.statusCode,
    required this.body,
    this.finalUrl = '',
  });

  final int statusCode;
  final String body;
  final String finalUrl;

  bool get isBlank => body.trim().isEmpty;
}

/// 持久化复用 Cookie 容器：
/// 1. 启动/刷新前从 Android WebView CookieManager 合并多域名登录态（含 HttpOnly Cookie）；
/// 2. 每次 HTTP 响应自动解析 `Set-Cookie` 写回容器，避免会话续期丢失。
class ChaoxingCookieStore {
  ChaoxingCookieStore({
    Future<String?> Function(String url)? webViewCookieReader,
  }) : _webViewCookieReader = webViewCookieReader ?? _defaultAndroidCookieReader;

  static const MethodChannel _channel = MethodChannel('sgu_box/app_launcher');

  static const List<String> _cookieSeedUrls = [
    'https://i.chaoxing.com/',
    'https://mooc1-api.chaoxing.com/',
    'https://mooc1.chaoxing.com/',
    'https://mooc2-ans.chaoxing.com/',
    'https://passport2.chaoxing.com/',
  ];

  final Future<String?> Function(String url) _webViewCookieReader;
  final Map<String, String> _cookies = <String, String>{};
  int _generation = 0;
  bool _syncSucceeded = false;

  bool get syncSucceeded => _syncSucceeded;

  bool get hasAuthCookies =>
      (_cookies['UID']?.isNotEmpty ?? false) ||
      (_cookies['_uid']?.isNotEmpty ?? false) ||
      (_cookies['vc3']?.isNotEmpty ?? false) ||
      (_cookies['uf']?.isNotEmpty ?? false);

  bool get isEmpty => _cookies.isEmpty;

  Map<String, String> get snapshot => Map.unmodifiable(_cookies);

  // 优先使用稳定的用户标识。只有会话 Cookie 时，续期会保守地使快照失效。
  String? get cacheOwner {
    for (final key in const ['UID', '_uid', 'vc3', 'uf']) {
      final value = _cookies[key];
      if (value != null && value.isNotEmpty) {
        final field = key == '_uid' ? 'UID' : key;
        return sha256.convert(utf8.encode('$field=$value')).toString();
      }
    }
    return null;
  }

  /// 从 WebView CookieManager 同步最新学习通 Cookie（全量替换，避免退出或切换账号后旧态残留）
  Future<bool> syncFromWebView() async {
    final fresh = <String, String>{};
    var readFailed = false;
    for (final url in _cookieSeedUrls) {
      try {
        final raw = await _webViewCookieReader(url);
        if (raw != null && raw.trim().isNotEmpty) {
          _absorbCookieHeaderInto(raw, fresh);
        }
      } catch (_) {
        readFailed = true;
      }
    }
    // 读取异常不能当作用户主动退出，也不能拼接不完整的多域会话。
    _syncSucceeded = !readFailed;
    if (readFailed) return false;
    final previous = cacheOwner;
    _cookies
      ..clear()
      ..addAll(fresh);
    if (previous != cacheOwner) _generation++;
    return hasAuthCookies;
  }

  /// 吸收 `k1=v1; k2=v2` 格式的 Cookie 串
  void absorbCookieHeader(String rawHeader) {
    _absorbCookieHeaderInto(rawHeader, _cookies);
  }

  static void _absorbCookieHeaderInto(
    String rawHeader,
    Map<String, String> target,
  ) {
    for (final part in rawHeader.split(';')) {
      final trimmed = part.trim();
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final name = trimmed.substring(0, eq).trim();
      final value = trimmed.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty ||
          value.toLowerCase() == 'deleted' ||
          value.toLowerCase() == 'null') {
        continue;
      }
      target[name] = value;
    }
  }

  /// 吸收 HTTP 响应头的 `set-cookie` 列表，保持会话续期
  void absorbSetCookies(List<String>? setCookieHeaders) {
    if (setCookieHeaders == null || setCookieHeaders.isEmpty) return;
    for (final line in setCookieHeaders) {
      final semi = line.indexOf(';');
      final pair = (semi >= 0 ? line.substring(0, semi) : line).trim();
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      if (name.isEmpty) continue;

      final lowerLine = line.toLowerCase();
      final expired = lowerLine.contains('max-age=0') ||
          lowerLine.contains('expires=thu, 01 jan 1970') ||
          value.toLowerCase() == 'deleted';
      if (expired || value.isEmpty) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  /// 生成请求 `Cookie` 头
  String buildCookieHeader() {
    if (_cookies.isEmpty) return '';
    return _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  void clear() {
    _generation++;
    _cookies.clear();
  }

  static Future<String?> _defaultAndroidCookieReader(String url) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    return _channel.invokeMethod<String>('getWebViewCookies', {'url': url});
  }
}

/// 学习通只读作业 HTTP 会话底座（统一 UA、Referer、持久化 Cookie 与重定向处理）
class ChaoxingHomeworkSession {
  ChaoxingHomeworkSession({
    ChaoxingCookieStore? cookieStore,
    Dio? dio,
  })  : cookieStore = cookieStore ?? ChaoxingCookieStore(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 25),
                sendTimeout: const Duration(seconds: 15),
                followRedirects: false,
                validateStatus: (status) => status != null && status < 600,
              ),
            );

  static const String mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  final ChaoxingCookieStore cookieStore;
  final Dio _dio;

  /// 手动跟踪 3xx 重定向，确保每一跳的 `Set-Cookie` 都能写入持久化 [cookieStore]
  Future<ChaoxingRawResponse> getText(
    String url, {
    String referer = 'https://mooc1.chaoxing.com/',
    String accept = 'text/html,application/xhtml+xml,*/*',
    Map<String, String> extraHeaders = const {},
    int maxRedirects = 6,
  }) async {
    var currentUrl = url;
    var currentReferer = referer;
    final generation = cookieStore._generation;

    try {
      for (var hop = 0; hop <= maxRedirects; hop++) {
        final currentUri = Uri.tryParse(currentUrl);
        if (currentUri == null ||
            (currentUri.scheme != 'http' && currentUri.scheme != 'https')) {
          throw const ChaoxingHomeworkException(
            '不支持的请求地址',
            kind: ChaoxingHomeworkError.structure,
          );
        }
        final isTrustedChaoxing = isChaoxingHost(currentUri);
        final headers = <String, dynamic>{
          'User-Agent': mobileUa,
          'Accept': accept,
          'Accept-Language': 'zh-CN,zh;q=0.9',
          if (isTrustedChaoxing) 'Referer': currentReferer,
          ...extraHeaders,
        };
        if (isTrustedChaoxing) {
          final cookieHeader = cookieStore.buildCookieHeader();
          if (cookieHeader.isNotEmpty) {
            headers['Cookie'] = cookieHeader;
          }
        }

        final resp = await _dio.get<String>(
          currentUrl,
          options: Options(
            headers: headers,
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 600,
          ),
        );

        if (generation != cookieStore._generation) {
          throw const ChaoxingHomeworkException(
            '学习通账号已更换',
            kind: ChaoxingHomeworkError.needLogin,
          );
        }
        if (isTrustedChaoxing) {
          cookieStore
              .absorbSetCookies(resp.headers[HttpHeaders.setCookieHeader]);
        }
        final code = resp.statusCode ?? 0;

        if (_isRedirect(code)) {
          final loc = resp.headers.value(HttpHeaders.locationHeader);
          if (loc != null && loc.isNotEmpty && hop < maxRedirects) {
            final nextUri = currentUri.resolve(loc);
            if (nextUri.scheme != 'http' && nextUri.scheme != 'https') {
              throw const ChaoxingHomeworkException(
                '重定向目标协议无效',
                kind: ChaoxingHomeworkError.structure,
              );
            }
            currentReferer = currentUrl;
            currentUrl = nextUri.toString();
            continue;
          }
        }

        return ChaoxingRawResponse(
          statusCode: code,
          body: resp.data ?? '',
          finalUrl: currentUrl,
        );
      }

      throw const ChaoxingHomeworkException(
        '重定向次数过多，请稍后重试',
        kind: ChaoxingHomeworkError.structure,
      );
    } on ChaoxingHomeworkException {
      rethrow;
    } on DioException catch (e) {
      throw ChaoxingHomeworkException(
        '网络连接失败，请检查网络后重试',
        kind: ChaoxingHomeworkError.offline,
        detail: e.message ?? e.type.name,
      );
    } catch (e) {
      throw ChaoxingHomeworkException(
        '请求异常，请稍后重试',
        kind: ChaoxingHomeworkError.offline,
        detail: '$e',
      );
    }
  }

  /// 拉取带会话鉴权的图片字节（题干配图 / 已交作业答案图）
  /// 手动处理重定向：仅对学习通官方域名携带 Cookie，重定向至第三方域名时自动剥离鉴权头。
  Future<Uint8List> getBytes(
    String url, {
    String referer = 'https://mooc1.chaoxing.com/mooc2/work/list',
    int maxRedirects = 5,
  }) async {
    var currentUrl = url;
    var currentReferer = referer;
    final generation = cookieStore._generation;
    try {
      for (var hop = 0; hop <= maxRedirects; hop++) {
        final currentUri = Uri.tryParse(currentUrl);
        if (currentUri == null ||
            (currentUri.scheme != 'http' && currentUri.scheme != 'https')) {
          return Uint8List(0);
        }
        final isTrustedChaoxing = isChaoxingHost(currentUri);
        final headers = <String, dynamic>{
          'User-Agent': mobileUa,
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
          if (isTrustedChaoxing) 'Referer': currentReferer,
        };
        if (isTrustedChaoxing) {
          final cookieHeader = cookieStore.buildCookieHeader();
          if (cookieHeader.isNotEmpty) {
            headers['Cookie'] = cookieHeader;
          }
        }

        final resp = await _dio.get<List<int>>(
          currentUrl,
          options: Options(
            headers: headers,
            responseType: ResponseType.bytes,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 400,
          ),
        );
        if (generation != cookieStore._generation) return Uint8List(0);
        if (isTrustedChaoxing) {
          cookieStore
              .absorbSetCookies(resp.headers[HttpHeaders.setCookieHeader]);
        }
        final code = resp.statusCode ?? 0;
        if (_isRedirect(code)) {
          final loc = resp.headers.value(HttpHeaders.locationHeader);
          if (loc != null && loc.isNotEmpty && hop < maxRedirects) {
            final nextUri = currentUri.resolve(loc);
            if (nextUri.scheme != 'http' && nextUri.scheme != 'https') {
              return Uint8List(0);
            }
            currentReferer = currentUrl;
            currentUrl = nextUri.toString();
            continue;
          }
          return Uint8List(0);
        }
        final bytes = resp.data;
        if (bytes == null || bytes.isEmpty) return Uint8List(0);
        return Uint8List.fromList(bytes);
      }
      return Uint8List(0);
    } catch (_) {
      return Uint8List(0);
    }
  }

  bool _isRedirect(int statusCode) =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;
}
