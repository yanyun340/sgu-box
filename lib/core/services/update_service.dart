import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';

class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tagName,
    required this.changelog,
    required this.apkUrl,
    required this.htmlUrl,
    this.apkSizeBytes = 0,
    this.sha256 = '',
    this.mirrorPrefixes = const [],
  });

  final String version;
  final String tagName;
  final String changelog;
  final String apkUrl;
  final String htmlUrl;
  final int apkSizeBytes;
  final String sha256;

  /// 由 latest.json 远程下发的优先下载加速前缀列表（可免发版热切换可用代理）
  final List<String> mirrorPrefixes;

  bool get canInstallInApp =>
      UpdateService._sha256HexReg.hasMatch(sha256) && apkUrl.isNotEmpty;

  String? get browserUrl {
    final url = canInstallInApp ? apkUrl : htmlUrl;
    return UpdateService.isTrustedRepoUrl(url,
            requireDownloadPath: canInstallInApp)
        ? url
        : null;
  }

  String get sizeLabel {
    if (apkSizeBytes <= 0) return '';
    final mb = apkSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    this.release,
    this.message,
  });

  final String currentVersion;
  final ReleaseInfo? release;
  final String? message;

  bool get hasUpdate => release != null;
}

class UpdateService {
  UpdateService._();

  static const _ignoredTagKey = 'sgu_box_ignored_release_tag_v1';

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 15),
      headers: const {
        'Accept': 'application/json',
        'User-Agent': 'SGU-Box-Updater',
      },
    ),
  );

  /// 语义化版本号对比：remote > local 返回正数，相等返回 0，否则返回负数
  static int compareVersions(String remote, String local) {
    List<int> parse(String raw) {
      final clean = raw
          .trim()
          .replaceFirst(RegExp(r'^[vV]'), '')
          .split('+')
          .first
          .split('-')
          .first;
      return clean.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    }

    final a = parse(remote);
    final b = parse(local);
    final len = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }

  /// 获取当前 App 版本号（如 1.0.0）
  static Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '1.0.0';
    }
  }

  /// 记录用户忽略的版本标签
  static Future<void> ignoreTag(String tagName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ignoredTagKey, tagName);
  }

  /// 解析单个 Release JSON 对象，提取版本号、说明和最佳 APK 附件链接
  @visibleForTesting
  static ReleaseInfo? parseGitHubRelease(
    Map<String, dynamic> data, {
    required String fallbackHtmlUrl,
  }) {
    final tagName = (data['tag_name'] as String? ?? '').trim();
    if (tagName.isEmpty || !_validTagReg.hasMatch(tagName)) return null;

    final body = (data['body'] as String? ?? '修复已知问题并优化使用体验').trim();
    final htmlUrl = (data['html_url'] as String? ?? fallbackHtmlUrl).trim();
    final assets = (data['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    Map<String, dynamic>? apkAsset;
    for (final asset in assets) {
      final name = (asset['name'] as String? ?? '').toLowerCase();
      if (name.endsWith('.apk') && name.contains('arm64')) {
        apkAsset = asset;
        break;
      }
    }
    apkAsset ??= assets.cast<Map<String, dynamic>?>().firstWhere(
          (a) => (a?['name'] as String? ?? '').toLowerCase().endsWith('.apk'),
          orElse: () => null,
        );

    final apkUrl = (apkAsset?['browser_download_url'] as String? ?? '').trim();
    final apkSize = (apkAsset?['size'] as num?)?.toInt() ?? 0;
    final digest = (apkAsset?['digest'] as String? ?? '').trim().toLowerCase();
    final hash = digest.startsWith('sha256:') ? digest.substring(7) : '';
    if (apkSize < 0 ||
        (apkUrl.isNotEmpty && !_matchesRelease(apkUrl, tagName)) ||
        !isTrustedRepoUrl(htmlUrl)) {
      return null;
    }

    return ReleaseInfo(
      version: tagName.replaceFirst(RegExp(r'^[vV]'), ''),
      tagName: tagName,
      changelog: body.isEmpty ? '性能优化与体验提升' : body,
      apkUrl: apkUrl,
      htmlUrl: htmlUrl,
      apkSizeBytes: apkSize,
      sha256: _sha256HexReg.hasMatch(hash) ? hash : '',
    );
  }

  static final RegExp _sha256HexReg = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _validTagReg = RegExp(
    r'^v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?$',
    caseSensitive: false,
  );
  static final RegExp _validApkNameReg = RegExp(
    r'^[0-9A-Za-z][0-9A-Za-z._+-]*\.apk$',
    caseSensitive: false,
  );
  static final RegExp _releaseTagReg = RegExp(
    r'/releases/tag/(v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)',
    caseSensitive: false,
  );

  /// 受信任的 GitHub Releases 加速代理域名白名单（禁止远端下发任意第三方域劫持 APK 下载）
  static const Set<String> _trustedMirrorHosts = {
    'gh-proxy.com',
    'hk.gh-proxy.com',
    'ghproxy.net',
    'mirror.ghproxy.com',
    'ghfast.top',
  };

  /// 校验下载加速代理前缀是否属于内置受信任域名白名单（仅允许 https://、无 userInfo、默认 443 端口与根路径）
  @visibleForTesting
  static bool isTrustedMirrorPrefix(String rawPrefix) {
    final p = rawPrefix.trim();
    if (p.isEmpty || RegExp(r'\s').hasMatch(p)) return false;
    final uri = Uri.tryParse(p);
    if (uri == null || uri.scheme != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    if (uri.hasQuery || uri.hasFragment) return false;
    if (uri.path.isNotEmpty && uri.path != '/') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (_trustedMirrorHosts.contains(host)) return true;
    for (final builtin in AppConfig.downloadMirrorPrefixes) {
      final bUri = Uri.tryParse(builtin.trim());
      if (bUri != null && bUri.host.toLowerCase() == host) {
        return true;
      }
    }
    return false;
  }

  /// 严格校验更新元数据中的下载与发布页链接仅指向当前官方 GitHub 仓库
  @visibleForTesting
  static bool isTrustedRepoUrl(
    String rawUrl, {
    String repo = AppConfig.githubRepo,
    bool requireDownloadPath = false,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) return false;
    final lowerRaw = trimmed.toLowerCase();
    if (lowerRaw.contains('\\') ||
        lowerRaw.contains('%2f') ||
        lowerRaw.contains('%5c') ||
        lowerRaw.contains('%2e') ||
        lowerRaw.contains('/../') ||
        lowerRaw.contains('/./') ||
        lowerRaw.endsWith('/..') ||
        lowerRaw.endsWith('/.')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    if (uri.host.toLowerCase() != 'github.com') return false;
    if (uri.pathSegments.any((seg) => seg == '..' || seg == '.')) return false;

    final normalizedPath = uri.normalizePath().path.toLowerCase();
    final repoLower = repo.trim().toLowerCase();
    final expectedPrefix =
        requireDownloadPath ? '/$repoLower/releases/download/' : '/$repoLower/';
    if (!normalizedPath.startsWith(expectedPrefix)) return false;

    if (requireDownloadPath) {
      if (uri.hasQuery || uri.hasFragment) return false;
      final remainder = normalizedPath.substring(expectedPrefix.length);
      final parts = remainder.split('/');
      if (parts.length != 2 ||
          parts[0].isEmpty ||
          parts[1].isEmpty ||
          !parts[1].endsWith('.apk')) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesRelease(
    String url,
    String tag, {
    String repo = AppConfig.githubRepo,
  }) =>
      isTrustedRepoUrl(url, repo: repo, requireDownloadPath: true) &&
      Uri.parse(url).pathSegments[4] == tag;

  /// 对本地 APK 临时文件名做白名单字符清洗，杜绝版本串中的路径穿越字符
  @visibleForTesting
  static String safeApkFileName(String version) {
    final sanitized = version
        .trim()
        .replaceAll(RegExp(r'[^0-9A-Za-z._+-]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_');
    final clean = sanitized.isEmpty ? 'latest' : sanitized;
    return 'sgu_box_$clean.apk';
  }

  /// 解析静态 `latest.json`（兼容 JSON Map 或 text/plain JSON 字符串）
  @visibleForTesting
  static ReleaseInfo? parseLatestMetaJson(
    dynamic raw, {
    String repo = AppConfig.githubRepo,
  }) {
    Map<String, dynamic>? map;
    if (raw is Map<String, dynamic>) {
      map = raw;
    } else if (raw is Map) {
      map = raw.map((k, v) => MapEntry(k.toString(), v));
    } else if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw.trim());
        if (decoded is Map) {
          map = decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {
        return null;
      }
    }
    if (map == null) return null;

    var tagName =
        (map['tagName'] as String? ?? map['tag_name'] as String? ?? '').trim();
    var version = (map['version'] as String? ?? '').trim();
    if (tagName.isEmpty && version.isNotEmpty) {
      tagName = version.startsWith('v') || version.startsWith('V')
          ? version
          : 'v$version';
    }
    if (tagName.isEmpty || !_validTagReg.hasMatch(tagName)) return null;
    final tagVersion = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    if (version.isNotEmpty &&
        version.replaceFirst(RegExp(r'^[vV]'), '') != tagVersion) {
      return null;
    }
    version = tagVersion;

    final rawApkName = (map['apkName'] as String? ?? '').trim();
    final String safeMetaApkName;
    if (rawApkName.isEmpty) {
      safeMetaApkName = 'sgu-box-$tagName-arm64.apk';
    } else {
      if (rawApkName.contains('..') || !_validApkNameReg.hasMatch(rawApkName)) {
        return null;
      }
      safeMetaApkName = rawApkName;
    }

    final rawApkUrl = (map['apkUrl'] as String? ?? '').trim();
    final apkUrl = rawApkUrl.isNotEmpty
        ? rawApkUrl
        : 'https://github.com/$repo/releases/download/$tagName/$safeMetaApkName';
    if (!_matchesRelease(apkUrl, tagName, repo: repo)) {
      return null;
    }

    final rawHtmlUrl = (map['htmlUrl'] as String? ?? '').trim();
    final htmlUrl = rawHtmlUrl.isNotEmpty
        ? rawHtmlUrl
        : 'https://github.com/$repo/releases/tag/$tagName';
    if (!isTrustedRepoUrl(htmlUrl, repo: repo)) {
      return null;
    }
    final changelog = (map['changelog'] as String? ?? '').trim();
    final apkSizeBytes = (map['apkSizeBytes'] as num?)?.toInt() ?? 0;

    final rawSha = (map['sha256'] as String? ?? '').trim().toLowerCase();
    if (apkSizeBytes < 0 ||
        (rawSha.isNotEmpty && !_sha256HexReg.hasMatch(rawSha))) {
      return null;
    }

    final rawMirrors = map['downloadMirrorPrefixes'];
    final mirrorPrefixes = rawMirrors is List
        ? rawMirrors
            .whereType<String>()
            .map((p) => p.trim())
            .where(isTrustedMirrorPrefix)
            .toList(growable: false)
        : const <String>[];

    return ReleaseInfo(
      version: version,
      tagName: tagName,
      changelog: changelog.isEmpty ? '性能优化与体验提升' : changelog,
      apkUrl: apkUrl,
      htmlUrl: htmlUrl,
      apkSizeBytes: apkSizeBytes,
      sha256: rawSha,
      mirrorPrefixes: mirrorPrefixes,
    );
  }

  /// 从 GitHub `/releases/latest` 的 302 Location、最终跳转地址或 HTML 中提取最新 tag
  @visibleForTesting
  static String? extractReleaseTagFromRedirect({
    String? locationHeader,
    String? finalUrl,
    String? body,
  }) {
    for (final candidate in [locationHeader, finalUrl, body]) {
      if (candidate == null || candidate.isEmpty) continue;
      final match = _releaseTagReg.firstMatch(candidate);
      if (match != null) {
        final rawTag = match.group(1)!.trim();
        return rawTag.startsWith('v') || rawTag.startsWith('V')
            ? 'v${rawTag.substring(1)}'
            : 'v$rawTag';
      }
    }
    return null;
  }

  /// 合并远程下发与本地内置下载镜像前缀（仅放行受信任代理白名单，末尾保底直连 GitHub）
  @visibleForTesting
  static List<String> buildDownloadCandidateUrls({
    required String apkUrl,
    List<String> remoteMirrorPrefixes = const [],
    List<String> fallbackMirrorPrefixes = AppConfig.downloadMirrorPrefixes,
  }) {
    final trimmedUrl = apkUrl.trim();
    if (!isTrustedRepoUrl(trimmedUrl, requireDownloadPath: true)) {
      return const [];
    }

    final seen = <String>{};
    final orderedPrefixes = <String>[];

    void addPrefix(String raw) {
      final p = raw.trim();
      if (!isTrustedMirrorPrefix(p)) return;
      final normalized = p.endsWith('/') ? p : '$p/';
      if (seen.add(normalized)) {
        orderedPrefixes.add(normalized);
      }
    }

    for (final p in remoteMirrorPrefixes) {
      addPrefix(p);
    }
    for (final p in fallbackMirrorPrefixes) {
      addPrefix(p);
    }

    return [
      for (final prefix in orderedPrefixes) '$prefix$trimmedUrl',
      trimmedUrl, // 始终保留原生 GitHub 直连作为最终兜底
    ];
  }

  /// 先校验 ZIP 文件头、已知文件长度和摘要，再交由 Android 核对包名、版本和签名。
  @visibleForTesting
  static Future<bool> verifyDownloadedApk(
    File file, {
    required String expectedSha256,
    int expectedSizeBytes = 0,
  }) async {
    final targetHash = expectedSha256.trim().toLowerCase();
    if (!_sha256HexReg.hasMatch(targetHash) || !await file.exists()) {
      return false;
    }
    final len = await file.length();
    if (len < 4 || (expectedSizeBytes != 0 && len != expectedSizeBytes)) {
      return false;
    }

    final header = await file.openRead(0, 4).fold<List<int>>(
      <int>[],
      (acc, chunk) {
        acc.addAll(chunk);
        return acc;
      },
    );
    if (!listEquals(header, const [0x50, 0x4B, 0x03, 0x04])) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == targetHash;
  }

  /// 并发竞速执行多源请求，首个返回非空结果即取消其余在途请求，避免离线时串行等待数十秒
  static Future<ReleaseInfo?> _raceSources(
    List<Future<ReleaseInfo?> Function(CancelToken cancelToken)> tasks, {
    required Duration stageTimeout,
  }) async {
    if (tasks.isEmpty) return null;
    final completer = Completer<ReleaseInfo?>();
    final tokens = <CancelToken>[];
    var remaining = tasks.length;
    DioException? lastDioErr;

    void cancelAll([CancelToken? except]) {
      for (final t in tokens) {
        if (!identical(t, except) && !t.isCancelled) {
          t.cancel('update race finished');
        }
      }
    }

    final timeoutTimer = Timer(stageTimeout, () {
      cancelAll();
      if (!completer.isCompleted) {
        if (lastDioErr != null) {
          completer.completeError(lastDioErr!);
        } else {
          completer.completeError(
            DioException(
              requestOptions: RequestOptions(path: 'update_check'),
              type: DioExceptionType.receiveTimeout,
              message: '更新检查超时',
            ),
          );
        }
      }
    });

    for (final task in tasks) {
      final token = CancelToken();
      tokens.add(token);
      unawaited(() async {
        try {
          final res = await task(token);
          if (res != null && !completer.isCompleted) {
            timeoutTimer.cancel();
            cancelAll(token);
            completer.complete(res);
            return;
          }
        } on DioException catch (e) {
          if (e.type != DioExceptionType.cancel) {
            lastDioErr = e;
          }
        } catch (_) {}
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          timeoutTimer.cancel();
          if (lastDioErr != null) {
            completer.completeError(lastDioErr!);
          } else {
            completer.complete(null);
          }
        }
      }());
    }

    return completer.future;
  }

  /// 第一级：从静态 `latest.json` 读取最新版本（多 CDN/代理并发竞速，零 GitHub API 限流）
  static Future<ReleaseInfo?> _fetchLatestFromMetaJson() {
    return _raceSources(
      [
        for (final url in AppConfig.latestMetaUrls)
          (cancelToken) async {
            final response = await _dio.get<dynamic>(
              url,
              cancelToken: cancelToken,
              options: Options(
                sendTimeout: const Duration(seconds: 4),
                receiveTimeout: const Duration(seconds: 5),
                responseType: ResponseType.plain,
                headers: const {'Accept': 'application/json, text/plain, */*'},
              ),
            );
            return parseLatestMetaJson(response.data);
          },
      ],
      stageTimeout: const Duration(seconds: 5),
    );
  }

  /// 第三级：免 API 探测 `/releases/latest` 的 302 Location 提取最新 tag（并发竞速，不消耗 API 配额）
  static Future<ReleaseInfo?> _fetchLatestFromRedirectProbe() {
    return _raceSources(
      [
        for (final url in AppConfig.latestReleaseProbeUrls)
          (cancelToken) async {
            final response = await _dio.get<String>(
              url,
              cancelToken: cancelToken,
              options: Options(
                sendTimeout: const Duration(seconds: 4),
                receiveTimeout: const Duration(seconds: 4),
                followRedirects: false,
                validateStatus: (code) => code != null && code < 400,
                responseType: ResponseType.plain,
                headers: const {'Accept': 'text/html, */*'},
              ),
            );
            final tag = extractReleaseTagFromRedirect(
              locationHeader: response.headers.value('location'),
              finalUrl: response.realUri.toString(),
              body: response.data,
            );
            if (tag == null || !_validTagReg.hasMatch(tag)) return null;
            final repo = AppConfig.githubRepo;
            final apkUrl =
                'https://github.com/$repo/releases/download/$tag/sgu-box-$tag-arm64.apk';
            final htmlUrl = 'https://github.com/$repo/releases/tag/$tag';
            if (!isTrustedRepoUrl(apkUrl,
                    repo: repo, requireDownloadPath: true) ||
                !isTrustedRepoUrl(htmlUrl, repo: repo)) {
              return null;
            }
            return ReleaseInfo(
              version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
              tagName: tag,
              changelog: '发现新版本 $tag，请前往官方发布页查看更新内容和安装包。',
              apkUrl: apkUrl,
              htmlUrl: htmlUrl,
            );
          },
      ],
      stageTimeout: const Duration(seconds: 3),
    );
  }

  /// 第二级：从 GitHub Releases API 获取最新正式 Release（含代理并发兜底）
  static Future<ReleaseInfo?> _fetchLatestFromGitHub() {
    final endpoints = [
      'https://api.github.com/repos/${AppConfig.githubRepo}/releases/latest',
      'https://gh-proxy.com/https://api.github.com/repos/${AppConfig.githubRepo}/releases/latest',
    ];
    return _raceSources(
      [
        for (final url in endpoints)
          (cancelToken) async {
            final response = await _dio.get<Map<String, dynamic>>(
              url,
              cancelToken: cancelToken,
              options: Options(
                sendTimeout: const Duration(seconds: 4),
                receiveTimeout: const Duration(seconds: 4),
                headers: const {'Accept': 'application/vnd.github+json'},
              ),
            );
            final data = response.data;
            if (data == null) return null;
            return parseGitHubRelease(
              data,
              fallbackHtmlUrl:
                  'https://github.com/${AppConfig.githubRepo}/releases',
            );
          },
      ],
      stageTimeout: const Duration(seconds: 4),
    );
  }

  /// 检查最新版本（先取静态元数据，再取带摘要的 GitHub API，最后才探测跳转）
  static Future<UpdateCheckResult> checkForUpdate(
      {bool ignoreSkipped = false}) async {
    final currentVersion = await getCurrentVersion();

    if (!AppConfig.isUpdateRepoConfigured) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '尚未在 app_config.dart 配置更新仓库地址',
      );
    }

    final deadline = DateTime.now().add(const Duration(seconds: 12));
    ReleaseInfo? latest;
    Object? lastError;

    // 1. 优先读取静态 latest.json（多 CDN/代理源并发竞速，零 API 限流）
    try {
      latest = await _fetchLatestFromMetaJson();
    } catch (e) {
      lastError = e;
    }

    // 优先选有摘要的发布记录，缺少摘要时仍允许打开官方发布页。
    if (latest?.canInstallInApp != true && DateTime.now().isBefore(deadline)) {
      try {
        final apiRelease = await _fetchLatestFromGitHub();
        if (apiRelease != null &&
            (latest == null ||
                compareVersions(apiRelease.tagName, latest.tagName) >= 0)) {
          latest = apiRelease;
        }
      } catch (e) {
        lastError ??= e;
      }
    }

    if (latest == null && DateTime.now().isBefore(deadline)) {
      try {
        latest = await _fetchLatestFromRedirectProbe();
      } catch (e) {
        lastError ??= e;
      }
    }

    if (latest == null) {
      if (lastError is DioException) {
        final isTimeout =
            lastError.type == DioExceptionType.connectionTimeout ||
                lastError.type == DioExceptionType.receiveTimeout ||
                lastError.type == DioExceptionType.sendTimeout;
        return UpdateCheckResult(
          currentVersion: currentVersion,
          message: isTimeout ? '连接更新服务超时，请稍后重试或切换网络' : '暂时无法连接更新服务，请检查网络后重试',
        );
      }
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '暂时无法确认最新版本，请稍后重试',
      );
    }

    if (compareVersions(latest.tagName, currentVersion) <= 0) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '当前已是最新版本（v$currentVersion）',
      );
    }

    if (!ignoreSkipped) {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_ignoredTagKey) == latest.tagName) {
        return UpdateCheckResult(currentVersion: currentVersion);
      }
    }

    return UpdateCheckResult(
      currentVersion: currentVersion,
      release: latest,
    );
  }

  /// 带实时进度条下载 APK（自动尝试国内加速镜像兜底），完成后拉起系统覆盖安装
  static Future<String?> downloadAndInstallApk({
    required ReleaseInfo release,
    required void Function(int received, int total) onProgress,
    required CancelToken cancelToken,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      return '当前平台不支持应用内直接安装 APK，请使用浏览器下载';
    }
    return downloadAndroidUpdate(
      release: release,
      onProgress: onProgress,
      cancelToken: cancelToken,
      client: _dio,
      cacheDirectory: getTemporaryDirectory,
      openInstaller: (path) => OpenFilex.open(
        path,
        type: 'application/vnd.android.package-archive',
      ),
    );
  }

  @visibleForTesting
  static Future<String?> downloadAndroidUpdate({
    required ReleaseInfo release,
    required ProgressCallback onProgress,
    required CancelToken cancelToken,
    required Dio client,
    required Future<Directory> Function() cacheDirectory,
    required Future<OpenResult> Function(String path) openInstaller,
  }) async {
    if (release.apkUrl.isEmpty) {
      return '该版本未附带 Android APK 文件，请前往发布页查看';
    }
    if (!release.canInstallInApp) {
      return '缺少更新包校验信息，请前往官方发布页查看';
    }
    if (!_matchesRelease(release.apkUrl, release.tagName)) {
      return '更新包链接未通过安全校验，请前往官方发布页手动下载';
    }

    final candidateUrls = buildDownloadCandidateUrls(
      apkUrl: release.apkUrl,
      remoteMirrorPrefixes: release.mirrorPrefixes,
    );
    if (candidateUrls.isEmpty) {
      return '更新包链接未通过安全校验，请前往官方发布页手动下载';
    }

    // 取消后立即重试时，旧请求不得删除或替换新请求的文件。
    final Directory dir;
    try {
      dir = await (await cacheDirectory()).createTemp('sgu-update-');
    } on Exception {
      return '无法创建临时下载目录，请检查剩余空间';
    }
    final filePath =
        '${dir.path}${Platform.pathSeparator}${safeApkFileName(release.version)}';
    final apkFile = File(filePath);
    var handedToInstaller = false;
    try {
      var downloaded = false;
      var allMissing = true;
      var invalidFile = false;
      for (final url in candidateUrls) {
        if (cancelToken.isCancelled) return '已取消下载';
        try {
          await client.download(
            url,
            filePath,
            cancelToken: cancelToken,
            onReceiveProgress: onProgress,
            options: Options(
              sendTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(minutes: 5),
              followRedirects: true,
            ),
          );
          allMissing = false;
          if (cancelToken.isCancelled) return '已取消下载';
          downloaded = await verifyDownloadedApk(
            apkFile,
            expectedSha256: release.sha256,
            expectedSizeBytes: release.apkSizeBytes,
          );
          if (downloaded) break;
          invalidFile = true;
          if (await apkFile.exists()) await apkFile.delete();
        } on DioException catch (e) {
          if (e.response?.statusCode != 404) allMissing = false;
        } on FileSystemException {
          return '无法读写安装包，请检查剩余空间';
        } on Exception {
          allMissing = false;
        }
      }
      if (cancelToken.isCancelled) return '已取消下载';
      if (!downloaded) {
        if (invalidFile) return '安装包校验未通过，请尝试「浏览器下载」';
        if (allMissing) return '新版本安装包正在构建中，请稍后再试或点击「浏览器下载」';
        return '下载失败，请尝试「浏览器下载」';
      }

      // 镜像重试只处理下载和文件完整性。调用系统安装器后不重复下载、安装。
      final bool? matches;
      try {
        matches = await const MethodChannel('sgu_box/app_launcher')
            .invokeMethod<bool>('verifyUpdatePackage', {
          'path': filePath,
          'version': release.version,
        }).timeout(const Duration(seconds: 30));
      } on Exception {
        return '无法核对安装包，请前往官方发布页查看';
      }
      if (cancelToken.isCancelled) return '已取消下载';
      if (matches != true) {
        return '安装包的应用、版本或签名与本机不匹配，已停止安装';
      }
      try {
        final openResult = await openInstaller(filePath);
        if (openResult.type != ResultType.done) {
          return '下载完成，但未能自动打开安装器：${openResult.message}';
        }
      } on Exception {
        return '下载完成，但未能自动打开安装器，请尝试「浏览器下载」';
      }
      handedToInstaller = true;
      return null;
    } finally {
      if (!handedToInstaller) {
        try {
          if (await apkFile.exists()) await apkFile.delete();
          await dir.delete();
        } on FileSystemException {
          // 系统稍后可回收临时目录。
        }
      }
    }
  }
}
