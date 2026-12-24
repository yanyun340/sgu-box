import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

/// iOS 风格克制按压触感卡片（按下 100ms / 回弹 170ms 非对称缓动 + iOS 26 液态玻璃 / Inset Grouped 双模式）
class TactileCard extends StatefulWidget {
  const TactileCard({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.padding,
    this.color,
    this.borderRadius = 20,
    this.borderColor,
    this.showBorder,
    this.enableHaptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final double borderRadius;
  final Color? borderColor;

  /// 默认浅色模式无生硬描边（液态玻璃模式使用方向高光描边；经典深色模式带 0.5pt 柔和细边）
  final bool? showBorder;
  final bool enableHaptic;

  @override
  State<TactileCard> createState() => _TactileCardState();
}

class _TactileCardState extends State<TactileCard> {
  static const Curve _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final interactive = widget.onTap != null || widget.onDoubleTap != null;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final radius = BorderRadius.circular(widget.borderRadius);

    final Widget surface;
    if (glassActive && widget.color == null && widget.borderColor == null) {
      surface = LiquidGlassSurface(
        borderRadius: radius,
        padding: widget.padding,
        useBackdropBlur: false,
        showShadow: true,
        pressed: _pressed && interactive,
        child: widget.child,
      );
    } else {
      final hasBorder =
          widget.showBorder ?? (widget.borderColor != null || isDark);
      final baseColor = widget.color ?? p.surface;
      final displayColor = (_pressed && interactive)
          ? Color.alphaBlend(
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
              baseColor,
            )
          : baseColor;
      Widget box = Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          color: displayColor,
          borderRadius: radius,
          border: hasBorder
              ? Border.all(
                  color: widget.borderColor ?? p.border,
                  width: 0.5,
                )
              : null,
        ),
        child: widget.child,
      );
      if (glassActive && widget.borderColor == null && widget.showBorder != false) {
        box = CustomPaint(
          foregroundPainter: LiquidGlassRimPainter(
            borderRadius: radius,
            isDark: isDark,
            strokeWidth: 0.9,
            intensity: 0.78,
            accentTint: p.primary,
          ),
          child: box,
        );
      }
      surface = box;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: interactive ? (_) => setState(() => _pressed = true) : null,
      onTapUp: interactive ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: interactive ? () => setState(() => _pressed = false) : null,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.enableHaptic) HapticFeedback.lightImpact();
              widget.onTap!();
            },
      onDoubleTap: widget.onDoubleTap == null
          ? null
          : () {
              if (widget.enableHaptic) HapticFeedback.mediumImpact();
              widget.onDoubleTap!();
            },
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.975 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 170),
        curve: _easeOutCurve,
        child: surface,
      ),
    );
  }
}
