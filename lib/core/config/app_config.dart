/// 韶院盒子发布与更新配置
class AppConfig {
  AppConfig._();

  /// 将下方占位替换为你的 GitHub 仓库（格式：用户名/仓库名），
  /// 推送 v1.1.0 等标签触发 GitHub Release 后，App 启动即会自动检测并弹窗更新。
  static const String githubRepo = 'yanyun340/sgu-box';

  static bool get isUpdateRepoConfigured =>
      githubRepo.contains('/') && !githubRepo.startsWith('YOUR_GITHUB_USERNAME');

  /// 国内校园网 GitHub Releases 文件下载加速前缀（直连失败或慢时自动兜底）
  static const List<String> downloadMirrorPrefixes = [
    'https://ghfast.top/',
    'https://gh-proxy.com/',
    '', // 原生 GitHub 直连兜底
  ];
}
