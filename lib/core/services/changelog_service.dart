import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChangelogSection {
  const ChangelogSection({
    required this.heading,
    required this.items,
  });

  final String heading;
  final List<String> items;
}

class ChangelogRelease {
  const ChangelogRelease({
    required this.version,
    required this.date,
    required this.sections,
  });

  /// 纯语义版本号（不带 v 前缀），例如 `1.1.4`
  final String version;
  final String date;
  final List<ChangelogSection> sections;

  String get tag => 'v$version';

  int get totalItems =>
      sections.fold<int>(0, (sum, sec) => sum + sec.items.length);
}

/// 本地更新日志解析与「更新后首次打开弹窗」检测服务
class ChangelogService {
  ChangelogService._();

  static const _seenVersionKey = 'sgu_box_last_seen_changelog_version_v1';

  @visibleForTesting
  static Future<String> Function()? currentVersionOverride;

  @visibleForTesting
  static Future<List<ChangelogRelease>> Function()? loadAllOverride;

  /// 加载打包在 App 内的完整更新日志
  static Future<List<ChangelogRelease>> loadAll() async {
    if (loadAllOverride != null) {
      return loadAllOverride!();
    }
    try {
      final raw = await rootBundle.loadString('CHANGELOG.md');
      return parseMarkdown(raw);
    } catch (_) {
      return const [];
    }
  }

  /// 获取当前 App 语义版本号（如 `1.1.4`）
  static Future<String> currentVersion() async {
    if (currentVersionOverride != null) {
      return (await currentVersionOverride!())
          .replaceFirst(RegExp(r'^v'), '')
          .trim();
    }
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version.replaceFirst(RegExp(r'^v'), '').trim();
    } catch (_) {
      return '';
    }
  }

  /// 检查当前版本是否为更新后首次启动；若是，则返回对应的更新日志
  static Future<ChangelogRelease?> checkWhatsNew() async {
    final current = await currentVersion();
    if (current.isEmpty) return null;

    final prefs = await SharedPreferences.getInstance();
    final lastSeen = prefs.getString(_seenVersionKey);
    if (lastSeen == current) return null;

    final releases = await loadAll();
    if (releases.isEmpty) return null;

    ChangelogRelease matched = releases.first;
    for (final r in releases) {
      if (r.version == current) {
        matched = r;
        break;
      }
    }
    // 若用户已读过回退展示的同一份日志版本（例如测试包 1.6.5-preview 复用 1.6.5 日志），不再重复弹窗
    if (lastSeen == matched.version) return null;
    return matched;
  }

  /// 记录当前版本已展示过更新说明（优先写入实际运行版本号，防止预发布/测试包版本号与回退日志版本号不一致导致每次启动重复弹窗）
  static Future<void> markVersionSeen(String version) async {
    final clean = version.replaceFirst(RegExp(r'^v'), '').trim();
    final current = await currentVersion();
    final target = current.isNotEmpty ? current : clean;
    if (target.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seenVersionKey, target);
  }

  /// 纯函数解析 `CHANGELOG.md`（便于单元测试）
  static List<ChangelogRelease> parseMarkdown(String markdown) {
    final releases = <ChangelogRelease>[];
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');

    String? currentVersion;
    String currentDate = '';
    var currentSections = <ChangelogSection>[];
    String currentHeading = '更新内容';
    var currentItems = <String>[];

    void flushSection() {
      if (currentItems.isNotEmpty) {
        currentSections.add(
          ChangelogSection(
            heading: currentHeading,
            items: List<String>.unmodifiable(currentItems),
          ),
        );
        currentItems = <String>[];
      }
    }

    void flushRelease() {
      flushSection();
      if (currentVersion != null && currentSections.isNotEmpty) {
        releases.add(
          ChangelogRelease(
            version: currentVersion!,
            date: currentDate,
            sections: List<ChangelogSection>.unmodifiable(currentSections),
          ),
        );
      }
      currentVersion = null;
      currentDate = '';
      currentSections = <ChangelogSection>[];
      currentHeading = '更新内容';
      currentItems = <String>[];
    }

    final releaseHeaderRe = RegExp(
      r'^##\s+\[?v?([0-9]+\.[0-9]+\.[0-9]+(?:[-+][^\s\]]+)?)\]?(?:\s*[-–—]\s*(.+))?$',
    );
    final sectionHeaderRe = RegExp(r'^###\s+(.+)$');
    final bulletRe = RegExp(r'^[-*]\s+(.+)$');

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final relMatch = releaseHeaderRe.firstMatch(line);
      if (relMatch != null) {
        flushRelease();
        currentVersion = relMatch.group(1)!.trim();
        currentDate = (relMatch.group(2) ?? '').trim();
        continue;
      }

      if (currentVersion == null) continue;

      final secMatch = sectionHeaderRe.firstMatch(line);
      if (secMatch != null) {
        flushSection();
        currentHeading = secMatch.group(1)!.trim();
        continue;
      }

      final itemMatch = bulletRe.firstMatch(line);
      if (itemMatch != null) {
        currentItems.add(itemMatch.group(1)!.trim());
      }
    }

    flushRelease();
    return releases;
  }
}
