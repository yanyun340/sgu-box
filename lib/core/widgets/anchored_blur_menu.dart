import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../motion/liquid_glass_physics.dart';
import '../theme/app_theme.dart';

/// 主界面根级背景快照键（供 [showAnchoredBlurMenu] 离屏截取 0.25x 低清预模糊纹理，
/// 彻底替代动画期间的实时全屏 BackdropFilter，保证 120Hz 零掉帧）
final GlobalKey anchoredBlurBackdropKey = GlobalKey();

/// 锚点模糊延展菜单单项配置
class AnchoredBlurMenuItem<T> {
  const AnchoredBlurMenuItem({
    required this.value,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.selected = false,
    this.dividerBefore = false,
  });

  final T value;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final bool selected;
  final bool dividerBefore;
}

class _LiquidPopupShaderCache {
  _LiquidPopupShaderCache._();

  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram?>? _loading;
  static bool _failed = false;

  static ui.FragmentProgram? get program => _program;

  static Future<ui.FragmentProgram?> ensureLoaded() {
    if (_program != null) return Future.value(_program);
    if (_failed) return Future.value(null);
    return _loading ??= ui.FragmentProgram.fromAsset(
      'shaders/liquid_glass_popup.frag',
    ).then<ui.FragmentProgram?>((p) {
      _program = p;
      return p;
    }).catchError((Object _) {
      _failed = true;
      return null;
    });
  }
}

/// 带超时且自动回收晚到纹理的 `ui.Image` 等待助手，杜绝超时后底层纹理永久泄漏
Future<ui.Image?> _awaitImageWithTimeout(
  Future<ui.Image> imageFuture,
  Duration timeout,
) async {
  var timedOut = false;
  final completer = Completer<ui.Image?>();

  final timer = Timer(timeout, () {
    if (!completer.isCompleted) {
      timedOut = true;
      completer.complete(null);
    }
  });

  imageFuture.then(
    (img) {
      timer.cancel();
      if (timedOut || completer.isCompleted) {
        img.dispose();
      } else {
        completer.complete(img);
      }
    },
    onError: (Object _) {
      timer.cancel();
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    },
  );

  return completer.future;
}

/// 离屏截取 0.25x 低清背景并一次性预模糊为静态 GPU 纹理：
/// 整段 120Hz 弹窗动画期间只做纯 GPU Opacity 淡入淡出，0 次实时全屏 BackdropFilter。
Future<ui.Image?> _captureBlurredBackdropSnapshot({
  required GlobalKey backdropKey,
  required bool skipBlur,
}) async {
  if (skipBlur || kIsWeb) return null;
  final ro = backdropKey.currentContext?.findRenderObject();
  if (ro is! RenderRepaintBoundary || !ro.attached || !ro.hasSize) {
    return null;
  }
  if (ro.debugNeedsPaint) {
    try {
      await WidgetsBinding.instance.endOfFrame
          .timeout(const Duration(milliseconds: 24));
    } catch (_) {
      return null;
    }
    if (!ro.attached || !ro.hasSize || ro.debugNeedsPaint) {
      return null;
    }
  }

  ui.Image? raw;
  try {
    raw = await _awaitImageWithTimeout(
      ro.toImage(pixelRatio: 0.25),
      const Duration(milliseconds: 35),
    );
    if (raw == null) return null;
    final w = raw.width;
    final h = raw.height;
    if (w <= 2 || h <= 2) {
      raw.dispose();
      raw = null;
      return null;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: 2.8,
        sigmaY: 2.8,
        tileMode: ui.TileMode.clamp,
      );
    canvas.drawImage(raw, Offset.zero, paint);
    final picture = recorder.endRecording();
    try {
      final blurred = await _awaitImageWithTimeout(
        picture.toImage(w, h),
        const Duration(milliseconds: 25),
      );
      return blurred;
    } finally {
      picture.dispose();
      raw.dispose();
      raw = null;
    }
  } catch (_) {
    raw?.dispose();
    raw = null;
    return null;
  }
}

/// 展示借鉴 LeiBox (`bilalgursen/liquid-glass` `glass-popup.tsx`) 的「低清快照预模糊 +
/// 锚点卡片清晰浮起 + 三弹簧液态拉颈分离下拉菜单」：
/// - 弹出瞬间截取 0.25x 静态预模糊纹理，整段动画 0 次实时全屏 BackdropFilter；
/// - 由 `LiquidPopupPhysics`（`open` + `bridge` + `recoil`）驱动菜单从卡片内缘鼓出、
///   拉出液态细颈并弹断落位，收起时文字 70ms 先行淡出、玻璃体反向拉桥吸回卡片；
/// - GLSL `smooth-min` SDF 在静态包围盒内单 Pass 实时融合卡片与菜单轮廓，120Hz 零 Layout 零重建。
Future<T?> showAnchoredBlurMenu<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required WidgetBuilder anchorPreviewBuilder,
  required List<AnchoredBlurMenuItem<T>> items,
  double menuWidth = 248,
  String? headerTitle,
  GlobalKey? backdropSnapshotKey,
  VoidCallback? onOverlayOpened,
}) async {
  final mq = MediaQuery.of(context);
  final bool skipBlur = mq.disableAnimations || mq.highContrast;
  final navigator = Navigator.of(context, rootNavigator: true);

  Rect? measureAnchor() {
    final ro = anchorKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    final overlayRo = navigator.overlay?.context.findRenderObject();
    final RenderBox? ancestor =
        (overlayRo is RenderBox && overlayRo.attached) ? overlayRo : null;
    final topLeft = ro.localToGlobal(Offset.zero, ancestor: ancestor);
    return topLeft & ro.size;
  }

  final initialRect = measureAnchor();

  // 先在页面干净帧截取低清预模糊快照并预热 Shader，再通知调用方隐藏底层原卡，避免脏帧跳过截屏
  final shaderFuture = _LiquidPopupShaderCache.ensureLoaded();
  ui.Image? snapshot = await _captureBlurredBackdropSnapshot(
    backdropKey: backdropSnapshotKey ?? anchoredBlurBackdropKey,
    skipBlur: skipBlur,
  );
  await shaderFuture;

  if (!context.mounted) {
    snapshot?.dispose();
    snapshot = null;
    return null;
  }

  _AnchoredBlurMenuRoute<T>? route;
  try {
    onOverlayOpened?.call();
    route = _AnchoredBlurMenuRoute<T>(
      initialAnchorRect: initialRect ?? measureAnchor(),
      remeasureAnchor: measureAnchor,
      anchorPreviewBuilder: anchorPreviewBuilder,
      items: items,
      menuWidth: menuWidth,
      headerTitle: headerTitle,
      blurredBackdrop: snapshot,
    );
    snapshot = null; // 所有权移交至 Route
    return await navigator.push<T>(route);
  } catch (_) {
    snapshot?.dispose();
    snapshot = null;
    route?.takeBackdrop()?.dispose();
    rethrow;
  }
}

class _AnchoredBlurMenuRoute<T> extends PopupRoute<T> {
  _AnchoredBlurMenuRoute({
    required this.initialAnchorRect,
    required this.remeasureAnchor,
    required this.anchorPreviewBuilder,
    required this.items,
    required this.menuWidth,
    this.headerTitle,
    ui.Image? blurredBackdrop,
  }) : _unclaimedBackdrop = blurredBackdrop;

  final Rect? initialAnchorRect;
  final Rect? Function() remeasureAnchor;
  final WidgetBuilder anchorPreviewBuilder;
  final List<AnchoredBlurMenuItem<T>> items;
  final double menuWidth;
  final String? headerTitle;

  ui.Image? _unclaimedBackdrop;

  /// 将快照所有权安全移交至 OverlayState，由其 dispose() 负责销毁，杜绝 route 先销毁导致渲染已释放纹理
  ui.Image? takeBackdrop() {
    final img = _unclaimedBackdrop;
    _unclaimedBackdrop = null;
    return img;
  }

  @override
  Color? get barrierColor => Colors.transparent;

  // 点击空白处、Escape 键与系统返回键均交由覆层内部三弹簧吸回动画统一处理
  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => '关闭菜单';

  // 进出场均由路由内部三弹簧物理状态机精确接管，直到液态玻璃吸回卡片后才卸载路由
  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  void dispose() {
    _unclaimedBackdrop?.dispose();
    _unclaimedBackdrop = null;
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _AnchoredBlurMenuOverlay<T>(
      route: this,
      initialAnchorRect: initialAnchorRect,
      remeasureAnchor: remeasureAnchor,
      anchorPreviewBuilder: anchorPreviewBuilder,
      items: items,
      menuWidth: menuWidth,
      headerTitle: headerTitle,
    );
  }
}

class _AnchoredBlurMenuOverlay<T> extends StatefulWidget {
  const _AnchoredBlurMenuOverlay({
    required this.route,
    required this.initialAnchorRect,
    required this.remeasureAnchor,
    required this.anchorPreviewBuilder,
    required this.items,
    required this.menuWidth,
    this.headerTitle,
  });

  final _AnchoredBlurMenuRoute<T> route;
  final Rect? initialAnchorRect;
  final Rect? Function() remeasureAnchor;
  final WidgetBuilder anchorPreviewBuilder;
  final List<AnchoredBlurMenuItem<T>> items;
  final double menuWidth;
  final String? headerTitle;

  @override
  State<_AnchoredBlurMenuOverlay<T>> createState() =>
      _AnchoredBlurMenuOverlayState<T>();
}

class _AnchoredBlurMenuOverlayState<T>
    extends State<_AnchoredBlurMenuOverlay<T>>
    with SingleTickerProviderStateMixin {
  final LiquidPopupPhysics _physics = LiquidPopupPhysics();
  final ValueNotifier<({int gen, LiquidPopupGeometry geom})?> _geomNotifier =
      ValueNotifier<({int gen, LiquidPopupGeometry geom})?>(null);
  final GlobalKey _menuMeasureKey = GlobalKey();

  Rect? _layoutAnchor;
  Rect? _layoutPanel;
  bool _layoutExpandDown = true;
  bool _layoutHasAnchor = false;
  int _layoutGen = 0;

  late final Ticker _ticker;
  Duration? _lastElapsed;
  double _closingElapsed = 0.0;

  bool _closing = false;
  bool _popped = false;
  T? _pendingResult;
  bool _reduceMotion = false;
  bool _started = false;

  ui.Image? _ownedBackdrop;
  bool _backdropOrientationInvalid = false;
  Rect? _anchorRect;
  double? _measuredPanelHeight;
  Size? _lastScreenSize;
  ui.FragmentShader? _cachedShader;

  ui.FragmentShader? _acquireShader() {
    if (_cachedShader != null) return _cachedShader;
    final program = _LiquidPopupShaderCache.program;
    if (program == null) return null;
    _cachedShader = program.fragmentShader();
    return _cachedShader;
  }

  @override
  void initState() {
    super.initState();
    _anchorRect = widget.initialAnchorRect;
    _ownedBackdrop = widget.route.takeBackdrop();
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!_started) {
      _started = true;
      _physics.setOpen(true);
      _ensureTicking();
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncMeasuredPanel());
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _geomNotifier.dispose();
    _cachedShader?.dispose();
    _cachedShader = null;
    _ownedBackdrop?.dispose();
    _ownedBackdrop = null;
    super.dispose();
  }

  void _syncMeasuredPanel() {
    if (!mounted) return;
    final ro = _menuMeasureKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.attached && ro.hasSize) {
      final h = ro.size.height;
      if (h > 10.0 &&
          (_measuredPanelHeight == null ||
              (h - _measuredPanelHeight!).abs() > 0.5)) {
        setState(() => _measuredPanelHeight = h);
      }
    }
  }

  void _ensureTicking() {
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _publishGeometry() {
    final anchor = _layoutAnchor;
    final panel = _layoutPanel;
    if (anchor == null || panel == null) return;
    _geomNotifier.value = (
      gen: _layoutGen,
      geom: _computeCurrentGeom(
        effectiveAnchor: anchor,
        targetPanelRect: panel,
        expandDown: _layoutExpandDown,
        hasAnchor: _layoutHasAnchor,
      ),
    );
  }

  void _onTick(Duration elapsed) {
    final double dt = _lastElapsed == null
        ? (1.0 / 120.0)
        : ((elapsed - _lastElapsed!).inMicroseconds / 1e6).clamp(0.001, 0.05);
    _lastElapsed = elapsed;

    final bool moving = _reduceMotion
        ? _physics.stepReduceMotion(dt)
        : _physics.step(dt);
    if (_closing) {
      _closingElapsed += dt;
    }
    _publishGeometry();

    final bool closed = _reduceMotion
        ? _physics.isReduceMotionClosed
        : _physics.isFullyClosed;
    final double maxCloseSec = _reduceMotion ? 0.18 : 0.36;

    if (_closing && (closed || _closingElapsed >= maxCloseSec)) {
      _ticker.stop();
      _finishPop();
      return;
    }

    if (!moving) {
      _ticker.stop();
      if (_closing) {
        _finishPop();
      }
    }
  }

  void _beginClose([T? result]) {
    if (_closing || _popped || !mounted) return;
    if (!widget.route.isActive) return;
    _closing = true;
    _pendingResult = result;
    _closingElapsed = 0.0;

    _physics.setOpen(false);
    _ensureTicking();
    // 立即锁定 AbsorbPointer，防止退场期间连点穿透或二次触发
    setState(() {});
  }

  void _finishPop() {
    if (_popped || !mounted) return;
    if (!widget.route.isActive) return;
    _popped = true;
    final nav = widget.route.navigator;
    if (nav == null) return;
    if (widget.route.isCurrent) {
      nav.pop<T>(_pendingResult);
    } else {
      // 若退场途中上方被压入临时路由，安全移除当前路由避免覆层残留锁死屏幕
      nav.removeRoute(widget.route);
    }
  }

  LiquidPopupGeometry _computeCurrentGeom({
    required Rect effectiveAnchor,
    required Rect targetPanelRect,
    required bool expandDown,
    required bool hasAnchor,
  }) {
    if (_reduceMotion) {
      return _physics.computeReduceMotionGeometry(
        baseAnchor: effectiveAnchor,
        targetPanel: targetPanelRect,
      );
    }
    return _physics.computeGeometry(
      baseAnchor: effectiveAnchor,
      targetPanel: targetPanelRect,
      expandDown: expandDown,
      hasAnchor: hasAnchor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final pad = mq.padding;
    final reduceMotion = mq.disableAnimations;
    final highContrast = mq.highContrast;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    // 窗口旋转或分屏尺寸变更时异步重测锚点位置，纵横比翻转时停用旧方向静态快照
    if (_lastScreenSize != null && _lastScreenSize != screen) {
      final bool wasPortrait = _lastScreenSize!.height >= _lastScreenSize!.width;
      final bool isPortrait = screen.height >= screen.width;
      if (wasPortrait != isPortrait) {
        _backdropOrientationInvalid = true;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _closing) return;
        final updated = widget.remeasureAnchor();
        if (updated != null && updated != _anchorRect) {
          setState(() => _anchorRect = updated);
        }
        _syncMeasuredPanel();
      });
    }
    _lastScreenSize = screen;

    const double edgeMargin = 16.0;
    const double menuGap = 12.0;
    final double safeLeft = pad.left + edgeMargin;
    final double safeRight = pad.right + edgeMargin;
    final double safeTop = pad.top + edgeMargin;
    final double safeBottom = pad.bottom + edgeMargin;
    final double maxUsableW =
        math.max(120.0, screen.width - safeLeft - safeRight);
    final double clampedWidth = math.min(widget.menuWidth, maxUsableW);

    final double textScale = mq.textScaler.scale(1.0).clamp(1.0, 2.0);
    final double estMenuHeight =
        (widget.headerTitle != null ? 36.0 * textScale : 0.0) +
            widget.items.fold<double>(
              14.0,
              (sum, item) =>
                  sum + (item.subtitle != null ? 62.0 : 48.0) * textScale,
            );

    final bool hasAnchor = _anchorRect != null;
    final Rect effectiveAnchor = _anchorRect ??
        Rect.fromCenter(
          center: Offset(screen.width / 2, screen.height * 0.24),
          width: 112,
          height: 98,
        );

    final double spaceBelow = math.max(
      0.0,
      screen.height - safeBottom - effectiveAnchor.bottom - menuGap,
    );
    final double spaceAbove =
        math.max(0.0, effectiveAnchor.top - safeTop - menuGap);
    final bool expandDown =
        spaceBelow >= estMenuHeight || spaceBelow >= spaceAbove;

    final double availableH = expandDown ? spaceBelow : spaceAbove;
    final double maxMenuHeight = math.max(
      0.0,
      math.min(availableH, screen.height * 0.65),
    );
    final double resolvedPanelH = math.min(
      maxMenuHeight,
      math.max(24.0, _measuredPanelHeight ?? estMenuHeight),
    );

    final double maxLeft =
        math.max(safeLeft, screen.width - safeRight - clampedWidth);
    final double menuLeft = effectiveAnchor.left.clamp(safeLeft, maxLeft);

    final double menuTop = expandDown
        ? (effectiveAnchor.bottom + menuGap)
        : (effectiveAnchor.top - menuGap - resolvedPanelH);
    final Rect targetPanelRect = Rect.fromLTWH(
      menuLeft,
      menuTop,
      clampedWidth,
      resolvedPanelH,
    );

    // 同步当前布局几何；严禁在 build() 中向已注册监听者同步触发 notifyListeners
    final bool layoutChanged = _layoutAnchor != effectiveAnchor ||
        _layoutPanel != targetPanelRect ||
        _layoutExpandDown != expandDown ||
        _layoutHasAnchor != hasAnchor;
    if (layoutChanged) {
      _layoutGen++;
      _layoutAnchor = effectiveAnchor;
      _layoutPanel = targetPanelRect;
      _layoutExpandDown = expandDown;
      _layoutHasAnchor = hasAnchor;
    }
    final int currentGen = _layoutGen;
    final LiquidPopupGeometry fallbackGeom = _computeCurrentGeom(
      effectiveAnchor: effectiveAnchor,
      targetPanelRect: targetPanelRect,
      expandDown: expandDown,
      hasAnchor: hasAnchor,
    );
    if (_geomNotifier.value == null) {
      _geomNotifier.value = (gen: currentGen, geom: fallbackGeom);
    } else if (layoutChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishGeometry();
      });
    }

    LiquidPopupGeometry resolveGeom(
      ({int gen, LiquidPopupGeometry geom})? entry,
    ) {
      if (entry != null && entry.gen == currentGen) return entry.geom;
      return fallbackGeom;
    }

    // 静态最大绘制包围盒（外扩 34px 完整承接 8+22=30px 底部软影），动画全程 0 Layout
    final Rect rawMaxUnion =
        (hasAnchor ? effectiveAnchor.expandToInclude(targetPanelRect) : targetPanelRect)
            .inflate(34.0);
    final Rect maxUnionBounds = Rect.fromLTRB(
      math.max(0.0, rawMaxUnion.left),
      math.max(0.0, rawMaxUnion.top),
      math.min(screen.width, rawMaxUnion.right),
      math.min(screen.height, rawMaxUnion.bottom),
    );

    final bool showBlurredSnapshot = _ownedBackdrop != null &&
        !_backdropOrientationInvalid &&
        !highContrast &&
        !reduceMotion;

    final Widget cachedBackdropTexture = showBlurredSnapshot
        ? RepaintBoundary(
            child: RawImage(
              image: _ownedBackdrop,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          )
        : const SizedBox.expand();

    final Widget cachedAnchorPreview = RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
              blurRadius: 18,
              offset: const Offset(0, 7),
              spreadRadius: -4,
            ),
          ],
        ),
        child: widget.anchorPreviewBuilder(context),
      ),
    );

    final Color panelFillColor = !glassActive
        ? p.surfaceElevated
        : (isDark
            ? (p.isWarm ? const Color(0xE21E1C19) : const Color(0xE2141724))
            : (p.isWarm ? const Color(0xEEFFFDF9) : const Color(0xECFFFFFF)));

    final double maxScrim = highContrast
        ? (isDark ? 0.62 : 0.40)
        : (showBlurredSnapshot
            ? (isDark ? 0.36 : 0.16)
            : (isDark ? 0.48 : 0.24));

    final ui.FragmentShader? cachedShader =
        glassActive ? _acquireShader() : null;

    // 预构建静态菜单内容（Semantics / ScrollView / Column 均在 ticker 外，120Hz 零重建）
    final Widget staticHeader = widget.headerTitle != null
        ? RepaintBoundary(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                  child: Text(
                    widget.headerTitle!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textTertiary,
                    ),
                  ),
                ),
                Divider(height: 1, color: p.border),
              ],
            ),
          )
        : const SizedBox.shrink();

    final List<Widget> staticRows = [
      for (var i = 0; i < widget.items.length; i++)
        RepaintBoundary(
          child: _AnchoredMenuRow<T>(
            item: widget.items[i],
            reduceMotion: reduceMotion,
            onSelect: () => _beginClose(widget.items[i].value),
          ),
        ),
    ];

    final Widget staticMenuColumn = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.headerTitle != null)
            ValueListenableBuilder<({int gen, LiquidPopupGeometry geom})?>(
              valueListenable: _geomNotifier,
              child: staticHeader,
              builder: (_, entry, child) {
                final g = resolveGeom(entry);
                return Opacity(opacity: g.contentOpacity, child: child);
              },
            ),
          for (var i = 0; i < widget.items.length; i++) ...[
            if (i > 0 && widget.items[i].dividerBefore)
              ValueListenableBuilder<({int gen, LiquidPopupGeometry geom})?>(
                valueListenable: _geomNotifier,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Divider(
                    height: 1,
                    thickness: 0.6,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                builder: (_, entry, child) {
                  final g = resolveGeom(entry);
                  return Opacity(opacity: g.contentOpacity, child: child);
                },
              )
            else if (i > 0)
              ValueListenableBuilder<({int gen, LiquidPopupGeometry geom})?>(
                valueListenable: _geomNotifier,
                child: Divider(
                  height: 0.5,
                  indent: 48,
                  endIndent: 14,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05),
                ),
                builder: (_, entry, child) {
                  final g = resolveGeom(entry);
                  return Opacity(opacity: g.contentOpacity, child: child);
                },
              ),
            // 合并 contentOpacity * itemReveal 为单层 Opacity，杜绝嵌套 saveLayer 离屏合成
            ValueListenableBuilder<({int gen, LiquidPopupGeometry geom})?>(
              valueListenable: _geomNotifier,
              child: staticRows[i],
              builder: (_, entry, child) {
                final g = resolveGeom(entry);
                final double itemT = reduceMotion
                    ? 1.0
                    : _physics.itemReveal(
                        i,
                        widget.items.length,
                        expandDown: expandDown,
                      );
                final double mergedOpacity =
                    (g.contentOpacity * itemT).clamp(0.0, 1.0);
                final double itemDy = reduceMotion
                    ? 0.0
                    : ((expandDown ? -5.0 : 5.0) * (1.0 - itemT));
                return Opacity(
                  opacity: mergedOpacity,
                  child: Transform.translate(
                    offset: Offset(0, itemDy),
                    child: child,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );

    final Widget staticMenuBox = ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ConstrainedBox(
        key: _menuMeasureKey,
        constraints: BoxConstraints(maxHeight: maxMenuHeight),
        child: staticMenuColumn,
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _beginClose();
        }
      },
      child: FocusScope(
        autofocus: true,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): _beginClose,
          },
          child: Focus(
            autofocus: true,
            child: Actions(
              actions: <Type, Action<Intent>>{
                DismissIntent: CallbackAction<DismissIntent>(
                  onInvoke: (_) {
                    _beginClose();
                    return null;
                  },
                ),
              },
              child: Material(
              type: MaterialType.transparency,
              child: AbsorbPointer(
                absorbing: _closing || _popped,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 1. 低清快照预模糊全屏背景 + 柔和聚焦遮罩（0 次实时 BackdropFilter）
                    Positioned.fill(
                      child: Semantics(
                        button: true,
                        label: '关闭菜单',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _beginClose(),
                          child: ValueListenableBuilder<
                              ({int gen, LiquidPopupGeometry geom})?>(
                            valueListenable: _geomNotifier,
                            child: cachedBackdropTexture,
                            builder: (_, entry, backdropChild) {
                              final g = resolveGeom(entry);
                              final Color scrimColor = (isDark
                                      ? Colors.black
                                      : const Color(0xFF0F172A))
                                  .withValues(
                                alpha: maxScrim * g.backdropAlpha,
                              );
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (showBlurredSnapshot)
                                    Opacity(
                                      opacity: g.backdropAlpha,
                                      child: backdropChild,
                                    ),
                                  ColoredBox(color: scrimColor),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    // 2. 静态包围盒 + RepaintBoundary + repaint:_geomNotifier 液态融合壳体（120Hz 零 Layout / 零重建）
                    if (maxMenuHeight > 24.0 &&
                        maxUnionBounds.width > 2 &&
                        maxUnionBounds.height > 2)
                      Positioned.fromRect(
                        rect: maxUnionBounds,
                        child: IgnorePointer(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _LiquidPopupShellPainter(
                                repaint: _geomNotifier,
                                origin: maxUnionBounds.topLeft,
                                geometryBuilder: () =>
                                    resolveGeom(_geomNotifier.value),
                                anchorRadius: 20.0,
                                hasAnchor: hasAnchor,
                                fillColor: panelFillColor,
                                borderColor: p.border,
                                isDark: isDark,
                                glassActive: glassActive,
                                shader: cachedShader,
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 3. 清晰浮起的锚点卡片（静态 Positioned + 缓存纹理，仅做纯 GPU 位移与缩放）
                    if (hasAnchor)
                      Positioned.fromRect(
                        rect: effectiveAnchor,
                        child: ExcludeSemantics(
                          child: IgnorePointer(
                            child: ValueListenableBuilder<
                                ({int gen, LiquidPopupGeometry geom})?>(
                              valueListenable: _geomNotifier,
                              child: cachedAnchorPreview,
                              builder: (_, entry, child) {
                                final g = resolveGeom(entry);
                                final Offset centerDelta =
                                    g.anchorRect.center -
                                        effectiveAnchor.center;
                                return Transform.translate(
                                  offset: centerDelta,
                                  child: Transform.scale(
                                    scale: g.anchorScale,
                                    alignment: Alignment.center,
                                    child: child,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),

                    // 4. 菜单选项内容层：随 geom.panelRect 同步位移与缩放，绝不穿出液态玻璃壳体，且静态子树零重建
                    if (maxMenuHeight > 24.0)
                      Positioned(
                        left: menuLeft,
                        top: expandDown
                            ? (effectiveAnchor.bottom + menuGap)
                            : null,
                        bottom: expandDown
                            ? null
                            : (screen.height - effectiveAnchor.top + menuGap),
                        width: clampedWidth,
                        child: Semantics(
                          scopesRoute: true,
                          explicitChildNodes: true,
                          namesRoute: true,
                          label: widget.headerTitle ?? '操作菜单',
                          child: FocusTraversalGroup(
                            child: ValueListenableBuilder<
                                ({int gen, LiquidPopupGeometry geom})?>(
                              valueListenable: _geomNotifier,
                              child: staticMenuBox,
                              builder: (_, entry, child) {
                                final g = resolveGeom(entry);
                                final Offset panelDelta =
                                    g.panelRect.topLeft -
                                        targetPanelRect.topLeft;
                                final Matrix4 m = Matrix4.identity()
                                  ..translateByDouble(
                                    panelDelta.dx,
                                    panelDelta.dy + g.contentOffsetY,
                                    0.0,
                                    1.0,
                                  )
                                  ..scaleByDouble(
                                    g.panelScaleX,
                                    g.panelScaleY,
                                    1.0,
                                    1.0,
                                  );
                                return IgnorePointer(
                                  ignoring: g.contentOpacity < 0.25,
                                  child: Transform(
                                    transform: m,
                                    alignment: Alignment.topLeft,
                                    child: child,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

/// 液态玻璃融桥壳体绘制器：
/// 通过 `repaint: _frameTick` 直接监听帧信号驱动重绘，动画期 0 Widget 重建与 0 Layout；
/// - Impeller + FragmentShader 就绪：单 Pass GLSL `smooth-min` SDF 真实液态细颈 + 菲涅耳棱边；
/// - 降级路径（Skia / 非液态玻璃 / 单测）：`Path.combine(union)` 无缝合并面板与液态细颈，消除叠色接缝。
class _LiquidPopupShellPainter extends CustomPainter {
  _LiquidPopupShellPainter({
    required super.repaint,
    required this.origin,
    required this.geometryBuilder,
    required this.anchorRadius,
    required this.hasAnchor,
    required this.fillColor,
    required this.borderColor,
    required this.isDark,
    required this.glassActive,
    required this.shader,
  });

  final Offset origin;
  final LiquidPopupGeometry Function() geometryBuilder;
  final double anchorRadius;
  final bool hasAnchor;
  final Color fillColor;
  final Color borderColor;
  final bool isDark;
  final bool glassActive;
  final ui.FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final geom = geometryBuilder();
    if (geom.panelAlpha <= 0.004) return;

    final Rect localAnchor = geom.anchorRect.shift(-origin);
    final Rect localPanel = geom.panelRect.shift(-origin);

    final activeShader = shader;
    if (glassActive && activeShader != null) {
      activeShader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, localAnchor.center.dx)
        ..setFloat(3, localAnchor.center.dy)
        ..setFloat(4, localAnchor.width * 0.5)
        ..setFloat(5, localAnchor.height * 0.5)
        ..setFloat(6, localPanel.center.dx)
        ..setFloat(7, localPanel.center.dy)
        ..setFloat(8, localPanel.width * 0.5)
        ..setFloat(9, localPanel.height * 0.5)
        ..setFloat(10, anchorRadius)
        ..setFloat(11, geom.panelRadius)
        ..setFloat(12, geom.smoothK)
        ..setFloat(13, geom.panelAlpha)
        ..setFloat(14, isDark ? 1.0 : 0.0)
        ..setFloat(15, geom.bridge)
        ..setFloat(16, fillColor.r)
        ..setFloat(17, fillColor.g)
        ..setFloat(18, fillColor.b)
        ..setFloat(19, fillColor.a)
        ..setFloat(20, hasAnchor ? 1.0 : 0.0);

      canvas.drawRect(Offset.zero & size, Paint()..shader = activeShader);
      return;
    }

    // Canvas 平滑降级路径：用 Path.combine(union) 一次性绘制面板与液态细颈，杜绝半透明叠色接缝
    final RRect panelRRect = RRect.fromRectAndRadius(
      localPanel,
      Radius.circular(geom.panelRadius),
    );
    Path shapePath = Path()..addRRect(panelRRect);

    if (hasAnchor && geom.smoothK > 1.5 && geom.bridge > 0.08) {
      final bool expandDown = localPanel.center.dy >= localAnchor.center.dy;
      final double yStart =
          expandDown ? localAnchor.bottom - 1.5 : localAnchor.top + 1.5;
      final double yEnd =
          expandDown ? localPanel.top + 1.5 : localPanel.bottom - 1.5;
      final double overlapLeft = math.max(localAnchor.left, localPanel.left);
      final double overlapRight = math.min(localAnchor.right, localPanel.right);
      final double neckCx = overlapRight > overlapLeft
          ? (overlapLeft + overlapRight) * 0.5
          : localAnchor.center.dx;
      final double baseHalfW =
          math.min(localAnchor.width, localPanel.width) *
              (0.24 + 0.16 * geom.bridge);
      final double waistHalfW = baseHalfW * (0.38 + 0.42 * geom.bridge);
      final double midY = (yStart + yEnd) * 0.5;

      final Path neck = Path()
        ..moveTo(neckCx - baseHalfW, yStart)
        ..quadraticBezierTo(neckCx - waistHalfW, midY, neckCx - baseHalfW, yEnd)
        ..lineTo(neckCx + baseHalfW, yEnd)
        ..quadraticBezierTo(
          neckCx + waistHalfW,
          midY,
          neckCx + baseHalfW,
          yStart,
        )
        ..close();
      shapePath = Path.combine(PathOperation.union, shapePath, neck);
    }

    canvas.drawShadow(
      shapePath,
      Colors.black.withValues(alpha: (isDark ? 0.50 : 0.16) * geom.panelAlpha),
      isDark ? 14.0 : 10.0,
      false,
    );

    final Paint fillPaint = Paint()
      ..color = fillColor.withValues(alpha: fillColor.a * geom.panelAlpha)
      ..style = PaintingStyle.fill;
    canvas.drawPath(shapePath, fillPaint);

    final Paint strokePaint = Paint()
      ..color = (glassActive
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.22 * geom.panelAlpha)
                  : Colors.white.withValues(alpha: 0.72 * geom.panelAlpha))
              : borderColor.withValues(alpha: geom.panelAlpha))
      ..style = PaintingStyle.stroke
      ..strokeWidth = glassActive ? 1.0 : 0.8;
    canvas.drawPath(shapePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidPopupShellPainter oldDelegate) {
    return oldDelegate.origin != origin ||
        oldDelegate.anchorRadius != anchorRadius ||
        oldDelegate.hasAnchor != hasAnchor ||
        oldDelegate.fillColor != fillColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.isDark != isDark ||
        oldDelegate.glassActive != glassActive ||
        oldDelegate.shader != shader;
  }
}

class _AnchoredMenuRow<T> extends StatefulWidget {
  const _AnchoredMenuRow({
    required this.item,
    required this.reduceMotion,
    required this.onSelect,
  });

  final AnchoredBlurMenuItem<T> item;
  final bool reduceMotion;
  final VoidCallback onSelect;

  @override
  State<_AnchoredMenuRow<T>> createState() => _AnchoredMenuRowState<T>();
}

class _AnchoredMenuRowState<T> extends State<_AnchoredMenuRow<T>> {
  static const Curve _pressCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  bool _pressed = false;
  bool _focused = false;

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  void _activate() {
    HapticFeedback.selectionClick();
    widget.onSelect();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final item = widget.item;

    return Semantics(
      button: true,
      selected: item.selected,
      label: item.subtitle != null
          ? '${item.title}，${item.subtitle}'
          : item.title,
      onTap: _activate,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) {
          if (_focused != v) setState(() => _focused = v);
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: _activate,
          child: AnimatedScale(
            scale: (_pressed && !widget.reduceMotion) ? 0.97 : 1.0,
            // 非对称按压时序：按下 90ms 迅速响应，释放 160ms 顺滑回弹（对齐 TactileCard）
            duration: widget.reduceMotion
                ? Duration.zero
                : Duration(milliseconds: _pressed ? 90 : 160),
            curve: _pressCurve,
            child: AnimatedContainer(
              duration: widget.reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 100),
              curve: _pressCurve,
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                color: (_pressed || _focused)
                    ? (isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.06))
                    : Colors.transparent,
              ),
              child: Row(
                children: [
                  Icon(
                    item.icon,
                    size: 20,
                    color: item.iconColor ??
                        (item.selected ? p.primary : p.textPrimary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: item.subtitle == null ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: item.selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: item.selected ? p.primary : p.textPrimary,
                          ),
                        ),
                        if (item.subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            item.subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (item.selected) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: p.primary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
