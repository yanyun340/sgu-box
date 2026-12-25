import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../widgets/liquid_glass.dart';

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

/// 全局页面转场与全屏/预测性返回动效配置（Telegram Liquid Glass 风格）。
///
/// 交互表现：
/// - **进入二级页**：180ms 轻盈原地淡入 + 微缩放（`0.96 → 1.0`），曲线 `Cubic(0.23, 1, 0.32, 1)`，零等待感；
/// - **Android 14+ 预测性返回**：边缘拖住时前景页实时缩放到 `90%` 并呈现 `28dp` 圆角悬浮卡片，
///   背景页静止稳住只叠加柔和暗化遮罩（`0.14 → 0`），松手由临界阻尼弹簧果断向右滑出；
/// - **全屏任意位置右滑返回**：保留 Telegram 风全屏右滑（自动避让竖滑与 `AppFullScreenBackExclusion` 地图区），
///   拖动期间前景页 1:1 跟手右移并带圆角层次，松手继承手指初速度；
/// - 开启系统「减弱动态效果」时自动退化为轻柔淡入淡出。
class AppParallaxPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppParallaxPageTransitionsBuilder({
    this.backgroundOffset = 0.0,
    this.edgeGestureWidth = 28.0,
    this.maxBackdropScrimOpacity = 0.14,
    this.enableFullScreenSwipe = true,
  });

  /// 背景页横向视差偏移比例（默认 `0.0`，保持背景静态稳住仅做压暗过渡，对齐 Telegram 新版）。
  final double backgroundOffset;

  /// 左边缘强制右滑返回手势触发热区宽度（逻辑像素）。
  final double edgeGestureWidth;

  /// 背景页最大暗化遮罩透明度。
  final double maxBackdropScrimOpacity;

  /// 是否启用全屏任意位置右滑返回（Telegram / 微信风）。
  final bool enableFullScreenSwipe;

  /// 强 ease-out 曲线（Emil Kowalski 标准 UI 曲线：起手迅猛、收尾干脆）。
  static const Curve kIosCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  /// 临界阻尼弹簧参数（松手滑出约 170ms，无多余回弹晃动）。
  static final SpringDescription kReleaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 420.0,
    ratio: 1.0,
  );

  /// 标准页面进入/退出时长（180ms 轻盈响应）。
  static const Duration kTransitionDuration = Duration(milliseconds: 180);

  @override
  Duration get transitionDuration => kTransitionDuration;

  /// 全屏不透明地图/相机路由豁免全局活态 GLSL 背板与 120Hz 指针监听，确保 120fps 零额外开销。
  static const Set<String> _ambientBackdropExcludedRoutes = <String>{
    '/campus-map',
    '/shuttle',
    '/quzhi-scan',
  };

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final String? routeName = route.settings.name;
    final bool skipAmbientBackdrop = route.isFirst ||
        (routeName != null &&
            _ambientBackdropExcludedRoutes.contains(routeName));
    final Widget themedChild = skipAmbientBackdrop
        ? child
        : LiquidGlassAmbientBackdrop(forcePaint: true, child: child);

    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      return FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeOut,
        ),
        child: themedChild,
      );
    }

    final bool linearTransition = route.popGestureInProgress;

    if (route.fullscreenDialog) {
      final Animation<Offset> modalOffset = CurvedAnimation(
        parent: animation,
        curve: linearTransition ? Curves.linear : kIosCurve,
        reverseCurve: linearTransition ? Curves.linear : kIosCurve.flipped,
      ).drive(
        Tween<Offset>(begin: const Offset(0.0, 1.0), end: Offset.zero),
      );
      return SlideTransition(position: modalOffset, child: themedChild);
    }

    return _TelegramRouteMotionHost<T>(
      route: route,
      primaryRouteAnimation: animation,
      secondaryRouteAnimation: secondaryAnimation,
      edgeGestureWidth: edgeGestureWidth,
      enableFullScreenSwipe: enableFullScreenSwipe,
      backgroundOffset: backgroundOffset,
      maxBackdropScrimOpacity: maxBackdropScrimOpacity,
      child: themedChild,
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
    PageRoute<T> route, {
    required ValueNotifier<_BackMotionMode> modeNotifier,
  }) {
    return _ParallaxBackGestureController<T>(
      navigator: route.navigator!,
      getIsCurrent: () => route.isCurrent,
      getIsActive: () => route.isActive,
      controller: route.controller!,
      modeNotifier: modeNotifier,
    );
  }

  static AnimationController? controllerOf<T>(PageRoute<T> route) =>
      route.controller;
}

/// 路由级动效宿主：统一协调「未松手圆角卡片预览态」、「松手滑出提交态」与「180ms 轻盈淡入态」。
enum _BackMotionMode {
  none,
  cardPreview,
  cardCommitted,
}

class _TelegramRouteMotionHost<T> extends StatefulWidget {
  const _TelegramRouteMotionHost({
    required this.route,
    required this.primaryRouteAnimation,
    required this.secondaryRouteAnimation,
    required this.edgeGestureWidth,
    required this.enableFullScreenSwipe,
    required this.backgroundOffset,
    required this.maxBackdropScrimOpacity,
    required this.child,
  });

  final PageRoute<T> route;
  final Animation<double> primaryRouteAnimation;
  final Animation<double> secondaryRouteAnimation;
  final double edgeGestureWidth;
  final bool enableFullScreenSwipe;
  final double backgroundOffset;
  final double maxBackdropScrimOpacity;
  final Widget child;

  @override
  State<_TelegramRouteMotionHost<T>> createState() =>
      _TelegramRouteMotionHostState<T>();
}

class _TelegramRouteMotionHostState<T>
    extends State<_TelegramRouteMotionHost<T>> {
  final ValueNotifier<_BackMotionMode> _mode =
      ValueNotifier<_BackMotionMode>(_BackMotionMode.none);

  @override
  void initState() {
    super.initState();
    widget.primaryRouteAnimation.addStatusListener(_handleStatusChanged);
  }

  @override
  void didUpdateWidget(covariant _TelegramRouteMotionHost<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryRouteAnimation != widget.primaryRouteAnimation) {
      oldWidget.primaryRouteAnimation
          .removeStatusListener(_handleStatusChanged);
      widget.primaryRouteAnimation.addStatusListener(_handleStatusChanged);
    }
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (_mode.value != _BackMotionMode.none) {
        _mode.value = _BackMotionMode.none;
      }
    }
  }

  @override
  void dispose() {
    widget.primaryRouteAnimation.removeStatusListener(_handleStatusChanged);
    _mode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget pageWithGesture = _PredictiveBackScope<T>(
      route: widget.route,
      modeNotifier: _mode,
      enabledCallback: () =>
          AppParallaxPageTransitionsBuilder._isPopGestureEnabled(widget.route),
      child: _ParallaxBackGestureDetector<T>(
        edgeWidth: widget.edgeGestureWidth,
        enableFullScreenSwipe: widget.enableFullScreenSwipe,
        enabledCallback: () =>
            AppParallaxPageTransitionsBuilder._isPopGestureEnabled(
          widget.route,
        ),
        onStartPopGesture: () {
          _mode.value = _BackMotionMode.cardPreview;
          return _ParallaxRouteBridge.startPopGesture<T>(
            widget.route,
            modeNotifier: _mode,
          );
        },
        child: widget.child,
      ),
    );

    return _ParallaxPageTransition(
      primaryRouteAnimation: widget.primaryRouteAnimation,
      secondaryRouteAnimation: widget.secondaryRouteAnimation,
      linearTransition: widget.route.popGestureInProgress,
      modeListenable: _mode,
      backgroundOffset: widget.backgroundOffset,
      maxBackdropScrimOpacity: widget.maxBackdropScrimOpacity,
      child: pageWithGesture,
    );
  }
}

/// 对接 Android 14+ 系统级左右边缘预测性返回手势（`PredictiveBackEvent`）。
///
/// 拖动预览阶段将前景页实时缩放到 `90%` 并呈现 `28dp` 圆角悬浮卡片；
/// 松手提交时由临界阻尼弹簧果断向右滑出屏幕，取消时弹簧顺势复原全屏。
class _PredictiveBackScope<T> extends StatefulWidget {
  const _PredictiveBackScope({
    required this.route,
    required this.modeNotifier,
    required this.enabledCallback,
    required this.child,
  });

  final PageRoute<T> route;
  final ValueNotifier<_BackMotionMode> modeNotifier;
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
      widget.modeNotifier.value = _BackMotionMode.none;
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
    widget.modeNotifier.value = _BackMotionMode.cardPreview;
    navigator.didStartUserGesture();
    // 未松手期间严禁触达 0.0（防止触发 dismissed 提前消失）
    controller.value = (1.0 - backEvent.progress).clamp(0.05, 1.0);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_predictiveBackActive) return;
    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    if (controller == null) return;
    controller.value = (1.0 - backEvent.progress).clamp(0.05, 1.0);
  }

  @override
  void handleCommitBackGesture() {
    if (!_predictiveBackActive) return;
    _predictiveBackActive = false;
    widget.modeNotifier.value = _BackMotionMode.cardCommitted;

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
          -2.4,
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

/// 过渡渲染组件：仅驱动 GPU 合成属性（`Transform`、`Opacity` 与按需 `ClipRRect`），不重建 child。
class _ParallaxPageTransition extends StatefulWidget {
  const _ParallaxPageTransition({
    required this.primaryRouteAnimation,
    required this.secondaryRouteAnimation,
    required this.linearTransition,
    required this.modeListenable,
    required this.backgroundOffset,
    required this.maxBackdropScrimOpacity,
    required this.child,
  });

  final Animation<double> primaryRouteAnimation;
  final Animation<double> secondaryRouteAnimation;
  final bool linearTransition;
  final ValueNotifier<_BackMotionMode> modeListenable;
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

    final Widget foreground = AnimatedBuilder(
      animation: Listenable.merge([primary, widget.modeListenable]),
      child: widget.child,
      builder: (BuildContext context, Widget? child) {
        final double raw = primary.value.clamp(0.0, 1.0);
        final _BackMotionMode mode = widget.modeListenable.value;
        final double progress = 1.0 - raw; // 0 = 完全打开，1 = 完全关闭
        final double width = MediaQuery.sizeOf(context).width;
        final double dirSign = textDirection == TextDirection.rtl ? -1.0 : 1.0;

        double dx = 0.0;
        double scale = 1.0;
        double opacity = 1.0;
        double radius = 0.0;

        if (mode == _BackMotionMode.cardPreview) {
          // 统一未松手预览态（无论边缘预测返回还是全屏右滑）：
          // 整页平滑缩放到最小 90% 圆角悬浮卡片并微偏，画面始终留在屏幕内绝不消失
          final double visualP = math.min(1.0, progress / 0.95);
          scale = 1.0 - 0.10 * visualP;
          radius = 28.0 * math.min(1.0, visualP * 1.6);
          dx = width * 0.08 * visualP * dirSign;
        } else if (mode == _BackMotionMode.cardCommitted) {
          // 松手确认返回后：保持 90% 圆角悬浮卡片形态，果断向右滑出消失
          scale = 0.90;
          radius = 28.0;
          dx = width * progress * dirSign;
        } else if (raw < 0.999) {
          // 默认点击进入/点击返回：Telegram 风 180ms 原地轻盈淡入 + 微缩放（0.96 → 1.0）
          scale = 0.96 + 0.04 * raw;
          opacity = raw;
        }

        // 保持固定 Widget 树拓扑不变，避免手势切换时子树 unmount 导致拖拽中断
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(dx, 0.0),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: radius > 0.5 ? Clip.antiAlias : Clip.none,
                child: child,
              ),
            ),
          ),
        );
      },
    );

    Widget content = Stack(
      fit: StackFit.passthrough,
      children: [
        foreground,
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
    );

    if (widget.backgroundOffset != 0.0) {
      final Animation<Offset> secondaryPosition = secondary.drive(
        Tween<Offset>(
          begin: Offset.zero,
          end: Offset(widget.backgroundOffset, 0.0),
        ),
      );
      content = SlideTransition(
        position: secondaryPosition,
        textDirection: textDirection,
        transformHitTests: false,
        child: content,
      );
    }

    return content;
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
    // 系统或竞争手势取消时一律回弹恢复全屏，绝不在未松手时误退出
    _backGestureController?.dragCancel();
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
    required this.modeNotifier,
  }) {
    navigator.didStartUserGesture();
  }

  final AnimationController controller;
  final NavigatorState navigator;
  final ValueGetter<bool> getIsActive;
  final ValueGetter<bool> getIsCurrent;
  final ValueNotifier<_BackMotionMode> modeNotifier;

  /// 触发惯性返回的最小水平甩动速度（屏幕宽/秒）。
  static const double _kMinFlingVelocity = 0.85;

  /// 未松手期间允许触及的最小进度值（严禁触达 0.0，确保不松手画面绝不消失）。
  static const double _kMinHoldingValue = 0.05;

  /// 松手时位移超过 28%（即 controller.value <= 0.72）即触发返回。
  static const double _kDismissThreshold = 0.72;

  void dragUpdate(double delta) {
    controller.value =
        (controller.value - delta).clamp(_kMinHoldingValue, 1.0);
  }

  void dragCancel() {
    controller.animateWith(
      SpringSimulation(
        AppParallaxPageTransitionsBuilder.kReleaseSpring,
        controller.value,
        1.0,
        0.0,
      ),
    );
    _stopUserGestureOnFinish();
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
      modeNotifier.value = _BackMotionMode.cardCommitted;
      if (isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        controller.animateBackWith(
          SpringSimulation(
            AppParallaxPageTransitionsBuilder.kReleaseSpring,
            controller.value,
            0.0,
            math.min(-2.4, controllerVelocity.clamp(-12.0, 0.0)),
          ),
        );
      }
    }

    _stopUserGestureOnFinish();
  }

  void _stopUserGestureOnFinish() {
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
