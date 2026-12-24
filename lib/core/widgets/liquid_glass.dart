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

/// iOS 26 风格全局大气柔光背板：
/// - 用轻量级 `CustomPaint` 径向光晕替代全屏模糊，零帧率负担（锁定 120fps）
/// - 为所有半透明液态玻璃卡片、悬浮胶囊与弹层提供真实透光色彩层次
/// - 关闭液态玻璃或开启系统高对比度时自动退化为纯色背景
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
                  painter: _AmbientAuraPainter(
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

class _AmbientAuraPainter extends CustomPainter {
  const _AmbientAuraPainter({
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

    // 1. 基底柔光渐变
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [baseTop, baseBottom],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    // 2. 三组大半径低饱和大气光斑（模拟 iOS 壁纸在液态玻璃下方的柔和折射色温）
    final shortSide = size.shortestSide;

    void drawOrb(Offset center, double radius, Color color) {
      final orbRect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0.0)],
          stops: const [0.0, 1.0],
        ).createShader(orbRect);
      canvas.drawCircle(center, radius, paint);
    }

    drawOrb(
      Offset(size.width * 0.14, size.height * 0.08),
      shortSide * 0.78,
      accent.withValues(alpha: isDark ? 0.22 : 0.24),
    );
    drawOrb(
      Offset(size.width * 0.90, size.height * 0.34),
      shortSide * 0.72,
      (isDark ? const Color(0xFF7C3AED) : const Color(0xFFA78BFA))
          .withValues(alpha: isDark ? 0.18 : 0.20),
    );
    drawOrb(
      Offset(size.width * 0.22, size.height * 0.82),
      shortSide * 0.74,
      (isDark ? const Color(0xFF0D9488) : const Color(0xFF5EEAD4))
          .withValues(alpha: isDark ? 0.16 : 0.20),
    );
  }

  @override
  bool shouldRepaint(_AmbientAuraPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.baseTop != baseTop ||
      oldDelegate.baseBottom != baseBottom ||
      oldDelegate.accent != accent;
}

/// iOS 26 液态玻璃标志性方向高光折射描边（左上镜面强高光 + 右下柔光反射）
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
    final rrect = borderRadius.toRRect(rect).deflate(strokeWidth / 2);
    final k = intensity.clamp(0.4, 1.4);
    final tint = accentTint ??
        (isDark ? const Color(0xFF60A5FA) : const Color(0xFF93C5FD));

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.34, 0.68, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.38 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.10 * k).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.11 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.22 * k).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (0.96 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.36 * k).clamp(0.0, 1.0)),
                tint.withValues(alpha: (0.22 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.78 * k).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.intensity != intensity ||
      oldDelegate.accentTint != accentTint;
}

/// 通用 iOS 26 液态玻璃容器：
/// - `useBackdropBlur: true` 用于悬浮导航栏、底部弹层、悬浮胶囊等浮层（真 GPU 实时毛玻璃模糊）
/// - `useBackdropBlur: false` 用于长列表卡片，靠多层半透渐变 + 顶部内折射光泽 + 方向性高光描边保持 120fps 流畅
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
      p.glassHighlight.withValues(
        alpha: isDark ? (pressed ? 0.14 : 0.09) : (pressed ? 0.54 : 0.42),
      ),
      baseTint,
    );
    final bottomFill = pressed
        ? Color.alphaBlend(
            (isDark ? Colors.white : p.primary).withValues(alpha: 0.05),
            baseTint,
          )
        : baseTint;

    Widget surface = CustomPaint(
      foregroundPainter: LiquidGlassRimPainter(
        borderRadius: borderRadius,
        isDark: isDark,
        strokeWidth: rimStrokeWidth,
        intensity: pressed ? rimIntensity * 1.18 : rimIntensity,
        accentTint: p.primary,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0.0, 0.48, 1.0],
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
            blurRadius: isDark ? 24 : 18,
            offset: const Offset(0, 7),
            spreadRadius: -6,
          ),
          if (!isDark)
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.55),
              blurRadius: 1,
              offset: const Offset(0, -0.5),
            ),
        ],
      ),
      child: surface,
    );
  }
}

/// iOS 26 风格悬浮液态玻璃胶囊徽章（用于教学周标签、悬浮提示徽章等）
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
        blurSigma: 14,
        showShadow: true,
        rimIntensity: 1.05,
        color: Color.alphaBlend(
          tint.withValues(alpha: isDark ? 0.22 : 0.14),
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
