import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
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
      final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
      return clean
          .split('.')
          .map((part) => int.tryParse(part) ?? 0)
          .toList();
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
  static ReleaseInfo? _parseReleaseMap(
    Map<String, dynamic> data, {
    required String fallbackHtmlUrl,
  }) {
    final tagName = (data['tag_name'] as String? ?? '').trim();
    if (tagName.isEmpty || !_validTagReg.hasMatch(tagName)) return null;

    final body = (data['body'] as String? ?? '修复已知问题并优化使用体验').trim();
    final htmlUrl =
        (data['html_url'] as String? ?? fallbackHtmlUrl).trim();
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

    return ReleaseInfo(
      version: tagName.replaceFirst(RegExp(r'^[vV]'), ''),
      tagName: tagName,
      changelog: body.isEmpty ? '性能优化与体验提升' : body,
      apkUrl: apkUrl,
      htmlUrl: htmlUrl,
      apkSizeBytes: apkSize,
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
    final expectedPrefix = requireDownloadPath
        ? '/$repoLower/releases/download/'
        : '/$repoLower/';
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
    if (version.isEmpty) {
      version = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    } else if (!_validTagReg.hasMatch(version)) {
      return null;
    }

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
    if (!isTrustedRepoUrl(apkUrl, repo: repo, requireDownloadPath: true)) {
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
    final sha256 = _sha256HexReg.hasMatch(rawSha) ? rawSha : '';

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
      sha256: sha256,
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

  /// 校验已下载的 APK 文件完整性：验证 ZIP/APK 魔数（拦截代理返回的假 200 HTML 报错页）及可选 SHA-256
  @visibleForTesting
  static Future<bool> verifyDownloadedApk(
    File file, {
    String expectedSha256 = '',
  }) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len < 4) return false;

    final header = await file.openRead(0, 4).fold<List<int>>(
      <int>[],
      (acc, chunk) {
        acc.addAll(chunk);
        return acc;
      },
    );
    // APK 本质是 ZIP 包，前两字节必为 0x50 0x4B ('PK')
    if (header.length < 2 || header[0] != 0x50 || header[1] != 0x4B) {
      return false;
    }

    final targetHash = expectedSha256.trim().toLowerCase();
    if (_sha256HexReg.hasMatch(targetHash)) {
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString().toLowerCase() != targetHash) {
        return false;
      }
    }
    return true;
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

  /// 第二级：免 API 探测 `/releases/latest` 的 302 Location 提取最新 tag（并发竞速，不消耗 API 配额）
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
            if (!isTrustedRepoUrl(apkUrl, repo: repo, requireDownloadPath: true) ||
                !isTrustedRepoUrl(htmlUrl, repo: repo)) {
              return null;
            }
            return ReleaseInfo(
              version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
              tagName: tag,
              changelog: '发现新版本 $tag，可点击「立即更新」下载安装或前往发布页查看详细日志',
              apkUrl: apkUrl,
              htmlUrl: htmlUrl,
            );
          },
      ],
      stageTimeout: const Duration(seconds: 4),
    );
  }

  /// 第三级：从 GitHub Releases API 获取最新正式 Release（含代理并发兜底）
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
            final parsed = _parseReleaseMap(
              data,
              fallbackHtmlUrl:
                  'https://github.com/${AppConfig.githubRepo}/releases',
            );
            if (parsed == null) return null;
            if (parsed.apkUrl.isNotEmpty &&
                !isTrustedRepoUrl(parsed.apkUrl, requireDownloadPath: true)) {
              return null;
            }
            if (parsed.htmlUrl.isNotEmpty && !isTrustedRepoUrl(parsed.htmlUrl)) {
              return null;
            }
            return parsed;
          },
      ],
      stageTimeout: const Duration(seconds: 4),
    );
  }

  /// 检查最新版本（三级瀑布兜底 + 12 秒总时长预算：静态 latest.json -> 免 API 302 探测 -> GitHub API）
  static Future<UpdateCheckResult> checkForUpdate({bool ignoreSkipped = false}) async {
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

    // 2. 降级免 API 的 /releases/latest 302 跳转探测（绕开 60次/小时 匿名限流）
    if (latest == null && DateTime.now().isBefore(deadline)) {
      try {
        latest = await _fetchLatestFromRedirectProbe();
        if (latest != null) lastError = null;
      } catch (e) {
        lastError ??= e;
      }
    }

    // 3. 最终兜底 GitHub Releases API
    if (latest == null && DateTime.now().isBefore(deadline)) {
      try {
        latest = await _fetchLatestFromGitHub();
        if (latest != null) lastError = null;
      } catch (e) {
        lastError ??= e;
      }
    }

    if (latest == null) {
      if (lastError is DioException) {
        final isTimeout = lastError.type == DioExceptionType.connectionTimeout ||
            lastError.type == DioExceptionType.receiveTimeout ||
            lastError.type == DioExceptionType.sendTimeout;
        return UpdateCheckResult(
          currentVersion: currentVersion,
          message: isTimeout
              ? '连接更新服务超时，请稍后重试或切换网络'
              : '暂时无法连接更新服务，请检查网络后重试',
        );
      }
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '当前已是最新版本（v$currentVersion）',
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
    if (release.apkUrl.isEmpty) {
      return '该版本未附带 Android APK 文件，请前往发布页查看';
    }
    if (!isTrustedRepoUrl(release.apkUrl, requireDownloadPath: true)) {
      return '更新包链接未通过安全校验，请前往官方发布页手动下载';
    }

    final dir = await getTemporaryDirectory();
    final filePath =
        '${dir.path}${Platform.pathSeparator}${safeApkFileName(release.version)}';

    final candidateUrls = buildDownloadCandidateUrls(
      apkUrl: release.apkUrl,
      remoteMirrorPrefixes: release.mirrorPrefixes,
    );
    if (candidateUrls.isEmpty) {
      return '更新包链接未通过安全校验，请前往官方发布页手动下载';
    }

    final apkFile = File(filePath);
    Object? lastError;
    var sawNotFound = false;
    for (final url in candidateUrls) {
      if (cancelToken.isCancelled) return '已取消下载';
      try {
        await _dio.download(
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

        final valid = await verifyDownloadedApk(
          apkFile,
          expectedSha256: release.sha256,
        );
        if (!valid) {
          if (await apkFile.exists()) {
            await apkFile.delete();
          }
          lastError = '下载文件校验未通过，正在尝试下一个镜像节点';
          continue;
        }

        final openResult = await OpenFilex.open(
          filePath,
          type: 'application/vnd.android.package-archive',
        );
        if (openResult.type != ResultType.done) {
          return '下载完成，但未能自动打开安装器：${openResult.message}';
        }
        return null;
      } on DioException catch (e) {
        if (cancelToken.isCancelled) return '已取消下载';
        if (e.response?.statusCode == 404) {
          sawNotFound = true;
        }
        lastError = e;
      } catch (e) {
        if (cancelToken.isCancelled) return '已取消下载';
        lastError = e;
      }
    }
    if (sawNotFound) {
      return '新版本安装包正在构建中，请稍后再试或点击「浏览器下载」';
    }
    return '下载失败，请尝试「浏览器下载」（$lastError）';
  }
}
