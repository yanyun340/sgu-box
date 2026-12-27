import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';

/// 拼多多动态身份码本机加密凭证
class PddCredentials {
  const PddCredentials({
    required this.accessToken,
    this.antiContent = '',
    this.userAgent = '',
  });

  final String accessToken;
  final String antiContent;
  final String userAgent;

  bool get isValid => accessToken.trim().isNotEmpty;

  /// 脱敏预览（仅展示前4位与后4位）
  String get maskedToken {
    final t = accessToken.trim();
    if (t.length <= 8) return '****';
    return '${t.substring(0, 4)}****${t.substring(t.length - 4)}';
  }

  /// 智能解析用户输入：
  /// 1. 支持直接粘贴 Reqable/Chrome 复制的整段 `curl` 命令，自动提取
  ///    `accesstoken`、`anti-content` 与 `user-agent`；
  /// 2. 也支持直接粘贴纯 `accesstoken` 字符串。
  static PddCredentials parseFromRawInput(String rawInput) {
    final normalized = rawInput
        .replaceAll('^\r\n', ' ')
        .replaceAll('^\n', ' ')
        .replaceAll('\\\r\n', ' ')
        .replaceAll('\\\n', ' ')
        .trim();

    if (normalized.isEmpty) {
      return const PddCredentials(accessToken: '');
    }

    final hasHeaderSyntax =
        RegExp(r'\bcurl\b|accesstoken\s*:', caseSensitive: false)
            .hasMatch(normalized);

    if (!hasHeaderSyntax) {
      return PddCredentials(accessToken: normalized);
    }

    final token = _extractHeader(normalized, 'accesstoken');
    final anti = _extractHeader(normalized, 'anti-content');
    final ua = _extractHeader(normalized, 'user-agent');

    return PddCredentials(
      accessToken: token,
      antiContent: anti,
      userAgent: ua,
    );
  }

  static String _extractHeader(String source, String headerName) {
    // 优先匹配 -H 'header: value' 或 -H "header: value"
    final quoted = RegExp(
      '''['"]\\s*${RegExp.escape(headerName)}\\s*:\\s*([^'"]+)['"]''',
      caseSensitive: false,
    ).firstMatch(source);
    if (quoted != null) {
      return quoted.group(1)!.trim();
    }

    // 兜底匹配按行书写的 `header: value`
    final line = RegExp(
      '''(?:^|[\\r\\n])\\s*${RegExp.escape(headerName)}\\s*:\\s*([^\\r\\n'"]+)''',
      caseSensitive: false,
    ).firstMatch(source);
    if (line != null) {
      return line.group(1)!.trim();
    }

    return '';
  }
}

class PddCodeException implements Exception {
  const PddCodeException(this.message, {this.isAuthExpired = false});

  final String message;
  final bool isAuthExpired;

  @override
  String toString() => message;
}

class PddCodeFetchResult {
  const PddCodeFetchResult({
    required this.token,
    this.mobileInfoDesc = '',
  });

  final DynamicCodeToken token;
  final String mobileInfoDesc;
}

/// 拼多多动态身份码凭证本地安全存储
class PddCredentialStore {
  PddCredentialStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  static const _kAccessToken = 'sgu_pdd_access_token_v1';
  static const _kAntiContent = 'sgu_pdd_anti_content_v1';
  static const _kUserAgent = 'sgu_pdd_user_agent_v1';

  final FlutterSecureStorage _storage;

  Future<PddCredentials> read() async {
    try {
      final token = await _storage.read(key: _kAccessToken) ?? '';
      final anti = await _storage.read(key: _kAntiContent) ?? '';
      final ua = await _storage.read(key: _kUserAgent) ?? '';
      return PddCredentials(
        accessToken: token.trim(),
        antiContent: anti.trim(),
        userAgent: ua.trim(),
      );
    } catch (_) {
      return const PddCredentials(accessToken: '');
    }
  }

  Future<void> save(PddCredentials creds) async {
    await _storage.write(key: _kAccessToken, value: creds.accessToken.trim());
    if (creds.antiContent.trim().isNotEmpty) {
      await _storage.write(
        key: _kAntiContent,
        value: creds.antiContent.trim(),
      );
    } else {
      await _storage.delete(key: _kAntiContent);
    }
    if (creds.userAgent.trim().isNotEmpty) {
      await _storage.write(key: _kUserAgent, value: creds.userAgent.trim());
    } else {
      await _storage.delete(key: _kUserAgent);
    }
  }

  Future<void> clear() async {
    await _storage.delete(key: _kAccessToken);
    await _storage.delete(key: _kAntiContent);
    await _storage.delete(key: _kUserAgent);
  }
}

/// 拼多多驿站动态身份码真实协议提供者
class PddDynamicCodeProvider implements DynamicIdentityCodeProvider {
  PddDynamicCodeProvider({
    PddCredentialStore? store,
    Dio? dio,
  })  : _store = store ?? PddCredentialStore(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 10),
              ),
            );

  static const endpoint =
      'https://mobile.yangkeduo.com/proxy/api/api/express_trackbox/generate_identification_code';

  static const _defaultWeChatUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Version/4.0 Chrome/126.0.0.0 Mobile Safari/537.36 '
      'NetType/WIFI MicroMessenger/8.0.50';

  final PddCredentialStore _store;
  final Dio _dio;

  String _lastMobileInfoDesc = '';
  String get lastMobileInfoDesc => _lastMobileInfoDesc;

  @override
  String get providerId => 'pdd_dynamic_v1';

  @override
  String get displayName => '拼多多动态身份码';

  @override
  CodePlatform get platform => CodePlatform.pinduoduo;

  @override
  CodeFormat get format => CodeFormat.barcode128;

  @override
  int get defaultRefreshIntervalSeconds => 600;

  Future<PddCredentials> readCredentials() => _store.read();

  Future<void> saveCredentials(PddCredentials creds) => _store.save(creds);

  Future<void> clearCredentials() async {
    _lastMobileInfoDesc = '';
    await _store.clear();
  }

  @override
  Future<bool> isConfigured() async {
    final creds = await _store.read();
    return creds.isValid;
  }

  @override
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
  }) async {
    final result = await fetchCodeWithMeta(serverTimeOffset: serverTimeOffset);
    return result.token;
  }

  Future<PddCodeFetchResult> fetchCodeWithMeta({
    Duration serverTimeOffset = Duration.zero,
  }) async {
    final creds = await _store.read();
    if (!creds.isValid) {
      throw const PddCodeException(
        '尚未配置拼多多 AccessToken，请点击「配置动态码凭证」粘贴',
        isAuthExpired: true,
      );
    }

    final headers = <String, dynamic>{
      'accept': 'application/json, text/plain, */*',
      'content-type': 'application/json;charset=UTF-8',
      'accesstoken': creds.accessToken,
      'origin': 'https://mdkd.pinduoduo.com',
      'referer': 'https://mdkd.pinduoduo.com/weixin/package?p_channel=0',
      'user-agent':
          creds.userAgent.isNotEmpty ? creds.userAgent : _defaultWeChatUa,
    };
    if (creds.antiContent.isNotEmpty) {
      headers['anti-content'] = creds.antiContent;
    }

    try {
      final resp = await _dio.post<dynamic>(
        endpoint,
        data: const {'entry_source': 'WX'},
        options: Options(headers: headers),
      );

      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        throw const PddCodeException('拼多多接口返回格式异常，请稍后重试');
      }

      final parsed = parseResponse(
        data,
        serverTimeOffset: serverTimeOffset,
      );
      _lastMobileInfoDesc = parsed.mobileInfoDesc;
      return parsed;
    } on PddCodeException {
      rethrow;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const PddCodeException(
          '拼多多登录凭证已失效，请重新粘贴最新 cURL / AccessToken',
          isAuthExpired: true,
        );
      }
      throw PddCodeException(
        '拉取拼多多动态码失败（网络或风控限制${code != null ? " HTTP $code" : ""}）',
      );
    }
  }

  /// 纯函数解析服务端响应 JSON（便于单元测试）
  static PddCodeFetchResult parseResponse(
    Map<String, dynamic> data, {
    DateTime? localNow,
    Duration serverTimeOffset = Duration.zero,
  }) {
    final success = data['success'] == true;
    final errorCode = '${data['error_code'] ?? ''}';
    final errorMsg = (data['error_msg'] as String?)?.trim() ?? '';

    if (!success) {
      final isAuth = errorCode == '40001' ||
          errorCode == '401' ||
          errorMsg.contains('登录') ||
          errorMsg.contains('失效') ||
          errorMsg.contains('token');
      throw PddCodeException(
        errorMsg.isNotEmpty ? errorMsg : '获取身份码失败（错误码：$errorCode）',
        isAuthExpired: isAuth,
      );
    }

    final result = data['result'];
    if (result is! Map<String, dynamic>) {
      throw const PddCodeException('响应缺少身份码结果字段');
    }

    final code = (result['identification_code'] as String?)?.trim() ?? '';
    if (code.isEmpty) {
      throw const PddCodeException('服务端返回的身份码为空');
    }

    final rawExpireMs = (result['expire_mills'] as num?)?.toInt() ?? 600000;
    final expireMs = rawExpireMs.clamp(15000, 3600000);
    final remainingSec = (expireMs / 1000).ceil().clamp(15, 3600);
    // 拼多多在 10 分钟有效期内重复拉取可能返回剩余有效期，进度条分母保持完整周期（>=600s）
    // 避免手动刷新时进度条虚假跳回 100%
    final cycleSeconds = remainingSec < 600 ? 600 : remainingSec;
    final now = (localNow ?? DateTime.now()).add(serverTimeOffset);

    String mobileDesc = '';
    final mobileInfo = result['mobile_info'];
    if (mobileInfo is Map<String, dynamic>) {
      mobileDesc = (mobileInfo['mobile_info_desc'] as String?)?.trim() ?? '';
    }

    return PddCodeFetchResult(
      token: DynamicCodeToken(
        codeValue: code,
        expiresAt: now.add(Duration(milliseconds: expireMs)),
        refreshIntervalSeconds: cycleSeconds,
        providerId: 'pdd_dynamic_v1',
        issuedAt: now,
        serverTimeOffset: serverTimeOffset,
      ),
      mobileInfoDesc: mobileDesc,
    );
  }
}
