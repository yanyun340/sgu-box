import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../motion/liquid_glass_physics.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';
import 'liquid_glass_controls.dart';

/// Apple iOS 26 风格液态玻璃滑动分段控件：
/// - 静置态：温润克制的立体胶囊滑块 + 0fps 休眠
/// - 点击穿越或按住拖拽时：滑块通过非对称阻尼弹簧膨胀为晶透玻璃透镜，实时折射文字并弹性拉伸，落位利落收起
class IosSlidingSegmentedControl extends StatefulWidget {
  const IosSlidingSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.pageController,
    this.height = 44,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final PageController? pageController;
  final double height;

  @override
  State<IosSlidingSegmentedControl> createState() =>
      _IosSlidingSegmentedControlState();
}

class _IosSlidingSegmentedControlState extends State<IosSlidingSegmentedControl>
    with SingleTickerProviderStateMixin {
  static const Curve _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const double _outerRadius = 13;
  static const double _padding = 3;
  static const double _thumbRadius = _outerRadius - _padding; // 同心圆角 10

  late final Ticker _ticker;
  late final LiquidGlassSpring _posSpring;
  final LiquidGlassSpring _pressSpring = LiquidGlassSpring(0.0);
  final ValueNotifier<int> _frameTick = ValueNotifier<int>(0);

  double _targetPos = 0.0;
  double _stretch = 0.0;
  double _briefGlow = 0.0;
  bool _pressed = false;
  bool _dragging = false;
  bool _wasTraveling = false;
  bool _reduceMotion = false;
  int? _pressedSegmentIndex;
  int _lastHapticIndex = 0;
  Duration? _lastElapsed;

  @override
  void initState() {
    super.initState();
    LiquidGlassShaderBank.instance.warmUpLensShader();
    _targetPos = widget.selectedIndex.toDouble();
    _lastHapticIndex = widget.selectedIndex;
    _posSpring = LiquidGlassSpring(_targetPos);
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_reduceMotion) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = null;
      }
      _posSpring.reset(_targetPos);
      _pressSpring.reset(0.0);
      _stretch = 0.0;
      _briefGlow = 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant IosSlidingSegmentedControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_dragging) {
      _targetPos = widget.selectedIndex.toDouble();
      _lastHapticIndex = widget.selectedIndex;
      _wakeTicker(notifySync: false);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frameTick.dispose();
    super.dispose();
  }

  void _wakeTicker({bool notifySync = true}) {
    if (!mounted) return;
    if (_reduceMotion) {
      _posSpring.reset(_targetPos);
      _pressSpring.reset(0.0);
      _stretch = 0.0;
      _briefGlow = 0.0;
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = null;
      }
      if (notifySync) {
        _frameTick.value++;
      }
      return;
    }
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = _lastElapsed == null
        ? (1.0 / 60.0)
        : ((elapsed - _lastElapsed!).inMicroseconds / 1e6)
            .clamp(0.001, 1.0 / 30.0);
    _lastElapsed = elapsed;

    final maxIdx = math.max(0, widget.labels.length - 1).toDouble();
    final clampedTarget = _targetPos.clamp(0.0, maxIdx);

    final moving = _dragging
        ? _posSpring.step(
            clampedTarget,
            LiquidGlassSpringPresets.dragOmega,
            LiquidGlassSpringPresets.dragZeta,
            dt,
          )
        : _posSpring.step(
            clampedTarget,
            LiquidGlassSpringPresets.tabSlideOmega,
            LiquidGlassSpringPresets.tabSlideZeta,
            dt,
          );

    if (_posSpring.x < 0.0) {
      _posSpring.x = 0.0;
      if (_posSpring.v < 0.0) _posSpring.v = 0.0;
    } else if (_posSpring.x > maxIdx) {
      _posSpring.x = maxIdx;
      if (_posSpring.v > 0.0) _posSpring.v = 0.0;
    }

    final traveling = !_dragging && (_posSpring.x - clampedTarget).abs() > 0.06;
    if (_wasTraveling && !traveling && !_pressed) {
      _briefGlow = 1.0;
    }
    _wasTraveling = traveling;

    final targetStretch = (_posSpring.v * 0.009).clamp(-0.055, 0.055);
    _stretch += (targetStretch - _stretch) * math.min(1.0, dt * 18.0);
    if (_stretch.abs() < 1e-4 && !moving) _stretch = 0.0;

    final openLens = _pressed || _dragging || traveling;
    final pressing = _pressSpring.step(
      openLens ? 1.0 : 0.0,
      openLens
          ? LiquidGlassSpringPresets.pressOpenOmega
          : LiquidGlassSpringPresets.pressCloseOmega,
      openLens
          ? LiquidGlassSpringPresets.pressOpenZeta
          : LiquidGlassSpringPresets.pressCloseZeta,
      dt,
    );

    if (_briefGlow > 0.0) {
      _briefGlow = math.max(0.0, _briefGlow - dt * 5.2);
    }

    _frameTick.value++;
    if (!moving && !pressing && _stretch.abs() < 1e-4 && _briefGlow <= 0.0) {
      _ticker.stop();
      _lastElapsed = null;
    }
  }

  void _selectIndex(int index) {
    if (index != widget.selectedIndex) {
      HapticFeedback.selectionClick();
    }
    _lastHapticIndex = index;
    _targetPos = index.toDouble();
    _pressed = false;
    _pressedSegmentIndex = null;
    _wakeTicker();
    widget.onSelected(index);
  }

  void _updateDrag(double localDx, double innerWidth) {
    final count = widget.labels.length;
    if (count <= 1 || innerWidth <= 0) return;
    final segmentWidth = innerWidth / count;
    final raw = (localDx / segmentWidth - 0.5)
        .clamp(0.0, (count - 1).toDouble());
    final nearest = raw.round();
    if (nearest != _lastHapticIndex) {
      _lastHapticIndex = nearest;
      HapticFeedback.selectionClick();
      widget.onSelected(nearest);
    }
    _targetPos = raw;
    _wakeTicker();
  }

  Widget _buildThumb({
    required double segmentWidth,
    required bool isDark,
    required bool glassActive,
    required AppSurfacePalette p,
    required double open,
    required double scaleX,
    required double scaleY,
  }) {
    final thumbRadius = BorderRadius.circular(_thumbRadius);
    final topAlpha = isDark
        ? lerpDouble(0.22, 0.11, open)!
        : lerpDouble(0.98, 0.36, open)!;
    final botAlpha = isDark
        ? lerpDouble(0.13, 0.05, open)!
        : lerpDouble(0.86, 0.20, open)!;
    final borderAlpha = isDark
        ? lerpDouble(glassActive ? 0.18 : 0.08, 0.50, open)!
        : lerpDouble(0.95, 0.98, open)!;

    return Transform.scale(
      scaleX: scaleX,
      scaleY: scaleY,
      alignment: Alignment.center,
      child: Container(
        width: segmentWidth,
        height: double.infinity,
        decoration: BoxDecoration(
          color: glassActive ? null : p.surfaceElevated,
          gradient: glassActive
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: topAlpha),
                    Colors.white.withValues(alpha: botAlpha),
                  ],
                )
              : null,
          borderRadius: thumbRadius,
          border: Border.all(
            color: Colors.white.withValues(alpha: borderAlpha),
            width: lerpDouble(0.7, 1.1, open)!,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: isDark
                    ? lerpDouble(0.28, 0.34, open)!
                    : lerpDouble(0.07, 0.12, open)!,
              ),
              blurRadius: 6,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final count = widget.labels.length;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final outerRadius = BorderRadius.circular(_outerRadius);
    final thumbRadius = BorderRadius.circular(_thumbRadius);

    return CustomPaint(
      foregroundPainter: glassActive
          ? LiquidGlassRimPainter(
              borderRadius: outerRadius,
              isDark: isDark,
              isWarm: p.isWarm,
              strokeWidth: 0.85,
              intensity: 0.85,
              accentTint: p.primary,
            )
          : null,
      child: Container(
        height: widget.height,
        padding: const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: glassActive
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : (p.isWarm
                      ? const Color(0x78E4DDD0)
                      : const Color(0x66DCE4F0)))
              : p.surfaceMuted,
          borderRadius: outerRadius,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final innerWidth = math.max(1.0, constraints.maxWidth);
            final segmentWidth = count > 0 ? innerWidth / count : 0.0;
            final thumbH = math.max(1.0, widget.height - _padding * 2);

            if (widget.pageController != null) {
              return AnimatedBuilder(
                animation: widget.pageController!,
                builder: (context, _) {
                  double page = widget.selectedIndex.toDouble();
                  if (widget.pageController!.hasClients &&
                      widget.pageController!.position.hasContentDimensions) {
                    page = (widget.pageController!.page ?? page)
                        .clamp(0.0, math.max(0, count - 1).toDouble());
                  }
                  final frac = (page - page.floor()).clamp(0.0, 1.0);
                  final open = (glassActive && !_reduceMotion)
                      ? math.sin(frac * math.pi).clamp(0.0, 1.0)
                      : 0.0;
                  final scaleX = 1.0 + 0.06 * open;
                  final scaleY = 1.0 + 0.10 * open;

                  final content = ClipRRect(
                    borderRadius: thumbRadius,
                    child: Stack(
                      children: [
                        Transform.translate(
                          offset: Offset(page * segmentWidth, 0),
                          child: _buildThumb(
                            segmentWidth: segmentWidth,
                            isDark: isDark,
                            glassActive: glassActive,
                            p: p,
                            open: open,
                            scaleX: scaleX,
                            scaleY: scaleY,
                          ),
                        ),
                        Row(
                          children: List.generate(count, (index) {
                            final factor =
                                (1.0 - (page - index).abs()).clamp(0.0, 1.0);
                            final color = Color.lerp(
                              p.textSecondary,
                              p.textPrimary,
                              factor,
                            )!;
                            return Expanded(
                              child: Semantics(
                                selected: index == widget.selectedIndex,
                                button: true,
                                label: widget.labels[index],
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    if (index != widget.selectedIndex) {
                                      HapticFeedback.selectionClick();
                                    }
                                    widget.onSelected(index);
                                  },
                                  child: Center(
                                    child: Text(
                                      widget.labels[index],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: factor > 0.5
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ),
                  );

                  return LiquidGlassLensEffect(
                    centerUv: Offset(
                      (((page + 0.5) * segmentWidth) / innerWidth)
                          .clamp(0.05, 0.95),
                      0.5,
                    ),
                    halfUv: Size(
                      ((segmentWidth * 0.5 * scaleX) / innerWidth)
                          .clamp(0.04, 0.48),
                      (0.5 * scaleY).clamp(0.10, 0.49),
                    ),
                    radiusNorm: (_thumbRadius / thumbH).clamp(0.1, 0.48),
                    strength: open,
                    isDark: isDark,
                    child: content,
                  );
                },
              );
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: count > 1
                  ? (d) {
                      _dragging = true;
                      _pressed = true;
                      _pressedSegmentIndex = null;
                      _updateDrag(d.localPosition.dx, innerWidth);
                    }
                  : null,
              onHorizontalDragUpdate: count > 1
                  ? (d) {
                      _updateDrag(d.localPosition.dx, innerWidth);
                    }
                  : null,
              onHorizontalDragEnd: count > 1
                  ? (d) {
                      final pxVel = d.primaryVelocity ?? 0.0;
                      final slotVel =
                          segmentWidth > 0 ? pxVel / segmentWidth : 0.0;
                      final projected = (_posSpring.x + slotVel * 0.05)
                          .clamp(0.0, math.max(0, count - 1).toDouble());
                      final target = projected.round();
                      _dragging = false;
                      _pressed = false;
                      _targetPos = target.toDouble();
                      _posSpring.v = slotVel.clamp(-8.0, 8.0);
                      _wakeTicker();
                      if (target != _lastHapticIndex) {
                        _lastHapticIndex = target;
                        HapticFeedback.selectionClick();
                      }
                      if (target != widget.selectedIndex) {
                        widget.onSelected(target);
                      }
                    }
                  : null,
              onHorizontalDragCancel: count > 1
                  ? () {
                      _dragging = false;
                      _pressed = false;
                      _pressedSegmentIndex = null;
                      _targetPos = widget.selectedIndex.toDouble();
                      _lastHapticIndex = widget.selectedIndex;
                      _wakeTicker();
                    }
                  : null,
              child: AnimatedBuilder(
                animation: _frameTick,
                builder: (context, _) {
                  final pos = _posSpring.x;
                  final pressRaw = _pressSpring.x.clamp(0.0, 1.10);
                  final open = saturate(_pressSpring.x);
                  final lensActive = glassActive && !_reduceMotion;

                  final scaleX = lensActive
                      ? (1.0 + 0.07 * pressRaw) * (1.0 + _stretch.abs())
                      : 1.0;
                  final scaleY = lensActive
                      ? (1.0 + 0.12 * pressRaw) * (1.0 - _stretch.abs() * 0.45)
                      : 1.0;

                  final content = ClipRRect(
                    borderRadius: thumbRadius,
                    child: Stack(
                      children: [
                        Transform.translate(
                          offset: Offset(pos * segmentWidth, 0),
                          child: _buildThumb(
                            segmentWidth: segmentWidth,
                            isDark: isDark,
                            glassActive: glassActive,
                            p: p,
                            open: open,
                            scaleX: scaleX,
                            scaleY: scaleY,
                          ),
                        ),
                        Row(
                          children: List.generate(count, (index) {
                            final factor =
                                (1.0 - (pos - index).abs()).clamp(0.0, 1.0);
                            final isPressedOther =
                                _pressedSegmentIndex == index &&
                                    index != widget.selectedIndex;
                            final color = Color.lerp(
                              p.textSecondary,
                              p.textPrimary,
                              factor,
                            )!;
                            return Expanded(
                              child: Semantics(
                                selected: index == widget.selectedIndex,
                                button: true,
                                label: widget.labels[index],
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTapDown: (_) {
                                    if (!_dragging) {
                                      if (index == widget.selectedIndex) {
                                        _pressed = true;
                                        _wakeTicker();
                                      } else {
                                        _pressedSegmentIndex = index;
                                        _frameTick.value++;
                                      }
                                    }
                                  },
                                  onTapCancel: () {
                                    var changed = false;
                                    if (_pressed && !_dragging) {
                                      _pressed = false;
                                      _wakeTicker();
                                    }
                                    if (_pressedSegmentIndex != null) {
                                      _pressedSegmentIndex = null;
                                      changed = true;
                                    }
                                    if (changed) _frameTick.value++;
                                  },
                                  onTap: () => _selectIndex(index),
                                  child: AnimatedScale(
                                    scale: (!_reduceMotion && isPressedOther)
                                        ? 0.96
                                        : 1.0,
                                    duration: _reduceMotion
                                        ? Duration.zero
                                        : const Duration(milliseconds: 110),
                                    curve: _easeOutCurve,
                                    child: Center(
                                      child: Text(
                                        widget.labels[index],
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: factor > 0.5
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: color,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ),
                  );

                  return LiquidGlassLensEffect(
                    centerUv: Offset(
                      (((pos + 0.5) * segmentWidth) / innerWidth)
                          .clamp(0.05, 0.95),
                      0.5,
                    ),
                    halfUv: Size(
                      ((segmentWidth * 0.5 * scaleX) / innerWidth)
                          .clamp(0.04, 0.48),
                      (0.5 * scaleY).clamp(0.10, 0.49),
                    ),
                    radiusNorm: (_thumbRadius / thumbH).clamp(0.1, 0.48),
                    strength: lensActive ? open : 0.0,
                    briefGlow: lensActive ? _briefGlow : 0.0,
                    stretchX: 1.0 + _stretch.abs(),
                    stretchY: 1.0 - _stretch.abs() * 0.45,
                    isDark: isDark,
                    child: content,
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}
