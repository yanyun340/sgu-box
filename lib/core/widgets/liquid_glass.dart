import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// 标记当前子树是否已处于 `LiquidGlassAmbientBackdrop` 之内，避免嵌套重复绘制氛围背板。
class _LiquidGlassBackdropScope extends InheritedWidget {
  const _LiquidGlassBackdropScope({required super.child});

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LiquidGlassBackdropScope>() !=
      null;

  @override
  bool updateShouldNotify(_LiquidGlassBackdropScope oldWidget) => false;
}

/// iOS 风格高质感丝绸氛围背板：
/// - 浅色「晨雾琉璃」：冰川晴蓝 + 柔雾紫罗兰 + 暖香槟珠光，优雅克制、绝不单调也不花哨
/// - 深色「午夜极光」：深邃蓝黑底 + 蓝宝石 / 靛紫 / 深海青三段丝绒微光，高级耐看
/// - 放在 `RepaintBoundary` 中单次缓存绘制，零每帧重绘开销，全程锁定 120fps 顺滑手感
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SilkAtmospherePainter(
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
    );
  }
}

class _SilkAtmospherePainter extends CustomPainter {
  const _SilkAtmospherePainter({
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

    // 1. 细腻的三段同色系基底渐变
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.52, 1.0],
        colors: isDark
            ? [baseTop, const Color(0xFF0C1222), baseBottom]
            : [baseTop, const Color(0xFFEEF2FA), baseBottom],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    // 2. 三组大半径丝绸光晕（同色系和谐过渡，为半透明玻璃卡片提供柔和呼吸感与层次）
    final shortSide = size.shortestSide;
    void drawSilkGlow(Offset center, double radius, Color color) {
      final orbRect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color,
            color.withValues(alpha: color.a * 0.42),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(orbRect);
      canvas.drawCircle(center, radius, paint);
    }

    // 左上晴蓝天光
    drawSilkGlow(
      Offset(size.width * 0.14, size.height * 0.06),
      shortSide * 0.92,
      (isDark ? const Color(0xFF2563EB) : const Color(0xFF7DD3FC))
          .withValues(alpha: isDark ? 0.30 : 0.30),
    );
    // 右中柔雾靛紫
    drawSilkGlow(
      Offset(size.width * 0.92, size.height * 0.32),
      shortSide * 0.86,
      (isDark ? const Color(0xFF7C3AED) : const Color(0xFF818CF8))
          .withValues(alpha: isDark ? 0.22 : 0.21),
    );
    // 左下温润珠光 / 深海青（承托底部悬浮玻璃导航栏）
    drawSilkGlow(
      Offset(size.width * 0.20, size.height * 0.86),
      shortSide * 0.88,
      (isDark ? const Color(0xFF0891B2) : const Color(0xFFA7F3D0))
          .withValues(alpha: isDark ? 0.20 : 0.22),
    );
    if (!isDark) {
      // 右下微暖香槟珠光，中和冷色调让整体更显温润高级
      drawSilkGlow(
        Offset(size.width * 0.84, size.height * 0.80),
        shortSide * 0.72,
        const Color(0xFFFBCFE8).withValues(alpha: 0.17),
      );
    }

    // 3. 一道极柔和的对角丝绸天光带
    final beamPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(-1.0, -0.5),
        end: const Alignment(0.9, 0.45),
        stops: const [0.0, 0.36, 0.55, 0.78, 1.0],
        colors: [
          Colors.transparent,
          (isDark ? const Color(0xFF60A5FA) : Colors.white)
              .withValues(alpha: isDark ? 0.05 : 0.28),
          (isDark ? const Color(0xFFA78BFA) : Colors.white)
              .withValues(alpha: isDark ? 0.06 : 0.36),
          (isDark ? const Color(0xFF38BDF8) : Colors.white)
              .withValues(alpha: isDark ? 0.04 : 0.18),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, beamPaint);
  }

  @override
  bool shouldRepaint(_SilkAtmospherePainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.baseTop != baseTop ||
      oldDelegate.baseBottom != baseBottom ||
      oldDelegate.accent != accent;
}

/// 克制精致的 iOS 方向性镜面玻璃棱边（左上纯白受光高光 → 侧边淡隐 → 右下柔和反折）
class LiquidGlassRimPainter extends CustomPainter {
  const LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.strokeWidth = 1.0,
    this.intensity = 1.0,
    this.accentTint,
  });

  final BorderRadius borderRadius;
  final bool isDark;
  final double strokeWidth;
  final double intensity;
  final Color? accentTint;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final outerRRect = borderRadius.toRRect(rect);
    final k = intensity.clamp(0.5, 1.3);

    // 浅色极淡外轮廓定义线，让纯白高光边在明快背景上保持清晰立体感
    if (!isDark) {
      final subtleEdge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = Colors.black.withValues(alpha: 0.055);
      canvas.drawRRect(outerRRect.deflate(0.25), subtleEdge);
    }

    final specularRRect =
        outerRRect.deflate(strokeWidth * 0.5 + (isDark ? 0.0 : 0.3));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.30, 0.65, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.34 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.10 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.06 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.20 * k).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (0.96 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.45 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.28 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.76 * k).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);

    canvas.drawRRect(specularRRect, paint);
  }

  @override
  bool shouldRepaint(LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.intensity != intensity ||
      oldDelegate.accentTint != accentTint;
}

/// 通用 iOS 液态玻璃表面容器（零着色器伪影、零卡顿）：
/// - `useBackdropBlur: true` 仅用于悬浮导航栏、胶囊、弹窗、底部弹层与地图悬浮栏（真原生高斯磨砂）
/// - `useBackdropBlur: false` 用于滚动列表卡片 `TactileCard`，靠丝绸透光渐变 + 镜面棱边 + 柔影锁定 120fps
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.color,
    this.useBackdropBlur = false,
    this.blurSigma = 20,
    this.showShadow = true,
    this.rimIntensity = 1.0,
    this.rimStrokeWidth = 1.0,
    this.pressed = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final bool useBackdropBlur;
  final double blurSigma;
  final bool showShadow;
  final double rimIntensity;
  final double rimStrokeWidth;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    if (!glassActive) {
      final solidBase = color ?? p.surface;
      final solidColor = pressed
          ? Color.alphaBlend(
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
              solidBase,
            )
          : solidBase;
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: solidColor,
          borderRadius: borderRadius,
          border: isDark ? Border.all(color: p.border, width: 0.5) : null,
        ),
        child: child,
      );
    }

    final baseTint = color ?? (useBackdropBlur ? p.glassFill : p.glassCardFill);
    final topSheen = Color.alphaBlend(
      Colors.white.withValues(
        alpha: isDark ? (pressed ? 0.14 : 0.08) : (pressed ? 0.52 : 0.36),
      ),
      baseTint,
    );
    final bottomFill = pressed
        ? Color.alphaBlend(
            (isDark ? Colors.white : p.primary).withValues(alpha: 0.04),
            baseTint,
          )
        : baseTint;

    Widget surface = CustomPaint(
      foregroundPainter: LiquidGlassRimPainter(
        borderRadius: borderRadius,
        isDark: isDark,
        strokeWidth: rimStrokeWidth,
        intensity: pressed ? rimIntensity * 1.15 : rimIntensity,
        accentTint: p.primary,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0.0, 0.45, 1.0],
            colors: [topSheen, baseTint, bottomFill],
          ),
        ),
        child: child,
      ),
    );

    if (useBackdropBlur && blurSigma > 0) {
      surface = ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: surface,
        ),
      );
    } else {
      surface = ClipRRect(
        borderRadius: borderRadius,
        child: surface,
      );
    }

    if (!showShadow) return surface;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: p.glassShadow,
            blurRadius: isDark ? 24 : 20,
            offset: const Offset(0, 8),
            spreadRadius: -6,
          ),
        ],
      ),
      child: surface,
    );
  }
}

/// iOS 风格悬浮液态玻璃胶囊徽章
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
        useBackdropBlur: true,
        blurSigma: 16,
        showShadow: true,
        rimIntensity: 1.08,
        color: Color.alphaBlend(
          tint.withValues(alpha: isDark ? 0.20 : 0.12),
          p.glassFill,
        ),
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

/// iOS 风格真毛玻璃弹窗外壳
class LiquidGlassDialog extends StatelessWidget {
  const LiquidGlassDialog({
    super.key,
    required this.child,
    this.borderRadius = 26,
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

    final fill = isDark ? const Color(0xCC141B2B) : const Color(0xDBFFFFFF);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: LiquidGlassSurface(
        borderRadius: radius,
        padding: padding,
        color: fill,
        useBackdropBlur: true,
        blurSigma: 24,
        showShadow: true,
        rimIntensity: 1.12,
        rimStrokeWidth: 1.05,
        child: child,
      ),
    );
  }
}
