import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

/// iOS 风格克制按压触感卡片（按下 100ms / 回弹 170ms 非对称缓动 + iOS Inset Grouped 层次）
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

  /// 默认浅色模式无生硬描边（靠 #F2F2F7 画布对比建立层次），深色模式带 0.5pt 柔和细边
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
    final hasBorder = widget.showBorder ?? (widget.borderColor != null || isDark);

    final baseColor = widget.color ?? p.surface;
    final displayColor = (_pressed && interactive)
        ? Color.alphaBlend(
            (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
            baseColor,
          )
        : baseColor;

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
        scale: (_pressed && !reduceMotion) ? 0.97 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 170),
        curve: _easeOutCurve,
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            color: displayColor,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: hasBorder
                ? Border.all(
                    color: widget.borderColor ?? p.border,
                    width: 0.5,
                  )
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
