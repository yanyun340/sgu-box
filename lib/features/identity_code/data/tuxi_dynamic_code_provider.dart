import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';

/// 兔喜生活（中通兔喜）动态身份码本机加密凭证
class TuxiCredentials {
  const TuxiCredentials({
    required this.unionId,
    this.smallUnionId = '',
    this.userAgent = '',
    this.detectedFormat = '',
  });

  /// 抓包工具过滤用的目标域名
  static const String captureFilterHost = 'ztwjgateway.zto.com';

  final String unionId;
  final String smallUnionId;
  final String userAgent;

  /// 解析来源格式标签（仅用于界面即时预览提示，不持久化）
  final String detectedFormat;

  bool get isValid => unionId.trim().isNotEmpty;

  String get maskedUnionId {
    final u = unionId.trim();
    if (u.length <= 8) return '****';
    return '${u.substring(0, 4)}****${u.substring(u.length - 4)}';
  }

  /// 智能解析用户输入（零体积全格式提取）：
  /// 1. HAR 抓包导出 JSON（Reqable / Charles / Proxyman / DevTools `.har`）；
  /// 2. Reqable / HttpCanary / Charles 复制的 `getSignCode` cURL；
  /// 3. Raw HTTP 请求报文（含 Header 与 JSON Body）；
  /// 4. 纯 JSON 片段或纯 `unionId` / `x-small-unionid`。
  static TuxiCredentials parseFromRawInput(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return const TuxiCredentials(unionId: '');
    }

    // 1. 优先尝试解析 HAR / JSON 对象（如导入 .har 抓包文件或粘贴 JSON）
    if (trimmed.startsWith('{')) {
      final fromJson = _tryParseHarOrJson(trimmed);
      if (fromJson != null && fromJson.isValid) {
        return fromJson;
      }
    }

    final normalized = trimmed
        .replaceAll('^\r\n', ' ')
        .replaceAll('^\n', ' ')
        .replaceAll('\\\r\n', ' ')
        .replaceAll('\\\n', ' ')
        .trim();

    final hasStructured = RegExp(
      r'\bcurl\b|\bPOST\s+/|\bHTTP/\d|unionId|union_id|x-small-unionid',
      caseSensitive: false,
    ).hasMatch(normalized);

    if (!hasStructured) {
      // 拒绝将域名（如 ztwjgateway.zto.com）、URL 或普通带空格/中文的文本误判为纯 unionId
      if (!_looksLikePlainUnionId(normalized)) {
        return const TuxiCredentials(unionId: '');
      }
      return TuxiCredentials(
        unionId: normalized,
        detectedFormat: '纯 unionId',
      );
    }

    final jsonUnionMatch = RegExp(
      r'''\\?["']union_?id\\?["']\s*:\s*\\?["']([^"'\\\s]+)\\?["']''',
      caseSensitive: false,
    ).firstMatch(normalized);
    final kvUnionMatch = jsonUnionMatch == null
        ? RegExp(
            r'''(?<![-\w])union_?id\s*[=:]\s*([^\s&'",;]+)''',
            caseSensitive: false,
          ).firstMatch(normalized)
        : null;
    var unionId =
        (jsonUnionMatch?.group(1) ?? kvUnionMatch?.group(1) ?? '').trim();

    final smallUnionId = _extractHeader(normalized, 'x-small-unionid');
    if (unionId.isEmpty && smallUnionId.isNotEmpty) {
      unionId = smallUnionId;
    }
    final ua = _extractHeader(normalized, 'user-agent');

    final format = RegExp(r'\bcurl\b', caseSensitive: false).hasMatch(normalized)
        ? 'cURL 命令'
        : RegExp(r'\bPOST\s+/|\bHTTP/\d', caseSensitive: false)
                .hasMatch(normalized)
            ? 'Raw HTTP 报文'
            : '请求片段';

    return TuxiCredentials(
      unionId: unionId,
      smallUnionId: smallUnionId,
      userAgent: ua,
      detectedFormat: format,
    );
  }

  static TuxiCredentials? _tryParseHarOrJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;

      // 1a. HAR 格式：{ "log": { "entries": [ ... ] } }
      final log = decoded['log'];
      if (log is Map && log['entries'] is List) {
        final entries = log['entries'] as List;
        TuxiCredentials? fallback;
        for (final entry in entries) {
          if (entry is! Map) continue;
          final req = entry['request'];
          if (req is! Map) continue;
          final url = (req['url'] as String? ?? '').toLowerCase();
          final headers = _readHarHeaders(req['headers']);
          final zopName = (headers['x-zop-name'] ?? '').toLowerCase();
          final postData = req['postData'];
          final bodyText =
              postData is Map ? (postData['text'] as String? ?? '') : '';

          final isTuxiReq = url.contains('zto.com') ||
              zopName.contains('getsigncode') ||
              headers.containsKey('x-small-unionid');
          if (!isTuxiReq) continue;

          var unionId = _extractUnionIdFromJsonText(bodyText);
          final smallUnionId = (headers['x-small-unionid'] ?? '').trim();
          if (unionId.isEmpty && smallUnionId.isNotEmpty) {
            unionId = smallUnionId;
          }
          if (unionId.isEmpty) continue;

          final parsed = TuxiCredentials(
            unionId: unionId,
            smallUnionId: smallUnionId,
            userAgent: (headers['user-agent'] ?? '').trim(),
            detectedFormat: 'HAR 抓包文件',
          );
          if (zopName == 'getsigncode' || bodyText.contains('unionId')) {
            return parsed;
          }
          fallback ??= parsed;
        }
        return fallback;
      }

      // 1b. 普通 JSON 对象：{ "data": { "unionId": "..." } } 或 { "unionId": "...", "x-small-unionid": "..." }
      final directUnion = _extractUnionIdFromMap(decoded);
      if (directUnion.isNotEmpty) {
        final smallUnion = _extractStringField(decoded, const [
          'x-small-unionid',
          'smallUnionId',
        ]);
        final ua = _extractStringField(decoded, const [
          'userAgent',
          'user-agent',
          'User-Agent',
        ]);
        return TuxiCredentials(
          unionId: directUnion,
          smallUnionId: smallUnion,
          userAgent: ua,
          detectedFormat: 'JSON 载荷',
        );
      }
    } catch (_) {}
    return null;
  }

  static bool _looksLikePlainUnionId(String candidate) {
    if (candidate.length < 8 || candidate.length > 128) return false;
    if (candidate.contains('://') || candidate.contains('.')) return false;
    return RegExp(r'^[A-Za-z0-9_\-=+/]+$').hasMatch(candidate);
  }

  static String _extractStringField(
    Map<dynamic, dynamic> map,
    List<String> keys,
  ) {
    for (final key in keys) {
      final v = map[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }

  static Map<String, String> _readHarHeaders(dynamic rawHeaders) {
    final map = <String, String>{};
    if (rawHeaders is List) {
      for (final item in rawHeaders) {
        if (item is Map) {
          final name = (item['name'] as String? ?? '').trim().toLowerCase();
          final value = (item['value'] as String? ?? '').trim();
          if (name.isNotEmpty) map[name] = value;
        }
      }
    }
    return map;
  }

  static String _extractUnionIdFromJsonText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        return _extractUnionIdFromMap(decoded);
      }
    } catch (_) {}
    final m = RegExp(
      r'''["']union_?[iI]d["']\s*:\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(trimmed);
    return m?.group(1)?.trim() ?? '';
  }

  static String _extractUnionIdFromMap(Map<dynamic, dynamic> map) {
    for (final key in const ['unionId', 'union_id', 'x-small-unionid']) {
      final v = map[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    final data = map['data'];
    if (data is Map) {
      return _extractUnionIdFromMap(data);
    }
    return '';
  }

  static String _extractHeader(String source, String headerName) {
    final quoted = RegExp(
      '''['"]\\s*${RegExp.escape(headerName)}\\s*:\\s*([^'"]+)['"]''',
      caseSensitive: false,
    ).firstMatch(source);
    if (quoted != null) {
      return quoted.group(1)!.trim();
    }
    final line = RegExp(
      '''(?:^|[\\r\\n])${RegExp.escape(headerName)}\\s*:\\s*([^\\r\\n'"]+)''',
      caseSensitive: false,
    ).firstMatch(source);
    if (line != null) {
      return line.group(1)!.trim();
    }
    final plain = RegExp(
      '''${RegExp.escape(headerName)}\\s*:\\s*([^\\s'"]+)''',
      caseSensitive: false,
    ).firstMatch(source);
    if (plain != null) {
      return plain.group(1)!.trim();
    }
    return '';
  }
}

class TuxiCodeException implements Exception {
  const TuxiCodeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 兔喜凭证本地安全存储
class TuxiCredentialStore {
  TuxiCredentialStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  static const _kUnionId = 'sgu_tuxi_union_id_v1';
  static const _kSmallUnionId = 'sgu_tuxi_small_union_id_v1';
  static const _kUserAgent = 'sgu_tuxi_user_agent_v1';

  final FlutterSecureStorage _storage;

  Future<TuxiCredentials> read() async {
    try {
      final unionId = await _storage.read(key: _kUnionId) ?? '';
      final smallUnionId = await _storage.read(key: _kSmallUnionId) ?? '';
      final ua = await _storage.read(key: _kUserAgent) ?? '';
      return TuxiCredentials(
        unionId: unionId.trim(),
        smallUnionId: smallUnionId.trim(),
        userAgent: ua.trim(),
      );
    } catch (_) {
      return const TuxiCredentials(unionId: '');
    }
  }

  Future<void> save(TuxiCredentials creds) async {
    await _storage.write(key: _kUnionId, value: creds.unionId.trim());
    if (creds.smallUnionId.trim().isNotEmpty) {
      await _storage.write(
        key: _kSmallUnionId,
        value: creds.smallUnionId.trim(),
      );
    } else {
      await _storage.delete(key: _kSmallUnionId);
    }
    if (creds.userAgent.trim().isNotEmpty) {
      await _storage.write(key: _kUserAgent, value: creds.userAgent.trim());
    } else {
      await _storage.delete(key: _kUserAgent);
    }
  }

  Future<void> clear() async {
    await _storage.delete(key: _kUnionId);
    await _storage.delete(key: _kSmallUnionId);
    await _storage.delete(key: _kUserAgent);
  }
}

/// 兔喜生活（中通兔喜）动态身份码真实协议提供者
class TuxiDynamicCodeProvider implements DynamicIdentityCodeProvider {
  TuxiDynamicCodeProvider({
    TuxiCredentialStore? store,
    Dio? dio,
  })  : _store = store ?? TuxiCredentialStore(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 10),
              ),
            );

  static const endpoint = 'https://ztwjgateway.zto.com/gateway.do';

  static const _defaultMiniUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36 '
      'MicroMessenger/8.0.50 NetType/WIFI MiniProgramEnv/android';

  final TuxiCredentialStore _store;
  final Dio _dio;

  @override
  String get providerId => 'tuxi_dynamic_v1';

  @override
  String get displayName => '兔喜动态身份码';

  @override
  CodePlatform get platform => CodePlatform.tuxi;

  @override
  CodeFormat get format => CodeFormat.barcode128;

  @override
  int get defaultRefreshIntervalSeconds => 1200;

  Future<TuxiCredentials> readCredentials() => _store.read();

  Future<void> saveCredentials(TuxiCredentials creds) => _store.save(creds);

  Future<void> clearCredentials() => _store.clear();

  @override
  Future<bool> isConfigured() async {
    final creds = await _store.read();
    return creds.isValid;
  }

  @override
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
    bool forceRefresh = false,
  }) async {
    final creds = await _store.read();
    if (!creds.isValid) {
      throw const TuxiCodeException('尚未配置兔喜凭证，请粘贴 Reqable 抓到的 getSignCode cURL');
    }

    final headers = <String, dynamic>{
      'Content-Type': 'application/json',
      'Accept': '*/*',
      'X-Zop-Name': 'getSignCode',
      'X-Ca-Version': '1',
      'xweb_xhr': '1',
      'Referer': 'https://servicewechat.com/wx1da66276970981e8/490/page-frame.html',
      'User-Agent': creds.userAgent.isNotEmpty ? creds.userAgent : _defaultMiniUa,
    };
    if (creds.smallUnionId.isNotEmpty) {
      headers['x-small-unionid'] = creds.smallUnionId;
    }

    try {
      final resp = await _dio.post<dynamic>(
        endpoint,
        data: {
          'data': {
            'unionId': creds.unionId,
            'forceRefresh': forceRefresh,
          },
        },
        options: Options(headers: headers),
      );

      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        throw const TuxiCodeException('兔喜接口返回格式异常，请稍后重试');
      }

      return parseResponse(data, serverTimeOffset: serverTimeOffset);
    } on TuxiCodeException {
      rethrow;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw TuxiCodeException(
        '拉取兔喜动态码失败（网络异常${code != null ? " HTTP $code" : ""}）',
      );
    }
  }

  /// 纯函数解析兔喜 `getSignCode` 响应 JSON（便于单元测试）
  static DynamicCodeToken parseResponse(
    Map<String, dynamic> data, {
    DateTime? localNow,
    Duration serverTimeOffset = Duration.zero,
  }) {
    final status = data['status'] == true;
    final message = (data['message'] as String?)?.trim() ?? '';
    if (!status) {
      throw TuxiCodeException(
        message.isNotEmpty ? message : '获取兔喜身份码失败',
      );
    }

    final result = data['result'];
    if (result is! Map<String, dynamic>) {
      throw const TuxiCodeException('响应缺少兔喜身份码结果字段');
    }

    final signCode = (result['signCode'] as String?)?.trim() ?? '';
    if (signCode.isEmpty) {
      throw const TuxiCodeException('服务端返回的兔喜身份码为空');
    }

    final expireSec = (result['expireSecond'] as num?)?.toInt() ?? 1200;
    final ttlSec = expireSec.clamp(15, 7200);
    final now = (localNow ?? DateTime.now()).add(serverTimeOffset);

    return DynamicCodeToken(
      codeValue: signCode,
      expiresAt: now.add(Duration(seconds: ttlSec)),
      refreshIntervalSeconds: ttlSec,
      providerId: 'tuxi_dynamic_v1',
      issuedAt: now,
      serverTimeOffset: serverTimeOffset,
    );
  }
}
