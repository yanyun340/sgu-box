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

/// 全局页面转场与全屏/预测性返回动效配置。
///
/// 交互表现：
/// - **进入二级页**：保留轻盈原地淡入 + 微缩放（`0.96 → 1.0`），曲线 `Cubic(0.23, 1, 0.32, 1)`，零等待感；
/// - **点击返回 / 系统返回**：纯 GPU 不透明水平右滑退出（`220ms`，iOS 页面曲线 `Cubic(0.32, 0.72, 0, 1)`），
///   页面套独立 `RepaintBoundary`，无整页 `Opacity` `saveLayer` 与动态全屏 `ClipRRect`，120Hz 零掉帧；
/// - **全屏右滑 & Android 14+ 预测性返回**：前景页 1:1 实时跟手水平右移（不松手绝不消失），
///   松手后继承当前精确位移与手指初速度由临界阻尼弹簧无缝滑出或回弹，零跳变断层；
/// - 返回期间自动暂停全局指针追光广播，避免前后双页玻璃边框并发重绘；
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

  /// 强 ease-out 曲线（Emil Kowalski 标准 UI 曲线：进入页起手迅猛、收尾干脆）。
  static const Curve kIosCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  /// iOS 页面/抽屉滑出曲线（退场纯水平平移更顺滑跟眼，避免 400dp 大位移起手闪现）。
  static const Curve kSlideOutCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  /// 临界阻尼弹簧参数（松手滑出约 190ms，无多余回弹晃动）。
  static final SpringDescription kReleaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 420.0,
    ratio: 1.0,
  );

  /// 标准页面进入时长（保持原 180ms 轻盈入场）。
  static const Duration kTransitionDuration = Duration(milliseconds: 180);

  /// 标准页面返回滑出时长（220ms 整屏纯 GPU 平移，起落更跟眼且严格 < 300ms）。
  static const Duration kReverseTransitionDuration = Duration(milliseconds: 220);

  @override
  Duration get transitionDuration => kTransitionDuration;

  @override
  Duration get reverseTransitionDuration => kReverseTransitionDuration;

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
    required VoidCallback onGestureSettled,
  }) {
    return _ParallaxBackGestureController<T>(
      navigator: route.navigator!,
      getIsCurrent: () => route.isCurrent,
      getIsActive: () => route.isActive,
      controller: route.controller!,
      onGestureSettled: onGestureSettled,
    );
  }

  static AnimationController? controllerOf<T>(PageRoute<T> route) =>
      route.controller;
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
  /// 一旦页面完成首次进入（或发起返回手势），后续所有退场及手势取消回弹统一走纯 GPU 水平侧滑，
  /// 保证入场保留轻盈淡入微缩、退场与取消回弹全程零跳变。
  late final ValueNotifier<bool> _useSlideBack;
  late Animation<double> _statusSource;
  bool _gestureInFlight = false;
  bool _pointerFieldSuspended = false;

  Animation<double> _resolveStatusSource() =>
      _ParallaxRouteBridge.controllerOf(widget.route) ??
      widget.primaryRouteAnimation;

  @override
  void initState() {
    super.initState();
    // 必须监听路由真实 controller 而非 widget.route.animation（ModalRoute 在首帧离屏预构建期间
    // 会临时把 _animationProxy 指向 kAlwaysCompleteAnimation，监听它会导致新页入场被误判为已完成）。
    _statusSource = _resolveStatusSource();
    _useSlideBack = ValueNotifier<bool>(
      _statusSource.status == AnimationStatus.completed ||
          _statusSource.status == AnimationStatus.reverse,
    );
    _statusSource.addStatusListener(_handleStatusChanged);
    _syncPointerFieldSuspension();
  }

  @override
  void didUpdateWidget(covariant _TelegramRouteMotionHost<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final Animation<double> nextSource = _resolveStatusSource();
    if (_statusSource != nextSource) {
      _statusSource.removeStatusListener(_handleStatusChanged);
      _statusSource = nextSource;
      _statusSource.addStatusListener(_handleStatusChanged);
      if (_statusSource.status == AnimationStatus.completed ||
          _statusSource.status == AnimationStatus.reverse) {
        _useSlideBack.value = true;
      }
      _syncPointerFieldSuspension();
    }
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      if (!_useSlideBack.value) {
        _useSlideBack.value = true;
      }
      _gestureInFlight = false;
    } else if (status == AnimationStatus.dismissed) {
      _gestureInFlight = false;
    }
    _syncPointerFieldSuspension();
  }

  void _markGestureStarted() {
    if (!mounted) return;
    if (!_useSlideBack.value) {
      _useSlideBack.value = true;
    }
    _gestureInFlight = true;
    _syncPointerFieldSuspension();
  }

  void _markGestureSettled() {
    if (!mounted) return;
    _gestureInFlight = false;
    _syncPointerFieldSuspension();
  }

  void _syncPointerFieldSuspension() {
    final bool shouldSuspend =
        _gestureInFlight || _statusSource.status == AnimationStatus.reverse;
    if (shouldSuspend == _pointerFieldSuspended) return;
    _pointerFieldSuspended = shouldSuspend;
    if (shouldSuspend) {
      PrismPointerField.instance.beginRouteTransition();
    } else {
      PrismPointerField.instance.endRouteTransition();
    }
  }

  @override
  void dispose() {
    _statusSource.removeStatusListener(_handleStatusChanged);
    if (_pointerFieldSuspended) {
      _pointerFieldSuspended = false;
      PrismPointerField.instance.endRouteTransition();
    }
    _useSlideBack.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget pageWithGesture = _PredictiveBackScope<T>(
      route: widget.route,
      onGestureStarted: _markGestureStarted,
      onGestureSettled: _markGestureSettled,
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
          _markGestureStarted();
          return _ParallaxRouteBridge.startPopGesture<T>(
            widget.route,
            onGestureSettled: _markGestureSettled,
          );
        },
        child: widget.child,
      ),
    );

    return _ParallaxPageTransition(
      primaryRouteAnimation: widget.primaryRouteAnimation,
      secondaryRouteAnimation: widget.secondaryRouteAnimation,
      linearTransition: widget.route.popGestureInProgress,
      useSlideBackListenable: _useSlideBack,
      backgroundOffset: widget.backgroundOffset,
      maxBackdropScrimOpacity: widget.maxBackdropScrimOpacity,
      child: pageWithGesture,
    );
  }
}

/// 对接 Android 14+ 系统级左右边缘预测性返回手势（`PredictiveBackEvent`）。
///
/// 拖动预览阶段前景页 1:1 实时跟手水平右移（不松手绝不消失）；
/// 松手提交时继承当前精确位移由临界阻尼弹簧无缝滑出，取消时弹簧顺势复原全屏。
class _PredictiveBackScope<T> extends StatefulWidget {
  const _PredictiveBackScope({
    required this.route,
    required this.onGestureStarted,
    required this.onGestureSettled,
    required this.enabledCallback,
    required this.child,
  });

  final PageRoute<T> route;
  final VoidCallback onGestureStarted;
  final VoidCallback onGestureSettled;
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
      widget.onGestureSettled();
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
    widget.onGestureStarted();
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

    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;
    if (controller == null || navigator == null) {
      widget.onGestureSettled();
      return;
    }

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
    } else {
      widget.onGestureSettled();
      if (navigator.mounted) {
        navigator.didStopUserGesture();
      }
    }
  }

  @override
  void handleCancelBackGesture() {
    if (!_predictiveBackActive) return;
    _predictiveBackActive = false;

    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;
    if (controller == null || navigator == null) {
      widget.onGestureSettled();
      return;
    }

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
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        if (navigator.mounted) {
          navigator.didStopUserGesture();
        }
        widget.onGestureSettled();
        controller.removeStatusListener(statusCallback);
      }
    };
    controller.addStatusListener(statusCallback);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 过渡渲染组件：
/// - 退场与手势返回全程仅驱动纯 GPU `Transform.translate` + `RepaintBoundary` 缓存纹理，
///   无整页 `Opacity` `saveLayer` 与动态全屏 `ClipRRect`，120Hz 零掉帧；
/// - 入场保留轻盈原地淡入 + 微缩放（`0.96 → 1.0`）；
/// - 保持固定 Widget 树拓扑不变，避免状态切换时子树 unmount 导致手势或页面状态丢失。
class _ParallaxPageTransition extends StatefulWidget {
  const _ParallaxPageTransition({
    required this.primaryRouteAnimation,
    required this.secondaryRouteAnimation,
    required this.linearTransition,
    required this.useSlideBackListenable,
    required this.backgroundOffset,
    required this.maxBackdropScrimOpacity,
    required this.child,
  });

  final Animation<double> primaryRouteAnimation;
  final Animation<double> secondaryRouteAnimation;
  final bool linearTransition;
  final ValueNotifier<bool> useSlideBackListenable;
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
        reverseCurve: AppParallaxPageTransitionsBuilder.kSlideOutCurve.flipped,
      );
      _secondaryCurved = CurvedAnimation(
        parent: widget.secondaryRouteAnimation,
        curve: AppParallaxPageTransitionsBuilder.kIosCurve,
        reverseCurve: AppParallaxPageTransitionsBuilder.kSlideOutCurve.flipped,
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

    // 独立 RepaintBoundary 隔离整页纹理，退场平移期间零子组件重绘
    final Widget isolatedPage = RepaintBoundary(child: widget.child);

    final Widget foreground = AnimatedBuilder(
      animation: Listenable.merge([primary, widget.useSlideBackListenable]),
      child: isolatedPage,
      builder: (BuildContext context, Widget? child) {
        final double raw = primary.value.clamp(0.0, 1.0);
        final bool useSlideBack = widget.useSlideBackListenable.value;
        final double progress = 1.0 - raw; // 0 = 完全打开，1 = 完全关闭
        final double dirSign = textDirection == TextDirection.rtl ? -1.0 : 1.0;

        double slideFraction = 0.0;
        double scale = 1.0;
        double opacity = 1.0;

        if (useSlideBack) {
          // 方案 A：纯 GPU 不透明水平侧滑退出/回弹（按路由自身宽度比例平移，兼容分屏/嵌套路由，
          // 零 Opacity saveLayer、零全屏动态裁切、零松手跳变）
          if (progress > 0.0005) {
            slideFraction = progress * dirSign;
          }
        } else if (raw < 0.999) {
          // 保留进入二级页：轻盈原地淡入 + 微缩放（0.96 → 1.0）
          scale = 0.96 + 0.04 * raw;
          opacity = raw;
        }

        // 保持固定 Widget 树拓扑不变；退场时 opacity 恒为 1.0，RenderOpacity 直接透传零离屏开销
        return Opacity(
          opacity: opacity,
          child: FractionalTranslation(
            translation: Offset(slideFraction, 0.0),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: child,
            ),
          ),
        );
      },
    );

    Widget content = Stack(
      fit: StackFit.passthrough,
      children: [
        foreground,
        // 背景页被覆盖时的轻柔压暗遮罩（FadeTransition 直接驱动 OpacityLayer，零逐帧 Widget 重建）
        if (widget.maxBackdropScrimOpacity > 0.0)
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: secondary,
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: widget.maxBackdropScrimOpacity,
                  ),
                ),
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
    required this.onGestureSettled,
  }) {
    navigator.didStartUserGesture();
  }

  final AnimationController controller;
  final NavigatorState navigator;
  final ValueGetter<bool> getIsActive;
  final ValueGetter<bool> getIsCurrent;
  final VoidCallback onGestureSettled;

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
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          if (navigator.mounted) {
            navigator.didStopUserGesture();
          }
          onGestureSettled();
          controller.removeStatusListener(statusCallback);
        }
      };
      controller.addStatusListener(statusCallback);
    } else {
      onGestureSettled();
      if (navigator.mounted) {
        navigator.didStopUserGesture();
      }
    }
  }
}
