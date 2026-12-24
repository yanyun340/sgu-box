import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// iOS 26 液态玻璃核心光学引擎：
/// - 预加载 Impeller GLSL 光学折射与色散着色器（`shaders/liquid_glass.frag`）
/// - 原生零依赖 `sgu_box/glass_tilt` 重力传感器驱动全局菲涅尔高光方向
/// - 全局零延迟屏幕空间指尖光场（`pointerGlobal` + `pointerStrength`）：
///   手指在屏幕上任意按压、滑动或滚动时，所有玻璃卡片与悬浮栏的光斑与棱边高光 1:1 跟手响应
class LiquidGlassOptics {
  LiquidGlassOptics._();

  static final LiquidGlassOptics instance = LiquidGlassOptics._();

  static const EventChannel _tiltChannel = EventChannel('sgu_box/glass_tilt');

  /// 默认 Apple 演播室左上主光方向（无传感器/桌面/单测时使用）
  static const Offset defaultLight = Offset(-0.56, -0.83);

  /// 全局实时归一化光源方向 `[-1, 1]`，直接传入 `CustomPainter(repaint: ...)` 零 rebuild 刷新
  final ValueNotifier<Offset> lightVector = ValueNotifier<Offset>(defaultLight);

  /// 全局屏幕空间当前触点（逻辑像素），支持跨卡片、跨浮层、滚动期间 0ms 延迟跟手光效
  final ValueNotifier<Offset?> pointerGlobal = ValueNotifier<Offset?>(null);

  /// 全局触点光学强度 `[0, 1]`（按下 45ms 瞬亮、松手 240ms 丝滑余晖消散）
  final ValueNotifier<double> pointerStrength = ValueNotifier<double>(0.0);

  /// 着色器加载就绪通知
  final ValueNotifier<bool> shaderReady = ValueNotifier<bool>(false);

  ui.FragmentProgram? _program;
  bool _warmingUp = false;
  bool _enabled = true;
  bool _inForeground = true;
  StreamSubscription<dynamic>? _tiltSub;
  AppLifecycleListener? _lifecycleListener;

  bool get supportsLensShader =>
      _program != null && ui.ImageFilter.isShaderFilterSupported;

  /// 应用启动时异步预热 GLSL 着色器并挂载生命周期感知的重力倾角监听
  Future<void> warmUp() async {
    _ensureLifecycleListener();
    _syncSensorSubscription();
    if (_program != null || _warmingUp) return;
    _warmingUp = true;
    try {
      if (!ui.ImageFilter.isShaderFilterSupported) return;
      _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
      shaderReady.value = true;
    } catch (_) {
      // 单测或不支持 FragmentProgram 的平台静默降级为纯矢量菲涅尔高光 + 毛玻璃
    } finally {
      _warmingUp = false;
    }
  }

  /// 跟随工具箱「液态玻璃开关」启停倾角传感，关闭时零耗电
  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (!enabled) {
      lightVector.value = defaultLight;
      pointerGlobal.value = null;
      pointerStrength.value = 0.0;
    }
    _syncSensorSubscription();
  }

  /// 更新全局屏幕空间触点位置（由顶层 `LiquidGlassAmbientBackdrop` 零干涉 `Listener` 写入）
  void updateGlobalPointer(Offset globalPosition) {
    if (!_enabled) return;
    pointerGlobal.value = globalPosition;
  }

  void setGlobalPointerStrength(double strength) {
    if (!_enabled) {
      if (pointerStrength.value != 0.0) pointerStrength.value = 0.0;
      return;
    }
    final clamped = strength.clamp(0.0, 1.0);
    if ((pointerStrength.value - clamped).abs() > 0.002 || clamped == 0.0 || clamped == 1.0) {
      pointerStrength.value = clamped;
    }
  }

  void _ensureLifecycleListener() {
    if (_lifecycleListener != null || kIsWeb) return;
    try {
      _lifecycleListener = AppLifecycleListener(
        onResume: () {
          _inForeground = true;
          _syncSensorSubscription();
        },
        onInactive: () {
          _inForeground = false;
          _syncSensorSubscription();
        },
        onPause: () {
          _inForeground = false;
          _syncSensorSubscription();
        },
        onHide: () {
          _inForeground = false;
          _syncSensorSubscription();
        },
      );
    } catch (_) {
      // Widget test 环境下忽略
    }
  }

  void _syncSensorSubscription() {
    final shouldListen = _enabled &&
        _inForeground &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;

    if (!shouldListen) {
      _tiltSub?.cancel();
      _tiltSub = null;
      return;
    }
    if (_tiltSub != null) return;

    try {
      _tiltSub = _tiltChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is List && event.length >= 2) {
            final tx = (event[0] as num).toDouble().clamp(-1.0, 1.0);
            final ty = (event[1] as num).toDouble().clamp(-1.0, 1.0);
            final lx = defaultLight.dx + tx * 1.35;
            final ly = defaultLight.dy + ty * 1.15;
            final len = math.sqrt(lx * lx + ly * ly);
            if (len > 0.001) {
              lightVector.value = Offset(lx / len, ly / len);
            }
          }
        },
        onError: (_) {
          _tiltSub?.cancel();
          _tiltSub = null;
        },
        cancelOnError: true,
      );
    } catch (_) {
      _tiltSub = null;
    }
  }

  /// 构造 Impeller 实时光学折射 + 棱镜色散 + 指尖水滴透镜 + 菲涅尔高光组合滤镜
  ui.ImageFilter buildFilter({
    required double blurSigma,
    required double radiusPx,
    required bool isDark,
    required double intensity,
    required double tintAlpha,
    Offset? lightOverride,
    Offset touchUv = const Offset(0.5, 0.5),
    double touchGlow = 0.0,
    bool useOpticalLens = true,
  }) {
    final blurFilter = blurSigma > 0
        ? ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma)
        : null;

    if (!useOpticalLens || !supportsLensShader) {
      return blurFilter ?? ui.ImageFilter.blur(sigmaX: 0.01, sigmaY: 0.01);
    }

    final shader = _program!.fragmentShader();
    final light = lightOverride ?? lightVector.value;

    // 0..1: uSize（由 Impeller 引擎在绘制 BackdropFilter 时自动覆盖）
    shader.setFloat(0, 1.0);
    shader.setFloat(1, 1.0);
    // 2: uRadius（物理像素）
    shader.setFloat(2, radiusPx.clamp(1.0, 240.0));
    // 3..4: uLight
    shader.setFloat(3, light.dx);
    shader.setFloat(4, light.dy);
    // 5: uDark
    shader.setFloat(5, isDark ? 1.0 : 0.0);
    // 6: uIntensity
    shader.setFloat(6, intensity.clamp(0.2, 1.45));
    // 7..8: uTouch（允许略超 [0,1] 让邻近手指滑过边缘时提前点亮棱边）
    shader.setFloat(7, touchUv.dx.clamp(-0.6, 1.6));
    shader.setFloat(8, touchUv.dy.clamp(-0.6, 1.6));
    // 9: uTouchGlow
    shader.setFloat(9, touchGlow.clamp(0.0, 1.0));
    // 10: uTintAlpha
    shader.setFloat(10, tintAlpha.clamp(0.0, 0.72));

    final lensFilter = ui.ImageFilter.shader(shader);
    if (blurFilter == null) return lensFilter;
    return ui.ImageFilter.compose(outer: lensFilter, inner: blurFilter);
  }
}
