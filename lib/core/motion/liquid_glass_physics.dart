import 'dart:math' as math;

/// 解析阻尼弹簧状态与参数。
///
/// 物理模型与默认参数源自 MIT 协议开源项目 `bilalgursen/liquid-glass`
/// (Copyright (c) 2026 Bilal Abdullah Gürşen, MIT License)，针对 Flutter
/// 120Hz Ticker 做了零分配与稳定收敛适配。
class LiquidGlassSpring {
  LiquidGlassSpring([this.x = 0.0, this.v = 0.0]);

  double x;
  double v;

  void reset(double value) {
    x = value;
    v = 0.0;
  }

  /// 以精确解析阻尼谐振子推进 `dt` 秒，返回是否仍在运动。
  /// - `omega`：角频率（速度，越大越利落）
  /// - `zeta`：阻尼比（1.0 为临界阻尼无回弹，<1.0 产生柔和液态过冲）
  bool step(double target, double omega, double zeta, double dt) {
    final safeOmega = math.max(omega, 0.01);
    final safeZeta = zeta.clamp(0.05, 1.0);
    final d = x - target;

    if (safeZeta > 0.9995) {
      final b = v + safeOmega * d;
      final e = math.exp(-safeOmega * dt);
      x = target + (d + b * dt) * e;
      v = (v - safeOmega * b * dt) * e;
    } else {
      final wd = safeOmega * math.sqrt(1.0 - safeZeta * safeZeta);
      final b = (v + safeZeta * safeOmega * d) / wd;
      final e = math.exp(-safeZeta * safeOmega * dt);
      final cosT = math.cos(wd * dt);
      final sinT = math.sin(wd * dt);
      final offset = (d * cosT + b * sinT) * e;
      x = target + offset;
      v = e * wd * (b * cosT - d * sinT) - safeZeta * safeOmega * offset;
    }

    final threshold = 5e-4 * math.max(1.0, target.abs());
    final settled = (x - target).abs() < threshold && v.abs() < 0.005;
    if (settled) {
      x = target;
      v = 0.0;
    }
    return !settled;
  }
}

/// 常用液态玻璃弹簧预设参数（遵循非对称进出与 sub-300ms 响应标准）
class LiquidGlassSpringPresets {
  LiquidGlassSpringPresets._();

  /// 按下展开透镜（轻微弹性鼓起，~220ms 视觉稳定）
  static const double pressOpenOmega = 18.0;
  static const double pressOpenZeta = 0.72;

  /// 松手收回胶囊（非对称更快利落，无反向缩瘪）
  static const double pressCloseOmega = 24.0;
  static const double pressCloseZeta = 0.88;

  /// 兼容别名（保留旧常量指向展开曲线）
  static const double pressOmega = pressOpenOmega;
  static const double pressZeta = pressOpenZeta;

  /// 滑块跟手平滑追踪（无过冲临界阻尼）
  static const double sliderTrackOmega = 32.0;
  static const double sliderTrackZeta = 1.0;

  /// 开关切换穿越轨道（sub-300ms 轻盈回弹）
  static const double switchToggleOmega = 22.0;
  static const double switchToggleZeta = 0.85;

  /// 拖拽跟手（快速临界阻尼）
  static const double dragOmega = 42.0;
  static const double dragZeta = 1.0;

  /// 导航栏 / 分段控件高频切换（利落 sub-260ms）
  static const double tabSlideOmega = 23.0;
  static const double tabSlideZeta = 0.88;
}

/// 液态玻璃光学配置（对应 120 设计单位高的基准透镜）
class LiquidGlassOptics {
  const LiquidGlassOptics({
    this.refraction = 37.0,
    this.restRefraction = 6.0,
    this.bevelWidth = 62.0,
    this.cornerRadius = 126.0,
    this.dispersion = 0.12,
    this.rimIntensity = 0.55,
    this.topReflection = 0.30,
    this.innerShading = 0.10,
    this.causticStrength = 0.08,
    this.shadowOpacity = 0.12,
    this.shadowSoftness = 34.0,
    this.shadowOffset = 22.0,
  });

  final double refraction;
  final double restRefraction;
  final double bevelWidth;
  final double cornerRadius;
  final double dispersion;
  final double rimIntensity;
  final double topReflection;
  final double innerShading;
  final double causticStrength;
  final double shadowOpacity;
  final double shadowSoftness;
  final double shadowOffset;

  static const sliderDefaults = LiquidGlassOptics();

  LiquidGlassOptics scaled(double k) => LiquidGlassOptics(
        refraction: refraction * k,
        restRefraction: restRefraction * k,
        bevelWidth: bevelWidth * k,
        cornerRadius: cornerRadius,
        dispersion: dispersion,
        rimIntensity: rimIntensity,
        topReflection: topReflection,
        innerShading: innerShading,
        causticStrength: causticStrength,
        shadowOpacity: shadowOpacity,
        shadowSoftness: shadowSoftness * k,
        shadowOffset: shadowOffset * k,
      );
}

/// 由静态胶囊向按下透明宽透镜变形后的逐帧光学状态（设计单位）
class PressedLensMetrics {
  const PressedLensMetrics({
    required this.hx,
    required this.hy,
    required this.radius,
    required this.bevel,
    required this.refract,
    required this.disp,
    required this.frost,
    required this.rim,
    required this.caustic,
    required this.inner,
    required this.topRefl,
    required this.shadowOpacity,
    required this.shadowSoftness,
    required this.shadowOffset,
  });

  final double hx;
  final double hy;
  final double radius;
  final double bevel;
  final double refract;
  final double disp;
  final double frost;
  final double rim;
  final double caustic;
  final double inner;
  final double topRefl;
  final double shadowOpacity;
  final double shadowSoftness;
  final double shadowOffset;
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

double saturate(double v) => v.clamp(0.0, 1.0);

/// 计算从静置磨砂胶囊（`press = 0`）到按压透明宽透镜（`press = 1`）的光学插值。
/// 允许弹簧过冲（`-0.12..1.15`）驱动柔和果冻弹性。
PressedLensMetrics computePressedLens({
  required double press,
  required double restW,
  required double restH,
  required double lensW,
  required double lensH,
  double frostAtRest = 1.0,
  LiquidGlassOptics optics = LiquidGlassOptics.sliderDefaults,
}) {
  // 下界锁定为 0.0 避免松手产生反向缩瘪，上界允许柔和液态过冲（<=1.10）
  final p = press.clamp(0.0, 1.10);
  final pc = saturate(press);
  final hx = _lerp(restW / 2.0, lensW / 2.0, p);
  final hy = _lerp(restH / 2.0, lensH / 2.0, p);
  final frost = frostAtRest * (1.0 - pc);
  final clear = 1.0 - frost;

  return PressedLensMetrics(
    hx: hx,
    hy: hy,
    radius: math.min(
      _lerp(restH / 2.0, optics.cornerRadius, pc),
      math.max(1.0, math.min(hx, hy) - 1.0),
    ),
    bevel: math.max(_lerp(restH * 0.42, optics.bevelWidth, pc), 2.0),
    refract: _lerp(optics.restRefraction, optics.refraction, pc) *
        _lerp(0.06, 1.0, clear),
    disp: optics.dispersion * clear,
    frost: frost,
    rim: optics.rimIntensity * _lerp(0.04, 1.0, clear),
    caustic: optics.causticStrength * clear,
    inner: optics.innerShading * clear,
    topRefl: optics.topReflection * clear,
    shadowOpacity: optics.shadowOpacity * _lerp(0.55, 1.0, pc) * clear,
    shadowSoftness: optics.shadowSoftness * _lerp(0.6, 1.0, pc),
    shadowOffset: optics.shadowOffset * _lerp(0.5, 1.0, pc),
  );
}
