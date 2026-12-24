import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'liquid_glass_optics.dart';

/// 标记当前子树是否已处于 `LiquidGlassAmbientBackdrop` 与 `BackdropGroup` 之内，
/// 避免嵌套重复绘制，并让所有非着色器卡片共享单次 GPU 模糊通道。
class _LiquidGlassBackdropScope extends InheritedWidget {
  const _LiquidGlassBackdropScope({required super.child});

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LiquidGlassBackdropScope>() !=
      null;

  @override
  bool updateShouldNotify(_LiquidGlassBackdropScope oldWidget) => false;
}

/// iOS 26 风格克制纯净的 Apple 光学背板 + `BackdropGroup` 共享毛玻璃通道：
/// - 告别杂乱彩色大色块：浅色保持 Apple 标志性的纯净银瓷高调底色，深色保持深邃 OLED 碳黑
/// - 仅在顶部天光与极淡冷银反光处提供克制的空间景深，让真实卡片与光学玻璃透镜成为视觉主角
class LiquidGlassAmbientBackdrop extends StatelessWidget {
  const LiquidGlassAmbientBackdrop({
    super.key,
    required this.child,
    this.forcePaint = false,
  });

  final Widget child;
  final bool forcePaint;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final active = p.liquidGlassEnabled && !highContrast;

    if (!active) {
      return ColoredBox(color: p.canvas, child: child);
    }
    if (!forcePaint && _LiquidGlassBackdropScope.isActive(context)) {
      return child;
    }

    return _LiquidGlassBackdropScope(
      child: BackdropGroup(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _AppleStudioBackdropPainter(
                      isDark: isDark,
                      baseTop: p.ambientTop,
                      baseBottom: p.ambientBottom,
                      accent: p.ambientAccent,
                    ),
                  ),
                ),
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _AppleStudioBackdropPainter extends CustomPainter {
  const _AppleStudioBackdropPainter({
    required this.isDark,
    required this.baseTop,
    required this.baseBottom,
    required this.accent,
  });

  final bool isDark;
  final Color baseTop;
  final Color baseBottom;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // 1. 纯净 Apple HIG 基底（浅色柔和银白、深色纯粹碳黑）
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.45, 1.0],
        colors: [baseTop, baseBottom, baseBottom],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    // 2. 克制的演播室顶部天光（为顶部与卡片提供极细腻的光学空气感，绝不喧宾夺主）
    final shortSide = size.shortestSide;
    void drawSoftLight(Offset center, double radius, Color color) {
      final orbRect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color,
            color.withValues(alpha: color.a * 0.32),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(orbRect);
      canvas.drawCircle(center, radius, paint);
    }

    drawSoftLight(
      Offset(size.width * 0.22, size.height * 0.02),
      shortSide * 0.85,
      accent.withValues(alpha: isDark ? 0.16 : 0.14),
    );
    drawSoftLight(
      Offset(size.width * 0.88, size.height * 0.12),
      shortSide * 0.65,
      (isDark ? const Color(0xFF6366F1) : const Color(0xFFA5B4FC))
          .withValues(alpha: isDark ? 0.10 : 0.09),
    );
    if (!isDark) {
      drawSoftLight(
        Offset(size.width * 0.5, size.height * 0.88),
        shortSide * 0.72,
        const Color(0xFFBAE6FD).withValues(alpha: 0.11),
      );
    }
  }

  @override
  bool shouldRepaint(_AppleStudioBackdropPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.baseTop != baseTop ||
      oldDelegate.baseBottom != baseBottom ||
      oldDelegate.accent != accent;
}

/// iOS 26 标志性实时动态菲涅尔镜面棱边 + 指尖触控辉光绘制器：
/// - 通过 `repaint` 直接订阅全局陀螺仪 `lightVector` 与按压辉光动画，**零 Widget 重建**
/// - 模拟真实曲面玻璃的菲涅尔反射：迎光对角弧段呈现刀锋般锐利的纯白镜面高光，侧边自然渐隐
/// - 浅色模式下叠加 0.55px 极细外轮廓对比阴影线，让高光玻璃边在浅色背景上依然立体清晰
/// - 触控按压时在手指精确落点绽放柔和液态镜面光斑，并同步点亮近侧玻璃棱边
class LiquidGlassRimPainter extends CustomPainter {
  LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.strokeWidth = 1.25,
    this.intensity = 1.0,
    this.accentTint,
    this.lightListenable,
    this.touchUvListenable,
    this.touchGlowListenable,
    this.paintTouchSpotlight = false,
  }) : super(
          repaint: Listenable.merge([
            if (lightListenable != null) lightListenable,
            if (touchUvListenable != null) touchUvListenable,
            if (touchGlowListenable != null) touchGlowListenable,
          ]),
        );

  final BorderRadius borderRadius;
  final bool isDark;
  final double strokeWidth;
  final double intensity;
  final Color? accentTint;
  final ValueListenable<Offset>? lightListenable;
  final ValueListenable<Offset>? touchUvListenable;
  final ValueListenable<double>? touchGlowListenable;
  final bool paintTouchSpotlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final k = intensity.clamp(0.4, 1.5);
    final rawLight = lightListenable?.value ?? LiquidGlassOptics.defaultLight;
    final touchGlow = touchGlowListenable?.value ?? 0.0;
    final touchUv = touchUvListenable?.value ?? const Offset(0.5, 0.5);

    // 触控时让菲涅尔高光方向轻微偏向指尖位置，形成「手指点亮玻璃边」的物理质感
    Offset light = rawLight;
    if (touchGlow > 0.01) {
      final fingerDir = Offset(
        (touchUv.dx * 2.0 - 1.0).clamp(-1.0, 1.0),
        (touchUv.dy * 2.0 - 1.0).clamp(-1.0, 1.0),
      );
      light = Offset.lerp(rawLight, fingerDir, 0.42 * touchGlow)!;
    }

    final beginAlign = Alignment(light.dx.clamp(-1.1, 1.1), light.dy.clamp(-1.1, 1.1));
    final endAlign = Alignment(-beginAlign.x, -beginAlign.y);
    final outerRRect = borderRadius.toRRect(rect);

    // 1. 触控指尖液态镜面光斑（在圆角裁切内柔和绽放）
    if (paintTouchSpotlight && touchGlow > 0.005) {
      canvas.save();
      canvas.clipRRect(outerRRect);
      final center = Offset(touchUv.dx * size.width, touchUv.dy * size.height);
      final spotRadius = (size.longestSide * 0.55).clamp(72.0, 220.0);
      final spotPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(
              alpha: (isDark ? 0.24 : 0.62) * touchGlow,
            ),
            (accentTint ?? const Color(0xFF60A5FA)).withValues(
              alpha: (isDark ? 0.09 : 0.14) * touchGlow,
            ),
            Colors.transparent,
          ],
          stops: const [0.0, 0.42, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: spotRadius));
      canvas.drawCircle(center, spotRadius, spotPaint);
      canvas.restore();
    }

    // 2. 极细外缘光学定义线（让亮色背景下的透明白高光棱边具备真实 3D 玻璃厚度）
    if (!isDark) {
      final crispContour = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = Colors.black.withValues(alpha: (0.075 * k).clamp(0.0, 0.14));
      canvas.drawRRect(outerRRect.deflate(0.3), crispContour);
    }

    // 3. 主菲涅尔镜面高光棱边（迎光面纯白强刀锋高光 → 侧面透明 → 对侧全内反射副高光）
    final specularRRect = outerRRect.deflate(strokeWidth * 0.5 + (isDark ? 0.0 : 0.35));
    final glowBoost = 1.0 + touchGlow * 0.28;
    final tint = accentTint ?? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF60A5FA));

    final outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: beginAlign,
        end: endAlign,
        stops: const [0.0, 0.22, 0.50, 0.78, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.76 * k * glowBoost).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.22 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.05 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.14 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.48 * k * glowBoost).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (1.0 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.62 * k).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.12 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.46 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.94 * k).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);
    canvas.drawRRect(specularRRect, outerPaint);

    // 4. 顶部弧形内倒角柔光（模拟曲面玻璃折射聚集的内部亮带）
    final innerInset = strokeWidth + 0.85;
    if (size.width > innerInset * 4 && size.height > innerInset * 4) {
      final innerRRect = outerRRect.deflate(innerInset);
      final bevelPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = LinearGradient(
          begin: beginAlign,
          end: endAlign,
          stops: const [0.0, 0.30, 0.70, 1.0],
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: (0.24 * k).clamp(0.0, 1.0)),
                  Colors.transparent,
                  Colors.transparent,
                  Colors.white.withValues(alpha: (0.10 * k).clamp(0.0, 1.0)),
                ]
              : [
                  Colors.white.withValues(alpha: (0.85 * k).clamp(0.0, 1.0)),
                  Colors.transparent,
                  Colors.transparent,
                  Colors.white.withValues(alpha: (0.36 * k).clamp(0.0, 1.0)),
                ],
        ).createShader(rect);
      canvas.drawRRect(innerRRect, bevelPaint);
    }
  }

  @override
  bool shouldRepaint(LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.intensity != intensity ||
      oldDelegate.accentTint != accentTint ||
      oldDelegate.paintTouchSpotlight != paintTouchSpotlight ||
      oldDelegate.lightListenable != lightListenable ||
      oldDelegate.touchUvListenable != touchUvListenable ||
      oldDelegate.touchGlowListenable != touchGlowListenable;
}

/// 通用 iOS 26 液态玻璃表面容器：
/// - `opticalLens: true`（悬浮导航栏 / 胶囊 / 分段控件 / 弹窗 / 底部弹层 / 地图浮层）：
///   启用 Impeller 真实 GLSL 透镜折射 + 棱镜色散 + 实时陀螺仪菲涅尔高光 + 指尖光斑
/// - `opticalLens: false`（长列表卡片 `TactileCard`）：
///   使用共享通道 `BackdropFilter.grouped` + 实时陀螺仪菲涅尔高光棱边 + 指尖液态光斑，保持 120fps 顺滑
class LiquidGlassSurface extends StatefulWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.padding,
    this.color,
    this.useBackdropBlur = true,
    this.opticalLens = false,
    this.blurSigma = 16,
    this.lensIntensity = 1.0,
    this.lensTintAlpha,
    this.showShadow = true,
    this.rimIntensity = 1.05,
    this.rimStrokeWidth = 1.25,
    this.pressed = false,
    this.interactiveGlow = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final bool useBackdropBlur;
  final bool opticalLens;
  final double blurSigma;
  final double lensIntensity;
  final double? lensTintAlpha;
  final bool showShadow;
  final double rimIntensity;
  final double rimStrokeWidth;
  final bool pressed;
  final bool interactiveGlow;

  @override
  State<LiquidGlassSurface> createState() => _LiquidGlassSurfaceState();
}

class _LiquidGlassSurfaceState extends State<LiquidGlassSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glowCtrl;
  final ValueNotifier<Offset> _touchUv =
      ValueNotifier<Offset>(const Offset(0.5, 0.5));
  bool _pointerDown = false;

  @override
  void initState() {
    super.initState();
    _glowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 280),
      value: widget.pressed ? 0.85 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pressed != widget.pressed && !_pointerDown) {
      if (widget.pressed) {
        _glowCtrl.animateTo(0.85, curve: Curves.easeOut);
      } else {
        _glowCtrl.animateBack(0.0, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  void dispose() {
    _glowCtrl.dispose();
    _touchUv.dispose();
    super.dispose();
  }

  void _updateTouch(Offset localPos, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _touchUv.value = Offset(
      (localPos.dx / size.width).clamp(0.0, 1.0),
      (localPos.dy / size.height).clamp(0.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    if (!glassActive) {
      final solidBase = widget.color ?? p.surface;
      final solidColor = widget.pressed
          ? Color.alphaBlend(
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
              solidBase,
            )
          : solidBase;
      return Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          color: solidColor,
          borderRadius: widget.borderRadius,
          border: isDark ? Border.all(color: p.border, width: 0.5) : null,
        ),
        child: widget.child,
      );
    }

    final optics = LiquidGlassOptics.instance;
    final effectiveRadius = widget.borderRadius.topLeft.x;

    Widget buildInterior({required bool shaderActive}) {
      // 当真光学透镜着色器生效时，底色降至极轻清透薄膜，让折射与色散清晰可见
      final Color baseTint = widget.color ??
          (shaderActive
              ? (isDark
                  ? const Color(0x28121722)
                  : const Color(0x24FFFFFF))
              : (widget.opticalLens ? p.glassFill : p.glassCardFill));

      final topSheen = Color.alphaBlend(
        Colors.white.withValues(
          alpha: shaderActive
              ? (isDark ? 0.08 : 0.24)
              : (isDark ? 0.12 : 0.42),
        ),
        baseTint,
      );
      final bottomDepth = Color.alphaBlend(
        (isDark ? Colors.black : const Color(0xFF94A3B8)).withValues(
          alpha: shaderActive ? 0.04 : (isDark ? 0.10 : 0.05),
        ),
        baseTint,
      );

      return CustomPaint(
        foregroundPainter: LiquidGlassRimPainter(
          borderRadius: widget.borderRadius,
          isDark: isDark,
          strokeWidth: widget.rimStrokeWidth,
          intensity: widget.pressed ? widget.rimIntensity * 1.2 : widget.rimIntensity,
          accentTint: p.primary,
          lightListenable: optics.lightVector,
          touchUvListenable: _touchUv,
          touchGlowListenable: _glowCtrl,
          paintTouchSpotlight: !shaderActive && widget.interactiveGlow,
        ),
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            borderRadius: widget.borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.36, 1.0],
              colors: [topSheen, baseTint, bottomDepth],
            ),
          ),
          child: widget.child,
        ),
      );
    }

    Widget surface;
    if (widget.opticalLens && widget.useBackdropBlur) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.5;
      final radiusPx = effectiveRadius * dpr;
      final defaultTintAlpha = widget.lensTintAlpha ?? (isDark ? 0.30 : 0.22);

      surface = AnimatedBuilder(
        animation: Listenable.merge([
          optics.shaderReady,
          optics.lightVector,
          if (widget.interactiveGlow) _glowCtrl,
          if (widget.interactiveGlow) _touchUv,
        ]),
        builder: (context, child) {
          final shaderActive = optics.supportsLensShader;
          final filter = optics.buildFilter(
            blurSigma: widget.blurSigma,
            radiusPx: radiusPx,
            isDark: isDark,
            intensity: widget.lensIntensity,
            tintAlpha: defaultTintAlpha,
            touchUv: _touchUv.value,
            touchGlow: _glowCtrl.value,
            useOpticalLens: true,
          );
          return ClipRRect(
            borderRadius: widget.borderRadius,
            child: BackdropFilter(
              filter: filter,
              child: buildInterior(shaderActive: shaderActive),
            ),
          );
        },
      );
    } else if (widget.useBackdropBlur && widget.blurSigma > 0) {
      final filter = ImageFilter.blur(
        sigmaX: widget.blurSigma,
        sigmaY: widget.blurSigma,
      );
      final inGroup = _LiquidGlassBackdropScope.isActive(context);
      final inner = buildInterior(shaderActive: false);
      surface = ClipRRect(
        borderRadius: widget.borderRadius,
        child: inGroup
            ? BackdropFilter.grouped(filter: filter, child: inner)
            : BackdropFilter(filter: filter, child: inner),
      );
    } else {
      surface = ClipRRect(
        borderRadius: widget.borderRadius,
        child: buildInterior(shaderActive: false),
      );
    }

    if (widget.interactiveGlow) {
      surface = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          _pointerDown = true;
          final box = context.findRenderObject() as RenderBox?;
          if (box != null) _updateTouch(e.localPosition, box.size);
          _glowCtrl.animateTo(1.0, curve: Curves.easeOut);
        },
        onPointerMove: (e) {
          final box = context.findRenderObject() as RenderBox?;
          if (box != null) _updateTouch(e.localPosition, box.size);
        },
        onPointerUp: (_) {
          _pointerDown = false;
          _glowCtrl.animateBack(0.0, curve: Curves.easeOutCubic);
        },
        onPointerCancel: (_) {
          _pointerDown = false;
          _glowCtrl.animateBack(0.0, curve: Curves.easeOutCubic);
        },
        child: surface,
      );
    }

    if (!widget.showShadow) return surface;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        boxShadow: [
          BoxShadow(
            color: p.glassShadow,
            blurRadius: widget.opticalLens
                ? (isDark ? 30 : 24)
                : (isDark ? 22 : 16),
            offset: Offset(0, widget.opticalLens ? 10 : 6),
            spreadRadius: widget.opticalLens ? -6 : -7,
          ),
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
        ],
      ),
      child: surface,
    );
  }
}

/// iOS 26 风格悬浮液态玻璃透镜胶囊（实时折射 + 陀螺仪高光 + 触控光晕）
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
    this.tintColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tintColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    final Widget pill;
    if (!glassActive) {
      pill = Container(
        padding: padding,
        decoration: BoxDecoration(
          color: tintColor ?? p.primarySoft,
          borderRadius: BorderRadius.circular(99),
        ),
        child: child,
      );
    } else {
      final tint = tintColor ?? p.primary;
      pill = LiquidGlassSurface(
        borderRadius: BorderRadius.circular(99),
        padding: padding,
        opticalLens: true,
        useBackdropBlur: true,
        blurSigma: 8,
        lensIntensity: 1.08,
        lensTintAlpha: isDark ? 0.24 : 0.18,
        showShadow: true,
        rimIntensity: 1.2,
        interactiveGlow: onTap != null,
        color: tint.withValues(alpha: isDark ? 0.16 : 0.10),
        child: child,
      );
    }

    if (onTap == null) return pill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: pill,
    );
  }
}

/// iOS 26 液态玻璃透镜弹窗外壳（真实光学折射 + 高通透磨砂 + 陀螺仪棱边高光）
class LiquidGlassDialog extends StatelessWidget {
  const LiquidGlassDialog({
    super.key,
    required this.child,
    this.borderRadius = 28,
    this.padding = const EdgeInsets.fromLTRB(20, 22, 20, 18),
    this.insetPadding =
        const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final radius = BorderRadius.circular(borderRadius);

    if (!glassActive) {
      return Dialog(
        backgroundColor: p.surface,
        insetPadding: insetPadding,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: isDark ? BorderSide(color: p.border, width: 0.5) : BorderSide.none,
        ),
        child: Padding(padding: padding, child: child),
      );
    }

    final fill = isDark ? const Color(0x9E121722) : const Color(0xB8FFFFFF);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: LiquidGlassSurface(
        borderRadius: radius,
        padding: padding,
        color: fill,
        opticalLens: true,
        useBackdropBlur: true,
        blurSigma: 18,
        lensIntensity: 0.78,
        lensTintAlpha: isDark ? 0.42 : 0.48,
        showShadow: true,
        rimIntensity: 1.25,
        rimStrokeWidth: 1.3,
        child: child,
      ),
    );
  }
}
