/// 韶院盒子发布与更新配置
class AppConfig {
  AppConfig._();

  /// GitHub 主发布仓库（格式：用户名/仓库名）
  static const String githubRepo = 'yanyun340/sgu-box';

  /// 由 CI 产后自动维护的静态版本元数据分支（承载 latest.json，零 API 限流）
  static const String releaseMetaBranch = 'release-meta';

  static bool get isUpdateRepoConfigured =>
      githubRepo.contains('/') && !githubRepo.startsWith('YOUR_GITHUB_USERNAME');

  /// 静态 latest.json 多源读取地址（优先国内代理与 jsDelivr CDN，彻底避开 GitHub API 60次/小时限流）
  static List<String> get latestMetaUrls => [
        'https://gh-proxy.com/https://raw.githubusercontent.com/$githubRepo/$releaseMetaBranch/latest.json',
        'https://fastly.jsdelivr.net/gh/$githubRepo@$releaseMetaBranch/latest.json',
        'https://cdn.jsdelivr.net/gh/$githubRepo@$releaseMetaBranch/latest.json',
        'https://gcore.jsdelivr.net/gh/$githubRepo@$releaseMetaBranch/latest.json',
        'https://raw.githubusercontent.com/$githubRepo/$releaseMetaBranch/latest.json',
      ];

  /// 免 API 探测最新版本的 Releases/latest 跳转地址（从 302 Location 提取 tag，不消耗 API 配额）
  static List<String> get latestReleaseProbeUrls => [
        'https://gh-proxy.com/https://github.com/$githubRepo/releases/latest',
        'https://hk.gh-proxy.com/https://github.com/$githubRepo/releases/latest',
        'https://github.com/$githubRepo/releases/latest',
      ];

  /// 国内校园网 GitHub Releases 文件下载加速前缀（与 latest.json 远程列表合并去重）
  static const List<String> downloadMirrorPrefixes = [
    'https://gh-proxy.com/',
    'https://hk.gh-proxy.com/',
    'https://ghproxy.net/',
    '', // 原生 GitHub 直连兜底
  ];
}
