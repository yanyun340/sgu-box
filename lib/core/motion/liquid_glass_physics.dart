import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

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

  /// 液态拉颈弹出菜单（利落 quick 档：展开 ~280ms，收起 ~200ms，源自 bilalgursen/liquid-glass）
  static const double popupOpenOmega = 23.0;
  static const double popupOpenZeta = 0.86;
  static const double popupCloseOmega = 29.0;
  static const double popupCloseZeta = 0.94;
  static const double popupAttachOmega = 30.0;
  static const double popupSnapOmega = 14.5;
  static const double popupLetGoOmega = 22.0;
  static const double popupRecoilOmega = 16.5;
  static const double popupRecoilZeta = 0.62;
}

/// 液态拉颈弹出菜单单帧几何快照（全逻辑像素坐标，供 Shader / Canvas 与内容层共享）
class LiquidPopupGeometry {
  const LiquidPopupGeometry({
    required this.anchorRect,
    required this.panelRect,
    required this.panelRadius,
    required this.smoothK,
    required this.bridge,
    required this.panelAlpha,
    required this.backdropAlpha,
    required this.contentOpacity,
    required this.contentOffsetY,
    required this.anchorScale,
    required this.panelScaleX,
    required this.panelScaleY,
  });

  final Rect anchorRect;
  final Rect panelRect;
  final double panelRadius;
  final double smoothK;
  final double bridge;
  final double panelAlpha;
  final double backdropAlpha;
  final double contentOpacity;
  final double contentOffsetY;
  final double anchorScale;
  final double panelScaleX;
  final double panelScaleY;
}

/// 液态拉颈分离弹出菜单三弹簧物理状态机（`open` + `bridge` + `recoil`）。
///
/// 移植自 MIT 协议开源项目 `bilalgursen/liquid-glass` (`glass-popup.tsx`) 的
/// `GOOEY` + `QUICK.stretch` 物理模型：
/// - 展开：菜单从触发卡片内部鼓出，拉出液态细颈并牵引卡片微沉；越过断点后颈部迅速变细弹断，
///   双半承接微幅物理回弹停稳，选项随后错落浮现；
/// - 收起：文字在 ~70ms 内先行淡出，随后液态面板反向靠拢卡片、重新拉桥无缝吸回卡片内部；
/// - 支持任意时刻半途打断并保持三弹簧当前位置与速度无缝折返。
class LiquidPopupPhysics {
  LiquidPopupPhysics({bool initiallyOpen = false})
      : _goalOpen = initiallyOpen {
    if (initiallyOpen) {
      open.reset(1.0);
      bridge.reset(0.0);
      recoil.reset(0.0);
      _backdropProgress = 1.0;
      _contentOpacity = 1.0;
      _revealSeconds = 1.0;
    }
  }

  static const double _detachAt = 0.44;
  static const double _itemsAt = 0.42;
  static const double _listOutSeconds = 0.07;
  static const double _itemGapSeconds = 0.032;
  static const double _itemFadeSeconds = 0.14;
  static const int _maxStaggerOrder = 5;
  static const double _maxRevealSeconds =
      _maxStaggerOrder * _itemGapSeconds + _itemFadeSeconds + 0.02;
  static const double _kickStrength = 1.0;

  final LiquidGlassSpring open = LiquidGlassSpring();
  final LiquidGlassSpring bridge = LiquidGlassSpring();
  final LiquidGlassSpring recoil = LiquidGlassSpring();

  bool _goalOpen;
  bool _pushed = false;
  bool _snapped = false;
  bool _wasJoined = false;
  double _revealSeconds = 0.0;
  double _contentOpacity = 0.0;
  double _backdropProgress = 0.0;
  double _reduceMotionAlpha = 0.0;

  bool get isOpening => _goalOpen;

  /// 是否已完全吸回卡片内部或纯淡出完毕（可安全卸载路由）
  bool get isFullyClosed =>
      !_goalOpen && open.x <= 0.012 && _backdropProgress <= 0.01;

  bool get isReduceMotionClosed => !_goalOpen && _reduceMotionAlpha <= 0.01;

  /// 设定目标开闭态（支持半途反向打断，不重置已有速度与位移）
  void setOpen(bool shouldOpen) {
    if (_goalOpen == shouldOpen) return;
    _goalOpen = shouldOpen;
    if (!shouldOpen) {
      _pushed = false;
      _snapped = false;
    }
  }

  /// Reduce Motion 模式推进轻柔纯淡入淡出（130ms 入 / 110ms 出，零位移、零拉颈）
  bool stepReduceMotion(double dt) {
    final safeDt = dt.clamp(0.001, 0.05);
    final double rate = _goalOpen ? (1.0 / 0.13) : (1.0 / 0.11);
    final double next = _goalOpen
        ? math.min(1.0, _reduceMotionAlpha + safeDt * rate)
        : math.max(0.0, _reduceMotionAlpha - safeDt * rate);
    final moving = (next - _reduceMotionAlpha).abs() > 1e-4;
    _reduceMotionAlpha = next;
    open.reset(1.0);
    bridge.reset(0.0);
    recoil.reset(0.0);
    _backdropProgress = next;
    _contentOpacity = next;
    _revealSeconds = _maxRevealSeconds;
    return moving;
  }

  /// Reduce Motion 静态几何（固定在目标位置，仅淡入淡出透明度）
  LiquidPopupGeometry computeReduceMotionGeometry({
    required Rect baseAnchor,
    required Rect targetPanel,
    double basePanelRadius = 20.0,
  }) {
    final double a = _easeOutCubic(_reduceMotionAlpha);
    return LiquidPopupGeometry(
      anchorRect: baseAnchor,
      panelRect: targetPanel,
      panelRadius: basePanelRadius,
      smoothK: 0.0,
      bridge: 0.0,
      panelAlpha: a,
      backdropAlpha: a,
      contentOpacity: a,
      contentOffsetY: 0.0,
      anchorScale: 1.0,
      panelScaleX: 1.0,
      panelScaleY: 1.0,
    );
  }

  /// 推进物理仿真 `dt` 秒，返回是否仍需下一帧 Tick
  bool step(double dt) {
    final safeDt = dt.clamp(0.001, 0.05);

    final mOpen = open.step(
      _goalOpen ? 1.0 : 0.0,
      _goalOpen
          ? LiquidGlassSpringPresets.popupOpenOmega
          : LiquidGlassSpringPresets.popupCloseOmega,
      _goalOpen
          ? LiquidGlassSpringPresets.popupOpenZeta
          : LiquidGlassSpringPresets.popupCloseZeta,
      safeDt,
    );

    final bool attached =
        _goalOpen ? (open.x > 0.02 && open.x < _detachAt) : (open.x > 0.04);
    final double bridgeOmega = attached
        ? LiquidGlassSpringPresets.popupAttachOmega
        : (_snapped
            ? LiquidGlassSpringPresets.popupLetGoOmega
            : LiquidGlassSpringPresets.popupSnapOmega);
    final mBridge = bridge.step(attached ? 1.0 : 0.0, bridgeOmega, 1.0, safeDt);

    final bool joined = bridge.x > 0.16 && open.x > 0.03;
    if (_goalOpen && !_pushed && open.x > 0.02) {
      _pushed = true;
      recoil.v += _kickStrength * 0.45;
    }
    if (_wasJoined && !joined && _goalOpen && !_snapped) {
      _snapped = true;
      recoil.v += _kickStrength;
    }
    if (!_wasJoined && joined && !_goalOpen) {
      recoil.v += _kickStrength * 0.45;
    }
    _wasJoined = joined;

    var mRecoil = recoil.step(
      0.0,
      LiquidGlassSpringPresets.popupRecoilOmega,
      LiquidGlassSpringPresets.popupRecoilZeta,
      safeDt,
    );
    if (mRecoil && recoil.x.abs() < 0.004 && recoil.v.abs() < 0.015) {
      recoil.reset(0.0);
      mRecoil = false;
    }

    // 选项列表显隐：展开越过间隙且壳体充分撑开后快速浮现；收起时在 70ms 内先行利落淡出
    bool mContent = false;
    if (_goalOpen) {
      if (open.x >= _itemsAt) {
        final nextRev = math.min(_revealSeconds + safeDt, _maxRevealSeconds);
        if (nextRev != _revealSeconds) {
          _revealSeconds = nextRev;
          mContent = nextRev < _maxRevealSeconds;
        }
        final targetOp = _smoothstep(_itemsAt, 0.78, open.x);
        if ((targetOp - _contentOpacity).abs() > 0.002) {
          _contentOpacity = targetOp;
          mContent = true;
        } else {
          _contentOpacity = targetOp;
        }
      }
    } else {
      final nextOp = math.max(0.0, _contentOpacity - safeDt / _listOutSeconds);
      if (nextOp != _contentOpacity) {
        _contentOpacity = nextOp;
        mContent = nextOp > 0.0;
      }
      if (_contentOpacity <= 0.0) {
        _revealSeconds = 0.0;
      }
    }

    // 背景虚化淡入淡出与展开/收起同步但更平稳无过冲
    final double bgRate = _goalOpen ? (1.0 / 0.19) : (1.0 / 0.14);
    final double nextBg = _goalOpen
        ? math.min(1.0, _backdropProgress + safeDt * bgRate)
        : math.max(0.0, _backdropProgress - safeDt * bgRate);
    final mBackdrop = (nextBg - _backdropProgress).abs() > 1e-4;
    _backdropProgress = nextBg;
    _reduceMotionAlpha = nextBg;

    return mOpen || mBridge || mRecoil || mContent || mBackdrop;
  }

  /// 计算单个选项的错落入场进度（0..1）；超过第 6 项封顶至同一上界保证 <=300ms 且绝不卡死不可见
  double itemReveal(int index, int totalCount, {required bool expandDown}) {
    if (!_goalOpen) return 1.0;
    final int rawOrder = expandDown ? index : (totalCount - 1 - index);
    final int order = rawOrder.clamp(0, _maxStaggerOrder);
    final double delay = order * _itemGapSeconds;
    final double t =
        ((_revealSeconds - delay) / _itemFadeSeconds).clamp(0.0, 1.0);
    return _easeOutCubic(t);
  }

  /// 由当前三弹簧状态计算本帧卡片与液态菜单精确几何
  LiquidPopupGeometry computeGeometry({
    required Rect baseAnchor,
    required Rect targetPanel,
    required bool expandDown,
    bool hasAnchor = true,
    double basePanelRadius = 20.0,
  }) {
    final double dir = expandDown ? 1.0 : -1.0;
    final double y = open.x.clamp(0.0, 1.06);
    final double t = y.clamp(0.0, 1.0);
    final double b = hasAnchor ? bridge.x.clamp(0.0, 1.05) : 0.0;
    final double rc = recoil.x.clamp(-0.35, 0.35);

    // 触发卡片：拉颈期间被液体张力轻微下拉，断颈瞬间向反方向轻弹并微幅抬升；
    // liveAnchor 已包含 anchorScale 视觉外廓，确保 Shader 融桥边缘与浮起卡片完全对齐
    final double hold = b * _smoothstep(0.0, 0.55, t);
    final double anchorDy = hasAnchor ? dir * (3.2 * hold - 2.6 * rc) : 0.0;
    final double anchorScale =
        hasAnchor ? (1.0 + 0.032 * _smoothstep(0.0, 0.65, t) + 0.014 * rc) : 1.0;
    final Rect liveAnchor = Rect.fromCenter(
      center: baseAnchor.center + Offset(0, anchorDy),
      width: baseAnchor.width * anchorScale,
      height: baseAnchor.height * anchorScale,
    );

    // 下拉菜单：从触发卡片内缘鼓出，近端先越过间隙并受液态细颈回拉，断颈后带轻度果冻微震落位
    final double anchorEdge = expandDown ? liveAnchor.bottom : liveAnchor.top;
    final double panelNearTarget =
        expandDown ? targetPanel.top : targetPanel.bottom;
    final double panelFarTarget =
        expandDown ? targetPanel.bottom : targetPanel.top;

    final double nearProgress = _smoothstep(0.0, 0.32, t);
    final double jolt = dir * 3.8 * rc * _smoothstep(0.0, 0.35, t);
    final double near = _lerp(
          anchorEdge - dir * 8.0,
          panelNearTarget - dir * 7.5 * b,
          nearProgress,
        ) +
        jolt;
    final double far =
        _lerp(anchorEdge - dir * 2.0, panelFarTarget, y) + jolt * 0.5;

    final double top =
        expandDown ? math.min(near, far - 8.0) : math.min(far, near - 8.0);
    final double bottom =
        expandDown ? math.max(far, near + 8.0) : math.max(near, far + 8.0);
    final double liveH = math.max(12.0, bottom - top);

    // 宽度在前半程更快撑开，保证文字开始浮现（open >= 0.42）时壳体已宽敞饱满，绝不溢出穿帮
    final double widthT = _smoothstep(0.0, 0.68, t);
    final double cx = _lerp(liveAnchor.center.dx, targetPanel.center.dx, widthT);
    final double liveW = math.max(
      24.0,
      _lerp(liveAnchor.width * 0.78, targetPanel.width, widthT) *
          (1.0 - 0.014 * rc),
    );
    final Rect livePanel = Rect.fromCenter(
      center: Offset(cx, (top + bottom) * 0.5),
      width: liveW,
      height: liveH,
    );

    // 表面张力让粘连中的液态菜单更圆润，弹断后恢复标准圆角
    final double panelRadius = math.min(
      _lerp(basePanelRadius, basePanelRadius * 1.45, b),
      math.min(liveW, liveH) * 0.5,
    );

    // smooth-min 融桥平滑半径：仅在真实卡片与菜单交界贴近且 bridge > 0 时形成液态细颈
    final double gap = expandDown
        ? (livePanel.top - liveAnchor.bottom)
        : (liveAnchor.top - livePanel.bottom);
    final double gapFactor = 1.0 - _smoothstep(18.0, 42.0, gap);
    final double smoothK = hasAnchor
        ? (34.0 * b * _smoothstep(0.02, 0.22, t) * gapFactor).clamp(0.0, 36.0)
        : 0.0;

    final double panelAlpha = _smoothstep(0.01, 0.16, t);
    final double scaleX =
        (liveW / math.max(targetPanel.width, 1.0)).clamp(0.45, 1.06);
    final double scaleY =
        (liveH / math.max(targetPanel.height, 1.0)).clamp(0.25, 1.06);
    final double contentOffsetY =
        dir * (-5.0 * (1.0 - _smoothstep(0.35, 0.95, t)));

    return LiquidPopupGeometry(
      anchorRect: liveAnchor,
      panelRect: livePanel,
      panelRadius: panelRadius,
      smoothK: smoothK,
      bridge: b,
      panelAlpha: panelAlpha,
      backdropAlpha: _easeOutCubic(_backdropProgress),
      contentOpacity: _contentOpacity.clamp(0.0, 1.0),
      contentOffsetY: contentOffsetY,
      anchorScale: anchorScale,
      panelScaleX: scaleX,
      panelScaleY: scaleY,
    );
  }

  static double _smoothstep(double edge0, double edge1, double x) {
    if (edge1 <= edge0) return x >= edge1 ? 1.0 : 0.0;
    final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  static double _easeOutCubic(double t) {
    final inv = 1.0 - t.clamp(0.0, 1.0);
    return 1.0 - inv * inv * inv;
  }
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
