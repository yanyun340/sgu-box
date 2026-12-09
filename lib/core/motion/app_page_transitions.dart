import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// 标记子树区域不触发「全屏内容区右滑返回」（例如校园地图自由拖拽区）。
/// 左边缘返回热区与 Android 系统边缘返回不受此标记影响，仍可正常返回。
class AppFullScreenBackExclusion extends StatelessWidget {
  const AppFullScreenBackExclusion({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final _FullScreenBackExclusionScope? scope =
        _FullScreenBackExclusionScope.maybeOf(context);
    if (scope == null) return child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent event) {
        scope.markExcludedPointer(event.pointer);
      },
      child: child,
    );
  }
}

class _FullScreenBackExclusionScope extends InheritedWidget {
  const _FullScreenBackExclusionScope({
    required this.markExcludedPointer,
    required super.child,
  });

  final ValueChanged<int> markExcludedPointer;

  static _FullScreenBackExclusionScope? maybeOf(BuildContext context) {
    return context
        .getElementForInheritedWidgetOfExactType<
            _FullScreenBackExclusionScope>()
        ?.widget as _FullScreenBackExclusionScope?;
  }

  @override
  bool updateShouldNotify(_FullScreenBackExclusionScope oldWidget) => false;
}

/// 全局页面视差转场与全屏右滑返回动效配置（Telegram / 微信 / 小红书风）。
///
/// 交互表现：
/// - 新页面从右侧推入，背景页同步向左视差移动 35%（`Offset(-0.35, 0)`）并轻柔压暗（12%）；
/// - 支持**全屏任意位置向右滑动返回**（严格过滤竖滑/左滑，自动避让横向滚动与地图区域），
///   同时保留左边缘 `28dp` 高优返回热区与 Android 14+ 左右双侧预测性返回联动；
/// - 拖动期间前景页（0% → +100%）与背景页（-35% → 0%）1:1 线性跟手；
/// - 松手时通过 `SpringSimulation`（临界阻尼弹簧）直接继承手指释放瞬间的滑动初速度，
///   轻甩干脆、慢放柔和，取消时顺势回弹；
/// - 开启系统「减弱动态效果」时自动退化为轻柔淡入淡出。
class AppParallaxPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppParallaxPageTransitionsBuilder({
    this.backgroundOffset = -0.35,
    this.edgeGestureWidth = 28.0,
    this.maxBackdropScrimOpacity = 0.12,
    this.enableFullScreenSwipe = true,
  });

  /// 背景页向左偏移比例（默认 -0.35，即向左移动 35%）。
  final double backgroundOffset;

  /// 左边缘强制右滑返回手势触发热区宽度（逻辑像素）。
  final double edgeGestureWidth;

  /// 背景页最大暗化遮罩透明度（贴近 iOS 18 `0.10` 通透层次）。
  final double maxBackdropScrimOpacity;

  /// 是否启用全屏任意位置右滑返回（Telegram / 微信风）。
  final bool enableFullScreenSwipe;

  /// iOS 阻尼曲线（用于非手势点击 push / pop 转场）。
  static const Curve kIosCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  /// 临界阻尼弹簧参数（类似 iOS 17/18 原生导航弹簧：启动迅猛、无多余回弹晃动）。
  static final SpringDescription kReleaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 320.0,
    ratio: 1.0,
  );

  /// 标准页面转场时长。
  static const Duration kTransitionDuration = Duration(milliseconds: 380);

  @override
  Duration get transitionDuration => kTransitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      return FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeOut,
        ),
        child: child,
      );
    }

    final bool linearTransition = route.popGestureInProgress;

    final Widget pageWithGesture = route.fullscreenDialog
        ? child
        : _PredictiveBackScope<T>(
            route: route,
            enabledCallback: () => _isPopGestureEnabled(route),
            child: _ParallaxBackGestureDetector<T>(
              edgeWidth: edgeGestureWidth,
              enableFullScreenSwipe: enableFullScreenSwipe,
              enabledCallback: () => _isPopGestureEnabled(route),
              onStartPopGesture: () =>
                  _ParallaxRouteBridge.startPopGesture<T>(route),
              child: child,
            ),
          );

    if (route.fullscreenDialog) {
      final Animation<Offset> modalOffset = CurvedAnimation(
        parent: animation,
        curve: linearTransition ? Curves.linear : kIosCurve,
        reverseCurve: linearTransition ? Curves.linear : kIosCurve.flipped,
      ).drive(
        Tween<Offset>(begin: const Offset(0.0, 1.0), end: Offset.zero),
      );
      return SlideTransition(position: modalOffset, child: pageWithGesture);
    }

    return _ParallaxPageTransition(
      primaryRouteAnimation: animation,
      secondaryRouteAnimation: secondaryAnimation,
      linearTransition: linearTransition,
      backgroundOffset: backgroundOffset,
      maxBackdropScrimOpacity: maxBackdropScrimOpacity,
      child: pageWithGesture,
    );
  }

  static bool _isPopGestureEnabled<T>(PageRoute<T> route) {
    if (route.isFirst) return false;
    if (route.willHandlePopInternally) return false;
    if (route.popDisposition == RoutePopDisposition.doNotPop) return false;
    if (route.fullscreenDialog) return false;
    if (route.animation!.status != AnimationStatus.completed) return false;
    if (route.secondaryAnimation!.status != AnimationStatus.dismissed) {
      return false;
    }
    if (route.popGestureInProgress) return false;
    return true;
  }
}

/// 合法桥接 `PageRoute` 受保护成员 `controller`（与 Flutter 官方 `CupertinoRouteTransitionMixin` 同范式）。
mixin _ParallaxRouteBridge<T> on PageRoute<T> {
  static _ParallaxBackGestureController<T> startPopGesture<T>(
    PageRoute<T> route,
  ) {
    return _ParallaxBackGestureController<T>(
      navigator: route.navigator!,
      getIsCurrent: () => route.isCurrent,
      getIsActive: () => route.isActive,
      controller: route.controller!,
    );
  }

  static AnimationController? controllerOf<T>(PageRoute<T> route) =>
      route.controller;
}

/// 对接 Android 14+ 系统级左右边缘预测性返回手势（`PredictiveBackEvent`）。
///
/// 无论是从屏幕左边缘向右滑，还是从右边缘向左滑，均保持空间方向一致：
/// 前景页向右滑出，背景页从 `-35%` 实时跟手向右复位至 `0%`，松手走临界阻尼弹簧。
class _PredictiveBackScope<T> extends StatefulWidget {
  const _PredictiveBackScope({
    required this.route,
    required this.enabledCallback,
    required this.child,
  });

  final PageRoute<T> route;
  final ValueGetter<bool> enabledCallback;
  final Widget child;

  @override
  State<_PredictiveBackScope<T>> createState() =>
      _PredictiveBackScopeState<T>();
}

class _PredictiveBackScopeState<T> extends State<_PredictiveBackScope<T>>
    with WidgetsBindingObserver {
  bool _predictiveBackActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_predictiveBackActive) {
      _predictiveBackActive = false;
      final NavigatorState? navigator = widget.route.navigator;
      if (navigator != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted && navigator.userGestureInProgress) {
            navigator.didStopUserGesture();
          }
        });
      }
    }
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!widget.route.isCurrent || !widget.enabledCallback()) {
      return false;
    }
    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;
    if (controller == null || navigator == null) return false;

    _predictiveBackActive = true;
    navigator.didStartUserGesture();
    controller.value = (1.0 - backEvent.progress).clamp(0.0, 1.0);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_predictiveBackActive) return;
    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    if (controller == null) return;
    controller.value = (1.0 - backEvent.progress).clamp(0.0, 1.0);
  }

  @override
  void handleCommitBackGesture() {
    if (!_predictiveBackActive) return;
    _predictiveBackActive = false;

    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;
    if (controller == null || navigator == null) return;

    if (widget.route.isCurrent) {
      navigator.pop();
    }
    if (controller.isAnimating) {
      controller.animateBackWith(
        SpringSimulation(
          AppParallaxPageTransitionsBuilder.kReleaseSpring,
          controller.value,
          0.0,
          -1.8,
        ),
      );
      _stopUserGestureOnFinish(navigator, controller);
    } else if (navigator.mounted) {
      navigator.didStopUserGesture();
    }
  }

  @override
  void handleCancelBackGesture() {
    if (!_predictiveBackActive) return;
    _predictiveBackActive = false;

    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;
    if (controller == null || navigator == null) return;

    controller.animateWith(
      SpringSimulation(
        AppParallaxPageTransitionsBuilder.kReleaseSpring,
        controller.value,
        1.0,
        0.0,
      ),
    );
    _stopUserGestureOnFinish(navigator, controller);
  }

  void _stopUserGestureOnFinish(
    NavigatorState navigator,
    AnimationController controller,
  ) {
    late AnimationStatusListener statusCallback;
    statusCallback = (AnimationStatus status) {
      if (navigator.mounted) {
        navigator.didStopUserGesture();
      }
      controller.removeStatusListener(statusCallback);
    };
    controller.addStatusListener(statusCallback);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 视差过渡组件：仅操作 GPU 合成属性（`SlideTransition` + `Opacity` 遮罩）。
/// 使用 `StatefulWidget` 管理 `CurvedAnimation` 生命周期，避免重建时重复创建与泄露。
class _ParallaxPageTransition extends StatefulWidget {
  const _ParallaxPageTransition({
    required this.primaryRouteAnimation,
    required this.secondaryRouteAnimation,
    required this.linearTransition,
    required this.backgroundOffset,
    required this.maxBackdropScrimOpacity,
    required this.child,
  });

  final Animation<double> primaryRouteAnimation;
  final Animation<double> secondaryRouteAnimation;
  final bool linearTransition;
  final double backgroundOffset;
  final double maxBackdropScrimOpacity;
  final Widget child;

  @override
  State<_ParallaxPageTransition> createState() =>
      _ParallaxPageTransitionState();
}

class _ParallaxPageTransitionState extends State<_ParallaxPageTransition> {
  CurvedAnimation? _primaryCurved;
  CurvedAnimation? _secondaryCurved;

  Animation<double> get _effectivePrimary =>
      widget.linearTransition ? widget.primaryRouteAnimation : _primaryCurved!;

  Animation<double> get _effectiveSecondary => widget.linearTransition
      ? widget.secondaryRouteAnimation
      : _secondaryCurved!;

  @override
  void initState() {
    super.initState();
    _setupAnimations();
  }

  @override
  void didUpdateWidget(covariant _ParallaxPageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryRouteAnimation != widget.primaryRouteAnimation ||
        oldWidget.secondaryRouteAnimation != widget.secondaryRouteAnimation ||
        oldWidget.linearTransition != widget.linearTransition) {
      _disposeCurvedAnimations();
      _setupAnimations();
    }
  }

  void _setupAnimations() {
    if (!widget.linearTransition) {
      _primaryCurved = CurvedAnimation(
        parent: widget.primaryRouteAnimation,
        curve: AppParallaxPageTransitionsBuilder.kIosCurve,
        reverseCurve: AppParallaxPageTransitionsBuilder.kIosCurve.flipped,
      );
      _secondaryCurved = CurvedAnimation(
        parent: widget.secondaryRouteAnimation,
        curve: AppParallaxPageTransitionsBuilder.kIosCurve,
        reverseCurve: AppParallaxPageTransitionsBuilder.kIosCurve.flipped,
      );
    }
  }

  void _disposeCurvedAnimations() {
    _primaryCurved?.dispose();
    _primaryCurved = null;
    _secondaryCurved?.dispose();
    _secondaryCurved = null;
  }

  @override
  void dispose() {
    _disposeCurvedAnimations();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextDirection textDirection = Directionality.of(context);
    final Animation<double> primary = _effectivePrimary;
    final Animation<double> secondary = _effectiveSecondary;

    // 前景页：右侧 100% 推入至 0%；右滑返回时从 0% 向右滑出至 100%。
    final Animation<Offset> primaryPosition = primary.drive(
      Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero),
    );

    // 背景页：推入时从 0% 向左移动 35%（-0.35）；右滑返回时从 -35% 向右动画回到 0%。
    final Animation<Offset> secondaryPosition = secondary.drive(
      Tween<Offset>(
        begin: Offset.zero,
        end: Offset(widget.backgroundOffset, 0.0),
      ),
    );

    return SlideTransition(
      position: secondaryPosition,
      textDirection: textDirection,
      transformHitTests: false,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          SlideTransition(
            position: primaryPosition,
            textDirection: textDirection,
            child: _LeadingEdgeShadow(
              animation: primary,
              child: widget.child,
            ),
          ),
          // 背景页被覆盖时的轻柔压暗遮罩（纯 GPU Opacity 合成，不重建 child）
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: secondary,
                builder: (context, _) {
                  final double t = secondary.value.clamp(0.0, 1.0);
                  if (t <= 0.001) return const SizedBox.shrink();
                  return ColoredBox(
                    color: Colors.black.withValues(
                      alpha: t * widget.maxBackdropScrimOpacity,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 前景页左边缘柔和阴影，增强推入与右滑返回时的层级分离感。
class _LeadingEdgeShadow extends StatelessWidget {
  const _LeadingEdgeShadow({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          left: -18,
          width: 18,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final double v = animation.value.clamp(0.0, 1.0);
                if (v <= 0.001 || v >= 0.999) return const SizedBox.shrink();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.14 * v),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// 全屏任意位置向右滑 + 左边缘高优热区返回手势检测器。
class _ParallaxBackGestureDetector<T> extends StatefulWidget {
  const _ParallaxBackGestureDetector({
    super.key,
    required this.edgeWidth,
    required this.enableFullScreenSwipe,
    required this.enabledCallback,
    required this.onStartPopGesture,
    required this.child,
  });

  final double edgeWidth;
  final bool enableFullScreenSwipe;
  final ValueGetter<bool> enabledCallback;
  final ValueGetter<_ParallaxBackGestureController<T>> onStartPopGesture;
  final Widget child;

  @override
  State<_ParallaxBackGestureDetector<T>> createState() =>
      _ParallaxBackGestureDetectorState<T>();
}

class _ParallaxBackGestureDetectorState<T>
    extends State<_ParallaxBackGestureDetector<T>> {
  _ParallaxBackGestureController<T>? _backGestureController;
  late HorizontalDragGestureRecognizer _edgeRecognizer;
  final Set<int> _excludedPointers = <int>{};

  @override
  void initState() {
    super.initState();
    _edgeRecognizer = HorizontalDragGestureRecognizer(debugOwner: this)
      ..onStart = _handleEdgeDragStart
      ..onUpdate = _handleEdgeDragUpdate
      ..onEnd = _handleEdgeDragEnd
      ..onCancel = _handleDragCancel;
  }

  @override
  void dispose() {
    _edgeRecognizer.dispose();
    _excludedPointers.clear();
    final _ParallaxBackGestureController<T>? pending = _backGestureController;
    _backGestureController = null;
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (pending.navigator.mounted) {
          pending.navigator.didStopUserGesture();
        }
      });
    }
    super.dispose();
  }

  void _markExcludedPointer(int pointer) {
    _excludedPointers.add(pointer);
  }

  bool _isPointerExcluded(int pointer) {
    return _excludedPointers.contains(pointer);
  }

  void _clearExcludedPointer(int pointer) {
    _excludedPointers.remove(pointer);
  }

  void _startGestureIfNeeded() {
    if (_backGestureController != null) return;
    _backGestureController = widget.onStartPopGesture();
  }

  void _updateGestureDelta(double primaryDelta) {
    final double width = context.size?.width ?? 1.0;
    if (width <= 0) return;
    _backGestureController?.dragUpdate(
      _convertToLogical(primaryDelta / width),
    );
  }

  void _endGestureWithVelocity(double pixelsPerSecondDx) {
    final double width = context.size?.width ?? 1.0;
    final double velocity =
        width > 0 ? _convertToLogical(pixelsPerSecondDx / width) : 0.0;
    _backGestureController?.dragEnd(velocity);
    _backGestureController = null;
  }

  void _handleEdgeDragStart(DragStartDetails details) {
    _startGestureIfNeeded();
  }

  void _handleEdgeDragUpdate(DragUpdateDetails details) {
    _updateGestureDelta(details.primaryDelta ?? 0.0);
  }

  void _handleEdgeDragEnd(DragEndDetails details) {
    _endGestureWithVelocity(details.velocity.pixelsPerSecond.dx);
  }

  void _handleDragCancel() {
    _backGestureController?.dragEnd(0.0);
    _backGestureController = null;
  }

  void _handleEdgePointerDown(PointerDownEvent event) {
    if (widget.enabledCallback()) {
      _edgeRecognizer.addPointer(event);
    }
  }

  double _convertToLogical(double value) {
    return switch (Directionality.of(context)) {
      TextDirection.rtl => -value,
      TextDirection.ltr => value,
    };
  }

  @override
  Widget build(BuildContext context) {
    final TextDirection textDirection = Directionality.of(context);
    final double dragAreaWidth = math.max(
      textDirection == TextDirection.ltr
          ? MediaQuery.paddingOf(context).left
          : MediaQuery.paddingOf(context).right,
      widget.edgeWidth,
    );

    Widget content = _FullScreenBackExclusionScope(
      markExcludedPointer: _markExcludedPointer,
      child: widget.child,
    );

    if (widget.enableFullScreenSwipe) {
      content = RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          _FullScreenRightSwipeRecognizer:
              GestureRecognizerFactoryWithHandlers<
                  _FullScreenRightSwipeRecognizer>(
            () => _FullScreenRightSwipeRecognizer(debugOwner: this),
            (_FullScreenRightSwipeRecognizer instance) {
              instance
                ..isRtl = textDirection == TextDirection.rtl
                ..edgeExclusionWidth = dragAreaWidth
                ..canStart =
                    (() => widget.enabledCallback() && _backGestureController == null)
                ..isPointerExcluded = _isPointerExcluded
                ..onPointerFinished = _clearExcludedPointer
                ..onStart = _startGestureIfNeeded
                ..onUpdate = _updateGestureDelta
                ..onEnd = _endGestureWithVelocity
                ..onCancel = _handleDragCancel;
            },
          ),
        },
        child: content,
      );
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        content,
        PositionedDirectional(
          start: 0.0,
          width: dragAreaWidth,
          top: 0.0,
          bottom: 0.0,
          child: Listener(
            onPointerDown: _handleEdgePointerDown,
            behavior: HitTestBehavior.translucent,
          ),
        ),
      ],
    );
  }
}

/// 全屏「仅向右滑」手势识别器（Telegram / 微信 / 小红书风）。
///
/// - 仅响应向返回方向（LTR 为向右）的水平滑动；
/// - 竖滑（`|dy| > kTouchSlop`）、左滑或斜滑超过阈值立即主动退出竞技场，零干扰列表滚动与左滑操作；
/// - 落在 `AppFullScreenBackExclusion` 标记区域（如校园地图）时直接跳过；
/// - 内置 `VelocityTracker`，松手时输出真实像素速度驱动 `SpringSimulation`。
class _FullScreenRightSwipeRecognizer extends OneSequenceGestureRecognizer {
  _FullScreenRightSwipeRecognizer({super.debugOwner});

  bool isRtl = false;
  double edgeExclusionWidth = 28.0;
  ValueGetter<bool>? canStart;
  bool Function(int pointer)? isPointerExcluded;
  ValueChanged<int>? onPointerFinished;
  VoidCallback? onStart;
  ValueChanged<double>? onUpdate;
  ValueChanged<double>? onEnd;
  VoidCallback? onCancel;

  int? _activePointer;
  Offset _startPosition = Offset.zero;
  Offset _lastPosition = Offset.zero;
  bool _accepted = false;
  VelocityTracker? _velocityTracker;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    if (!(canStart?.call() ?? false)) return;
    // 左边缘区域已由高优 `_edgeRecognizer` 专属接管，避免两个识别器在左缘重复竞争竞技场。
    if (!isRtl && event.position.dx <= edgeExclusionWidth) {
      onPointerFinished?.call(event.pointer);
      return;
    }
    if (isPointerExcluded?.call(event.pointer) ?? false) {
      onPointerFinished?.call(event.pointer);
      return;
    }

    _activePointer = event.pointer;
    _startPosition = event.position;
    _lastPosition = event.position;
    _accepted = false;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;

    if (event is PointerMoveEvent) {
      _velocityTracker?.addPosition(event.timeStamp, event.position);

      if (!_accepted) {
        final double rawDx = event.position.dx - _startPosition.dx;
        final double forwardDx = isRtl ? -rawDx : rawDx;
        final double absDy = (event.position.dy - _startPosition.dy).abs();

        // 竖滑或反向左滑：毫秒级退出竞技场，绝不阻塞页面滚动与左滑删除。
        if (absDy > kTouchSlop || forwardDx < -kTouchSlop * 0.5) {
          resolve(GestureDisposition.rejected);
          _resetTracking();
          return;
        }

        // 明确水平向返回方向滑动（方向角 < 38°）：赢得竞技场并立即开始跟手。
        if (forwardDx > kTouchSlop && forwardDx > absDy * 1.25) {
          _accepted = true;
          resolve(GestureDisposition.accepted);
          onStart?.call();
          onUpdate?.call(rawDx);
        }
      } else {
        final double deltaDx = event.position.dx - _lastPosition.dx;
        onUpdate?.call(deltaDx);
      }
      _lastPosition = event.position;
    } else if (event is PointerUpEvent) {
      if (_accepted) {
        final double vx =
            _velocityTracker?.getVelocity().pixelsPerSecond.dx ?? 0.0;
        onEnd?.call(vx);
      } else {
        resolve(GestureDisposition.rejected);
      }
      _resetTracking();
    } else if (event is PointerCancelEvent) {
      if (_accepted) {
        onCancel?.call();
      } else {
        resolve(GestureDisposition.rejected);
      }
      _resetTracking();
    }
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _activePointer) return;
    if (!_accepted) {
      _accepted = true;
      onStart?.call();
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer != _activePointer) return;
    if (_accepted) {
      onCancel?.call();
    }
    _resetTracking();
  }

  void _resetTracking() {
    final int? pointer = _activePointer;
    _activePointer = null;
    _accepted = false;
    _velocityTracker = null;
    if (pointer != null) {
      stopTrackingPointer(pointer);
      onPointerFinished?.call(pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'fullScreenRightSwipe';
}

/// 驱动路由 `AnimationController` 的弹簧物理手势返回控制器。
class _ParallaxBackGestureController<T> {
  _ParallaxBackGestureController({
    required this.navigator,
    required this.controller,
    required this.getIsActive,
    required this.getIsCurrent,
  }) {
    navigator.didStartUserGesture();
  }

  final AnimationController controller;
  final NavigatorState navigator;
  final ValueGetter<bool> getIsActive;
  final ValueGetter<bool> getIsCurrent;

  /// 触发惯性返回的最小水平甩动速度（屏幕宽/秒）。
  static const double _kMinFlingVelocity = 0.85;

  /// 位移超过 42%（即 controller.value < 0.58）即触发返回。
  static const double _kDismissThreshold = 0.58;

  void dragUpdate(double delta) {
    controller.value = (controller.value - delta).clamp(0.0, 1.0);
  }

  void dragEnd(double velocity) {
    final bool isCurrent = getIsCurrent();
    final bool animateForward;

    if (!isCurrent) {
      animateForward = getIsActive();
    } else if (velocity.abs() >= _kMinFlingVelocity) {
      // 向右快速轻扫（velocity > 0）→ 返回（animateForward = false）
      animateForward = velocity <= 0;
    } else {
      animateForward = controller.value > _kDismissThreshold;
    }

    // `velocity` 正方向为屏幕向右，而 `controller.value` 向右返回时递减（1 -> 0），故取反。
    final double controllerVelocity = -velocity;

    if (animateForward) {
      controller.animateWith(
        SpringSimulation(
          AppParallaxPageTransitionsBuilder.kReleaseSpring,
          controller.value,
          1.0,
          controllerVelocity.clamp(0.0, 12.0),
        ),
      );
    } else {
      if (isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        controller.animateBackWith(
          SpringSimulation(
            AppParallaxPageTransitionsBuilder.kReleaseSpring,
            controller.value,
            0.0,
            controllerVelocity.clamp(-12.0, 0.0),
          ),
        );
      }
    }

    if (controller.isAnimating) {
      late AnimationStatusListener statusCallback;
      statusCallback = (AnimationStatus status) {
        if (navigator.mounted) {
          navigator.didStopUserGesture();
        }
        controller.removeStatusListener(statusCallback);
      };
      controller.addStatusListener(statusCallback);
    } else if (navigator.mounted) {
      navigator.didStopUserGesture();
    }
  }
}
