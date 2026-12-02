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
  });

  final String unionId;
  final String smallUnionId;
  final String userAgent;

  bool get isValid => unionId.trim().isNotEmpty;

  String get maskedUnionId {
    final u = unionId.trim();
    if (u.length <= 8) return '****';
    return '${u.substring(0, 4)}****${u.substring(u.length - 4)}';
  }

  /// 智能解析用户输入：
  /// 1. 支持直接粘贴 Reqable 复制的 `getSignCode` 整段 cURL，自动提取
  ///    `unionId`、`x-small-unionid` 与 `User-Agent`；
  /// 2. 也支持直接粘贴纯 `unionId`。
  static TuxiCredentials parseFromRawInput(String rawInput) {
    final normalized = rawInput
        .replaceAll('^\r\n', ' ')
        .replaceAll('^\n', ' ')
        .replaceAll('\\\r\n', ' ')
        .replaceAll('\\\n', ' ')
        .trim();

    if (normalized.isEmpty) {
      return const TuxiCredentials(unionId: '');
    }

    final hasStructured = RegExp(
      r'\bcurl\b|unionId|x-small-unionid',
      caseSensitive: false,
    ).hasMatch(normalized);

    if (!hasStructured) {
      return TuxiCredentials(unionId: normalized);
    }

    final unionMatch = RegExp(
      r'''["']unionId["']\s*:\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(normalized);
    final unionId = unionMatch?.group(1)?.trim() ?? '';

    final smallUnionId = _extractHeader(normalized, 'x-small-unionid');
    final ua = _extractHeader(normalized, 'user-agent');

    return TuxiCredentials(
      unionId: unionId,
      smallUnionId: smallUnionId,
      userAgent: ua,
    );
  }

  static String _extractHeader(String source, String headerName) {
    final quoted = RegExp(
      '''['"]\\s*${RegExp.escape(headerName)}\\s*:\\s*([^'"]+)['"]''',
      caseSensitive: false,
    ).firstMatch(source);
    if (quoted != null) {
      return quoted.group(1)!.trim();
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
      : _storage = storage ?? const FlutterSecureStorage();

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
