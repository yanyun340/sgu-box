import 'dart:io';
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
  });

  final String version;
  final String tagName;
  final String changelog;
  final String apkUrl;
  final String htmlUrl;
  final int apkSizeBytes;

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
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      headers: const {
        'Accept': 'application/vnd.github+json',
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

  /// 检查 GitHub Releases 最新版本
  static Future<UpdateCheckResult> checkForUpdate({bool ignoreSkipped = false}) async {
    final currentVersion = await getCurrentVersion();

    if (!AppConfig.isUpdateRepoConfigured) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '尚未在 app_config.dart 配置 GitHub 仓库地址',
      );
    }

    try {
      final apiUrl =
          'https://api.github.com/repos/${AppConfig.githubRepo}/releases/latest';
      final response = await _dio.get<Map<String, dynamic>>(apiUrl);
      final data = response.data;
      if (data == null) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          message: '未获取到版本信息',
        );
      }

      final tagName = (data['tag_name'] as String? ?? '').trim();
      final body = (data['body'] as String? ?? '修复已知问题并优化使用体验').trim();
      final htmlUrl = (data['html_url'] as String? ?? '').trim();
      final assets = (data['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();

      if (tagName.isEmpty || compareVersions(tagName, currentVersion) <= 0) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          message: '当前已是最新版本（v$currentVersion）',
        );
      }

      if (!ignoreSkipped) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_ignoredTagKey) == tagName) {
          return UpdateCheckResult(currentVersion: currentVersion);
        }
      }

      // 优先选择精简版 arm64-v8a APK，其次回退任意 APK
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

      return UpdateCheckResult(
        currentVersion: currentVersion,
        release: ReleaseInfo(
          version: tagName.replaceFirst(RegExp(r'^[vV]'), ''),
          tagName: tagName,
          changelog: body.isEmpty ? '性能优化与体验提升' : body,
          apkUrl: apkUrl,
          htmlUrl: htmlUrl,
          apkSizeBytes: apkSize,
        ),
      );
    } on DioException catch (e) {
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout;
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: isTimeout
            ? '连接 GitHub 超时，请稍后重试或切换网络'
            : '无法连接更新服务（GitHub 不可达），请检查网络后重试',
      );
    } catch (_) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        message: '检查更新失败，请检查网络连接后重试',
      );
    }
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

    final dir = await getTemporaryDirectory();
    final filePath =
        '${dir.path}${Platform.pathSeparator}sgu_box_${release.version}.apk';

    Object? lastError;
    for (final prefix in AppConfig.downloadMirrorPrefixes) {
      if (cancelToken.isCancelled) return '已取消下载';
      final url = '$prefix${release.apkUrl}';
      try {
        await _dio.download(
          url,
          filePath,
          cancelToken: cancelToken,
          onReceiveProgress: onProgress,
          options: Options(
            receiveTimeout: const Duration(minutes: 5),
            followRedirects: true,
          ),
        );
        final openResult = await OpenFilex.open(
          filePath,
          type: 'application/vnd.android.package-archive',
        );
        if (openResult.type != ResultType.done) {
          return '下载完成，但未能自动打开安装器：${openResult.message}';
        }
        return null;
      } catch (e) {
        if (cancelToken.isCancelled) return '已取消下载';
        lastError = e;
      }
    }
    return '下载失败，请尝试「浏览器下载」（$lastError）';
  }
}
