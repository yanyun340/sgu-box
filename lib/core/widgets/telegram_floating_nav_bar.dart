import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../motion/liquid_glass_physics.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';
import 'liquid_glass_controls.dart';

class TelegramNavItem {
  const TelegramNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// iOS 26 风格悬浮液态玻璃胶囊底部导航栏：
/// - 静置态：克制通透的选中水滴与 0fps 静止休眠
/// - 按住 / 拖拽 / 点击穿越态：滑块通过非对称阻尼弹簧膨胀为透明折射透镜，
///   随速度弹性拉伸并实时折射弯曲下方 Tab 图标与文字，落位利落收起
class TelegramFloatingNavBar extends StatefulWidget {
  const TelegramFloatingNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelected,
  });

  final List<TelegramNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelected;

  static const double barHeight = 62;
  static const double bottomMargin = 12;

  /// 计算主 Tab 页面底部列表应预留的总底部内边距（导航栏高度 + 外边距 + 系统安全区 + 呼吸间距）
  static double totalBottomInset(BuildContext context, {double extra = 20}) {
    return barHeight + bottomMargin + MediaQuery.paddingOf(context).bottom + extra;
  }

  @override
  State<TelegramFloatingNavBar> createState() => _TelegramFloatingNavBarState();
}

class _TelegramFloatingNavBarState extends State<TelegramFloatingNavBar>
    with SingleTickerProviderStateMixin {
  static const Curve _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const double _barHeight = TelegramFloatingNavBar.barHeight;
  static const double _innerPadding = 4.5;
  static const double _outerRadius = 31;
  static const double _innerRadius = _outerRadius - _innerPadding; // 同心圆角 26.5

  final GlobalKey _dockKey = GlobalKey();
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
  int? _pressedTabIndex;
  int _lastHapticIndex = 0;
  Duration? _lastElapsed;

  @override
  void initState() {
    super.initState();
    LiquidGlassShaderBank.instance.warmUpLensShader();
    _targetPos = widget.currentIndex.toDouble();
    _lastHapticIndex = widget.currentIndex;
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
  void didUpdateWidget(covariant TelegramFloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex && !_dragging) {
      _targetPos = widget.currentIndex.toDouble();
      _lastHapticIndex = widget.currentIndex;
      _wakeTicker(notifySync: false);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frameTick.dispose();
    super.dispose();
  }

  RenderBox? _resolveDockBox() {
    final ro = _dockKey.currentContext?.findRenderObject();
    return ro is RenderBox ? ro : null;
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

    final maxIdx = math.max(0, widget.items.length - 1).toDouble();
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

    // 边界撞墙保护：夹紧位置的同时清零越界方向残余速度，杜绝首尾 Tab 拉伸抖动
    if (_posSpring.x < 0.0) {
      _posSpring.x = 0.0;
      if (_posSpring.v < 0.0) _posSpring.v = 0.0;
    } else if (_posSpring.x > maxIdx) {
      _posSpring.x = maxIdx;
      if (_posSpring.v > 0.0) _posSpring.v = 0.0;
    }

    final traveling = !_dragging && (_posSpring.x - clampedTarget).abs() > 0.07;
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

  void _handleTap(int index) {
    if (index != widget.currentIndex) {
      HapticFeedback.selectionClick();
    }
    _lastHapticIndex = index;
    _targetPos = index.toDouble();
    _pressed = false;
    _pressedTabIndex = null;
    _wakeTicker();
    widget.onSelected(index);
  }

  void _updateDrag(double localDx, double innerWidth) {
    final count = widget.items.length;
    if (count <= 1 || innerWidth <= 0) return;
    final slotWidth = innerWidth / count;
    final raw = ((localDx - _innerPadding) / slotWidth - 0.5)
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

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    // 严格遵守 <= 20px 模糊预算，避免高刷设备双离屏模糊掉帧
    final double blurSigma = highContrast ? 0 : (glassActive ? 20 : 16);
    final Color baseFill = highContrast
        ? p.surface
        : (glassActive ? p.glassFill : p.surface.withValues(alpha: 0.92));

    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final scrimHeight =
        _barHeight + TelegramFloatingNavBar.bottomMargin + bottomPad + 16;
    final outerBorderRadius = BorderRadius.circular(_outerRadius);

    Widget buildInnerDock() {
      return LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.maxWidth;
          final innerWidth = math.max(1.0, totalWidth - _innerPadding * 2);
          final slotWidth = count > 0 ? innerWidth / count : innerWidth;
          final thumbHeight = _barHeight - _innerPadding * 2;
          final thumbRadius = BorderRadius.circular(_innerRadius);

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (details) {
              _dragging = true;
              _pressed = true;
              _pressedTabIndex = null;
              _updateDrag(details.localPosition.dx, innerWidth);
            },
            onHorizontalDragUpdate: (details) {
              _updateDrag(details.localPosition.dx, innerWidth);
            },
            onHorizontalDragEnd: (details) {
              final pxVel = details.primaryVelocity ?? 0.0;
              final slotVel = slotWidth > 0 ? pxVel / slotWidth : 0.0;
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
              if (target != widget.currentIndex) {
                widget.onSelected(target);
              }
            },
            onHorizontalDragCancel: () {
              _dragging = false;
              _pressed = false;
              _pressedTabIndex = null;
              _targetPos = widget.currentIndex.toDouble();
              _lastHapticIndex = widget.currentIndex;
              _wakeTicker();
            },
            child: CustomPaint(
              key: _dockKey,
              foregroundPainter: glassActive
                  ? LiquidGlassRimPainter(
                      borderRadius: outerBorderRadius,
                      isDark: isDark,
                      isWarm: p.isWarm,
                      strokeWidth: 1.05,
                      intensity: 1.15,
                      accentTint: p.primary,
                      resolveBox: _resolveDockBox,
                    )
                  : null,
              child: Container(
                padding: const EdgeInsets.all(_innerPadding),
                decoration: BoxDecoration(
                  borderRadius: outerBorderRadius,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: const [0.0, 0.45, 1.0],
                    colors: [
                      Color.alphaBlend(
                        Colors.white.withValues(alpha: isDark ? 0.10 : 0.42),
                        baseFill,
                      ),
                      baseFill,
                      baseFill,
                    ],
                  ),
                  border: glassActive
                      ? null
                      : Border.all(
                          color: p.glassBorder,
                          width: isDark ? 0.8 : 0.9,
                        ),
                ),
                child: AnimatedBuilder(
                  animation: _frameTick,
                  builder: (context, _) {
                    final pos = _posSpring.x;
                    final pressRaw = _pressSpring.x.clamp(0.0, 1.10);
                    final open = saturate(_pressSpring.x);
                    final lensActive = glassActive && !_reduceMotion;

                    final scaleX = lensActive
                        ? (1.0 + 0.08 * pressRaw) * (1.0 + _stretch.abs())
                        : 1.0;
                    final scaleY = lensActive
                        ? (1.0 + 0.12 * pressRaw) *
                            (1.0 - _stretch.abs() * 0.45)
                        : 1.0;

                    // 严格按被过滤子树（innerWidth × thumbHeight）归一化 UV，零偏移
                    final centerUv = Offset(
                      (((pos + 0.5) * slotWidth) / innerWidth)
                          .clamp(0.05, 0.95),
                      0.5,
                    );
                    final halfUv = Size(
                      ((slotWidth * 0.5 * scaleX) / innerWidth)
                          .clamp(0.04, 0.48),
                      (0.5 * scaleY).clamp(0.10, 0.49),
                    );

                    final topAlpha = isDark
                        ? lerpDouble(0.16, 0.10, open)!
                        : lerpDouble(0.92, 0.34, open)!;
                    final botAlpha = isDark
                        ? lerpDouble(0.08, 0.04, open)!
                        : lerpDouble(0.74, 0.18, open)!;
                    final rimAlpha = isDark
                        ? lerpDouble(0.20, 0.52, open)!
                        : lerpDouble(0.95, 0.98, open)!;

                    final Widget stackContent = ClipRRect(
                      borderRadius: thumbRadius,
                      child: Stack(
                        children: [
                          // 选中水滴滑块（固定 blurRadius 仅调透明度，避免每帧重栅格化阴影）
                          Transform.translate(
                            offset: Offset(pos * slotWidth, 0),
                            child: Transform.scale(
                              scaleX: scaleX,
                              scaleY: scaleY,
                              alignment: Alignment.center,
                              child: Container(
                                width: slotWidth,
                                height: thumbHeight,
                                decoration: BoxDecoration(
                                  borderRadius: thumbRadius,
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.white.withValues(alpha: topAlpha),
                                      Colors.white.withValues(alpha: botAlpha),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: Colors.white
                                        .withValues(alpha: rimAlpha),
                                    width: lerpDouble(0.8, 1.15, open)!,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: isDark
                                            ? lerpDouble(0.24, 0.32, open)!
                                            : lerpDouble(0.06, 0.11, open)!,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Tab 图标与标签
                          Row(
                            children: List.generate(count, (index) {
                              final item = widget.items[index];
                              final distance =
                                  (pos - index).abs().clamp(0.0, 1.0);
                              final activeFactor = 1.0 - distance;
                              final isSelected = activeFactor > 0.5;
                              final isPressedOther =
                                  _pressedTabIndex == index &&
                                      index != widget.currentIndex;
                              final color = Color.lerp(
                                p.textSecondary,
                                p.primary,
                                activeFactor,
                              )!;

                              return Expanded(
                                child: Semantics(
                                  selected: index == widget.currentIndex,
                                  button: true,
                                  label: item.label,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: (_) {
                                      if (!_dragging) {
                                        if (index == widget.currentIndex) {
                                          _pressed = true;
                                          _wakeTicker();
                                        } else {
                                          _pressedTabIndex = index;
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
                                      if (_pressedTabIndex != null) {
                                        _pressedTabIndex = null;
                                        changed = true;
                                      }
                                      if (changed) _frameTick.value++;
                                    },
                                    onTap: () => _handleTap(index),
                                    child: AnimatedScale(
                                      scale: (!_reduceMotion && isPressedOther)
                                          ? 0.96
                                          : 1.0,
                                      duration: _reduceMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 110),
                                      curve: _easeOutCurve,
                                      child: Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Transform.scale(
                                              scale: _reduceMotion
                                                  ? 1.0
                                                  : 0.93 +
                                                      (0.07 + 0.05 * open) *
                                                          activeFactor,
                                              child: Icon(
                                                isSelected
                                                    ? item.selectedIcon
                                                    : item.icon,
                                                size: 22,
                                                color: color,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              item.label,
                                              maxLines: 1,
                                              style: TextStyle(
                                                fontSize: 11,
                                                height: 1.1,
                                                fontWeight: isSelected
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: color,
                                              ),
                                            ),
                                          ],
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
                      centerUv: centerUv,
                      halfUv: halfUv,
                      radiusNorm:
                          (_innerRadius / thumbHeight).clamp(0.1, 0.49),
                      strength: lensActive ? open : 0.0,
                      briefGlow: lensActive ? _briefGlow : 0.0,
                      stretchX: 1.0 + _stretch.abs(),
                      stretchY: 1.0 - _stretch.abs() * 0.45,
                      isDark: isDark,
                      child: stackContent,
                    );
                  },
                ),
              ),
            ),
          );
        },
      );
    }

    final Widget dockBody = blurSigma > 0
        ? ClipRRect(
            borderRadius: outerBorderRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: blurSigma,
                sigmaY: blurSigma,
              ),
              child: buildInnerDock(),
            ),
          )
        : ClipRRect(
            borderRadius: outerBorderRadius,
            child: buildInnerDock(),
          );

    return IgnorePointer(
      ignoring: keyboardVisible,
      child: AnimatedSlide(
        offset: keyboardVisible && !_reduceMotion
            ? const Offset(0, 1.2)
            : Offset.zero,
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: _easeOutCurve,
        child: AnimatedOpacity(
          opacity: keyboardVisible ? 0.0 : 1.0,
          duration: _reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: _easeOutCurve,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              // 柔和透明底部承托，保持清晰通透感与零多余 BackdropFilter 开销
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: scrimHeight,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.48, 1.0],
                        colors: glassActive
                            ? [
                                p.ambientBottom.withValues(alpha: 0.0),
                                p.ambientBottom
                                    .withValues(alpha: isDark ? 0.36 : 0.28),
                                p.ambientBottom
                                    .withValues(alpha: isDark ? 0.72 : 0.62),
                              ]
                            : [
                                p.canvas.withValues(alpha: 0.0),
                                p.canvas
                                    .withValues(alpha: isDark ? 0.74 : 0.80),
                                p.canvas.withValues(alpha: 0.96),
                              ],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    18,
                    0,
                    18,
                    TelegramFloatingNavBar.bottomMargin,
                  ),
                  child: Center(
                    heightFactor: 1.0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 400),
                      child: RepaintBoundary(
                        child: Container(
                          height: _barHeight,
                          decoration: BoxDecoration(
                            borderRadius: outerBorderRadius,
                            boxShadow: [
                              BoxShadow(
                                color: p.glassShadow,
                                blurRadius: isDark ? 28 : 22,
                                offset: const Offset(0, 8),
                                spreadRadius: -4,
                              ),
                              BoxShadow(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.04)
                                    : Colors.black.withValues(alpha: 0.04),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: dockBody,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
