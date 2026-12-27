import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../motion/liquid_glass_physics.dart';
import '../theme/app_theme.dart';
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
  static const double _horizontalMargin = 18;
  static const double _maxDockWidth = 400;
  static const double _innerPadding = 4.5;
  static const double _outerRadius = 31;
  static const double _innerRadius = _outerRadius - _innerPadding; // 同心圆角 26.5

  final GlobalKey _dockKey = GlobalKey();
  late final Ticker _ticker;
  late final LiquidGlassSpring _posSpring;
  final LiquidGlassSpring _pressSpring = LiquidGlassSpring(0.0);
  final ValueNotifier<int> _frameTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _tabVisualTick = ValueNotifier<int>(0);

  FragmentShader? _dockShader;
  Rect? _measuredDockRect;
  Size? _lastDockLayoutSize;
  bool _measureScheduled = false;

  double _targetPos = 0.0;
  double _lastTabVisualPos = 0.0;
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
    LiquidGlassShaderBank.instance.dockReady.addListener(_onDockShaderReady);
    LiquidGlassShaderBank.instance.warmUpDockShader();
    LiquidGlassShaderBank.instance.warmUpLensShader();
    _targetPos = widget.currentIndex.toDouble();
    _lastTabVisualPos = _targetPos;
    _lastHapticIndex = widget.currentIndex;
    _posSpring = LiquidGlassSpring(_targetPos);
    _ticker = createTicker(_onTick);
    _scheduleDockRectMeasure();
  }

  void _onDockShaderReady() {
    if (mounted) {
      setState(() {});
    }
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
    _scheduleDockRectMeasure();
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
    LiquidGlassShaderBank.instance.dockReady.removeListener(_onDockShaderReady);
    _dockShader?.dispose();
    _ticker.dispose();
    _frameTick.dispose();
    _tabVisualTick.dispose();
    super.dispose();
  }

  FragmentShader? _acquireDockShader() {
    if (_dockShader != null) return _dockShader;
    final program = LiquidGlassShaderBank.instance.dockProgram;
    if (program == null) return null;
    _dockShader = program.fragmentShader();
    return _dockShader;
  }

  void _scheduleDockRectMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final ro = _dockKey.currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) return;
      final origin = ro.localToGlobal(Offset.zero);
      final next = origin & ro.size;
      if (!_isSameRect(_measuredDockRect, next)) {
        setState(() {
          _measuredDockRect = next;
        });
      }
    });
  }

  static bool _isSameRect(Rect? a, Rect b) {
    if (a == null) return false;
    return (a.left - b.left).abs() < 0.5 &&
        (a.top - b.top).abs() < 0.5 &&
        (a.width - b.width).abs() < 0.5 &&
        (a.height - b.height).abs() < 0.5;
  }

  Rect _resolveEffectiveDockRect(BuildContext context) {
    final measured = _measuredDockRect;
    if (measured != null && measured.width > 0 && measured.height > 0) {
      return measured;
    }
    final media = MediaQuery.of(context);
    final dockWidth = math.min(
      _maxDockWidth,
      math.max(0.0, media.size.width - _horizontalMargin * 2),
    );
    final left = (media.size.width - dockWidth) * 0.5;
    final top = media.size.height -
        media.padding.bottom -
        TelegramFloatingNavBar.bottomMargin -
        _barHeight;
    return Rect.fromLTWH(left, top, dockWidth, _barHeight);
  }

  void _wakeTicker({bool notifySync = true}) {
    if (!mounted) return;
    if (_reduceMotion) {
      _posSpring.reset(_targetPos);
      _pressSpring.reset(0.0);
      _stretch = 0.0;
      _briefGlow = 0.0;
      _lastTabVisualPos = _targetPos;
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = null;
      }
      if (notifySync) {
        _frameTick.value++;
        _tabVisualTick.value++;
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

    // 仅按住/拖拽开启内层 lensShader 折射透镜，普通切 Tab 点击只走滑块平移，避免与外层 dockShader 串联掉帧
    final openLens = _pressed || _dragging;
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
    final posChangedEnough =
        (_posSpring.x - _lastTabVisualPos).abs() >= 0.05 ||
            (!moving && _posSpring.x != _lastTabVisualPos);
    if (posChangedEnough) {
      _lastTabVisualPos = _posSpring.x;
      _tabVisualTick.value++;
    }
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
    _tabVisualTick.value++;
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
    final media = MediaQuery.of(context);
    final highContrast = media.highContrast;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final dpr = media.devicePixelRatio;

    final shaderSupported = ImageFilter.isShaderFilterSupported;
    final dockShader =
        (glassActive && shaderSupported) ? _acquireDockShader() : null;
    final dockShaderActive = glassActive && shaderSupported && dockShader != null;

    // 非 Impeller / Web / 预热首帧的纯中性毛玻璃回退（严格 <= 16px 模糊预算）
    final double fallbackBlurSigma = highContrast ? 0 : 16;
    final Color classicFill =
        highContrast ? p.surface : p.surface.withValues(alpha: 0.92);

    final bottomPad = media.padding.bottom;
    final keyboardVisible = media.viewInsets.bottom > 0;
    final scrimHeight =
        _barHeight + TelegramFloatingNavBar.bottomMargin + bottomPad + 16;
    final outerBorderRadius = BorderRadius.circular(_outerRadius);
    final effectiveDockRect = _resolveEffectiveDockRect(context);

    // 抽离静态 Tab 行：仅在 _tabVisualTick（点击/选态变化/位移跨步）时刷新，杜绝 120Hz 全子树重建
    final Widget staticTabRow = ValueListenableBuilder<int>(
      valueListenable: _tabVisualTick,
      builder: (context, _, __) {
        final pos = _posSpring.x;
        final open = saturate(_pressSpring.x);
        return Row(
          children: List.generate(count, (index) {
            final item = widget.items[index];
            final distance = (pos - index).abs().clamp(0.0, 1.0);
            final activeFactor = 1.0 - distance;
            final isSelected = activeFactor > 0.5;
            final isPressedOther =
                _pressedTabIndex == index && index != widget.currentIndex;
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
                excludeSemantics: true,
                onTap: () => _handleTap(index),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (_) {
                    if (!_dragging) {
                      if (index == widget.currentIndex) {
                        _pressed = true;
                        _wakeTicker();
                      } else {
                        _pressedTabIndex = index;
                        _tabVisualTick.value++;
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
                    if (changed) _tabVisualTick.value++;
                  },
                  onTap: () => _handleTap(index),
                  child: AnimatedScale(
                    scale: (!_reduceMotion && isPressedOther) ? 0.96 : 1.0,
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
                                : 0.93 + (0.07 + 0.05 * open) * activeFactor,
                            child: Icon(
                              isSelected ? item.selectedIcon : item.icon,
                              size: 22,
                              color: color,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
        );
      },
    );

    // 纯中性外壳装饰：
    // - 真折射激活且键盘未滑出时由 liquid_glass_dock.frag 一体输出洗色与中性菲涅耳棱边；
    // - 降级回退（Web/非 Impeller/预热首帧/键盘收起期）使用高可读纯中性磨砂 + 细银白边框；
    // - 关闭液态玻璃或高对比度时保持经典纯色容器。
    final bool useLiveDockShader = dockShaderActive && !keyboardVisible;
    final BoxDecoration? shellDecoration = useLiveDockShader
        ? null
        : glassActive
            ? BoxDecoration(
                borderRadius: outerBorderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.5, 1.0],
                  colors: isDark
                      ? const [
                          Color(0xBA202228),
                          Color(0xB015171C),
                          Color(0xB81B1D23),
                        ]
                      : const [
                          Color(0xC8FFFFFF),
                          Color(0xB4FFFFFF),
                          Color(0xBEFFFFFF),
                        ],
                ),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.22)
                      : Colors.white.withValues(alpha: 0.86),
                  width: 0.95,
                ),
              )
            : BoxDecoration(
                borderRadius: outerBorderRadius,
                color: classicFill,
                border: Border.all(
                  color: p.glassBorder,
                  width: isDark ? 0.8 : 0.9,
                ),
              );

    Widget buildInnerDock({
      required double pos,
      required double pressRaw,
      required double open,
      required Widget tabRowChild,
    }) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final layoutSize = constraints.biggest;
          if (_lastDockLayoutSize != layoutSize) {
            _lastDockLayoutSize = layoutSize;
            _scheduleDockRectMeasure();
          }
          final totalWidth = constraints.maxWidth;
          final innerWidth = math.max(1.0, totalWidth - _innerPadding * 2);
          final slotWidth = count > 0 ? innerWidth / count : innerWidth;
          final thumbHeight = _barHeight - _innerPadding * 2;
          final thumbRadius = BorderRadius.circular(_innerRadius);
          final lensActive = glassActive && !_reduceMotion;
          final interactiveLens = lensActive && (_pressed || _dragging);

          final scaleX = lensActive
              ? (1.0 + 0.08 * pressRaw) * (1.0 + _stretch.abs())
              : 1.0;
          final scaleY = lensActive
              ? (1.0 + 0.12 * pressRaw) * (1.0 - _stretch.abs() * 0.45)
              : 1.0;

          // 严格按被过滤子树（innerWidth × thumbHeight）归一化 UV，零偏移
          final centerUv = Offset(
            (((pos + 0.5) * slotWidth) / innerWidth).clamp(0.05, 0.95),
            0.5,
          );
          final halfUv = Size(
            ((slotWidth * 0.5 * scaleX) / innerWidth).clamp(0.04, 0.48),
            (0.5 * scaleY).clamp(0.10, 0.49),
          );

          final topAlpha = isDark
              ? lerpDouble(0.18, 0.10, open)!
              : lerpDouble(0.94, 0.36, open)!;
          final botAlpha = isDark
              ? lerpDouble(0.09, 0.04, open)!
              : lerpDouble(0.78, 0.20, open)!;
          final rimAlpha = isDark
              ? lerpDouble(0.22, 0.52, open)!
              : lerpDouble(0.96, 0.98, open)!;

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
                          color: Colors.white.withValues(alpha: rimAlpha),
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
                // 静态复用 Tab 图标与标签层（不随 120Hz 滑块帧重建）
                tabRowChild,
              ],
            ),
          );

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (details) {
              _dragging = true;
              _pressed = true;
              _pressedTabIndex = null;
              _tabVisualTick.value++;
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
              _tabVisualTick.value++;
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
              _tabVisualTick.value++;
              _wakeTicker();
            },
            child: Container(
              padding: const EdgeInsets.all(_innerPadding),
              decoration: shellDecoration,
              child: LiquidGlassLensEffect(
                centerUv: centerUv,
                halfUv: halfUv,
                radiusNorm: (_innerRadius / thumbHeight).clamp(0.1, 0.49),
                strength: interactiveLens ? open : 0.0,
                briefGlow: lensActive ? _briefGlow : 0.0,
                stretchX: 1.0 + _stretch.abs(),
                stretchY: 1.0 - _stretch.abs() * 0.45,
                isDark: isDark,
                child: stackContent,
              ),
            ),
          );
        },
      );
    }

    Widget buildDockCapsule() {
      return AnimatedBuilder(
        animation: _frameTick,
        child: staticTabRow,
        builder: (context, tabRowChild) {
          final pos = _posSpring.x;
          final pressRaw = _pressSpring.x.clamp(0.0, 1.10);
          final open = saturate(_pressSpring.x);
          // 外胶囊按住/拖拽时叠加极克制阻尼呼吸（约 1.015x），静置 0fps 休眠，遵循 Reduce Motion
          final dockScale =
              (glassActive && !_reduceMotion) ? (1.0 + 0.015 * pressRaw) : 1.0;

          final ImageFilter? backdropFilter;
          if (useLiveDockShader) {
            final center = effectiveDockRect.center;
            final halfW = effectiveDockRect.width * 0.5 * dockScale;
            final halfH = effectiveDockRect.height * 0.5 * dockScale;
            // slot 0..1 (uSize) 由 Impeller ImageFilter 自动写入，手动从 slot 2 开始配置
            dockShader.setFloat(2, center.dx * dpr);
            dockShader.setFloat(3, center.dy * dpr);
            dockShader.setFloat(4, halfW * dpr);
            dockShader.setFloat(5, halfH * dpr);
            dockShader.setFloat(6, _outerRadius * dockScale * dpr);
            dockShader.setFloat(7, dpr);
            dockShader.setFloat(8, isDark ? 1.0 : 0.0);
            dockShader.setFloat(9, pressRaw);
            backdropFilter = ImageFilter.shader(
              dockShader,
              filterQuality: FilterQuality.medium,
            );
          } else if (fallbackBlurSigma > 0 && !keyboardVisible) {
            backdropFilter = ImageFilter.blur(
              sigmaX: fallbackBlurSigma,
              sigmaY: fallbackBlurSigma,
            );
          } else {
            backdropFilter = null;
          }

          final innerDock = buildInnerDock(
            pos: pos,
            pressRaw: pressRaw,
            open: open,
            tabRowChild: tabRowChild!,
          );
          final Widget clippedDock = ClipRRect(
            borderRadius: outerBorderRadius,
            child: backdropFilter != null
                ? BackdropFilter(
                    filter: backdropFilter,
                    child: innerDock,
                  )
                : innerDock,
          );

          return Transform.scale(
            scale: dockScale,
            alignment: Alignment.center,
            child: Container(
              height: _barHeight,
              decoration: BoxDecoration(
                borderRadius: outerBorderRadius,
                boxShadow: glassActive
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.42 : 0.12,
                          ),
                          blurRadius: isDark ? 24 : 20,
                          offset: const Offset(0, 8),
                          spreadRadius: -4,
                        ),
                      ]
                    : [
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
              child: clippedDock,
            ),
          );
        },
      );
    }

    final Widget dockSafeArea = SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _horizontalMargin,
          0,
          _horizontalMargin,
          TelegramFloatingNavBar.bottomMargin,
        ),
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            key: _dockKey,
            constraints: const BoxConstraints(maxWidth: _maxDockWidth),
            child: RepaintBoundary(
              child: buildDockCapsule(),
            ),
          ),
        ),
      ),
    );

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: IgnorePointer(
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
                // 关闭液态玻璃或高对比度模式下保留经典渐变底部承托
                if (!glassActive)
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
                            colors: [
                              p.canvas.withValues(alpha: 0.0),
                              p.canvas.withValues(alpha: isDark ? 0.74 : 0.80),
                              p.canvas.withValues(alpha: 0.96),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                // 液态玻璃开启时：胶囊上半保留纯通透折射，底缘至系统手势区采用轻柔渐隐托底，
                // 杜绝正文文字从底栏下方与手势条之间裸露探头
                if (glassActive)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.36, 0.74, 1.0],
                        colors: [
                          p.canvas.withValues(alpha: 0.0),
                          p.canvas.withValues(alpha: 0.0),
                          p.canvas.withValues(alpha: isDark ? 0.78 : 0.82),
                          p.canvas.withValues(alpha: 0.96),
                        ],
                      ),
                    ),
                    child: dockSafeArea,
                  )
                else
                  dockSafeArea,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
