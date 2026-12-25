import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';

/// 全局零重建指针光场 + 单实例共享动态时钟（对标 Obsidian Prism `prism-rim-canvas.js` & `master-shaders.js`）：
/// - 顶层 `LiquidGlassAmbientBackdrop` 仅写入 `ValueNotifier`，绝不触发任何 Widget 重建
/// - 全 App 共享单一 ~30fps `Timer.periodic`（引用计数管理，主壳与二级页面无缝衔接同一光学相位，不占 120Hz VSync）
/// - 卡片与浮层的 `LiquidGlassRimPainter` 通过 `repaint` 订阅，仅对距指尖 <=175dp 的卡片绘制 2D 棱镜光谱高光边
class PrismPointerField {
  PrismPointerField._();

  static final PrismPointerField instance = PrismPointerField._();

  final ValueNotifier<Offset?> globalPos = ValueNotifier<Offset?>(null);
  final ValueNotifier<double> strength = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> parallax = ValueNotifier<Offset>(Offset.zero);
  final ValueNotifier<double> ambientTimeSec = ValueNotifier<double>(0.0);

  ui.FragmentProgram? _backdropProgram;
  bool _loading = false;
  final ValueNotifier<bool> shaderReady = ValueNotifier<bool>(false);

  Offset _targetParallax = Offset.zero;
  int _clockHolders = 0;
  bool _inForeground = true;
  Timer? _ambientTimer;
  final Stopwatch _ambientClock = Stopwatch();
  AppLifecycleListener? _lifecycle;

  ui.FragmentProgram? get backdropProgram => _backdropProgram;

  @visibleForTesting
  int get activeClockHolders => _clockHolders;

  void setTargetParallax(Offset target) {
    _targetParallax = Offset(
      target.dx.clamp(-1.0, 1.0),
      target.dy.clamp(-1.0, 1.0),
    );
  }

  void clearTargetParallax() {
    _targetParallax = Offset.zero;
  }

  void ensureLifecycleListener() {
    if (_lifecycle != null || kIsWeb) return;
    if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) return;
    try {
      _lifecycle = AppLifecycleListener(
        onResume: () => setForeground(true),
        onInactive: () => setForeground(false),
        onPause: () => setForeground(false),
        onHide: () => setForeground(false),
      );
    } catch (_) {}
  }

  void setForeground(bool inForeground) {
    if (_inForeground == inForeground) return;
    _inForeground = inForeground;
    _syncGlobalTimer();
  }

  void acquireClock() {
    _clockHolders++;
    _syncGlobalTimer();
  }

  void releaseClock() {
    if (_clockHolders > 0) {
      _clockHolders--;
    }
    _syncGlobalTimer();
  }

  void _syncGlobalTimer() {
    final shouldRun = _clockHolders > 0 && _inForeground;
    if (shouldRun && _ambientTimer == null) {
      _ambientClock.start();
      _ambientTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
        ambientTimeSec.value = _ambientClock.elapsedMilliseconds / 1000.0;
        final cur = parallax.value;
        final next = Offset(
          cur.dx + (_targetParallax.dx - cur.dx) * 0.14,
          cur.dy + (_targetParallax.dy - cur.dy) * 0.14,
        );
        if ((next.dx - cur.dx).abs() > 0.0004 ||
            (next.dy - cur.dy).abs() > 0.0004) {
          parallax.value = next;
        }
      });
    } else if (!shouldRun && _ambientTimer != null) {
      _ambientTimer?.cancel();
      _ambientTimer = null;
      _ambientClock.stop();
    }
  }

  Future<void> warmUpBackdropShader() async {
    if (_backdropProgram != null || _loading) return;
    _loading = true;
    try {
      _backdropProgram =
          await ui.FragmentProgram.fromAsset('shaders/prism_backdrop.frag');
      shaderReady.value = true;
    } catch (_) {
      // 单测或不支持 FragmentProgram 的平台自动使用 2D Canvas 丝绸焦散回退
    } finally {
      _loading = false;
    }
  }
}

/// 标记当前子树是否已处于 `LiquidGlassAmbientBackdrop` 之内，避免嵌套重复绘制与多 Ticker 并发。
class _LiquidGlassBackdropScope extends InheritedWidget {
  const _LiquidGlassBackdropScope({required super.child});

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LiquidGlassBackdropScope>() !=
      null;

  @override
  bool updateShouldNotify(_LiquidGlassBackdropScope oldWidget) => false;
}

/// Obsidian Prism 风格活态光学氛围背板（30fps 丝绸焦散 / 液态云母 + 退后台 0fps 休眠）：
/// - 使用单层全屏 `Paint.shader`（非 `BackdropFilter`），零坐标偏差、零黑晕、GPU 占用极低
/// - 放在独立 `RepaintBoundary` 内，前景列表滑动全程锁定 120fps
/// - 顶层透明 `Listener` 写入全局指尖坐标，驱动全站卡片 120fps 零延迟棱镜光谱追光边
class LiquidGlassAmbientBackdrop extends StatefulWidget {
  const LiquidGlassAmbientBackdrop({
    super.key,
    required this.child,
    this.forcePaint = false,
  });

  final Widget child;
  final bool forcePaint;

  @override
  State<LiquidGlassAmbientBackdrop> createState() =>
      _LiquidGlassAmbientBackdropState();
}

class _LiquidGlassAmbientBackdropState extends State<LiquidGlassAmbientBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _decayCtrl;
  bool _holdingClock = false;
  int _activePointers = 0;

  bool get _isTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  @override
  void initState() {
    super.initState();
    final field = PrismPointerField.instance;
    field.warmUpBackdropShader();
    field.ensureLifecycleListener();

    _decayCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: 0.0,
    )..addListener(() {
        PrismPointerField.instance.strength.value = _decayCtrl.value;
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant LiquidGlassAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.forcePaint != widget.forcePaint) {
      _syncClock();
    }
  }

  void _syncClock() {
    if (!mounted) return;
    final p = context.palette;
    final mq = MediaQuery.maybeOf(context);
    final reduceMotion = mq?.disableAnimations ?? false;
    final highContrast = mq?.highContrast ?? false;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final nested =
        !widget.forcePaint && _LiquidGlassBackdropScope.isActive(context);
    // 仅处于可见激活路由（tickerEnabled=true）的背板持有全局共享 30fps 时钟，
    // 被不透明二级页（地图/相机等）遮挡时自动释放并休眠。
    final shouldHold = !_isTestBinding &&
        tickerEnabled &&
        p.liquidGlassEnabled &&
        !highContrast &&
        !reduceMotion &&
        !nested;

    if (shouldHold && !_holdingClock) {
      _holdingClock = true;
      PrismPointerField.instance.acquireClock();
    } else if (!shouldHold && _holdingClock) {
      _holdingClock = false;
      PrismPointerField.instance.releaseClock();
    }
  }

  @override
  void dispose() {
    if (_holdingClock) {
      _holdingClock = false;
      PrismPointerField.instance.releaseClock();
    }
    if (_activePointers > 0) {
      PrismPointerField.instance.strength.value = 0.0;
      PrismPointerField.instance.clearTargetParallax();
    }
    _decayCtrl.dispose();
    super.dispose();
  }

  void _updateParallax(Offset globalPos) {
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null || size.width <= 0 || size.height <= 0) return;
    final nx = ((globalPos.dx / size.width) - 0.5) * 2.0;
    final ny = ((globalPos.dy / size.height) - 0.5) * 2.0;
    PrismPointerField.instance.setTargetParallax(Offset(nx, ny));
  }

  void _onPointerDown(PointerDownEvent e) {
    _activePointers++;
    _decayCtrl.stop();
    PrismPointerField.instance.globalPos.value = e.position;
    _decayCtrl.value = 1.0;
    PrismPointerField.instance.strength.value = 1.0;
    _updateParallax(e.position);
  }

  void _onPointerMove(PointerMoveEvent e) {
    PrismPointerField.instance.globalPos.value = e.position;
    if (_decayCtrl.value < 0.99) {
      _decayCtrl.value = 1.0;
      PrismPointerField.instance.strength.value = 1.0;
    }
    _updateParallax(e.position);
  }

  void _onPointerEnd() {
    _activePointers = math.max(0, _activePointers - 1);
    if (_activePointers == 0) {
      _decayCtrl.animateBack(0.0, curve: Curves.easeOutCubic);
      PrismPointerField.instance.clearTargetParallax();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final active = p.liquidGlassEnabled && !highContrast;

    if (!active) {
      return ColoredBox(color: p.canvas, child: widget.child);
    }
    if (!widget.forcePaint && _LiquidGlassBackdropScope.isActive(context)) {
      return widget.child;
    }

    final field = PrismPointerField.instance;

    return _LiquidGlassBackdropScope(
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: (_) => _onPointerEnd(),
        onPointerCancel: (_) => _onPointerEnd(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _PrismWorldBackdropPainter(
                      isDark: isDark,
                      atmosphere: p.atmosphere,
                      timeListenable: field.ambientTimeSec,
                      parallaxListenable: field.parallax,
                      shaderReadyListenable: field.shaderReady,
                    ),
                  ),
                ),
              ),
            ),
            widget.child,
          ],
        ),
      ),
    );
  }
}

class _PrismWorldBackdropPainter extends CustomPainter {
  _PrismWorldBackdropPainter({
    required this.isDark,
    required this.atmosphere,
    required this.timeListenable,
    required this.parallaxListenable,
    required this.shaderReadyListenable,
  }) : super(
          repaint: Listenable.merge([
            timeListenable,
            parallaxListenable,
            shaderReadyListenable,
          ]),
        );

  final bool isDark;
  final PrismAtmosphere atmosphere;
  final ValueListenable<double> timeListenable;
  final ValueListenable<Offset> parallaxListenable;
  final ValueListenable<bool> shaderReadyListenable;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final t = timeListenable.value;
    final ptr = parallaxListenable.value;
    final isWarm = atmosphere == PrismAtmosphere.warmAlabaster;
    final isMica = atmosphere == PrismAtmosphere.liquidMica;
    final program = PrismPointerField.instance.backdropProgram;

    if (program != null) {
      final shader = program.fragmentShader();
      shader.setFloat(0, size.width);
      shader.setFloat(1, size.height);
      shader.setFloat(2, t);
      shader.setFloat(3, isDark ? 1.0 : 0.0);
      shader.setFloat(4, isMica ? 1.0 : 0.0);
      shader.setFloat(5, isWarm ? 1.0 : 0.0);
      shader.setFloat(6, ptr.dx);
      shader.setFloat(7, ptr.dy);
      canvas.drawRect(rect, Paint()..shader = shader);
      return;
    }

    // 2D Canvas 丝绸焦散回退（着色器首帧加载前及测试环境使用，视觉高度一致）
    final stops = isDark
        ? (isWarm
            ? const [Color(0xFF100E0D), Color(0xFF171412), Color(0xFF1D1714)]
            : const [Color(0xFF080A10), Color(0xFF0E1320), Color(0xFF121829)])
        : (isWarm
            ? const [Color(0xFFF6F2EA), Color(0xFFECE5D8), Color(0xFFE5DBCA)]
            : const [Color(0xFFEDF2F8), Color(0xFFE0E8F5), Color(0xFFD9E3F2)]);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.52, 1.0],
          colors: stops,
        ).createShader(rect),
    );

    final accent = isWarm
        ? const Color(0xFFD97757)
        : const Color(0xFF5B89D6);
    final shortSide = size.shortestSide;
    void drawOrb(Offset center, double radius, Color c) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [c, c.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    drawOrb(
      Offset(
        size.width * (0.30 + math.sin(t * 0.42) * 0.22 + ptr.dx * 0.06),
        size.height * (0.20 + math.cos(t * 0.34) * 0.16 - ptr.dy * 0.05),
      ),
      shortSide * 0.88,
      accent.withValues(alpha: isDark ? 0.28 : 0.22),
    );
    drawOrb(
      Offset(
        size.width * (0.72 + math.cos(t * 0.37) * 0.22 - ptr.dx * 0.05),
        size.height * (0.64 + math.sin(t * 0.45) * 0.18 + ptr.dy * 0.04),
      ),
      shortSide * 0.80,
      (isWarm ? const Color(0xFFF6BD60) : const Color(0xFF9B72CB))
          .withValues(alpha: isDark ? 0.22 : 0.18),
    );
  }

  @override
  bool shouldRepaint(_PrismWorldBackdropPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.atmosphere != atmosphere;
}

/// Obsidian Prism 标志性「切面顶高光 + 120fps 指尖四色棱镜追光边」绘制器
/// （直接移植 `prism-rim-canvas.js` 的 4 段光谱色带与近场裁剪策略，纯 2D Canvas 零卡顿）：
/// - 静态常驻：精致冷银/暖玉外框 + 顶部 1px 切面镜面高光（`--ag-cs-specular`）
/// - 指尖追光：手指触碰或划过距离卡片 <=180dp 时，边缘实时亮起四色棱镜光谱弧光 + 卡片内柔和镜面微光
class LiquidGlassRimPainter extends CustomPainter {
  LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.isWarm = false,
    this.strokeWidth = 1.0,
    this.intensity = 1.0,
    this.accentTint,
    this.resolveBox,
    this.enablePrismTrack = true,
  }) : super(
          repaint: (enablePrismTrack && resolveBox != null)
              ? Listenable.merge([
                  PrismPointerField.instance.globalPos,
                  PrismPointerField.instance.strength,
                ])
              : null,
        );

  final BorderRadius borderRadius;
  final bool isDark;
  final bool isWarm;
  final double strokeWidth;
  final double intensity;
  final Color? accentTint;
  final RenderBox? Function()? resolveBox;
  final bool enablePrismTrack;

  static const double _prismRadius = 175.0;

  List<Color> _prismColors() {
    // 收敛为 iOS 液态玻璃纯白镜面折射边 + 极淡环境色晕，去除刺眼彩虹光谱
    if (isWarm) {
      return isDark
          ? const [
              Color(0xD8FFF8F0),
              Color(0x88F0D2B4),
              Color(0x40D99B78),
              Color(0x00D99B78),
            ]
          : const [
              Color(0xD8FFFFFF),
              Color(0x70C25934),
              Color(0x28D97757),
              Color(0x00D97757),
            ];
    }
    return isDark
        ? const [
            Color(0xE0FFFFFF),
            Color(0x78B8D4FF),
            Color(0x36669DF6),
            Color(0x00669DF6),
          ]
        : const [
            Color(0xE0FFFFFF),
            Color(0x6693B4F5),
            Color(0x262563EB),
            Color(0x002563EB),
          ];
  }

  List<double> _prismStops() => const [0.0, 0.32, 0.68, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final outerRRect = borderRadius.toRRect(rect);
    final k = intensity.clamp(0.45, 1.35);

    // 1. 静态建筑级细边框（L1 内容卡极轻克制，L2 悬浮玻璃略清透）
    final borderScale = k < 0.8 ? 0.75 : 1.0;
    final baseBorderColor = isDark
        ? (isWarm
            ? Color.fromRGBO(245, 235, 220, 0.14 * borderScale)
            : Color.fromRGBO(218, 228, 255, 0.14 * borderScale))
        : (isWarm
            ? Color.fromRGBO(42, 32, 20, 0.10 * borderScale)
            : Color.fromRGBO(15, 23, 42, 0.09 * borderScale));
    canvas.drawRRect(
      outerRRect.deflate(0.45),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = baseBorderColor,
    );

    // 2. 方向性顶部 1px 镜面高光（模拟顶光折射：L2 悬浮玻璃清透锐利，L1 内容卡温润柔和）
    final topSpecular = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.28, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.22 * k).clamp(0.0, 0.34)),
                Colors.transparent,
                Colors.white.withValues(alpha: (0.04 * k).clamp(0.0, 0.08)),
              ]
            : [
                Colors.white.withValues(alpha: (0.90 * k).clamp(0.0, 0.96)),
                Colors.transparent,
                Colors.white.withValues(alpha: (0.24 * k).clamp(0.0, 0.36)),
              ],
      ).createShader(rect);
    canvas.drawRRect(outerRRect.deflate(1.0), topSpecular);

    // 3. Obsidian Prism 指尖 120fps 四色棱镜追光边（仅在近场 <=175dp 时绘制）
    if (!enablePrismTrack || resolveBox == null) return;
    final field = PrismPointerField.instance;
    final gPos = field.globalPos.value;
    final gStr = field.strength.value;
    if (gPos == null || gStr <= 0.008) return;

    final box = resolveBox!();
    if (box == null || !box.attached || !box.hasSize) return;

    final local = box.globalToLocal(gPos);
    final dx = math.max(0.0, math.max(-local.dx, local.dx - size.width));
    final dy = math.max(0.0, math.max(-local.dy, local.dy - size.height));
    final distOutside = math.sqrt(dx * dx + dy * dy);
    if (distOutside >= _prismRadius) return;

    final proximity = 1.0 - distOutside / _prismRadius;
    final effAlpha =
        (proximity * proximity * gStr * (isDark ? 0.94 : 0.84)).clamp(0.0, 1.0);
    if (effAlpha <= 0.01) return;

    // 3a. 卡片内柔和镜面微光（仅在手指进入卡片内部时轻柔泛起）
    if (distOutside < 24.0) {
      canvas.save();
      canvas.clipRRect(outerRRect);
      final washRadius = (size.shortestSide * 0.85).clamp(88.0, 180.0);
      final washColor = isWarm
          ? const Color(0xFFF0A37E)
          : const Color(0xFF669DF6);
      canvas.drawCircle(
        local,
        washRadius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              (isDark ? Colors.white : washColor)
                  .withValues(alpha: (isDark ? 0.09 : 0.075) * effAlpha),
              washColor.withValues(alpha: (isDark ? 0.04 : 0.03) * effAlpha),
              Colors.transparent,
            ],
            stops: const [0.0, 0.48, 1.0],
          ).createShader(Rect.fromCircle(center: local, radius: washRadius)),
      );
      canvas.restore();
    }

    // 3b. 招牌四色棱镜光谱描边（外柔光晕 + 1.55px 锐利光谱刀锋）
    final prismColors = _prismColors()
        .map((c) => c.withValues(alpha: c.a * effAlpha))
        .toList(growable: false);
    final prismShader = RadialGradient(
      colors: prismColors,
      stops: _prismStops(),
    ).createShader(Rect.fromCircle(center: local, radius: _prismRadius));

    final rimRRect = outerRRect.deflate(0.75);
    if (isDark) {
      canvas.drawRRect(
        rimRRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..shader = RadialGradient(
            colors: prismColors
                .map((c) => c.withValues(alpha: c.a * 0.34))
                .toList(growable: false),
            stops: _prismStops(),
          ).createShader(
            Rect.fromCircle(center: local, radius: _prismRadius * 1.12),
          ),
      );
    }
    canvas.drawRRect(
      rimRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isDark ? 1.5 : 1.6
        ..shader = prismShader,
    );
  }

  @override
  bool shouldRepaint(LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.isWarm != isWarm ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.intensity != intensity ||
      oldDelegate.accentTint != accentTint ||
      oldDelegate.enablePrismTrack != enablePrismTrack;
}

/// 通用 Obsidian Prism 熏黑曜石 / 晶曜晴空玻璃表面容器：
/// - `useBackdropBlur: true` 仅用于底部悬浮导航栏、弹层、弹窗、胶囊与地图浮层（稳定原生高斯磨砂）
/// - `useBackdropBlur: false` 用于长列表卡片（`TactileCard`），结合 172°/176° 切面光泽、3 阶接触+环境深影与 120fps 指尖四色棱镜追光边
class LiquidGlassSurface extends StatefulWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.color,
    this.useBackdropBlur = false,
    this.blurSigma = 20,
    this.showShadow = true,
    this.rimIntensity = 1.0,
    this.rimStrokeWidth = 1.0,
    this.pressed = false,
    this.enablePrismTrack = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final bool useBackdropBlur;
  final double blurSigma;
  final bool showShadow;
  final double rimIntensity;
  final double rimStrokeWidth;
  final bool pressed;
  final bool enablePrismTrack;

  @override
  State<LiquidGlassSurface> createState() => _LiquidGlassSurfaceState();
}

class _LiquidGlassSurfaceState extends State<LiquidGlassSurface> {
  final GlobalKey _boxKey = GlobalKey();

  RenderBox? _resolveBox() {
    final ro = _boxKey.currentContext?.findRenderObject();
    return ro is RenderBox ? ro : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;

    if (!glassActive) {
      final solidBase = widget.color ?? p.surface;
      final solidColor = widget.pressed
          ? Color.alphaBlend(
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
              solidBase,
            )
          : solidBase;
      return Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          color: solidColor,
          borderRadius: widget.borderRadius,
          border: isDark ? Border.all(color: p.border, width: 0.5) : null,
        ),
        child: widget.child,
      );
    }

    final baseTint =
        widget.color ?? (widget.useBackdropBlur ? p.glassFill : p.glassCardFill);
    final isFloatingGlass = widget.useBackdropBlur;
    // L2 悬浮层带明显光学顶光渐变；L1 内容卡采用克制温润渐变，按下时微亮反馈
    final topSheen = Color.alphaBlend(
      (isDark
              ? (p.isWarm ? const Color(0x16FFF8EC) : const Color(0x14FFFFFF))
              : Colors.white)
          .withValues(
        alpha: isDark
            ? (widget.pressed
                ? 0.13
                : (isFloatingGlass ? 0.10 : 0.045))
            : (widget.pressed
                ? 0.55
                : (isFloatingGlass ? 0.44 : 0.24)),
      ),
      baseTint,
    );
    final midTint = isDark
        ? baseTint
        : Color.alphaBlend(
            (p.isWarm ? const Color(0x12FAF6EE) : const Color(0x12F1F6FF)),
            baseTint,
          );
    final bottomTint = isDark
        ? Color.alphaBlend(
            (p.isWarm ? const Color(0x1C100F0D) : const Color(0x1C0A0B10)),
            baseTint,
          )
        : baseTint;

    Widget surface = CustomPaint(
      key: _boxKey,
      foregroundPainter: LiquidGlassRimPainter(
        borderRadius: widget.borderRadius,
        isDark: isDark,
        isWarm: p.isWarm,
        strokeWidth: widget.rimStrokeWidth,
        intensity:
            widget.pressed ? (widget.rimIntensity + 0.28) : widget.rimIntensity,
        accentTint: p.primary,
        resolveBox: _resolveBox,
        enablePrismTrack: widget.enablePrismTrack,
      ),
      child: Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          gradient: LinearGradient(
            begin: const Alignment(-0.2, -1.0),
            end: const Alignment(0.2, 1.0),
            stops: const [0.0, 0.42, 1.0],
            colors: [topSheen, midTint, bottomTint],
          ),
        ),
        child: widget.child,
      ),
    );

    if (widget.useBackdropBlur && widget.blurSigma > 0) {
      surface = ClipRRect(
        borderRadius: widget.borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            sigmaX: widget.blurSigma,
            sigmaY: widget.blurSigma,
          ),
          child: surface,
        ),
      );
    } else {
      surface = ClipRRect(
        borderRadius: widget.borderRadius,
        child: surface,
      );
    }

    if (!widget.showShadow) return surface;

    // 分层阴影：L1 内容卡极轻单层接触影保持清爽；L2 悬浮玻璃双层深影凸显飘浮层次
    final List<BoxShadow> shadows;
    if (!isFloatingGlass) {
      shadows = isDark
          ? const [
              BoxShadow(
                color: Color(0x42000000),
                blurRadius: 12,
                offset: Offset(0, 4),
                spreadRadius: -4,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x0D0F172A),
                blurRadius: 12,
                offset: Offset(0, 4),
                spreadRadius: -3,
              ),
            ];
    } else {
      shadows = isDark
          ? const [
              BoxShadow(
                color: Color(0x5A000000),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
              BoxShadow(
                color: Color(0x78000000),
                blurRadius: 28,
                offset: Offset(0, 12),
                spreadRadius: -6,
              ),
            ]
          : [
              const BoxShadow(
                color: Color(0x100F172A),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
              BoxShadow(
                color: p.glassShadow,
                blurRadius: 26,
                offset: const Offset(0, 10),
                spreadRadius: -5,
              ),
            ];
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        boxShadow: shadows,
      ),
      child: surface,
    );
  }
}

/// iOS 26 风格液态玻璃水滴胶囊徽章（L2 悬浮折射层）
/// - 通透 `BackdropFilter(sigma: 18)` + 水滴顶部弧面镜面高光 + 菲涅耳斜角折射棱边
/// - 可点击时附带 GPU 合成 `scale(0.95)` 微压弹性反馈与轻触觉反馈（尊重 Reduce Motion）
class LiquidGlassPill extends StatefulWidget {
  const LiquidGlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
    this.tintColor,
    this.onTap,
    this.showShadow = true,
    this.hitPadding = EdgeInsets.zero,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tintColor;
  final VoidCallback? onTap;
  final bool showShadow;

  /// 外扩透明点击热区（不改变视觉胶囊尺寸），便于 AppBar 等场景保证 44dp 触控区
  final EdgeInsetsGeometry hitPadding;

  @override
  State<LiquidGlassPill> createState() => _LiquidGlassPillState();
}

class _LiquidGlassPillState extends State<LiquidGlassPill> {
  static const Cubic _pressCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final mq = MediaQuery.maybeOf(context);
    final highContrast = mq?.highContrast ?? false;
    final reduceMotion = mq?.disableAnimations ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final pillRadius = BorderRadius.circular(99);
    final tint = widget.tintColor ?? p.primary;

    final Widget pill;
    if (!glassActive) {
      final base = widget.tintColor ?? p.primarySoft;
      pill = Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          color: _pressed
              ? Color.alphaBlend(
                  (isDark ? Colors.white : Colors.black)
                      .withValues(alpha: 0.06),
                  base,
                )
              : base,
          borderRadius: pillRadius,
          border: Border.all(
            color: tint.withValues(alpha: isDark ? 0.24 : 0.16),
            width: 0.75,
          ),
        ),
        child: widget.child,
      );
    } else {
      // 清透水滴底色：比 L1 卡片更通透，真正透出后方流光氛围背板并承载菲涅耳玻璃折射
      final clearBase = isDark
          ? (p.isWarm ? const Color(0x4628231E) : const Color(0x42182236))
          : (p.isWarm ? const Color(0x88FFFDF9) : const Color(0x84FFFFFF));
      final glassTint = Color.alphaBlend(
        tint.withValues(
          alpha: isDark
              ? (_pressed ? 0.24 : 0.15)
              : (_pressed ? 0.14 : 0.08),
        ),
        clearBase,
      );

      pill = LiquidGlassSurface(
        borderRadius: pillRadius,
        padding: EdgeInsets.zero,
        useBackdropBlur: true,
        blurSigma: 18,
        showShadow: widget.showShadow,
        rimIntensity: 1.18,
        rimStrokeWidth: 0.8,
        pressed: _pressed,
        enablePrismTrack: false,
        color: glassTint,
        child: CustomPaint(
          foregroundPainter: _LiquidGlassPillOpticsPainter(
            isDark: isDark,
            isWarm: p.isWarm,
            tint: tint,
            pressed: _pressed,
          ),
          child: Padding(
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      );
    }

    if (widget.onTap == null) return pill;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap!();
        },
        child: Padding(
          padding: widget.hitPadding,
          child: AnimatedScale(
            scale: (_pressed && !reduceMotion) ? 0.95 : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 150),
            curve: _pressCurve,
            child: pill,
          ),
        ),
      ),
    );
  }
}

/// 液态玻璃水滴胶囊专用光学镀膜绘制器：
/// - 顶部弧面镜面高光（模拟液滴凸面顶光折射）
/// - 底部环境微光回弹（Caustic Bounce）
/// - 左上至右下斜角菲涅耳亮银折射棱边
class _LiquidGlassPillOpticsPainter extends CustomPainter {
  const _LiquidGlassPillOpticsPainter({
    required this.isDark,
    required this.isWarm,
    required this.tint,
    required this.pressed,
  });

  final bool isDark;
  final bool isWarm;
  final Color tint;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.height / 2);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    // 1. 顶部水滴弧面镜面高光 + 底部极淡折射回光
    canvas.save();
    canvas.clipRRect(rrect);

    final topCrownRect = Rect.fromLTWH(
      0,
      0,
      size.width,
      size.height * 0.56,
    );
    canvas.drawRect(
      topCrownRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.45, 1.0],
          colors: isDark
              ? [
                  (isWarm ? const Color(0xFFFFF7EC) : Colors.white)
                      .withValues(alpha: pressed ? 0.24 : 0.16),
                  Colors.white.withValues(alpha: pressed ? 0.06 : 0.035),
                  Colors.transparent,
                ]
              : [
                  Colors.white.withValues(alpha: pressed ? 0.80 : 0.66),
                  Colors.white.withValues(alpha: 0.16),
                  Colors.transparent,
                ],
        ).createShader(topCrownRect),
    );

    final bottomCausticRect = Rect.fromLTWH(
      0,
      size.height * 0.58,
      size.width,
      size.height * 0.42,
    );
    canvas.drawRect(
      bottomCausticRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            tint.withValues(alpha: isDark ? 0.18 : 0.09),
            Colors.transparent,
          ],
        ).createShader(bottomCausticRect),
    );
    canvas.restore();

    // 2. 菲涅耳斜角玻璃棱边（左上主折射高光 -> 中段清透 -> 右下二次回光）
    final specularHighlight = isWarm ? const Color(0xFFFFF6EA) : Colors.white;
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..shader = LinearGradient(
        begin: const Alignment(-0.85, -1.0),
        end: const Alignment(0.85, 1.0),
        stops: const [0.0, 0.34, 0.68, 1.0],
        colors: isDark
            ? [
                specularHighlight.withValues(alpha: pressed ? 0.68 : 0.52),
                tint.withValues(alpha: 0.22),
                specularHighlight.withValues(alpha: 0.09),
                specularHighlight.withValues(alpha: pressed ? 0.38 : 0.26),
              ]
            : [
                Colors.white.withValues(alpha: 0.98),
                tint.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.52),
                Colors.white.withValues(alpha: 0.86),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.55), rimPaint);
  }

  @override
  bool shouldRepaint(_LiquidGlassPillOpticsPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.isWarm != isWarm ||
      oldDelegate.tint != tint ||
      oldDelegate.pressed != pressed;
}

/// Obsidian Prism 风格毛玻璃弹窗外壳
class LiquidGlassDialog extends StatelessWidget {
  const LiquidGlassDialog({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.padding = const EdgeInsets.fromLTRB(20, 22, 20, 18),
    this.insetPadding =
        const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final radius = BorderRadius.circular(borderRadius);

    if (!glassActive) {
      return Dialog(
        backgroundColor: p.surface,
        insetPadding: insetPadding,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: isDark
              ? BorderSide(color: p.border, width: 0.5)
              : BorderSide.none,
        ),
        child: Padding(padding: padding, child: child),
      );
    }

    final fill = isDark
        ? (p.isWarm ? const Color(0xCC1A1917) : const Color(0xCC12141E))
        : (p.isWarm ? const Color(0xD9FFFDF9) : const Color(0xD9FFFFFF));
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: LiquidGlassSurface(
        borderRadius: radius,
        padding: padding,
        color: fill,
        useBackdropBlur: true,
        blurSigma: 22,
        showShadow: true,
        rimIntensity: 1.15,
        rimStrokeWidth: 1.05,
        enablePrismTrack: false,
        child: child,
      ),
    );
  }
}
