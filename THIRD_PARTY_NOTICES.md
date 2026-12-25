# 第三方开源许可与致谢（Third-Party Notices）

本项目（**韶院盒子 / SGU Box**）在部分液态玻璃交互物理与光学着色器实现中参考并移植了以下开源项目的算法与设计，在此保留其原始版权与开源许可声明。

---

## 1. Liquid Glass UI (`bilalgursen/liquid-glass`)

- **上游仓库**：https://github.com/bilalgursen/liquid-glass
- **组件文档**：https://liquidglass.onemorethink.dev/docs/slider
- **涉及文件**：
  - `lib/core/motion/liquid_glass_physics.dart`（解析阻尼弹簧、按压光学插值与三弹簧液态拉颈弹出状态机）
  - `lib/core/widgets/liquid_glass_controls.dart`（液态玻璃滑块、开关与透镜状态机）
  - `lib/core/widgets/anchored_blur_menu.dart`（液态拉颈分离弹出菜单，参考 `glass-popup.tsx`）
  - `shaders/liquid_glass_control.frag`（单通道解析 SDF 折射与色散着色器）
  - `shaders/liquid_glass_popup.frag`（多项式 `smooth-min` 液态融桥弹出菜单着色器）
- **开源协议**：MIT License

```text
MIT License

Copyright (c) 2026 Bilal Abdullah Gürşen

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## 2. 其他开源依赖

本项目依赖的 Dart / Flutter 第三方包（详见 `pubspec.yaml` 与 `pubspec.lock`）各自遵循其上游仓库声明的开源协议（主要为 BSD-3-Clause、MIT 与 Apache-2.0）。
