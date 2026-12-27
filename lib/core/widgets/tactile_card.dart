import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../motion/app_page_transitions.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

/// iOS 风格克制按压触感卡片（按下 90ms / 回弹 160ms + 120fps 零卡顿丝绸玻璃 / 经典纯色双模式）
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

  /// 默认浅色模式无生硬描边（液态玻璃模式使用方向镜面高光描边；经典深色模式带 0.5pt 柔和细边）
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
    if (glassActive && widget.borderColor == null) {
      // L1 内容卡片层：保持温润陶瓷/哑光石墨清晰可读，关闭彩虹追光并压低边框强度，
      // 把真正的通透液态玻璃留给底部导航栏、弹层与弹窗（L2 悬浮控制层）。
      final Color? tintedGlass = widget.color?.withValues(
        alpha: widget.color!.a.clamp(0.0, isDark ? 0.88 : 0.93),
      );
      surface = LiquidGlassSurface(
        borderRadius: radius,
        padding: widget.padding,
        color: tintedGlass,
        useBackdropBlur: false,
        showShadow: true,
        rimIntensity: 0.55,
        enablePrismTrack: false,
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
      surface = Container(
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
    }

    if (!interactive) return surface;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap == null
          ? null
          : () {
              AppRouteOriginRegistry.recordFromContext(context);
              if (widget.enableHaptic) HapticFeedback.lightImpact();
              widget.onTap!();
            },
      onDoubleTap: widget.onDoubleTap == null
          ? null
          : () {
              AppRouteOriginRegistry.recordFromContext(context);
              if (widget.enableHaptic) HapticFeedback.mediumImpact();
              widget.onDoubleTap!();
            },
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.955 : 1.0,
        duration: Duration(milliseconds: _pressed ? 90 : 180),
        curve: _easeOutCurve,
        child: surface,
      ),
    );
  }
}
