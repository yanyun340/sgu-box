import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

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

/// iOS Liquid Glass 悬浮液态玻璃胶囊底部导航栏
/// - 使用 ValueNotifier 局部驱动 Transform 合成层，避免动画期间每帧重建 BackdropFilter
/// - 拖拽松手采用物理 SpringSimulation 承接滑动初速度
/// - 宽屏自动居中限宽（maxWidth: 400），遵守 Apple HIG 自适应浮动 Tab Bar 规范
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

  static final SpringDescription _releaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 300.0,
    ratio: 0.86,
  );

  late final AnimationController _controller;
  late final ValueNotifier<double> _position;
  late final ValueNotifier<bool> _dragging;
  Animation<double>? _slideAnimation;
  bool _usingSpring = false;
  int _lastHapticIndex = 0;

  @override
  void initState() {
    super.initState();
    _position = ValueNotifier<double>(widget.currentIndex.toDouble());
    _dragging = ValueNotifier<bool>(false);
    _lastHapticIndex = widget.currentIndex;

    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.currentIndex.toDouble(),
    )..addListener(() {
        if (_usingSpring) {
          _position.value = _controller.value.clamp(
            0.0,
            (widget.items.length - 1).toDouble(),
          );
        } else if (_slideAnimation != null) {
          _position.value = _slideAnimation!.value;
        }
      });
  }

  @override
  void didUpdateWidget(covariant TelegramFloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex && !_dragging.value) {
      _animateTo(widget.currentIndex.toDouble());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _position.dispose();
    _dragging.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _controller.stop();
    _usingSpring = false;
    if (reduceMotion) {
      _position.value = target;
      return;
    }
    _slideAnimation = Tween<double>(
      begin: _position.value,
      end: target,
    ).animate(CurvedAnimation(parent: _controller, curve: _easeOutCurve));
    _controller
      ..value = 0.0
      ..animateTo(
        1.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.linear,
      );
  }

  void _springTo(double target, {double slotVelocity = 0}) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _controller.stop();
    if (reduceMotion) {
      _usingSpring = false;
      _position.value = target;
      return;
    }
    _usingSpring = true;
    final sim = SpringSimulation(
      _releaseSpring,
      _position.value,
      target,
      slotVelocity.clamp(-8.0, 8.0),
    );
    _controller.animateWith(sim);
  }

  void _handleTap(int index) {
    if (index != widget.currentIndex) {
      HapticFeedback.selectionClick();
    }
    _lastHapticIndex = index;
    _animateTo(index.toDouble());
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
    _position.value = raw;
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final p = context.palette;
    final isDark = context.isDark;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    final double blurSigma = highContrast ? 0 : (glassActive ? 28 : 18);
    final Color baseFill = highContrast
        ? p.surface
        : (glassActive ? p.glassFill : p.surface.withValues(alpha: 0.92));

    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final scrimHeight =
        _barHeight + TelegramFloatingNavBar.bottomMargin + bottomPad + 18;

    return IgnorePointer(
      ignoring: keyboardVisible,
      child: AnimatedSlide(
        offset: keyboardVisible && !reduceMotion
            ? const Offset(0, 1.2)
            : Offset.zero,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: _easeOutCurve,
        child: AnimatedOpacity(
          opacity: keyboardVisible ? 0.0 : 1.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: _easeOutCurve,
          child: Stack(
      alignment: Alignment.bottomCenter,
      children: [
        // 四 Tab 统一底部渐进柔雾遮罩层：消除滚动内容从悬浮胶囊下方锐利透出
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: scrimHeight,
          child: IgnorePointer(
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: highContrast ? 0 : 8,
                  sigmaY: highContrast ? 0 : 8,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.38, 0.78, 1.0],
                      colors: glassActive
                          ? [
                              p.ambientBottom.withValues(alpha: 0.0),
                              p.ambientBottom
                                  .withValues(alpha: isDark ? 0.18 : 0.16),
                              p.ambientBottom
                                  .withValues(alpha: isDark ? 0.42 : 0.34),
                              p.ambientBottom
                                  .withValues(alpha: isDark ? 0.62 : 0.50),
                            ]
                          : [
                              p.canvas.withValues(alpha: 0.0),
                              p.canvas.withValues(alpha: isDark ? 0.52 : 0.62),
                              p.canvas.withValues(alpha: isDark ? 0.88 : 0.90),
                              p.canvas.withValues(alpha: 0.98),
                            ],
                    ),
                  ),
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
                  borderRadius: BorderRadius.circular(_outerRadius),
                  boxShadow: [
                    BoxShadow(
                      color: p.glassShadow,
                      blurRadius: isDark ? 28 : 22,
                      offset: const Offset(0, 8),
                      spreadRadius: -4,
                    ),
                    BoxShadow(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : Colors.black.withValues(alpha: 0.04),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(_outerRadius),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: blurSigma,
                      sigmaY: blurSigma,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final totalWidth = constraints.maxWidth;
                        final innerWidth = totalWidth - _innerPadding * 2;
                        final slotWidth = innerWidth / count;

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragStart: (details) {
                            _controller.stop();
                            _usingSpring = false;
                            _dragging.value = true;
                            _updateDrag(details.localPosition.dx, innerWidth);
                          },
                          onHorizontalDragUpdate: (details) {
                            _updateDrag(details.localPosition.dx, innerWidth);
                          },
                          onHorizontalDragEnd: (details) {
                            final pxVel = details.primaryVelocity ?? 0;
                            final slotVel =
                                slotWidth > 0 ? pxVel / slotWidth : 0.0;
                            final projected = (_position.value + slotVel * 0.06)
                                .clamp(0.0, (count - 1).toDouble());
                            final target = projected.round();
                            _dragging.value = false;
                            _springTo(
                              target.toDouble(),
                              slotVelocity: slotVel,
                            );
                            widget.onSelected(target);
                          },
                          onHorizontalDragCancel: () {
                            final target = _position.value.round();
                            _dragging.value = false;
                            _springTo(target.toDouble());
                          },
                          child: CustomPaint(
                            foregroundPainter: glassActive
                                ? LiquidGlassRimPainter(
                                    borderRadius:
                                        BorderRadius.circular(_outerRadius),
                                    isDark: isDark,
                                    strokeWidth: 1.15,
                                    intensity: 1.22,
                                    accentTint: p.primary,
                                  )
                                : null,
                            child: Container(
                            padding: const EdgeInsets.all(_innerPadding),
                            decoration: BoxDecoration(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                              // 液态玻璃顶部微折射高光渐变
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                stops: const [0.0, 0.45, 1.0],
                                colors: [
                                  Color.alphaBlend(
                                    p.glassHighlight.withValues(
                                      alpha: isDark ? 0.16 : 0.46,
                                    ),
                                    baseFill,
                                  ),
                                  baseFill,
                                  Color.alphaBlend(
                                    p.primary.withValues(
                                      alpha: isDark ? 0.06 : 0.04,
                                    ),
                                    baseFill,
                                  ),
                                ],
                              ),
                              border: glassActive
                                  ? null
                                  : Border.all(
                                      color: p.glassBorder,
                                      width: isDark ? 0.9 : 1.0,
                                    ),
                            ),
                            child: Stack(
                              children: [
                                // 局部重建的液态玻璃水滴透镜滑块（GPU Transform 合成 + 拖拽微形变）
                                AnimatedBuilder(
                                  animation:
                                      Listenable.merge([_position, _dragging]),
                                  builder: (context, _) {
                                    final isDrag = _dragging.value;
                                    final Matrix4 lensMatrix =
                                        (isDrag && !reduceMotion)
                                            ? Matrix4.diagonal3Values(
                                                1.08,
                                                0.96,
                                                1.0,
                                              )
                                            : Matrix4.identity();
                                    return Transform.translate(
                                      offset: Offset(
                                        _position.value * slotWidth,
                                        0,
                                      ),
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 140),
                                        curve: _easeOutCurve,
                                        transformAlignment: Alignment.center,
                                        transform: lensMatrix,
                                        child: CustomPaint(
                                          foregroundPainter: glassActive
                                              ? LiquidGlassRimPainter(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    _innerRadius,
                                                  ),
                                                  isDark: isDark,
                                                  strokeWidth: 0.95,
                                                  intensity:
                                                      isDrag ? 1.35 : 1.05,
                                                  accentTint: p.primary,
                                                )
                                              : null,
                                          child: Container(
                                            width: slotWidth,
                                            height:
                                                _barHeight - _innerPadding * 2,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                _innerRadius,
                                              ),
                                              gradient: LinearGradient(
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                                colors: isDark
                                                    ? [
                                                        Colors.white.withValues(
                                                          alpha: isDrag
                                                              ? 0.24
                                                              : 0.17,
                                                        ),
                                                        p.primary.withValues(
                                                          alpha: isDrag
                                                              ? 0.20
                                                              : 0.11,
                                                        ),
                                                      ]
                                                    : [
                                                        Colors.white.withValues(
                                                          alpha: isDrag
                                                              ? 0.98
                                                              : 0.92,
                                                        ),
                                                        p.primary.withValues(
                                                          alpha: isDrag
                                                              ? 0.15
                                                              : 0.09,
                                                        ),
                                                      ],
                                              ),
                                              border: glassActive
                                                  ? null
                                                  : Border.all(
                                                      color: isDark
                                                          ? Colors.white
                                                              .withValues(
                                                              alpha: 0.18,
                                                            )
                                                          : Colors.white
                                                              .withValues(
                                                              alpha: 0.95,
                                                            ),
                                                      width: 0.75,
                                                    ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: (glassActive
                                                          ? p.primary
                                                          : Colors.black)
                                                      .withValues(
                                                    alpha: isDark
                                                        ? (isDrag ? 0.28 : 0.16)
                                                        : (isDrag
                                                            ? 0.14
                                                            : 0.08),
                                                  ),
                                                  blurRadius: isDrag ? 12 : 8,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                // 局部重建的 Tab 图标与标签层（文字 >= 11pt）
                                AnimatedBuilder(
                                  animation: _position,
                                  builder: (context, _) {
                                    return Row(
                                      children: List.generate(count, (index) {
                                        final item = widget.items[index];
                                        final distance =
                                            (_position.value - index)
                                                .abs()
                                                .clamp(0.0, 1.0);
                                        final activeFactor = 1.0 - distance;
                                        final isSelected = activeFactor > 0.5;
                                        final color = Color.lerp(
                                          p.textSecondary,
                                          p.primary,
                                          activeFactor,
                                        )!;

                                        return Expanded(
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () => _handleTap(index),
                                            child: Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Transform.scale(
                                                    scale: reduceMotion
                                                        ? 1.0
                                                        : 0.93 +
                                                            0.07 * activeFactor,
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
                                        );
                                      }),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          ),
                        );
                      },
                    ),
                  ),
                    ),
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
