import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// 标记当前子树是否已处于 `LiquidGlassAmbientBackdrop` 与 `BackdropGroup` 之内，
/// 既避免嵌套重复绘制氛围背板，又让所有玻璃表面共享同一 GPU 模糊纹理通道。
class _LiquidGlassBackdropScope extends InheritedWidget {
  const _LiquidGlassBackdropScope({required super.child});

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LiquidGlassBackdropScope>() !=
      null;

  @override
  bool updateShouldNotify(_LiquidGlassBackdropScope oldWidget) => false;
}

/// iOS 26 风格全局液态光学氛围背板 + `BackdropGroup` 共享毛玻璃通道：
/// - 轻盈多色流光网格（晴空蓝 / 靛紫 / 薄荷青 / 珊瑚霞光），让每一块玻璃卡片与浮层都能折射出鲜明层次
/// - 通过 `BackdropGroup` 将全屏所有 `BackdropFilter.grouped` 合并为单次 GPU 模糊通道，保持 120fps 顺滑
/// - 关闭液态玻璃或开启系统高对比度时自动退化为经典纯色背景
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

    // 1. 三段流光基调渐变
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.48, 1.0],
        colors: [
          baseTop,
          Color.lerp(baseTop, baseBottom, 0.52)!,
          baseBottom,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    // 2. 五组饱满柔光液态色斑（让透明玻璃卡片与浮层形成清晰的色彩折射）
    final shortSide = size.shortestSide;

    void drawOrb(Offset center, double radius, Color color) {
      final orbRect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color,
            color.withValues(alpha: color.a * 0.42),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(orbRect);
      canvas.drawCircle(center, radius, paint);
    }

    // 左上晴空流光
    drawOrb(
      Offset(size.width * 0.12, size.height * 0.06),
      shortSide * 0.88,
      accent.withValues(alpha: isDark ? 0.40 : 0.46),
    );
    // 右上靛紫折射
    drawOrb(
      Offset(size.width * 0.94, size.height * 0.20),
      shortSide * 0.82,
      (isDark ? const Color(0xFF7C3AED) : const Color(0xFF8B5CF6))
          .withValues(alpha: isDark ? 0.34 : 0.34),
    );
    // 中腹薄荷水色光晕（滚动列表穿越此处可清晰看到卡片玻璃色温变化）
    drawOrb(
      Offset(size.width * 0.16, size.height * 0.50),
      shortSide * 0.78,
      (isDark ? const Color(0xFF06B6D4) : const Color(0xFF2DD4BF))
          .withValues(alpha: isDark ? 0.28 : 0.32),
    );
    // 右下霞光粉紫柔光（为底部悬浮导航栏提供璀璨背光）
    drawOrb(
      Offset(size.width * 0.86, size.height * 0.78),
      shortSide * 0.84,
      (isDark ? const Color(0xFF4F46E5) : const Color(0xFFF472B6))
          .withValues(alpha: isDark ? 0.30 : 0.24),
    );
    // 左下深海钴蓝平衡光
    drawOrb(
      Offset(size.width * 0.18, size.height * 0.92),
      shortSide * 0.76,
      (isDark ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA))
          .withValues(alpha: isDark ? 0.34 : 0.36),
    );

    // 3. 对角柔焦液态光带（模拟真实光学玻璃焦散丝带）
    final ribbonPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(-1.0, -0.35),
        end: const Alignment(1.0, 0.45),
        stops: const [0.0, 0.32, 0.52, 0.74, 1.0],
        colors: [
          Colors.transparent,
          (isDark ? const Color(0xFF38BDF8) : Colors.white)
              .withValues(alpha: isDark ? 0.07 : 0.32),
          (isDark ? const Color(0xFFA78BFA) : const Color(0xFFE0F2FE))
              .withValues(alpha: isDark ? 0.09 : 0.42),
          (isDark ? const Color(0xFF38BDF8) : Colors.white)
              .withValues(alpha: isDark ? 0.05 : 0.24),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, ribbonPaint);
  }

  @override
  bool shouldRepaint(_AmbientAuraPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.baseTop != baseTop ||
      oldDelegate.baseBottom != baseBottom ||
      oldDelegate.accent != accent;
}

/// iOS 26 液态玻璃标志性双层棱镜高光折射描边：
/// - 外层：左上纯白强镜面高光 + 中段微青紫棱镜色散 + 右下柔光反折
/// - 内层：0.75px 柔和内斜面高光，营造真实玻璃厚度感
class LiquidGlassRimPainter extends CustomPainter {
  const LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.strokeWidth = 1.25,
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
    final k = intensity.clamp(0.4, 1.5);
    final cyanTint = accentTint ??
        (isDark ? const Color(0xFF38BDF8) : const Color(0xFF60A5FA));
    final violetTint =
        isDark ? const Color(0xFFA78BFA) : const Color(0xFFC4B5FD);

    // 外层主折射棱边
    final outerRRect = borderRadius.toRRect(rect).deflate(strokeWidth / 2);
    final outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.26, 0.54, 0.78, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.58 * k).clamp(0.0, 1.0)),
                cyanTint.withValues(alpha: (0.28 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.10 * k).clamp(0.0, 1.0)),
                violetTint.withValues(alpha: (0.24 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.40 * k).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (1.0 * k).clamp(0.0, 1.0)),
                cyanTint.withValues(alpha: (0.34 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.48 * k).clamp(0.0, 1.0)),
                violetTint.withValues(alpha: (0.28 * k).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.94 * k).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);
    canvas.drawRRect(outerRRect, outerPaint);

    // 内层微折射高光斜面（增强厚水晶立体边缘）
    final innerInset = strokeWidth + 0.6;
    if (size.width > innerInset * 4 && size.height > innerInset * 4) {
      final innerRRect = borderRadius.toRRect(rect).deflate(innerInset);
      final innerPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.35, 1.0],
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: (0.18 * k).clamp(0.0, 1.0)),
                  Colors.transparent,
                  Colors.white.withValues(alpha: (0.06 * k).clamp(0.0, 1.0)),
                ]
              : [
                  Colors.white.withValues(alpha: (0.68 * k).clamp(0.0, 1.0)),
                  Colors.transparent,
                  Colors.white.withValues(alpha: (0.25 * k).clamp(0.0, 1.0)),
                ],
        ).createShader(rect);
      canvas.drawRRect(innerRRect, innerPaint);
    }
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
/// - 默认开启真实 GPU 磨砂模糊（在 `LiquidGlassAmbientBackdrop` 内自动走 `BackdropFilter.grouped` 合并通道，零卡顿）
/// - 结合清透玻璃底色 + 顶部液态镜面反光带 + 双层棱镜高光描边 + 柔光浮影
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.color,
    this.useBackdropBlur = true,
    this.blurSigma = 18,
    this.showShadow = true,
    this.rimIntensity = 1.05,
    this.rimStrokeWidth = 1.2,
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

    final baseTint = color ?? (useBackdropBlur ? p.glassCardFill : p.glassFill);
    final topSheen = Color.alphaBlend(
      p.glassHighlight.withValues(
        alpha: isDark ? (pressed ? 0.24 : 0.16) : (pressed ? 0.72 : 0.56),
      ),
      baseTint,
    );
    final bottomTint = Color.alphaBlend(
      (isDark ? const Color(0xFF38BDF8) : const Color(0xFF93C5FD)).withValues(
        alpha: isDark ? (pressed ? 0.14 : 0.07) : (pressed ? 0.14 : 0.08),
      ),
      baseTint,
    );

    Widget surface = CustomPaint(
      foregroundPainter: LiquidGlassRimPainter(
        borderRadius: borderRadius,
        isDark: isDark,
        strokeWidth: rimStrokeWidth,
        intensity: pressed ? rimIntensity * 1.24 : rimIntensity,
        accentTint: p.primary,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0.0, 0.38, 1.0],
            colors: [topSheen, baseTint, bottomTint],
          ),
        ),
        child: child,
      ),
    );

    if (useBackdropBlur && blurSigma > 0) {
      final filter = ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma);
      final inGroup = _LiquidGlassBackdropScope.isActive(context);
      surface = ClipRRect(
        borderRadius: borderRadius,
        child: inGroup
            ? BackdropFilter.grouped(filter: filter, child: surface)
            : BackdropFilter(filter: filter, child: surface),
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
            blurRadius: isDark ? 26 : 22,
            offset: const Offset(0, 8),
            spreadRadius: -6,
          ),
          if (!isDark)
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.72),
              blurRadius: 1.5,
              offset: const Offset(0, -0.5),
            ),
        ],
      ),
      child: surface,
    );
  }
}

/// iOS 26 风格悬浮液态玻璃胶囊徽章（用于教学周标签、悬浮提示徽章、快捷芯片等）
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
        blurSigma: 18,
        showShadow: true,
        rimIntensity: 1.18,
        color: Color.alphaBlend(
          tint.withValues(alpha: isDark ? 0.24 : 0.16),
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

/// iOS 26 液态玻璃弹窗外壳（真实高强度磨砂 + 棱镜高光描边，供更新/公告等 Dialog 使用）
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

    final fill = isDark ? const Color(0xBD121B2E) : const Color(0xC7FFFFFF);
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
        blurSigma: 26,
        showShadow: true,
        rimIntensity: 1.24,
        rimStrokeWidth: 1.25,
        child: child,
      ),
    );
  }
}
