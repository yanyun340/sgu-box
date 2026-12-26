import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../motion/liquid_glass_physics.dart';
import '../theme/app_theme.dart';

/// 液态玻璃控件着色器共享加载器（懒加载 + 失败自动 2D Canvas 降级）。
///
/// 物理弹簧与光学方程源自 MIT 开源项目 `bilalgursen/liquid-glass`
/// (Copyright (c) 2026 Bilal Abdullah Gürşen, MIT License)。
class LiquidGlassShaderBank {
  LiquidGlassShaderBank._();

  static final LiquidGlassShaderBank instance = LiquidGlassShaderBank._();

  ui.FragmentProgram? _controlProgram;
  ui.FragmentProgram? _lensProgram;
  ui.FragmentProgram? _dockProgram;
  bool _loadingControl = false;
  bool _loadingLens = false;
  bool _loadingDock = false;

  final ValueNotifier<bool> controlReady = ValueNotifier<bool>(false);
  final ValueNotifier<bool> lensReady = ValueNotifier<bool>(false);
  final ValueNotifier<bool> dockReady = ValueNotifier<bool>(false);

  ui.FragmentProgram? get controlProgram => _controlProgram;
  ui.FragmentProgram? get lensProgram => _lensProgram;
  ui.FragmentProgram? get dockProgram => _dockProgram;

  Future<void> warmUpControlShader() async {
    if (_controlProgram != null || _loadingControl) return;
    _loadingControl = true;
    try {
      _controlProgram = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_control.frag',
      );
      controlReady.value = true;
    } catch (_) {
      // 测试环境或不支持 FragmentProgram 时静默降级为 2D Canvas 渲染
    } finally {
      _loadingControl = false;
    }
  }

  Future<void> warmUpLensShader() async {
    if (_lensProgram != null || _loadingLens) return;
    _loadingLens = true;
    try {
      _lensProgram = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_lens.frag',
      );
      lensReady.value = true;
    } catch (_) {
      // 非 Impeller 或测试环境静默回退
    } finally {
      _loadingLens = false;
    }
  }

  Future<void> warmUpDockShader() async {
    if (_dockProgram != null || _loadingDock) return;
    _loadingDock = true;
    try {
      _dockProgram = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_dock.frag',
      );
      dockReady.value = true;
    } catch (_) {
      // 非 Impeller、Web 或测试环境静默回退至普通毛玻璃
    } finally {
      _loadingDock = false;
    }
  }
}

/// 液态玻璃滑块：
/// - 静置时为克制温润的纯白磨砂胶囊；
/// - 按住或拖动时通过非对称阻尼弹簧弹性展开为高通透宽透镜，实时折射弯折下方轨道并附带微色散与速度拉伸；
/// - 由 `ValueNotifier` 驱动 `CustomPainter`（120Hz 0 Widget 重建，缓存复用 `FragmentShader`），静止后 0fps 停转；
/// - 关闭液态玻璃或高对比度模式下自动回退为标准 `Slider`。
class LiquidGlassSlider extends StatefulWidget {
  const LiquidGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.activeColor,
    this.semanticLabel,
    this.height = 44.0,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final Color? activeColor;
  final String? semanticLabel;
  final double height;

  @override
  State<LiquidGlassSlider> createState() => _LiquidGlassSliderState();
}

class _LiquidGlassSliderState extends State<LiquidGlassSlider>
    with SingleTickerProviderStateMixin {
  static const double _trackUnits = 32.0;
  static const double _restW = 132.0;
  static const double _restH = 68.0;
  static const double _lensW = 220.0;
  static const double _lensH = 98.0;
  static const double _pressLead = 16.0;
  static const double _trackHeightPx = 8.5;
  static const double _unit = _trackHeightPx / _trackUnits;
  static const double _sidePad = 14.0;
  static const double _overflowY = 10.0;

  late final Ticker _ticker;
  late final LiquidGlassSpring _valueSpring;
  final LiquidGlassSpring _pressSpring = LiquidGlassSpring(0.0);
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);
  late final Listenable _repaintListenable;

  ui.FragmentShader? _cachedShader;
  double _stretch = 0.0;
  bool _pressed = false;
  bool _dragging = false;
  bool _reduceMotion = false;
  bool _glassActive = true;
  Duration? _lastTick;
  double _trackLengthPx = 200.0;
  double _lastFraction = 0.0;
  bool _hitEdgeHaptic = false;

  double get _fraction {
    if (widget.max <= widget.min) return 0.0;
    return saturate((widget.value - widget.min) / (widget.max - widget.min));
  }

  @override
  void initState() {
    super.initState();
    LiquidGlassShaderBank.instance.warmUpControlShader();
    _lastFraction = _fraction;
    _valueSpring = LiquidGlassSpring(_lastFraction);
    _ticker = createTicker(_onTick);
    _repaintListenable = Listenable.merge([
      _paintTick,
      LiquidGlassShaderBank.instance.controlReady,
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mq = MediaQuery.maybeOf(context);
    final p = context.palette;
    final nextReduce = mq?.disableAnimations ?? false;
    final nextGlass = p.liquidGlassEnabled && !(mq?.highContrast ?? false);
    _reduceMotion = nextReduce;
    _glassActive = nextGlass;
    if (!_glassActive || _reduceMotion) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastTick = null;
      }
      _valueSpring.reset(_fraction);
      _pressSpring.reset(0.0);
      _stretch = 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onChanged == null && (_pressed || _dragging)) {
      _pressed = false;
      _dragging = false;
    }
    final nextFrac = _fraction;
    if ((nextFrac - _lastFraction).abs() > 1e-5) {
      _lastFraction = nextFrac;
      _wakeTicker(notifySync: false);
    } else if (widget.onChanged == null && _pressSpring.x > 1e-4) {
      _wakeTicker(notifySync: false);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _paintTick.dispose();
    _cachedShader?.dispose();
    super.dispose();
  }

  ui.FragmentShader? _acquireShader() {
    if (_cachedShader != null) return _cachedShader;
    final program = LiquidGlassShaderBank.instance.controlProgram;
    if (program == null) return null;
    _cachedShader = program.fragmentShader();
    return _cachedShader;
  }

  void _wakeTicker({bool notifySync = true}) {
    if (!mounted || !_glassActive) return;
    if (_reduceMotion) {
      _valueSpring.reset(_fraction);
      _pressSpring.reset(0.0);
      _stretch = 0.0;
      if (_ticker.isActive) {
        _ticker.stop();
        _lastTick = null;
      }
      if (notifySync) {
        _paintTick.value++;
      }
      return;
    }
    if (!_ticker.isActive) {
      _lastTick = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == null
        ? (1.0 / 60.0)
        : ((elapsed - _lastTick!).inMicroseconds / 1e6).clamp(0.001, 1.0 / 30.0);
    _lastTick = elapsed;

    final lengthUnits = math.max(_trackLengthPx / _unit, 1.0);
    final moving = _valueSpring.step(
      _fraction,
      LiquidGlassSpringPresets.sliderTrackOmega,
      LiquidGlassSpringPresets.sliderTrackZeta,
      dt,
    );
    final speed = _valueSpring.v * lengthUnits;
    final targetStretch = (speed * 8.5e-5).clamp(-0.045, 0.045);
    _stretch += (targetStretch - _stretch) * math.min(1.0, dt * 18.0);
    if (_stretch.abs() < 1e-4 && !moving) _stretch = 0.0;

    final openTarget = _pressed ? 1.0 : 0.0;
    final pressing = _pressSpring.step(
      openTarget,
      _pressed
          ? LiquidGlassSpringPresets.pressOpenOmega
          : LiquidGlassSpringPresets.pressCloseOmega,
      _pressed
          ? LiquidGlassSpringPresets.pressOpenZeta
          : LiquidGlassSpringPresets.pressCloseZeta,
      dt,
    );

    _paintTick.value++;
    if (!moving && !pressing && _stretch.abs() < 1e-4) {
      _ticker.stop();
      _lastTick = null;
    }
  }

  double _quantize(double frac) {
    final clamped = saturate(frac);
    final divs = widget.divisions;
    final snapped = (divs != null && divs > 0)
        ? (clamped * divs).round() / divs
        : clamped;
    return widget.min + snapped * (widget.max - widget.min);
  }

  void _emitFromLocalDx(double localDx, {bool initialTap = false}) {
    final cb = widget.onChanged;
    if (cb == null || _trackLengthPx <= 0) return;
    final frac = saturate((localDx - _sidePad) / _trackLengthPx);
    final nextVal = _quantize(frac);

    final atEdge = frac <= 0.001 || frac >= 0.999;
    if (atEdge && !_hitEdgeHaptic && !initialTap) {
      _hitEdgeHaptic = true;
      HapticFeedback.selectionClick();
    } else if (!atEdge) {
      _hitEdgeHaptic = false;
    }

    if ((nextVal - widget.value).abs() > 1e-6) {
      cb(nextVal);
    }
  }

  void _onDragStart(double localDx) {
    if (widget.onChanged == null) return;
    _dragging = true;
    _pressed = true;
    _hitEdgeHaptic = false;
    HapticFeedback.selectionClick();
    _emitFromLocalDx(localDx, initialTap: true);
    _wakeTicker();
  }

  void _onDragUpdate(double localDx) {
    if (widget.onChanged == null) return;
    if (!_pressed) _pressed = true;
    _emitFromLocalDx(localDx);
    _wakeTicker();
  }

  void _onDragEnd() {
    _dragging = false;
    if (!_pressed) return;
    _pressed = false;
    _hitEdgeHaptic = false;
    _wakeTicker();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final enabled = widget.onChanged != null;

    if (!_glassActive) {
      return Semantics(
        label: widget.semanticLabel,
        child: Slider(
          value: widget.value.clamp(widget.min, widget.max),
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          activeColor: widget.activeColor,
          onChanged: widget.onChanged,
        ),
      );
    }

    final accent = widget.activeColor ?? p.primary;
    final trackCol = isDark
        ? (p.isWarm ? const Color(0xFF3A3631) : const Color(0xFF343742))
        : (p.isWarm ? const Color(0xFFDAD3C6) : const Color(0xFFC8CCD4));
    final step = widget.divisions != null && widget.divisions! > 0
        ? (widget.max - widget.min) / widget.divisions!
        : (widget.max - widget.min) * 0.05;
    final incVal = (widget.value + step).clamp(widget.min, widget.max);
    final decVal = (widget.value - step).clamp(widget.min, widget.max);

    return Semantics(
      slider: true,
      enabled: enabled,
      label: widget.semanticLabel,
      value: widget.value.toStringAsFixed(2),
      increasedValue: incVal.toStringAsFixed(2),
      decreasedValue: decVal.toStringAsFixed(2),
      onIncrease: enabled ? () => widget.onChanged!(incVal) : null,
      onDecrease: enabled ? () => widget.onChanged!(decVal) : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final totalW = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 240.0;
            _trackLengthPx = math.max(totalW - _sidePad * 2, 24.0);
            final paintH = widget.height + _overflowY * 2;
            final centerY = paintH / 2.0;

            return SizedBox(
              height: widget.height,
              width: totalW,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 仅在水平拖动竞技胜出或确认点击抬起时提交数值，避免 BottomSheet 竖滑关窗误改数值
                onTapDown: enabled
                    ? (_) {
                        _pressed = true;
                        _wakeTicker();
                      }
                    : null,
                onTapUp: enabled
                    ? (d) {
                        if (!_dragging) {
                          HapticFeedback.selectionClick();
                          _emitFromLocalDx(d.localPosition.dx, initialTap: true);
                        }
                        _pressed = false;
                        _wakeTicker();
                      }
                    : null,
                onTapCancel: enabled
                    ? () {
                        if (!_dragging && _pressed) {
                          _pressed = false;
                          _wakeTicker();
                        }
                      }
                    : null,
                onHorizontalDragStart:
                    enabled ? (d) => _onDragStart(d.localPosition.dx) : null,
                onHorizontalDragUpdate:
                    enabled ? (d) => _onDragUpdate(d.localPosition.dx) : null,
                onHorizontalDragEnd: enabled ? (_) => _onDragEnd() : null,
                onHorizontalDragCancel: enabled ? _onDragEnd : null,
                child: OverflowBox(
                  minWidth: totalW,
                  maxWidth: totalW,
                  minHeight: paintH,
                  maxHeight: paintH,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size(totalW, paintH),
                      painter: _LiquidGlassControlPainter(
                        repaint: _repaintListenable,
                        shaderResolver: _acquireShader,
                        unit: _unit,
                        trackColor: trackCol,
                        accentColor: accent,
                        isDark: isDark,
                        stateValue: _fraction,
                        frameBuilder: () {
                          final lengthUnits = _trackLengthPx / _unit;
                          final pressVal =
                              _reduceMotion ? 0.0 : _pressSpring.x;
                          final lens = computePressedLens(
                            press: pressVal,
                            restW: _restW,
                            restH: _restH,
                            lensW: _lensW,
                            lensH: _lensH,
                            frostAtRest: 1.0,
                          );
                          final pc = saturate(pressVal);
                          final inset = lens.hx * (1.0 - 0.44 * pc);
                          final centerUnits =
                              (_valueSpring.x * lengthUnits - _pressLead * pc)
                                  .clamp(
                            inset,
                            math.max(inset, lengthUnits - inset),
                          );
                          return _ControlPaintFrame(
                            trackRect: Rect.fromLTWH(
                              _sidePad,
                              centerY,
                              _trackLengthPx,
                              _trackHeightPx,
                            ),
                            fillEndPx:
                                _sidePad + _valueSpring.x * _trackLengthPx,
                            fillOpacity: 1.0,
                            centerPx: Offset(
                              _sidePad + centerUnits * _unit,
                              centerY,
                            ),
                            lens: lens,
                            stretchX: 1.0 + _stretch.abs(),
                            stretchY: 1.0 - _stretch.abs() * 0.45,
                            shiftXPx: _stretch * -44.0 * _unit,
                            pressedGlow: pc,
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 液态玻璃开关（iOS 26 风格）：
/// - 静置为紧凑纯白胶囊；点击、按住拖动或轻甩穿越轨道时弹性膨胀为全透明宽透镜折射绿/蓝底轨；
/// - 提供 44dp 高无障碍点击热区与 `Semantics(onTap)`，由 `ValueNotifier` 驱动零 Widget 重建，静止 0fps；
/// - 关闭液态玻璃或高对比度模式下自动回退为标准 `Switch.adaptive`。
class LiquidGlassSwitch extends StatefulWidget {
  const LiquidGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final String? semanticLabel;

  @override
  State<LiquidGlassSwitch> createState() => _LiquidGlassSwitchState();
}

class _LiquidGlassSwitchState extends State<LiquidGlassSwitch>
    with SingleTickerProviderStateMixin {
  static const double _trackWUnits = 137.0;
  static const double _trackHUnits = 60.0;
  static const double _knobWUnits = 81.0;
  static const double _knobHUnits = 51.0;
  static const double _padUnits = (_trackHUnits - _knobHUnits) / 2.0;
  static const double _travelUnits = _trackWUnits - _knobWUnits - _padUnits * 2.0;
  // 控制展开后右侧外溢 <= 13dp，避免在 TactileCard(padding: 16dp) 内被 ClipRRect 裁切
  static const double _lensScale = 1.36;

  static const double _trackH = 30.0;
  static const double _unit = _trackH / _trackHUnits;
  static const double _layoutW = _trackWUnits * _unit;
  static const double _hitHeight = 44.0;
  static const double _overflowX = 12.0;
  static const double _overflowY = 12.0;

  static final LiquidGlassOptics _switchOptics = () {
    final k = (_knobHUnits * _lensScale) / 120.0;
    final base = LiquidGlassOptics.sliderDefaults.scaled(k);
    return LiquidGlassOptics(
      refraction: 24.0,
      restRefraction: base.restRefraction,
      bevelWidth: base.bevelWidth,
      cornerRadius: 999.0,
      dispersion: base.dispersion,
      rimIntensity: base.rimIntensity,
      topReflection: base.topReflection,
      innerShading: base.innerShading,
      causticStrength: base.causticStrength,
      shadowOpacity: base.shadowOpacity,
      shadowSoftness: base.shadowSoftness,
      shadowOffset: base.shadowOffset,
    );
  }();

  late final Ticker _ticker;
  late final LiquidGlassSpring _posSpring;
  final LiquidGlassSpring _pressSpring = LiquidGlassSpring(0.0);
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);
  late final Listenable _repaintListenable;

  ui.FragmentShader? _cachedShader;
  double _stretch = 0.0;
  bool _pressed = false;
  bool _reduceMotion = false;
  bool _glassActive = true;
  double? _dragPos;
  double _dragDownLocalX = 0.0;
  double _dragStartPos = 0.0;
  bool _dragMoved = false;
  Duration? _lastTick;

  @override
  void initState() {
    super.initState();
    LiquidGlassShaderBank.instance.warmUpControlShader();
    _posSpring = LiquidGlassSpring(widget.value ? 1.0 : 0.0);
    _ticker = createTicker(_onTick);
    _repaintListenable = Listenable.merge([
      _paintTick,
      LiquidGlassShaderBank.instance.controlReady,
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mq = MediaQuery.maybeOf(context);
    final p = context.palette;
    _reduceMotion = mq?.disableAnimations ?? false;
    _glassActive = p.liquidGlassEnabled && !(mq?.highContrast ?? false);
    if (!_glassActive || _reduceMotion) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastTick = null;
      }
      _posSpring.reset(_dragPos ?? (widget.value ? 1.0 : 0.0));
      _pressSpring.reset(0.0);
      _stretch = 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onChanged == null && (_pressed || _dragPos != null)) {
      _pressed = false;
      _dragPos = null;
    }
    if (oldWidget.value != widget.value) {
      _wakeTicker(notifySync: false);
    } else if (widget.onChanged == null && _pressSpring.x > 1e-4) {
      _wakeTicker(notifySync: false);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _paintTick.dispose();
    _cachedShader?.dispose();
    super.dispose();
  }

  ui.FragmentShader? _acquireShader() {
    if (_cachedShader != null) return _cachedShader;
    final program = LiquidGlassShaderBank.instance.controlProgram;
    if (program == null) return null;
    _cachedShader = program.fragmentShader();
    return _cachedShader;
  }

  void _wakeTicker({bool notifySync = true}) {
    if (!mounted || !_glassActive) return;
    if (_reduceMotion) {
      _posSpring.reset(_dragPos ?? (widget.value ? 1.0 : 0.0));
      _pressSpring.reset(0.0);
      _stretch = 0.0;
      if (_ticker.isActive) {
        _ticker.stop();
        _lastTick = null;
      }
      if (notifySync) {
        _paintTick.value++;
      }
      return;
    }
    if (!_ticker.isActive) {
      _lastTick = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == null
        ? (1.0 / 60.0)
        : ((elapsed - _lastTick!).inMicroseconds / 1e6).clamp(0.001, 1.0 / 30.0);
    _lastTick = elapsed;

    final target = _dragPos ?? (widget.value ? 1.0 : 0.0);
    final travelling = _dragPos == null && (_posSpring.x - target).abs() > 0.08;
    final moving = _dragPos != null
        ? _posSpring.step(
            target,
            LiquidGlassSpringPresets.dragOmega,
            LiquidGlassSpringPresets.dragZeta,
            dt,
          )
        : _posSpring.step(
            target,
            LiquidGlassSpringPresets.switchToggleOmega,
            LiquidGlassSpringPresets.switchToggleZeta,
            dt,
          );
    if (_posSpring.x < 0.0) {
      _posSpring.x = 0.0;
      if (_posSpring.v < 0.0) _posSpring.v = 0.0;
    } else if (_posSpring.x > 1.0) {
      _posSpring.x = 1.0;
      if (_posSpring.v > 0.0) _posSpring.v = 0.0;
    }

    final targetStretch = (_posSpring.v * 0.007).clamp(-0.04, 0.04);
    _stretch += (targetStretch - _stretch) * math.min(1.0, dt * 18.0);
    if (_stretch.abs() < 1e-4 && !moving) _stretch = 0.0;

    final openLens = _pressed || travelling;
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

    _paintTick.value++;
    if (!moving && !pressing && _stretch.abs() < 1e-4) {
      _ticker.stop();
      _lastTick = null;
    }
  }

  void _commitValue(bool next) {
    final cb = widget.onChanged;
    if (cb == null) return;
    HapticFeedback.selectionClick();
    if (next != widget.value) {
      cb(next);
    }
  }

  void _handleToggleTap() {
    _pressed = false;
    _commitValue(!widget.value);
    _wakeTicker();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final enabled = widget.onChanged != null;

    if (!_glassActive) {
      return Semantics(
        label: widget.semanticLabel,
        child: Switch.adaptive(
          value: widget.value,
          activeTrackColor: widget.activeColor,
          onChanged: widget.onChanged,
        ),
      );
    }

    final accent = widget.activeColor ?? p.primary;
    final trackCol = isDark
        ? (p.isWarm ? const Color(0xFF3A3631) : const Color(0xFF343742))
        : (p.isWarm ? const Color(0xFFDAD3C6) : const Color(0xFFC8CCD4));

    final paintW = _layoutW + _overflowX * 2;
    final paintH = _trackH + _overflowY * 2;
    final centerY = paintH / 2.0;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? _handleToggleTap : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: SizedBox(
          width: _layoutW,
          height: _hitHeight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled
                ? (_) {
                    _pressed = true;
                    _wakeTicker();
                  }
                : null,
            onTap: enabled ? _handleToggleTap : null,
            onTapCancel: enabled
                ? () {
                    if (_dragPos == null && _pressed) {
                      _pressed = false;
                      _wakeTicker();
                    }
                  }
                : null,
            onHorizontalDragDown: enabled
                ? (d) {
                    _dragDownLocalX = d.localPosition.dx;
                    _dragStartPos = widget.value ? 1.0 : 0.0;
                    _dragMoved = false;
                  }
                : null,
            onHorizontalDragStart: enabled
                ? (d) {
                    _pressed = true;
                    final dx = d.localPosition.dx - _dragDownLocalX;
                    _dragMoved = dx.abs() >= 2.0;
                    _dragPos = saturate(
                      _dragStartPos + dx / (_travelUnits * _unit),
                    );
                    _wakeTicker();
                  }
                : null,
            onHorizontalDragUpdate: enabled
                ? (d) {
                    final dx = d.localPosition.dx - _dragDownLocalX;
                    if (dx.abs() >= 2.0) _dragMoved = true;
                    _dragPos = saturate(
                      _dragStartPos + dx / (_travelUnits * _unit),
                    );
                    _wakeTicker();
                  }
                : null,
            onHorizontalDragEnd: enabled
                ? (d) {
                    _pressed = false;
                    final vx = d.velocity.pixelsPerSecond.dx / 1000.0;
                    final pos = _dragPos ?? (widget.value ? 1.0 : 0.0);
                    final bool next;
                    if (vx.abs() >= 0.11) {
                      next = vx > 0;
                    } else if (_dragMoved) {
                      next = pos > 0.5;
                    } else {
                      next = widget.value;
                    }
                    _dragPos = null;
                    _commitValue(next);
                    _wakeTicker();
                  }
                : null,
            onHorizontalDragCancel: enabled
                ? () {
                    _pressed = false;
                    _dragPos = null;
                    _wakeTicker();
                  }
                : null,
            child: Center(
              child: OverflowBox(
                minWidth: paintW,
                maxWidth: paintW,
                minHeight: paintH,
                maxHeight: paintH,
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(paintW, paintH),
                    painter: _LiquidGlassControlPainter(
                      repaint: _repaintListenable,
                      shaderResolver: _acquireShader,
                      unit: _unit,
                      trackColor: trackCol,
                      accentColor: accent,
                      isDark: isDark,
                      stateValue: widget.value ? 1.0 : 0.0,
                      frameBuilder: () {
                        final pressVal = _reduceMotion ? 0.0 : _pressSpring.x;
                        final lens = computePressedLens(
                          press: pressVal,
                          restW: _knobWUnits,
                          restH: _knobHUnits,
                          lensW: _knobWUnits * _lensScale,
                          lensH: _knobHUnits * _lensScale,
                          frostAtRest: 1.0,
                          optics: _switchOptics,
                        );
                        final centerXUnits = _padUnits +
                            _knobWUnits / 2.0 +
                            _posSpring.x * _travelUnits;
                        return _ControlPaintFrame(
                          trackRect: Rect.fromLTWH(
                            _overflowX,
                            centerY,
                            _layoutW,
                            _trackH,
                          ),
                          fillEndPx: _overflowX + _layoutW,
                          fillOpacity: saturate(_posSpring.x),
                          centerPx: Offset(
                            _overflowX + centerXUnits * _unit,
                            centerY,
                          ),
                          lens: lens,
                          stretchX: 1.0 + _stretch.abs(),
                          stretchY: 1.0 - _stretch.abs() * 0.45,
                          shiftXPx: 0.0,
                          pressedGlow: saturate(pressVal),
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
    );
  }
}

class _ControlPaintFrame {
  const _ControlPaintFrame({
    required this.trackRect,
    required this.fillEndPx,
    required this.fillOpacity,
    required this.centerPx,
    required this.lens,
    required this.stretchX,
    required this.stretchY,
    required this.shiftXPx,
    required this.pressedGlow,
  });

  final Rect trackRect;
  final double fillEndPx;
  final double fillOpacity;
  final Offset centerPx;
  final PressedLensMetrics lens;
  final double stretchX;
  final double stretchY;
  final double shiftXPx;
  final double pressedGlow;
}

class _LiquidGlassControlPainter extends CustomPainter {
  _LiquidGlassControlPainter({
    required Listenable repaint,
    required this.shaderResolver,
    required this.unit,
    required this.trackColor,
    required this.accentColor,
    required this.isDark,
    required this.stateValue,
    required this.frameBuilder,
  }) : super(repaint: repaint);

  final ui.FragmentShader? Function() shaderResolver;
  final double unit;
  final Color trackColor;
  final Color accentColor;
  final bool isDark;
  final double stateValue;
  final _ControlPaintFrame Function() frameBuilder;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final f = frameBuilder();

    final shader = shaderResolver();
    if (shader != null) {
      shader.setFloat(0, size.width);
      shader.setFloat(1, size.height);
      shader.setFloat(2, unit);
      shader.setFloat(3, f.trackRect.left);
      shader.setFloat(4, f.trackRect.top); // 已作为垂直中心传入
      shader.setFloat(5, f.trackRect.width);
      shader.setFloat(6, f.trackRect.height);
      shader.setFloat(7, f.fillEndPx);
      shader.setFloat(8, f.fillOpacity);
      shader.setFloat(9, trackColor.r);
      shader.setFloat(10, trackColor.g);
      shader.setFloat(11, trackColor.b);
      shader.setFloat(12, accentColor.r);
      shader.setFloat(13, accentColor.g);
      shader.setFloat(14, accentColor.b);
      shader.setFloat(15, f.centerPx.dx);
      shader.setFloat(16, f.centerPx.dy);
      shader.setFloat(17, f.lens.hx * unit);
      shader.setFloat(18, f.lens.hy * unit);
      shader.setFloat(19, f.stretchX);
      shader.setFloat(20, f.stretchY);
      shader.setFloat(21, f.shiftXPx);
      shader.setFloat(22, f.lens.radius * unit);
      shader.setFloat(23, f.lens.bevel * unit);
      shader.setFloat(24, f.lens.refract * unit);
      shader.setFloat(25, f.lens.disp);
      shader.setFloat(26, f.lens.frost);
      shader.setFloat(27, f.lens.rim);
      shader.setFloat(28, f.lens.inner);
      shader.setFloat(29, f.lens.topRefl);
      shader.setFloat(30, f.lens.caustic);
      shader.setFloat(31, f.lens.shadowOpacity);
      shader.setFloat(32, f.lens.shadowSoftness * unit);
      shader.setFloat(33, f.lens.shadowOffset * unit);
      shader.setFloat(34, isDark ? 1.0 : 0.0);
      shader.setFloat(35, f.pressedGlow);

      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      return;
    }

    // 2D Canvas 降级绘制（用于无 FragmentProgram 的单测或旧 GPU）
    final trackR = Radius.circular(f.trackRect.height / 2.0);
    final trackBox = Rect.fromLTWH(
      f.trackRect.left,
      f.trackRect.top - f.trackRect.height / 2.0,
      f.trackRect.width,
      f.trackRect.height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackBox, trackR),
      Paint()..color = trackColor,
    );
    if (f.fillOpacity > 0.001 && f.fillEndPx > f.trackRect.left) {
      final fillW = (f.fillEndPx - f.trackRect.left)
          .clamp(f.trackRect.height, f.trackRect.width);
      final fillBox = Rect.fromLTWH(
        f.trackRect.left,
        f.trackRect.top - f.trackRect.height / 2.0,
        fillW,
        f.trackRect.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(fillBox, trackR),
        Paint()..color = accentColor.withValues(alpha: f.fillOpacity),
      );
    }

    final hx = f.lens.hx * unit * f.stretchX;
    final hy = f.lens.hy * unit * f.stretchY;
    final lensRect = Rect.fromCenter(
      center: f.centerPx,
      width: hx * 2.0,
      height: hy * 2.0,
    );
    final rrect = RRect.fromRectAndRadius(
      lensRect,
      Radius.circular(math.min(f.lens.radius * unit, math.min(hx, hy))),
    );

    canvas.drawRRect(
      rrect.shift(const Offset(0, 2)),
      Paint()
        ..color = Colors.black.withValues(alpha: isDark ? 0.30 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    final clearFill = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.36);
    final fillColor = Color.lerp(clearFill, Colors.white, f.lens.frost)!;
    canvas.drawRRect(rrect, Paint()..color = fillColor);
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: isDark ? 0.55 : 0.90),
    );
  }

  @override
  bool shouldRepaint(_LiquidGlassControlPainter old) =>
      old.unit != unit ||
      old.trackColor != trackColor ||
      old.accentColor != accentColor ||
      old.isDark != isDark ||
      old.stateValue != stateValue;
}

/// 导航栏 / 分段控制器实时液态玻璃折射透镜效果层：
/// - 始终保持固定 `ImageFiltered(enabled: active, ...)` 树结构（不增删子树，避免按住时销毁 `GestureDetector`）；
/// - 缓存复用单一 `FragmentShader` 实例，静置时 `enabled: false` 零离屏滤镜开销；
/// - 在非 Impeller 或测试环境下自动透明透传，永不抛出 `UnsupportedError`。
class LiquidGlassLensEffect extends StatefulWidget {
  const LiquidGlassLensEffect({
    super.key,
    required this.child,
    required this.centerUv,
    required this.halfUv,
    required this.radiusNorm,
    required this.strength,
    required this.isDark,
    this.stretchX = 1.0,
    this.stretchY = 1.0,
    this.briefGlow = 0.0,
    this.refract = 0.16,
    this.dispersion = 0.12,
    this.magnify = 0.09,
  });

  final Widget child;
  final Offset centerUv;
  final Size halfUv;
  final double radiusNorm;
  final double strength;
  final bool isDark;
  final double stretchX;
  final double stretchY;
  final double briefGlow;
  final double refract;
  final double dispersion;
  final double magnify;

  @override
  State<LiquidGlassLensEffect> createState() => _LiquidGlassLensEffectState();
}

class _LiquidGlassLensEffectState extends State<LiquidGlassLensEffect> {
  static final ui.ImageFilter _noopFilter =
      ui.ImageFilter.matrix(Matrix4.identity().storage);

  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    LiquidGlassShaderBank.instance.lensReady.addListener(_onShaderReady);
    LiquidGlassShaderBank.instance.warmUpLensShader();
  }

  void _onShaderReady() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    LiquidGlassShaderBank.instance.lensReady.removeListener(_onShaderReady);
    _shader?.dispose();
    super.dispose();
  }

  ui.FragmentShader? _acquireShader() {
    if (_shader != null) return _shader;
    final program = LiquidGlassShaderBank.instance.lensProgram;
    if (program == null) return null;
    _shader = program.fragmentShader();
    return _shader;
  }

  @override
  Widget build(BuildContext context) {
    final supported = ui.ImageFilter.isShaderFilterSupported;
    final shader = supported ? _acquireShader() : null;
    final active = supported &&
        shader != null &&
        (widget.strength > 0.01 || widget.briefGlow > 0.01);

    ui.ImageFilter filter = _noopFilter;
    if (active) {
      // slot 0..1 (uSize) 由 Impeller ImageFilter 自动写入，手动从 slot 2 开始配置
      shader.setFloat(2, widget.centerUv.dx);
      shader.setFloat(3, widget.centerUv.dy);
      shader.setFloat(4, widget.halfUv.width);
      shader.setFloat(5, widget.halfUv.height);
      shader.setFloat(6, widget.stretchX);
      shader.setFloat(7, widget.stretchY);
      shader.setFloat(8, widget.radiusNorm);
      shader.setFloat(9, widget.strength.clamp(0.0, 1.0));
      shader.setFloat(10, widget.refract);
      shader.setFloat(11, widget.dispersion);
      shader.setFloat(12, widget.magnify);
      shader.setFloat(13, widget.isDark ? 1.0 : 0.0);
      shader.setFloat(14, widget.briefGlow.clamp(0.0, 1.0));
      filter = ui.ImageFilter.shader(
        shader,
        filterQuality: FilterQuality.medium,
      );
    }

    // 固定保留 ImageFiltered 节点并用 enabled 控制开关，确保子树 GestureDetector 永不因启停滤镜被卸载
    return ImageFiltered(
      enabled: active,
      imageFilter: filter,
      child: widget.child,
    );
  }
}
