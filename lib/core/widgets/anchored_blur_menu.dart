import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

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

/// 展示 iOS / 澎湃 OS 风格的「全屏高斯模糊 + 目标卡片清晰浮起 + 原位向下延展液态玻璃菜单」：
/// - 从 `anchorKey` 相对目标 `Overlay` 测得精确坐标，在模糊背景之上清晰浮起该卡片
/// - 紧贴卡片正下方（空间不足时自动上翻）按连续 `origin-aware` 锚点弹性展开选项菜单
/// - 进出非对称时序（展开 220ms 强 ease-out，收起 150ms 利落消散），带防重入 pop 守卫、
///   小窗安全防溢出布局、单层模糊帧预算（<=14px）、键盘焦点与完整无障碍语义
Future<T?> showAnchoredBlurMenu<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required WidgetBuilder anchorPreviewBuilder,
  required List<AnchoredBlurMenuItem<T>> items,
  double menuWidth = 248,
  String? headerTitle,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlayBox =
      navigator.overlay?.context.findRenderObject() as RenderBox?;

  Rect? measureAnchor() {
    final ro = anchorKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.attached && ro.hasSize) {
      final topLeft = ro.localToGlobal(Offset.zero, ancestor: overlayBox);
      return topLeft & ro.size;
    }
    return null;
  }

  return navigator.push<T>(
    _AnchoredBlurMenuRoute<T>(
      initialAnchorRect: measureAnchor(),
      remeasureAnchor: measureAnchor,
      anchorPreviewBuilder: anchorPreviewBuilder,
      items: items,
      menuWidth: menuWidth,
      headerTitle: headerTitle,
    ),
  );
}

class _AnchoredBlurMenuRoute<T> extends PopupRoute<T> {
  _AnchoredBlurMenuRoute({
    required this.initialAnchorRect,
    required this.remeasureAnchor,
    required this.anchorPreviewBuilder,
    required this.items,
    required this.menuWidth,
    this.headerTitle,
  });

  final Rect? initialAnchorRect;
  final Rect? Function() remeasureAnchor;
  final WidgetBuilder anchorPreviewBuilder;
  final List<AnchoredBlurMenuItem<T>> items;
  final double menuWidth;
  final String? headerTitle;

  static const Curve _enterCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  // 轻度过冲物理弹感（仅用于卡片与菜单缩放/位移，绝不用于 opacity/blur）
  static const Curve _springCurve = Cubic(0.16, 1.12, 0.30, 1.0);
  static const Curve _exitCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭菜单';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _AnchoredBlurMenuOverlay<T>(
      route: this,
      animation: animation,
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
    required this.animation,
    required this.initialAnchorRect,
    required this.remeasureAnchor,
    required this.anchorPreviewBuilder,
    required this.items,
    required this.menuWidth,
    this.headerTitle,
  });

  final PopupRoute<T> route;
  final Animation<double> animation;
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
    extends State<_AnchoredBlurMenuOverlay<T>> {
  bool _dismissed = false;
  Rect? _anchorRect;
  Size? _lastScreenSize;

  @override
  void initState() {
    super.initState();
    _anchorRect = widget.initialAnchorRect;
  }

  void _safePop([T? result]) {
    if (_dismissed || !mounted) return;
    if (!widget.route.isCurrent) return;
    _dismissed = true;
    Navigator.of(context).pop<T>(result);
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

    // 窗口旋转或分屏尺寸变更时异步重测锚点位置，防止浮起卡片与菜单漂移
    if (_lastScreenSize != null && _lastScreenSize != screen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _dismissed) return;
        final updated = widget.remeasureAnchor();
        if (updated != null && updated != _anchorRect) {
          setState(() => _anchorRect = updated);
        }
      });
    }
    _lastScreenSize = screen;

    const double edgeMargin = 16.0;
    const double menuGap = 10.0;
    final double safeLeft = pad.left + edgeMargin;
    final double safeRight = pad.right + edgeMargin;
    final double safeTop = pad.top + edgeMargin;
    final double safeBottom = pad.bottom + edgeMargin;
    final double maxUsableW = math.max(120.0, screen.width - safeLeft - safeRight);
    final double clampedWidth = math.min(widget.menuWidth, maxUsableW);

    final double textScale = mq.textScaler.scale(1.0).clamp(1.0, 2.0);
    final double estMenuHeight = (widget.headerTitle != null ? 36.0 * textScale : 0.0) +
        widget.items.fold<double>(
          14.0,
          (sum, item) =>
              sum + (item.subtitle != null ? 58.0 : 48.0) * textScale,
        );

    final Rect effectiveAnchor = _anchorRect ??
        Rect.fromCenter(
          center: Offset(screen.width / 2, screen.height * 0.24),
          width: 112,
          height: 98,
        );

    final double spaceBelow =
        math.max(0.0, screen.height - safeBottom - effectiveAnchor.bottom - menuGap);
    final double spaceAbove =
        math.max(0.0, effectiveAnchor.top - safeTop - menuGap);
    final bool expandDown =
        spaceBelow >= estMenuHeight || spaceBelow >= spaceAbove;

    final double availableH = expandDown ? spaceBelow : spaceAbove;
    final double maxMenuHeight = math.max(
      0.0,
      math.min(availableH, screen.height * 0.65),
    );

    final double maxLeft = math.max(safeLeft, screen.width - safeRight - clampedWidth);
    final double menuLeft = effectiveAnchor.left.clamp(safeLeft, maxLeft);

    // 严格紧贴锚点上下边界定位，绝不反盖浮起卡片；空间不足时由 ConstrainedBox 内部滚动承接
    final double menuTop = effectiveAnchor.bottom + menuGap;
    final double menuBottom = screen.height - effectiveAnchor.top + menuGap;

    // 连续 Origin-aware 锚点对齐（精确指向触发卡片中心，而非简单二元切分）
    final double relX = clampedWidth > 0
        ? (((effectiveAnchor.center.dx - menuLeft) / clampedWidth) * 2.0 - 1.0)
            .clamp(-0.85, 0.85)
        : -0.85;
    final Alignment originAlignment = Alignment(relX, expandDown ? -1.0 : 1.0);

    // 预构建静态子树并隔离 RepaintBoundary：动画每帧仅做纯 GPU Transform / Opacity 合成，
    // 彻底避免每帧重建液态玻璃画笔、文本排版与动态 BoxShadow 光栅化造成的掉帧
    final Widget cachedAnchorPreview = RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
              blurRadius: 20,
              offset: const Offset(0, 8),
              spreadRadius: -4,
            ),
          ],
        ),
        child: widget.anchorPreviewBuilder(context),
      ),
    );

    final Widget cachedMenuPanel = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxMenuHeight),
      child: _AnchoredMenuPanel<T>(
        items: widget.items,
        headerTitle: widget.headerTitle,
        glassActive: glassActive,
        reduceMotion: reduceMotion,
        routeAnimation: widget.animation,
        expandDown: expandDown,
        onSelect: _safePop,
      ),
    );

    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: widget.animation,
        builder: (context, _) {
          final raw = widget.animation.value.clamp(0.0, 1.0);
          final isReversing =
              widget.animation.status == AnimationStatus.reverse;
          // 退场使用 flipped 强 ease-out 且无回弹，进场用分离的平滑曲线（透明度/模糊）与微弹曲线（缩放/位移）
          final double smoothT = (isReversing
                  ? _AnchoredBlurMenuRoute._exitCurve.flipped.transform(raw)
                  : _AnchoredBlurMenuRoute._enterCurve.transform(raw))
              .clamp(0.0, 1.0);
          final double springT = (isReversing || reduceMotion)
              ? smoothT
              : _AnchoredBlurMenuRoute._springCurve.transform(raw);

          // 前 70% 快速完成模糊到位，后 30% 锁死常量 sigma=10，把末段 GPU 帧预算留给弹性落位与选项错落
          final double blurT = (smoothT / 0.70).clamp(0.0, 1.0);
          final double blurSigma =
              (highContrast || reduceMotion) ? 0.0 : (10.0 * blurT);
          final double maxScrim = highContrast
              ? (isDark ? 0.62 : 0.40)
              : (isDark ? 0.42 : 0.22);
          final double scrimAlpha = maxScrim * smoothT;
          // 菜单透明度前 60% 迅速显形，避免展开中段发灰
          final double menuOpacity = (smoothT / 0.60).clamp(0.0, 1.0);
          final double anchorScale =
              reduceMotion ? 1.0 : (1.0 + 0.035 * springT);
          final double menuScale =
              reduceMotion ? 1.0 : (0.91 + 0.09 * springT);
          final double menuShiftY = reduceMotion
              ? 0.0
              : ((expandDown ? -10.0 : 10.0) * (1.0 - springT));

          final Widget backdropOverlay = ColoredBox(
            color: (isDark ? Colors.black : const Color(0xFF0F172A))
                .withValues(alpha: scrimAlpha),
          );

          return AbsorbPointer(
            absorbing: _dismissed || isReversing,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. 全屏单层渐进高斯模糊 + 聚焦遮罩（sigma <= 10 + TileMode.clamp 兼顾柔焦与 120Hz 帧预算）
                Positioned.fill(
                  child: Semantics(
                    button: true,
                    label: '关闭菜单',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _safePop(),
                      child: (highContrast || reduceMotion)
                          ? backdropOverlay
                          : BackdropFilter(
                              enabled: blurSigma >= 0.05,
                              filter: ui.ImageFilter.blur(
                                sigmaX: blurSigma,
                                sigmaY: blurSigma,
                                tileMode: ui.TileMode.clamp,
                              ),
                              child: backdropOverlay,
                            ),
                    ),
                  ),
                ),

                // 2. 锚点卡片在原位清晰浮起（缓存纹理，仅做 GPU 缩放）
                if (_anchorRect != null)
                  Positioned.fromRect(
                    rect: _anchorRect!,
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: Transform.scale(
                          scale: anchorScale,
                          alignment: Alignment.center,
                          child: cachedAnchorPreview,
                        ),
                      ),
                    ),
                  ),

                // 3. 紧贴卡片向下（或自动上翻）延展的液态玻璃菜单
                if (maxMenuHeight > 24.0)
                  Positioned(
                    left: menuLeft,
                    top: expandDown ? menuTop : null,
                    bottom: expandDown ? null : menuBottom,
                    width: clampedWidth,
                    child: Semantics(
                      scopesRoute: true,
                      explicitChildNodes: true,
                      namesRoute: true,
                      label: widget.headerTitle ?? '操作菜单',
                      child: FocusTraversalGroup(
                        child: Opacity(
                          opacity: menuOpacity,
                          child: Transform.translate(
                            offset: Offset(0, menuShiftY),
                            child: Transform.scale(
                              scale: menuScale,
                              alignment: originAlignment,
                              child: cachedMenuPanel,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AnchoredMenuPanel<T> extends StatelessWidget {
  const _AnchoredMenuPanel({
    required this.items,
    required this.glassActive,
    required this.reduceMotion,
    required this.routeAnimation,
    required this.expandDown,
    required this.onSelect,
    this.headerTitle,
  });

  final List<AnchoredBlurMenuItem<T>> items;
  final bool glassActive;
  final bool reduceMotion;
  final Animation<double> routeAnimation;
  final bool expandDown;
  final ValueChanged<T> onSelect;
  final String? headerTitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final radius = BorderRadius.circular(20);

    final Widget content = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (headerTitle != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: Text(
                headerTitle!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.textTertiary,
                ),
              ),
            ),
            Divider(height: 1, color: p.border),
          ],
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0 && items[i].dividerBefore)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Divider(
                  height: 1,
                  thickness: 0.6,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.black.withValues(alpha: 0.08),
                ),
              )
            else if (i > 0)
              Divider(
                height: 0.5,
                indent: 48,
                endIndent: 14,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.05),
              ),
            _StaggeredMenuItemReveal(
              animation: routeAnimation,
              index: i,
              totalCount: items.length,
              expandDown: expandDown,
              reduceMotion: reduceMotion,
              child: _AnchoredMenuRow<T>(
                item: items[i],
                reduceMotion: reduceMotion,
                onSelect: () => onSelect(items[i].value),
              ),
            ),
          ],
        ],
      ),
    );

    if (!glassActive) {
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: Material(
                color: p.surfaceElevated,
                elevation: isDark ? 12 : 10,
                shadowColor:
                    Colors.black.withValues(alpha: isDark ? 0.55 : 0.16),
                shape: RoundedRectangleBorder(
                  borderRadius: radius,
                  side: BorderSide(color: p.border, width: 0.8),
                ),
                clipBehavior: Clip.antiAlias,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          ClipRRect(borderRadius: radius, child: content),
        ],
      );
    }

    // 背后全屏已模糊，面板不再套第二层 BackdropFilter，避免双层叠糊超帧预算与 Opacity 闪烁；
    // 背景玻璃壳独立 RepaintBoundary 只绘制一次，避免选项错落入场每帧重绘菲涅耳高光边与阴影
    final panelFill = isDark
        ? (p.isWarm ? const Color(0xE01E1C19) : const Color(0xE0141724))
        : (p.isWarm ? const Color(0xEBFFFDF9) : const Color(0xEAFFFFFF));

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: LiquidGlassSurface(
              borderRadius: radius,
              color: panelFill,
              useBackdropBlur: false,
              showShadow: true,
              rimIntensity: 1.2,
              rimStrokeWidth: 1.0,
              enablePrismTrack: false,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        ClipRRect(borderRadius: radius, child: content),
      ],
    );
  }
}

/// 选项错落入场：进场按 36ms 间隔做纯 GPU 位移 + 淡入，退场随容器同步收起不拖沓
class _StaggeredMenuItemReveal extends StatelessWidget {
  const _StaggeredMenuItemReveal({
    required this.animation,
    required this.index,
    required this.totalCount,
    required this.expandDown,
    required this.reduceMotion,
    required this.child,
  });

  final Animation<double> animation;
  final int index;
  final int totalCount;
  final bool expandDown;
  final bool reduceMotion;
  final Widget child;

  static const Curve _curve = Cubic(0.23, 1.0, 0.32, 1.0);

  @override
  Widget build(BuildContext context) {
    final cached = RepaintBoundary(child: child);
    if (reduceMotion) return cached;

    final int order = expandDown ? index : (totalCount - 1 - index);
    final double start = (0.08 + order * 0.14).clamp(0.0, 0.36);
    final double end = (start + 0.56).clamp(start + 0.20, 1.0);
    final double dyFrom = expandDown ? -6.0 : 6.0;

    return AnimatedBuilder(
      animation: animation,
      child: cached,
      builder: (context, child) {
        // 始终保持固定树层级，防止用户在进场末段抢先点击时因切树销毁子行手势与按压状态
        final bool settled = animation.status == AnimationStatus.reverse ||
            animation.value >= end;
        final double t = settled
            ? 1.0
            : _curve.transform(
                ((animation.value - start) / (end - start)).clamp(0.0, 1.0),
              );
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, dyFrom * (1.0 - t)),
            child: child,
          ),
        );
      },
    );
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
