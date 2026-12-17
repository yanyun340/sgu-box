/// 韶院盒子发布与更新配置
class AppConfig {
  AppConfig._();

  /// GitHub 主发布仓库（格式：用户名/仓库名）
  static const String githubRepo = 'yanyun340/sgu-box';

  static bool get isUpdateRepoConfigured =>
      githubRepo.contains('/') && !githubRepo.startsWith('YOUR_GITHUB_USERNAME');

  /// 国内校园网 GitHub Releases 文件下载加速前缀（依次尝试）
  static const List<String> downloadMirrorPrefixes = [
    'https://gh-proxy.com/',
    'https://hk.gh-proxy.com/',
    'https://ghproxy.net/',
    '', // 原生 GitHub 直连兜底
  ];
}
