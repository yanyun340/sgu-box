import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

/// 克制的按压缩放触感容器（140ms easeOutCubic + 轻触觉反馈，自动适配亮/暗主题）
class TactileCard extends StatefulWidget {
  const TactileCard({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.padding,
    this.color,
    this.borderRadius = 18,
    this.borderColor,
    this.enableHaptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final double borderRadius;
  final Color? borderColor;
  final bool enableHaptic;

  @override
  State<TactileCard> createState() => _TactileCardState();
}

class _TactileCardState extends State<TactileCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final interactive = widget.onTap != null || widget.onDoubleTap != null;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return GestureDetector(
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
        duration: const Duration(milliseconds: 140),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            color: widget.color ?? p.surface,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: Border.all(
              color: widget.borderColor ?? p.border,
              width: 1,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
