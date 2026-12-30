# 韶院盒子 (SGU Box)

**韶院盒子**（`sgu_box`）是一款面向**韶关学院**在校师生的校园一站式工具聚合应用。应用采用 **Local-First（本地优先、零后端服务器）** 架构设计，所有课表数据、身份码、偏好设置与登录凭据均仅保存在用户设备本地，不经过任何第三方中转服务器，轻量、安全且离线可用。

---

## 核心特性

- **校园课表**：支持周视图 / 日视图切换、课程时间轴与当前周次展示，离线随时查课。
- **Telegram 风格液态玻璃导航栏**：底部悬浮液态玻璃（Liquid Glass）质感导航栏，兼顾流畅切换手感与视觉通透度。
- **完整深色模式（Dark Mode）**：支持跟随系统或手动切换浅色 / 深色主题，夜间查课、亮码更护眼。
- **身份码与快递码**：集中管理校园身份码、快递取件码，亮码时自动提亮屏幕，支持离线秒开。
- **学习通集成**：内置学习通快捷入口，无缝衔接课程签到、作业与资料查看。
- **微信扫一扫生活快捷入口**：一键直达「**塔内生活**」与「**C+服务端**」等高频校园生活服务，省去翻找小程序的繁琐步骤。
- **桌面快捷方式（Quick Actions）**：长按应用图标即可直达课表、亮码、扫一扫等高频页面。
- **应用内自动更新**：自动检测 GitHub Releases 新版本，支持应用内查看更新日志并一键下载安装（Android）。

---

## 安装指南

请前往 [GitHub Releases](https://github.com/yanyun340/sgu-box/releases) 页面下载最新版本的安装包。

### Android

1. 在最新 Release 附件中下载 `sgu-box-v<版本号>-arm64.apk`（面向主流 64 位 Android 设备的精简包）。
2. 在手机上打开 APK 文件，按系统提示允许「安装未知来源应用」后完成安装。

> 注：本项目当前仅维护与发布 Android 版本，不再为 iOS 提供构建与更新。

### 安装包完整性校验

每个正式 Release 均附带 `SHA256SUMS.txt`，下载后可在同目录下执行校验：

```bash
# macOS / Linux
sha256sum -c SHA256SUMS.txt
```

```powershell
# Windows PowerShell
Get-FileHash .\sgu-box-v1.1.0-arm64.apk -Algorithm SHA256
```

---

## 本地开发

### 环境要求

- Flutter SDK（`stable` 渠道，Dart SDK `>=3.4.0 <4.0.0`）
- Java 21（Android 构建）

### 常用命令

```bash
# 安装依赖
flutter pub get

# 静态代码检查
flutter analyze --no-fatal-infos

# 运行单元测试
flutter test

# 启动本地调试
flutter run
```

---

## 一键发版流程

项目提供 PowerShell 发布辅助脚本 [scripts/release.ps1](scripts/release.ps1)，并与 [GitHub Actions 发布流水线](.github/workflows/build.yml) 联动，支持一键准备发版：

```powershell
.\scripts\release.ps1 -Version 1.1.0 -BuildNumber 2
```

脚本会自动完成以下步骤：

1. 检查 Git 工作区是否干净，并确认目标标签 `v<Version>` 尚未存在。
2. 更新 `pubspec.yaml` 中的 `version: <Version>+<BuildNumber>`。
3. 运行 `flutter analyze --no-fatal-infos` 与 `flutter test` 确保代码质量。
4. 自动提交 `chore: release v<Version>` 并创建附注标签 `v<Version>`。
5. 打印推送命令（脚本**不会**自动执行 `git push`），确认无误后手动执行：

```bash
git push origin main
git push origin v1.1.0
```

推送 `v*` 标签后，GitHub Actions 将自动构建签名版 `arm64` APK，生成 `SHA256SUMS.txt`，并创建 GitHub Release 自动附带全部产物。

标签发布需要配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD` 和 `ANDROID_STORE_PASSWORD` 四项 Actions Secrets。主仓库还会核对已发布版本的签名证书指纹。计划轮换签名密钥时，需先调整流水线和客户端的签名检查并测试旧版本升级。无密钥的本地构建和普通分支手动构建仅供测试。

应用内安装会检查 APK 文件头、已知大小、SHA-256、包名、版本号和签名。获取不到摘要时，应用只提供官方发布页入口。

> 如需手动触发构建测试，也可在 GitHub 仓库的 **Actions -> 构建与发布 Android 正式版 -> Run workflow** 中填写可选参数 `version`（例如 `1.1.0`）执行构建。

---

## 开源致谢与第三方许可

本项目部分液态玻璃交互物理与光学折射实现参考并移植自 MIT 开源项目 [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass)（经由 LeiBox 组件目录发现）。完整第三方开源许可声明请见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
