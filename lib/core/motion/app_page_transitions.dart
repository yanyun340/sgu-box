import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../widgets/liquid_glass.dart';

/// 记录触发路由跳转的卡片在屏幕上的全局边界，供新页实现「原点弹性展开」。
///
/// 采用单次消费 + 350ms 自动过期策略，确保点击非跳转卡片或弹窗时不会污染下一次无关路由切换。
class AppRouteOriginRegistry {
  AppRouteOriginRegistry._();

  static const Duration _kMaxAge = Duration(milliseconds: 350);

  static Rect? _pendingRect;
  static DateTime? _recordedAt;

  /// 直接记录一个全局屏幕坐标系下的锚点矩形。
  static void recordRect(Rect rect) {
    if (rect.isEmpty ||
        !rect.left.isFinite ||
        !rect.top.isFinite ||
        !rect.width.isFinite ||
        !rect.height.isFinite) {
      return;
    }
    _pendingRect = rect;
    _recordedAt = DateTime.now();
  }

  /// 从触发点击的 [BuildContext] 自动采集组件在屏幕上的全局矩形。
  static void recordFromContext(BuildContext context) {
    final RenderObject? renderObject = context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.hasSize ||
        !renderObject.attached) {
      return;
    }
    final Offset topLeft = renderObject.localToGlobal(Offset.zero);
    recordRect(topLeft & renderObject.size);
  }

  /// 读取并单次消费最近记录的卡片锚点；超过有效期则返回 `null`（自动降级居中展开）。
  static Rect? takeRecent() {
    final Rect? rect = _pendingRect;
    final DateTime? recordedAt = _recordedAt;
    _pendingRect = null;
    _recordedAt = null;
    if (rect == null || recordedAt == null) return null;
    if (DateTime.now().difference(recordedAt) > _kMaxAge) return null;
    return rect;
  }

  /// 清空尚未消费的锚点（便于单元测试隔离状态）。
  static void clear() {
    _pendingRect = null;
    _recordedAt = null;
  }
}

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

/// 全局页面转场与悬浮卡片弹性返回动效配置（120Hz 纯 GPU 合成路径）。
///
/// 交互与性能架构：
/// - **进入二级页（原点弹性展开）**：读取被点击小卡片的屏幕坐标锚点，从卡片方向偏移以
///   `scale 0.86 → 1.0` 经欠阻尼弹簧（`stiffness: 440, ratio: 0.78`）轻弹铺满；
///   全程不透明零 `Opacity` `saveLayer`、无全屏动态 `ClipRRect`，彻底消除首帧离屏卡顿；
/// - **全屏右滑 / 左缘 / Android 14+ 预测性返回（B · 悬浮卡片回弹流）**：
///   前景页独立 `RepaintBoundary` 纹理经单矩阵 GPU `Transform` 微缩为悬浮卡片
///   （`1.0 → 0.88`），带前段橡皮筋张力、轻微 Y 轴跟手浮起（`±80dp × 0.22`）、左侧柔和投影
///   及跨过 `28%` 阈值的防抖轻触觉反馈；松手取消由独立无界欠阻尼弹簧（`stiffness: 440, ratio: 0.78`）
///   带极微过冲吸附回位，确认或快甩由临界阻尼继承初速度干脆滑出；
/// - **点击返回按钮（B · 微缩卡片滑出）**：`240ms` 内纯 GPU 微缩（`1.0 → 0.89`）同步右滑退场；
/// - **底层页面**：保持静态纹理零缩放零重绘（避免迫使底层液态玻璃导航栏与 GLSL 背板每帧重光栅化），
///   仅由独立 `FadeTransition` 叠加轻柔压暗遮罩；开启「减弱动态效果」自动退化为淡入淡出。
class AppParallaxPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppParallaxPageTransitionsBuilder({
    this.backgroundOffset = 0.0,
    this.edgeGestureWidth = 28.0,
    this.maxBackdropScrimOpacity = 0.16,
    this.enableFullScreenSwipe = true,
  });

  /// 背景页横向视差偏移比例（默认 `0.0`，采用原地压栈缩放 `1.0 → 0.94`，避免高信息密度页左右晃眼）。
  final double backgroundOffset;

  /// 左边缘强制右滑返回手势触发热区宽度（逻辑像素）。
  final double edgeGestureWidth;

  /// 背景页最大暗化遮罩透明度。
  final double maxBackdropScrimOpacity;

  /// 是否启用全屏任意位置右滑返回。
  final bool enableFullScreenSwipe;

  /// 强 ease-out 曲线（Emil Kowalski 标准 UI 曲线）。
  static const Curve kIosCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  /// iOS 页面/卡片退场滑出曲线（250ms 起手迅猛、收尾顺滑）。
  static const Curve kSlideOutCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  /// 卡片入场欠阻尼弹簧（300 刚度让 120Hz 屏幕完整展现 ~270ms 舒展弹性过程，避免过硬闪现）。
  static final SpringDescription kEnterSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 300.0,
    ratio: 0.78,
  );

  /// 取消返回欠阻尼回弹弹簧（独立无界驱动，允许极轻微物理吸附过冲）。
  static final SpringDescription kCancelSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 440.0,
    ratio: 0.78,
  );

  /// Y 轴跟手浮起归位弹簧。
  static final SpringDescription kVerticalReturnSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 380.0,
    ratio: 0.76,
  );

  /// 确认返回临界阻尼弹簧（继承手指甩动初速度干脆滑出，零拖尾回弹）。
  static final SpringDescription kReleaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 420.0,
    ratio: 1.0,
  );

  /// 标准页面进入路由时长（与 300 刚度欠阻尼弹簧自然收敛对齐）。
  static const Duration kTransitionDuration = Duration(milliseconds: 280);

  /// 标准点击返回退场时长（240ms 微缩卡片纯 GPU 滑出，严格 < 300ms）。
  static const Duration kReverseTransitionDuration =
      Duration(milliseconds: 240);

  /// 悬浮卡片手势拖动时的最小缩放比例。
  static const double kGestureCardMinScale = 0.88;

  /// 点击返回按钮微缩卡片的最小缩放比例。
  static const double kButtonPopCardMinScale = 0.89;

  /// Y 轴浮起跟手最大原始偏移限幅（逻辑像素）与阻尼系数。
  static const double kMaxDragY = 80.0;
  static const double kDragYDamping = 0.22;

  /// 返回提交阈值（拖动超过 28% 即触发返回）与触觉迟滞回退阈值（24% 防抖）。
  static const double kDismissProgressThreshold = 0.28;
  static const double kHapticResetThreshold = 0.24;

  /// 手势拖动中的前景水平视觉映射（前段略带橡皮筋拉扯张力，端点严格满足 f(0)=0、f(1)=1，松手零跳变）。
  static double rubberBandHorizontalFraction(double progress) {
    if (progress <= 0.0) return progress;
    if (progress >= 1.0) return progress;
    return progress * 0.72 + math.pow(progress, 1.35).toDouble() * 0.28;
  }

  @override
  Duration get transitionDuration => kTransitionDuration;

  @override
  Duration get reverseTransitionDuration => kReverseTransitionDuration;

  /// 全屏不透明地图/相机/WebView 路由豁免全局 GLSL 背板，消除首帧多余 FBM 着色器光栅化。
  static const Set<String> _ambientBackdropExcludedRoutes = <String>{
    '/campus-map',
    '/shuttle',
    '/quzhi-scan',
    '/chaoxing',
    '/jw-import',
    '/cainiao-code',
    '/pdd-code',
    '/pdd-login',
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
          reverseCurve: Curves.easeOut.flipped,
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
    final Animation<double> anim = route.animation!;
    final bool canInterruptEnter =
        anim.status == AnimationStatus.forward && anim.value > 0.35;
    if (anim.status != AnimationStatus.completed && !canInterruptEnter) {
      return false;
    }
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
    required ValueChanged<double> onVerticalDelta,
    required VoidCallback onVerticalReset,
    required void Function(double startProgress, double progressVelocity)
        onStartCancelRebound,
  }) {
    return _ParallaxBackGestureController<T>(
      navigator: route.navigator!,
      getIsCurrent: () => route.isCurrent,
      getIsActive: () => route.isActive,
      controller: route.controller!,
      onGestureSettled: onGestureSettled,
      onVerticalDelta: onVerticalDelta,
      onVerticalReset: onVerticalReset,
      onStartCancelRebound: onStartCancelRebound,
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
    extends State<_TelegramRouteMotionHost<T>> with TickerProviderStateMixin {
  /// 进入阶段完成后（或主动发起返回手势后）统一进入退场/手势通道，防止入场与退场态跳变。
  late final ValueNotifier<bool> _useSlideBack;

  /// 是否处于手势返回通道（包含拖动中、松手惯性滑出中与取消回弹中）。
  late final ValueNotifier<bool> _gestureMode;

  /// 独立无界入场欠阻尼弹簧（突破 PageRoute.controller [0, 1] 截断，实现真实卡片弹开微过冲）。
  late final AnimationController _enterSpringController;

  /// 独立无界取消回弹弹簧（取消返回时允许极微过冲吸附回位）。
  late final AnimationController _reboundProgressController;

  /// 悬浮卡片 Y 轴跟手浮起偏移控制器（逻辑像素，松手弹簧归零）。
  late final AnimationController _dragYController;

  late Animation<double> _statusSource;
  Rect? _enterOriginRect;
  bool _enterSpringActive = false;
  bool _reboundActive = false;
  bool _gestureInFlight = false;
  bool _pointerFieldSuspended = false;

  Animation<double> _resolveStatusSource() =>
      _ParallaxRouteBridge.controllerOf(widget.route) ??
      widget.primaryRouteAnimation;

  @override
  void initState() {
    super.initState();
    _statusSource = _resolveStatusSource();
    final bool alreadySettled = widget.route.isFirst ||
        _statusSource.status == AnimationStatus.completed ||
        _statusSource.status == AnimationStatus.reverse;

    _useSlideBack = ValueNotifier<bool>(alreadySettled);
    _gestureMode = ValueNotifier<bool>(false);

    _enterSpringController = AnimationController.unbounded(
      vsync: this,
      value: alreadySettled ? 1.0 : 0.0,
    );
    _reboundProgressController = AnimationController.unbounded(
      vsync: this,
      value: 0.0,
    );
    _dragYController = AnimationController.unbounded(
      vsync: this,
      value: 0.0,
    );

    if (!alreadySettled) {
      _enterOriginRect = AppRouteOriginRegistry.takeRecent();
      _enterSpringActive = true;
      _enterSpringController
          .animateWith(
            SpringSimulation(
              AppParallaxPageTransitionsBuilder.kEnterSpring,
              0.0,
              1.0,
              0.0,
            ),
          )
          .whenCompleteOrCancel(_handleEnterSpringFinished);
    }

    _statusSource.addStatusListener(_handleStatusChanged);
    _syncPointerFieldSuspension();
  }

  void _handleEnterSpringFinished() {
    if (!mounted || !_enterSpringActive) return;
    _enterSpringActive = false;
    if (_statusSource.status == AnimationStatus.completed ||
        _statusSource.status == AnimationStatus.reverse) {
      if (!_useSlideBack.value) {
        _useSlideBack.value = true;
      }
    }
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
        _stopEnterSpring();
        _useSlideBack.value = true;
      }
      _syncPointerFieldSuspension();
    }
  }

  void _stopEnterSpring() {
    if (_enterSpringActive) {
      _enterSpringActive = false;
      _enterSpringController.stop();
      _enterSpringController.value = 1.0;
    }
  }

  VoidCallback? _activeReboundSyncListener;

  void _stopCancelRebound() {
    if (_activeReboundSyncListener != null) {
      _reboundProgressController.removeListener(_activeReboundSyncListener!);
      _activeReboundSyncListener = null;
    }
    if (_reboundActive) {
      _reboundActive = false;
      _reboundProgressController.stop();
      _reboundProgressController.value = 0.0;
    }
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      _stopEnterSpring();
      if (_reboundActive) {
        _stopCancelRebound();
        _gestureInFlight = false;
        _gestureMode.value = false;
        final NavigatorState? navigator = widget.route.navigator;
        if (navigator != null &&
            navigator.mounted &&
            navigator.userGestureInProgress) {
          navigator.didStopUserGesture();
        }
      }
      if (!_useSlideBack.value) {
        _useSlideBack.value = true;
      }
    } else if (status == AnimationStatus.completed) {
      if (!_enterSpringActive && !_useSlideBack.value) {
        _useSlideBack.value = true;
      }
      if (!_reboundActive) {
        _gestureInFlight = false;
        _gestureMode.value = false;
      }
    } else if (status == AnimationStatus.dismissed) {
      _stopEnterSpring();
      _stopCancelRebound();
      _gestureInFlight = false;
      _gestureMode.value = false;
    }
    _syncPointerFieldSuspension();
  }

  void _markGestureStarted() {
    if (!mounted) return;
    _stopEnterSpring();
    _stopCancelRebound();
    if (!_useSlideBack.value) {
      _useSlideBack.value = true;
    }
    _dragYController.stop();
    _gestureInFlight = true;
    _gestureMode.value = true;
    _syncPointerFieldSuspension();
  }

  void _markGestureSettled() {
    if (!mounted) return;
    _reboundActive = false;
    _gestureInFlight = false;
    _gestureMode.value = false;
    _syncPointerFieldSuspension();
  }

  void _handleVerticalDelta(double deltaY) {
    if (!mounted) return;
    _dragYController.value = (_dragYController.value + deltaY).clamp(
      -AppParallaxPageTransitionsBuilder.kMaxDragY,
      AppParallaxPageTransitionsBuilder.kMaxDragY,
    );
  }

  void _handleAbsoluteVerticalOffset(double offsetY) {
    if (!mounted) return;
    _dragYController.value = offsetY.clamp(
      -AppParallaxPageTransitionsBuilder.kMaxDragY,
      AppParallaxPageTransitionsBuilder.kMaxDragY,
    );
  }

  void _handleVerticalReset() {
    if (!mounted) return;
    if (_dragYController.value.abs() < 0.2) {
      _dragYController.value = 0.0;
      return;
    }
    _dragYController.animateWith(
      SpringSimulation(
        AppParallaxPageTransitionsBuilder.kVerticalReturnSpring,
        _dragYController.value,
        0.0,
        0.0,
      ),
    );
  }

  /// 取消返回时启动独立无界欠阻尼回弹，同时把进度同步回 `route.controller` 驱动底层压栈平滑复原。
  void _handleStartCancelRebound(
    double startProgress,
    double progressVelocity,
  ) {
    if (!mounted) return;
    final AnimationController? routeController =
        _ParallaxRouteBridge.controllerOf(widget.route);
    final NavigatorState? navigator = widget.route.navigator;

    if (_activeReboundSyncListener != null) {
      _reboundProgressController.removeListener(_activeReboundSyncListener!);
      _activeReboundSyncListener = null;
    }

    _reboundActive = true;
    _gestureInFlight = true;
    _gestureMode.value = true;
    _reboundProgressController.value = startProgress;

    void syncRouteController() {
      if (!mounted || !_reboundActive) return;
      if (routeController != null) {
        routeController.value =
            (1.0 - _reboundProgressController.value).clamp(0.0, 1.0);
      }
    }

    _activeReboundSyncListener = syncRouteController;
    _reboundProgressController.addListener(syncRouteController);
    _reboundProgressController
        .animateWith(
          SpringSimulation(
            AppParallaxPageTransitionsBuilder.kCancelSpring,
            startProgress,
            0.0,
            progressVelocity.clamp(-12.0, 2.5),
          ),
        )
        .whenCompleteOrCancel(() {
      _reboundProgressController.removeListener(syncRouteController);
      if (_activeReboundSyncListener == syncRouteController) {
        _activeReboundSyncListener = null;
      }
      if (!mounted) return;
      final bool wasActive = _reboundActive;
      _reboundActive = false;
      if (wasActive) {
        _reboundProgressController.value = 0.0;
        if (routeController != null && widget.route.isActive) {
          routeController.value = 1.0;
        }
        if (navigator != null &&
            navigator.mounted &&
            navigator.userGestureInProgress) {
          navigator.didStopUserGesture();
        }
        _markGestureSettled();
      }
    });
  }

  void _syncPointerFieldSuspension() {
    final bool shouldSuspend = _gestureInFlight ||
        _enterSpringActive ||
        _statusSource.status == AnimationStatus.forward ||
        _statusSource.status == AnimationStatus.reverse;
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
    if (_activeReboundSyncListener != null) {
      _reboundProgressController.removeListener(_activeReboundSyncListener!);
      _activeReboundSyncListener = null;
    }
    if (_reboundActive) {
      _reboundActive = false;
      final NavigatorState? navigator = widget.route.navigator;
      if (navigator != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted && navigator.userGestureInProgress) {
            navigator.didStopUserGesture();
          }
        });
      }
    }
    _enterSpringController.dispose();
    _reboundProgressController.dispose();
    _dragYController.dispose();
    if (_pointerFieldSuspended) {
      _pointerFieldSuspended = false;
      PrismPointerField.instance.endRouteTransition();
    }
    _useSlideBack.dispose();
    _gestureMode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget pageWithGesture = _PredictiveBackScope<T>(
      route: widget.route,
      onGestureStarted: _markGestureStarted,
      onGestureSettled: _markGestureSettled,
      onVerticalOffset: _handleAbsoluteVerticalOffset,
      onVerticalReset: _handleVerticalReset,
      onStartCancelRebound: _handleStartCancelRebound,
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
            onVerticalDelta: _handleVerticalDelta,
            onVerticalReset: _handleVerticalReset,
            onStartCancelRebound: _handleStartCancelRebound,
          );
        },
        child: widget.child,
      ),
    );

    return _ParallaxPageTransition(
      primaryRouteAnimation: widget.primaryRouteAnimation,
      secondaryRouteAnimation: widget.secondaryRouteAnimation,
      linearTransition: widget.route.popGestureInProgress || _reboundActive,
      useSlideBackListenable: _useSlideBack,
      gestureModeListenable: _gestureMode,
      enterSpringAnimation: _enterSpringController,
      enterOriginRect: _enterOriginRect,
      reboundProgressAnimation: _reboundProgressController,
      isReboundActive: () => _reboundActive,
      dragYAnimation: _dragYController,
      backgroundOffset: widget.backgroundOffset,
      maxBackdropScrimOpacity: widget.maxBackdropScrimOpacity,
      child: pageWithGesture,
    );
  }
}

/// 对接 Android 14+ 系统级左右边缘预测性返回手势（`PredictiveBackEvent`）。
///
/// 拖动预览阶段呈现悬浮圆角卡片微缩与轻 Y 轴浮起（不松手绝不消失）；
/// 取消时通过独立无界欠阻尼弹簧弹回铺满，提交时临界阻尼无缝滑出。
class _PredictiveBackScope<T> extends StatefulWidget {
  const _PredictiveBackScope({
    required this.route,
    required this.onGestureStarted,
    required this.onGestureSettled,
    required this.onVerticalOffset,
    required this.onVerticalReset,
    required this.onStartCancelRebound,
    required this.enabledCallback,
    required this.child,
  });

  final PageRoute<T> route;
  final VoidCallback onGestureStarted;
  final VoidCallback onGestureSettled;
  final ValueChanged<double> onVerticalOffset;
  final VoidCallback onVerticalReset;
  final void Function(double startProgress, double progressVelocity)
      onStartCancelRebound;
  final ValueGetter<bool> enabledCallback;
  final Widget child;

  @override
  State<_PredictiveBackScope<T>> createState() =>
      _PredictiveBackScopeState<T>();
}

class _PredictiveBackScopeState<T> extends State<_PredictiveBackScope<T>>
    with WidgetsBindingObserver {
  bool _predictiveBackActive = false;
  bool _passedThreshold = false;
  double? _startTouchY;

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

  void _checkThresholdHaptic(double progress) {
    if (!_passedThreshold &&
        progress >=
            AppParallaxPageTransitionsBuilder.kDismissProgressThreshold) {
      _passedThreshold = true;
      HapticFeedback.selectionClick();
    } else if (_passedThreshold &&
        progress < AppParallaxPageTransitionsBuilder.kHapticResetThreshold) {
      _passedThreshold = false;
      HapticFeedback.selectionClick();
    }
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
    _passedThreshold = false;
    _startTouchY = backEvent.touchOffset?.dy;
    widget.onGestureStarted();
    navigator.didStartUserGesture();
    // 未松手期间严禁触达 0.0（防止触发 dismissed 提前消失）
    controller.value = (1.0 - backEvent.progress).clamp(0.05, 1.0);
    _checkThresholdHaptic(backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_predictiveBackActive) return;
    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    if (controller == null) return;
    controller.value = (1.0 - backEvent.progress).clamp(0.05, 1.0);
    _checkThresholdHaptic(backEvent.progress);
    final double? touchY = backEvent.touchOffset?.dy;
    if (touchY != null) {
      _startTouchY ??= touchY;
      widget.onVerticalOffset(touchY - _startTouchY!);
    }
  }

  @override
  void handleCommitBackGesture() {
    if (!_predictiveBackActive) return;
    _predictiveBackActive = false;
    _passedThreshold = false;
    _startTouchY = null;
    widget.onVerticalReset();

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
          -2.6,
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
    _passedThreshold = false;
    _startTouchY = null;
    widget.onVerticalReset();

    final AnimationController? controller =
        _ParallaxRouteBridge.controllerOf(widget.route);
    if (controller == null) {
      widget.onGestureSettled();
      return;
    }

    final double startProgress = (1.0 - controller.value).clamp(0.0, 0.95);
    widget.onStartCancelRebound(startProgress, 0.0);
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
/// - 入场：原点欠阻尼弹性展开（`scale 0.78 → 1.0` + 圆角收敛，无锚点自动居中降级）；
/// - 手势返回：B 悬浮圆角卡片微缩（`1.0 → 0.88`）+ 橡皮筋张力 + Y 轴浮起 + 取消欠阻尼吸附回弹；
/// - 点击返回：B 微缩圆角卡片滑出（`1.0 → 0.89`，`250ms`），退场全程不透明零 `saveLayer`；
/// - 底层页：原地居中压栈缩放（`1.0 → 0.94`）+ 压暗遮罩；
/// - 保持固定 Widget 树拓扑不变，避免状态切换时子树 unmount 导致手势或页面状态丢失。
class _ParallaxPageTransition extends StatefulWidget {
  const _ParallaxPageTransition({
    required this.primaryRouteAnimation,
    required this.secondaryRouteAnimation,
    required this.linearTransition,
    required this.useSlideBackListenable,
    required this.gestureModeListenable,
    required this.enterSpringAnimation,
    required this.enterOriginRect,
    required this.reboundProgressAnimation,
    required this.isReboundActive,
    required this.dragYAnimation,
    required this.backgroundOffset,
    required this.maxBackdropScrimOpacity,
    required this.child,
  });

  final Animation<double> primaryRouteAnimation;
  final Animation<double> secondaryRouteAnimation;
  final bool linearTransition;
  final ValueNotifier<bool> useSlideBackListenable;
  final ValueNotifier<bool> gestureModeListenable;
  final Animation<double> enterSpringAnimation;
  final Rect? enterOriginRect;
  final Animation<double> reboundProgressAnimation;
  final ValueGetter<bool> isReboundActive;
  final Animation<double> dragYAnimation;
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
    final double dirSign = textDirection == TextDirection.rtl ? -1.0 : 1.0;

    // 独立 RepaintBoundary 隔离整页纹理，转场与拖动期间零子组件重绘
    final Widget isolatedPage = RepaintBoundary(child: widget.child);

    // 外层 LayoutBuilder 仅在路由尺寸变化时触发（零逐帧开销），精准获取路由自身宽高，
    // 兼容 Android 分屏、小窗、嵌套 Navigator 与测试环境。
    final Widget foreground = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size fallbackSize = MediaQuery.sizeOf(context);
        final double width =
            constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : (fallbackSize.width > 0 ? fallbackSize.width : 1.0);
        final double height =
            constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : (fallbackSize.height > 0 ? fallbackSize.height : 1.0);

        return AnimatedBuilder(
          animation: Listenable.merge([
            primary,
            widget.useSlideBackListenable,
            widget.gestureModeListenable,
            widget.enterSpringAnimation,
            widget.reboundProgressAnimation,
            widget.dragYAnimation,
          ]),
          child: isolatedPage,
          builder: (BuildContext context, Widget? child) {
            final bool useSlideBack = widget.useSlideBackListenable.value;
            final bool gestureMode = widget.gestureModeListenable.value;

            double tx = 0.0;
            double ty = 0.0;
            double scale = 1.0;
            bool showEdgeShadow = false;

            if (!useSlideBack) {
              // 1. 原点弹性展开入场（全程不透明纯 GPU Transform，零 Opacity saveLayer / 零全屏 ClipRRect）
              final double val =
                  widget.enterSpringAnimation.value.clamp(0.0, 1.08);
              final double rem = 1.0 - val;

              final Rect? origin = widget.enterOriginRect;
              if (origin != null) {
                final double originDx =
                    (origin.center.dx - width * 0.5).clamp(
                  -width * 0.5,
                  width * 0.5,
                );
                final double originDy =
                    (origin.center.dy - height * 0.5).clamp(
                  -height * 0.5,
                  height * 0.5,
                );
                tx = originDx * rem * 0.45;
                ty = originDy * rem * 0.45;
              } else {
                ty = 16.0 * rem;
              }

              scale = (0.84 + 0.16 * val).clamp(0.82, 1.018);
            } else if (gestureMode) {
              // 2. 手势返回（B · 悬浮卡片回弹流：橡皮筋张力 + 微缩 + Y 轴浮起 + 取消欠阻尼过冲回弹）
              final double p = widget.isReboundActive()
                  ? widget.reboundProgressAnimation.value
                  : (1.0 - primary.value.clamp(0.0, 1.0));
              final double clampedP = p.clamp(0.0, 1.0);

              if (p.abs() > 0.0005 || widget.dragYAnimation.value.abs() > 0.1) {
                final double visualXFrac = p >= 0.0
                    ? AppParallaxPageTransitionsBuilder
                        .rubberBandHorizontalFraction(p)
                    : p * 0.35;
                tx = visualXFrac * width * dirSign;
                ty = widget.dragYAnimation.value *
                    AppParallaxPageTransitionsBuilder.kDragYDamping;

                if (p >= 0.0) {
                  scale = 1.0 -
                      (1.0 -
                              AppParallaxPageTransitionsBuilder
                                  .kGestureCardMinScale) *
                          (p * 1.15).clamp(0.0, 1.0);
                } else {
                  // 欠阻尼取消回弹过冲瞬间的极微物理呼吸感（≤ 1.012）
                  scale = 1.0 + (-p * 0.18).clamp(0.0, 0.012);
                }

                showEdgeShadow = clampedP > 0.005 && clampedP < 0.99;
              }
            } else {
              // 3. 点击返回按钮（B · 微缩卡片滑出，纯 GPU 单矩阵合成）
              final double progress = (1.0 - primary.value).clamp(0.0, 1.0);
              if (progress > 0.0005) {
                final double shrinkT = Curves.easeOutCubic
                    .transform((progress * 1.9).clamp(0.0, 1.0));
                scale = 1.0 -
                    (1.0 -
                            AppParallaxPageTransitionsBuilder
                                .kButtonPopCardMinScale) *
                        shrinkT;
                tx = progress * width * 1.06 * dirSign;
                showEdgeShadow = progress > 0.005 && progress < 0.99;
              }
            }

            // 单矩阵合并平移 + 居中缩放（零全屏 ClipRRect 裁切、零整页 Opacity saveLayer）
            final Matrix4 matrix = Matrix4.identity()
              ..translateByDouble(tx, ty, 0.0, 1.0)
              ..scaleByDouble(scale, scale, 1.0, 1.0);

            return Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: Stack(
                fit: StackFit.passthrough,
                clipBehavior: Clip.none,
                children: [
                  child!,
                  if (showEdgeShadow)
                    PositionedDirectional(
                      start: -16.0,
                      top: 0.0,
                      bottom: 0.0,
                      width: 16.0,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: dirSign > 0
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              end: dirSign > 0
                                  ? Alignment.centerLeft
                                  : Alignment.centerRight,
                              colors: const [
                                Color(0x2E000000),
                                Color(0x00000000),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );

    // 底层页保持静态纹理（零缩放、零全屏 ClipRRect，防止 Skia OpenGL 每帧重绘底层液态玻璃导航栏与 GLSL 背板），
    // 仅叠加硬件合成的 FadeTransition 轻压暗遮罩。
    Widget content = Stack(
      fit: StackFit.passthrough,
      children: [
        foreground,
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

/// 全屏任意位置向右滑 + 左边缘高优热区返回手势检测器（支持 X + Y 双轴跟手）。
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
  late _DirectionalBackSwipeRecognizer _edgeRecognizer;
  final Set<int> _excludedPointers = <int>{};

  @override
  void initState() {
    super.initState();
    _edgeRecognizer = _DirectionalBackSwipeRecognizer(
      debugOwner: this,
      isEdgeMode: true,
    )
      ..onStart = _startGestureIfNeeded
      ..onUpdate = _updateGestureDelta
      ..onEnd = _endGestureWithVelocity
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

  void _updateGestureDelta(Offset delta) {
    final double width = context.size?.width ?? 1.0;
    if (width <= 0) return;
    _backGestureController?.dragUpdate(
      _convertToLogical(delta.dx / width),
      delta.dy,
    );
  }

  void _endGestureWithVelocity(double pixelsPerSecondDx) {
    final double width = context.size?.width ?? 1.0;
    final double velocity =
        width > 0 ? _convertToLogical(pixelsPerSecondDx / width) : 0.0;
    _backGestureController?.dragEnd(velocity);
    _backGestureController = null;
  }

  void _handleDragCancel() {
    // 系统或竞争手势取消时一律欠阻尼弹回恢复全屏，绝不在未松手时误退出
    _backGestureController?.dragCancel();
    _backGestureController = null;
  }

  void _handleEdgePointerDown(PointerDownEvent event) {
    if (widget.enabledCallback()) {
      _edgeRecognizer
        ..isRtl = Directionality.of(context) == TextDirection.rtl
        ..canStart =
            (() => widget.enabledCallback() && _backGestureController == null);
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
          _DirectionalBackSwipeRecognizer:
              GestureRecognizerFactoryWithHandlers<
                  _DirectionalBackSwipeRecognizer>(
            () => _DirectionalBackSwipeRecognizer(
              debugOwner: this,
              isEdgeMode: false,
            ),
            (_DirectionalBackSwipeRecognizer instance) {
              instance
                ..isRtl = textDirection == TextDirection.rtl
                ..edgeExclusionWidth = dragAreaWidth
                ..canStart = (() =>
                    widget.enabledCallback() && _backGestureController == null)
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

/// 方向感知的返回手势识别器（同时服务全屏右滑与左边缘热区，支持赢得竞技场后输出 X + Y 双轴增量）。
///
/// - 仅响应向返回方向（LTR 为向右）的水平启动滑动；
/// - 竖滑（`|dy| > kTouchSlop`）、左滑或大斜角滑动立即主动退出竞技场，零干扰列表滚动与左滑操作；
/// - 非边缘模式下落在 `AppFullScreenBackExclusion` 标记区域（如校园地图）时直接跳过；
/// - 内置 `VelocityTracker`，松手时输出真实像素速度驱动 `SpringSimulation`。
class _DirectionalBackSwipeRecognizer extends OneSequenceGestureRecognizer {
  _DirectionalBackSwipeRecognizer({
    super.debugOwner,
    required this.isEdgeMode,
  });

  final bool isEdgeMode;
  bool isRtl = false;
  double edgeExclusionWidth = 28.0;
  ValueGetter<bool>? canStart;
  bool Function(int pointer)? isPointerExcluded;
  ValueChanged<int>? onPointerFinished;
  VoidCallback? onStart;
  ValueChanged<Offset>? onUpdate;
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
    if (!isEdgeMode) {
      // 左边缘区域已由高优 `_edgeRecognizer` 专属接管，避免两个识别器在左缘重复竞争竞技场。
      if (!isRtl && event.position.dx <= edgeExclusionWidth) {
        onPointerFinished?.call(event.pointer);
        return;
      }
      if (isPointerExcluded?.call(event.pointer) ?? false) {
        onPointerFinished?.call(event.pointer);
        return;
      }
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
        final double rawDy = event.position.dy - _startPosition.dy;
        final double forwardDx = isRtl ? -rawDx : rawDx;
        final double absDy = rawDy.abs();

        // 竖滑或反向左滑：毫秒级退出竞技场，绝不阻塞页面滚动与左滑删除。
        if (absDy > kTouchSlop || forwardDx < -kTouchSlop * 0.5) {
          resolve(GestureDisposition.rejected);
          _resetTracking();
          return;
        }

        // 左边缘热区阈值略更灵敏（kTouchSlop * 0.6），全屏内容区需明确横向意图（方向角 < 38°）。
        final double triggerSlop = isEdgeMode ? kTouchSlop * 0.6 : kTouchSlop;
        if (forwardDx > triggerSlop && forwardDx > absDy * 1.25) {
          _accepted = true;
          resolve(GestureDisposition.accepted);
          onStart?.call();
          onUpdate?.call(Offset(rawDx, rawDy));
        }
      } else {
        final Offset delta = event.position - _lastPosition;
        onUpdate?.call(delta);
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
  String get debugDescription =>
      isEdgeMode ? 'edgeBackSwipe' : 'fullScreenRightSwipe';
}

/// 驱动路由 `AnimationController` 的非对称弹簧物理手势返回控制器。
class _ParallaxBackGestureController<T> {
  _ParallaxBackGestureController({
    required this.navigator,
    required this.controller,
    required this.getIsActive,
    required this.getIsCurrent,
    required this.onGestureSettled,
    required this.onVerticalDelta,
    required this.onVerticalReset,
    required this.onStartCancelRebound,
  }) {
    navigator.didStartUserGesture();
  }

  final AnimationController controller;
  final NavigatorState navigator;
  final ValueGetter<bool> getIsActive;
  final ValueGetter<bool> getIsCurrent;
  final VoidCallback onGestureSettled;
  final ValueChanged<double> onVerticalDelta;
  final VoidCallback onVerticalReset;
  final void Function(double startProgress, double progressVelocity)
      onStartCancelRebound;

  /// 触发惯性返回的最小水平甩动速度（屏幕宽/秒）。
  static const double _kMinFlingVelocity = 0.85;

  /// 未松手期间允许触及的最小进度值（严禁触达 0.0，确保不松手画面绝不消失）。
  static const double _kMinHoldingValue = 0.05;

  /// 松手时位移超过 28%（即 controller.value <= 0.72）即触发返回。
  static const double _kDismissThreshold =
      1.0 - AppParallaxPageTransitionsBuilder.kDismissProgressThreshold;

  bool _passedThreshold = false;

  void dragUpdate(double deltaXFraction, double deltaY) {
    controller.value =
        (controller.value - deltaXFraction).clamp(_kMinHoldingValue, 1.0);
    onVerticalDelta(deltaY);

    final double progress = 1.0 - controller.value;
    if (!_passedThreshold &&
        progress >=
            AppParallaxPageTransitionsBuilder.kDismissProgressThreshold) {
      _passedThreshold = true;
      HapticFeedback.selectionClick();
    } else if (_passedThreshold &&
        progress < AppParallaxPageTransitionsBuilder.kHapticResetThreshold) {
      _passedThreshold = false;
      HapticFeedback.selectionClick();
    }
  }

  void dragCancel() {
    _passedThreshold = false;
    onVerticalReset();
    final double startProgress = (1.0 - controller.value).clamp(0.0, 0.95);
    onStartCancelRebound(startProgress, 0.0);
  }

  void dragEnd(double velocity) {
    _passedThreshold = false;
    onVerticalReset();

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

    if (animateForward) {
      // 取消返回：交由无界欠阻尼弹簧带轻微过冲弹回铺满全屏
      final double startProgress = (1.0 - controller.value).clamp(0.0, 0.95);
      onStartCancelRebound(startProgress, velocity);
    } else {
      // 确认返回：临界阻尼继承手指甩动初速度干脆滑出，零拖尾回弹
      final double controllerVelocity = -velocity;
      if (isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        controller.animateBackWith(
          SpringSimulation(
            AppParallaxPageTransitionsBuilder.kReleaseSpring,
            controller.value,
            0.0,
            math.min(-2.6, controllerVelocity.clamp(-12.0, 0.0)),
          ),
        );
      }
      _stopUserGestureOnFinish();
    }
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
