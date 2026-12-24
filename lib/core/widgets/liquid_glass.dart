import 'dart:math' as math;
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

/// iOS 26 风格克制纯净的 Apple 光学背板 + 全局零延迟指尖光场 + `BackdropGroup` 共享通道：
/// - 在顶层挂载零手势干涉的 `Listener`，将屏幕任意位置的按压、滑动与滚动指尖坐标以 120Hz 写入全局光场
/// - 全屏所有玻璃卡片、悬浮栏、胶囊与分段控件的光斑与棱边高光 1:1 跟手联动，且零 Widget 树重建
class LiquidGlassAmbientBackdrop extends StatefulWidget {
  const LiquidGlassAmbientBackdrop({
    super.key,
    required this.child,
    this.forcePaint = false,
  });

  final Widget child;
  final bool forcePaint;

  @override
  State<LiquidGlassAmbientBackdrop> createState() =>
      _LiquidGlassAmbientBackdropState();
}

class _LiquidGlassAmbientBackdropState extends State<LiquidGlassAmbientBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _decayCtrl;
  int _activePointers = 0;

  @override
  void initState() {
    super.initState();
    _decayCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 0.0,
    )..addListener(() {
        LiquidGlassOptics.instance.setGlobalPointerStrength(_decayCtrl.value);
      });
  }

  @override
  void dispose() {
    if (_activePointers > 0) {
      LiquidGlassOptics.instance.setGlobalPointerStrength(0.0);
    }
    _decayCtrl.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent e) {
    _activePointers++;
    _decayCtrl.stop();
    LiquidGlassOptics.instance.updateGlobalPointer(e.position);
    // 0ms 瞬时点亮，消除跟手迟滞
    _decayCtrl.value = 1.0;
    LiquidGlassOptics.instance.setGlobalPointerStrength(1.0);
  }

  void _onPointerMove(PointerMoveEvent e) {
    LiquidGlassOptics.instance.updateGlobalPointer(e.position);
    if (_decayCtrl.value < 0.99) {
      _decayCtrl.value = 1.0;
      LiquidGlassOptics.instance.setGlobalPointerStrength(1.0);
    }
  }

  void _onPointerEnd() {
    _activePointers = math.max(0, _activePointers - 1);
    if (_activePointers == 0) {
      _decayCtrl.animateBack(0.0, curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final active = p.liquidGlassEnabled && !highContrast;

    if (!active) {
      return ColoredBox(color: p.canvas, child: widget.child);
    }
    if (!widget.forcePaint && _LiquidGlassBackdropScope.isActive(context)) {
      return widget.child;
    }

    return _LiquidGlassBackdropScope(
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: (_) => _onPointerEnd(),
        onPointerCancel: (_) => _onPointerEnd(),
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
              widget.child,
            ],
          ),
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

    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.45, 1.0],
        colors: [baseTop, baseBottom, baseBottom],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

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

/// iOS 26 标志性实时动态菲涅尔镜面棱边 + 全局跟手指尖光场绘制器：
/// - 通过 `repaint` 直接订阅全局陀螺仪 `lightVector` 与全局屏幕触点 `pointerGlobal / pointerStrength`
/// - 绘制时按 `resolveBox()` 实时反算当前卡片（含滚动偏移）相对指尖的精确局部坐标
/// - 手指划过任意卡片、滚动列表或靠近悬浮栏时，高光斑与近侧棱边刀锋高光 1:1 丝滑跟手、零重建
class LiquidGlassRimPainter extends CustomPainter {
  LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.strokeWidth = 1.25,
    this.intensity = 1.0,
    this.accentTint,
    this.lightListenable,
    this.pointerGlobalListenable,
    this.pointerStrengthListenable,
    this.resolveBox,
    this.paintTouchSpotlight = false,
  }) : super(
          repaint: Listenable.merge([
            if (lightListenable != null) lightListenable,
            if (pointerGlobalListenable != null) pointerGlobalListenable,
            if (pointerStrengthListenable != null) pointerStrengthListenable,
          ]),
        );

  final BorderRadius borderRadius;
  final bool isDark;
  final double strokeWidth;
  final double intensity;
  final Color? accentTint;
  final ValueListenable<Offset>? lightListenable;
  final ValueListenable<Offset?>? pointerGlobalListenable;
  final ValueListenable<double>? pointerStrengthListenable;
  final RenderBox? Function()? resolveBox;
  final bool paintTouchSpotlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final k = intensity.clamp(0.4, 1.5);
    final rawLight = lightListenable?.value ?? LiquidGlassOptics.defaultLight;
    final outerRRect = borderRadius.toRRect(rect);

    // 解析全局指尖相对当前玻璃元素的精确局部坐标与近场能量
    Offset? localTouch;
    double proximityGlow = 0.0;
    final globalPos = pointerGlobalListenable?.value;
    final globalStrength = pointerStrengthListenable?.value ?? 0.0;
    if (globalPos != null && globalStrength > 0.005 && resolveBox != null) {
      final box = resolveBox!();
      if (box != null && box.attached && box.hasSize) {
        final local = box.globalToLocal(globalPos);
        // 计算触点到当前圆角矩形外框的最短距离（内部为 0，外部 150dp 内平滑衰减）
        final dx = math.max(0.0, math.max(-local.dx, local.dx - size.width));
        final dy = math.max(0.0, math.max(-local.dy, local.dy - size.height));
        final distOutside = math.sqrt(dx * dx + dy * dy);
        if (distOutside < 155.0) {
          final falloff = (1.0 - distOutside / 155.0);
          proximityGlow = (falloff * falloff) * globalStrength;
          localTouch = local;
        }
      }
    }

    // 根据近场指尖方向强引导菲涅尔主光轴，形成「光源随手指滑过玻璃面」的真实光学联动
    Offset light = rawLight;
    if (localTouch != null && proximityGlow > 0.01) {
      final cx = size.width * 0.5;
      final cy = size.height * 0.5;
      final vx = (localTouch.dx - cx) / math.max(cx, 1.0);
      final vy = (localTouch.dy - cy) / math.max(cy, 1.0);
      final vLen = math.sqrt(vx * vx + vy * vy);
      final fingerDir = vLen > 0.02
          ? Offset((vx / vLen).clamp(-1.0, 1.0), (vy / vLen).clamp(-1.0, 1.0))
          : rawLight;
      light = Offset.lerp(rawLight, fingerDir, 0.78 * proximityGlow)!;
    }

    final beginAlign =
        Alignment(light.dx.clamp(-1.15, 1.15), light.dy.clamp(-1.15, 1.15));
    final endAlign = Alignment(-beginAlign.x, -beginAlign.y);
    final tint =
        accentTint ?? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF007AFF));

    // 1. 卡片内部 1:1 跟手指尖液态镜面光斑（浅色用冷蓝折射晕+纯白核，深色用铂金亮核+蓝晕）
    if (paintTouchSpotlight && localTouch != null && proximityGlow > 0.008) {
      canvas.save();
      canvas.clipRRect(outerRRect);
      final spotRadius = (size.shortestSide * 0.95).clamp(86.0, 180.0);
      final spotPaint = Paint()
        ..shader = RadialGradient(
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.30 * proximityGlow),
                  const Color(0xFF60A5FA).withValues(alpha: 0.14 * proximityGlow),
                  Colors.transparent,
                ]
              : [
                  Colors.white.withValues(alpha: 0.82 * proximityGlow),
                  tint.withValues(alpha: 0.15 * proximityGlow),
                  Colors.transparent,
                ],
          stops: const [0.0, 0.38, 1.0],
        ).createShader(Rect.fromCircle(center: localTouch, radius: spotRadius));
      canvas.drawCircle(localTouch, spotRadius, spotPaint);
      canvas.restore();
    }

    // 2. 极细外缘光学定义线（让亮色背景下的白高光棱边具备真实 3D 玻璃厚度）
    if (!isDark) {
      final crispContour = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = Colors.black.withValues(alpha: (0.075 * k).clamp(0.0, 0.14));
      canvas.drawRRect(outerRRect.deflate(0.3), crispContour);
    }

    // 3. 主菲涅尔镜面高光棱边（迎光弧纯白刀锋高光 → 侧面隐去 → 对侧全内反射副弧）
    final specularRRect =
        outerRRect.deflate(strokeWidth * 0.5 + (isDark ? 0.0 : 0.35));
    final glowBoost = 1.0 + proximityGlow * 0.34;

    final outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: beginAlign,
        end: endAlign,
        stops: const [0.0, 0.22, 0.50, 0.78, 1.0],
        colors: isDark
            ? [
                Colors.white
                    .withValues(alpha: (0.78 * k * glowBoost).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.24 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.05 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.14 * k).clamp(0.0, 1.0)),
                Colors.white
                    .withValues(alpha: (0.48 * k * glowBoost).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (1.0 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.62 * k).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.14 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.46 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.94 * k).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);
    canvas.drawRRect(specularRRect, outerPaint);

    // 4. 指尖近侧棱边「定点点亮」弧光（用径向渐变描边，手指移到哪条边、那条边立刻亮起冰蓝/铂金锐利光弧！）
    if (localTouch != null && proximityGlow > 0.01) {
      final rimSpotRadius = (size.shortestSide * 0.85).clamp(72.0, 150.0);
      final localRimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 0.45
        ..shader = RadialGradient(
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.95 * proximityGlow),
                  const Color(0xFF93C5FD).withValues(alpha: 0.55 * proximityGlow),
                  Colors.transparent,
                ]
              : [
                  tint.withValues(alpha: 0.62 * proximityGlow),
                  Colors.white.withValues(alpha: 0.90 * proximityGlow),
                  Colors.transparent,
                ],
          stops: const [0.0, 0.48, 1.0],
        ).createShader(
          Rect.fromCircle(center: localTouch, radius: rimSpotRadius),
        );
      canvas.drawRRect(specularRRect, localRimPaint);
    }

    // 5. 顶部弧形内倒角柔光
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
                  Colors.white.withValues(alpha: (0.86 * k).clamp(0.0, 1.0)),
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
      oldDelegate.pointerGlobalListenable != pointerGlobalListenable ||
      oldDelegate.pointerStrengthListenable != pointerStrengthListenable;
}

/// 通用 iOS 26 液态玻璃表面容器：
/// - `opticalLens: true`：启用 Impeller 真实 GLSL 透镜折射 + 棱镜色散 + 指尖水滴透镜 + 实时陀螺仪高光
/// - `opticalLens: false`：使用共享通道 `BackdropFilter.grouped` + 全局 1:1 跟手指尖光斑与定点棱边高光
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

class _LiquidGlassSurfaceState extends State<LiquidGlassSurface> {
  final GlobalKey _surfaceKey = GlobalKey();

  RenderBox? _resolveBox() {
    final ro = _surfaceKey.currentContext?.findRenderObject();
    return ro is RenderBox ? ro : null;
  }

  /// 将全局屏幕触点换算为当前透镜的局部归一化 UV 与近场强度
  (Offset uv, double glow) _resolveLensTouch(LiquidGlassOptics optics) {
    final globalPos = optics.pointerGlobal.value;
    final strength = optics.pointerStrength.value;
    if (globalPos == null || strength <= 0.005) {
      return (const Offset(0.5, 0.5), 0.0);
    }
    final box = _resolveBox();
    if (box == null || !box.attached || !box.hasSize) {
      return (const Offset(0.5, 0.5), 0.0);
    }
    final size = box.size;
    if (size.width <= 0 || size.height <= 0) {
      return (const Offset(0.5, 0.5), 0.0);
    }
    final local = box.globalToLocal(globalPos);
    final dx = math.max(0.0, math.max(-local.dx, local.dx - size.width));
    final dy = math.max(0.0, math.max(-local.dy, local.dy - size.height));
    final distOutside = math.sqrt(dx * dx + dy * dy);
    if (distOutside >= 140.0) {
      return (const Offset(0.5, 0.5), 0.0);
    }
    final falloff = 1.0 - distOutside / 140.0;
    return (
      Offset(local.dx / size.width, local.dy / size.height),
      (falloff * falloff) * strength,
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
      final Color baseTint = widget.color ??
          (shaderActive
              ? (isDark ? const Color(0x28121722) : const Color(0x24FFFFFF))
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
          intensity:
              widget.pressed ? widget.rimIntensity * 1.2 : widget.rimIntensity,
          accentTint: p.primary,
          lightListenable: optics.lightVector,
          pointerGlobalListenable: optics.pointerGlobal,
          pointerStrengthListenable: optics.pointerStrength,
          resolveBox: _resolveBox,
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
          optics.pointerGlobal,
          optics.pointerStrength,
        ]),
        builder: (context, child) {
          final shaderActive = optics.supportsLensShader;
          final (uv, glow) = _resolveLensTouch(optics);
          final filter = optics.buildFilter(
            blurSigma: widget.blurSigma,
            radiusPx: radiusPx,
            isDark: isDark,
            intensity: widget.lensIntensity + glow * 0.14,
            tintAlpha: defaultTintAlpha,
            touchUv: uv,
            touchGlow: glow,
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

    surface = KeyedSubtree(key: _surfaceKey, child: surface);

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

/// iOS 26 风格悬浮液态玻璃透镜胶囊（实时折射 + 陀螺仪高光 + 全局跟手光晕）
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
        interactiveGlow: true,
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
          side: isDark
              ? BorderSide(color: p.border, width: 0.5)
              : BorderSide.none,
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
        interactiveGlow: true,
        child: child,
      ),
    );
  }
}
