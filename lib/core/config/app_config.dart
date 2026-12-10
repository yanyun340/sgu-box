/// 韶院盒子发布与更新配置
class AppConfig {
  AppConfig._();

  /// GitHub 主发布仓库（格式：用户名/仓库名）
  static const String githubRepo = 'yanyun340/sgu-box';

  /// GitCode 国内高速发布镜像仓库（免梯子直连，优先用于检查更新与下载 APK）
  static const String gitcodeRepo = 'yanyun344/sgu-box';

  static bool get isUpdateRepoConfigured =>
      githubRepo.contains('/') && !githubRepo.startsWith('YOUR_GITHUB_USERNAME');

  static bool get isGitCodeMirrorConfigured =>
      gitcodeRepo.contains('/') && gitcodeRepo.trim().isNotEmpty;

  /// 国内校园网 GitHub Releases 文件下载加速前缀（当回退 GitHub 下载时依次尝试）
  static const List<String> downloadMirrorPrefixes = [
    'https://gh-proxy.com/',
    'https://hk.gh-proxy.com/',
    'https://ghproxy.net/',
    '', // 原生 GitHub 直连兜底
  ];
}
