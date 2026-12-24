import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';
import 'liquid_glass_optics.dart';

/// Apple iOS 26 风格平滑滑动液态玻璃分段控件（光学折射槽 + 陀螺仪菲涅尔高光滑块）
class IosSlidingSegmentedControl extends StatelessWidget {
  const IosSlidingSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.pageController,
    this.height = 44,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final PageController? pageController;
  final double height;

  static const Curve _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const double _outerRadius = 15;
  static const double _padding = 3.5;
  static const double _thumbRadius = _outerRadius - _padding; // 同心圆角 11.5

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final count = labels.length;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final outerRadius = BorderRadius.circular(_outerRadius);
    final thumbRadius = BorderRadius.circular(_thumbRadius);
    final optics = LiquidGlassOptics.instance;

    Widget buildInner() {
      return SizedBox(
        height: height - (glassActive ? _padding * 2 : 0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segmentWidth = count > 0 ? constraints.maxWidth / count : 0.0;

            final Widget thumbBox = CustomPaint(
              foregroundPainter: glassActive
                  ? LiquidGlassRimPainter(
                      borderRadius: thumbRadius,
                      isDark: isDark,
                      strokeWidth: 1.05,
                      intensity: 1.22,
                      accentTint: p.primary,
                      lightListenable: optics.lightVector,
                    )
                  : null,
              child: Container(
                width: segmentWidth,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: glassActive ? null : p.surfaceElevated,
                  gradient: glassActive
                      ? LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: isDark
                              ? [
                                  Colors.white.withValues(alpha: 0.26),
                                  Colors.white.withValues(alpha: 0.12),
                                ]
                              : [
                                  Colors.white.withValues(alpha: 0.98),
                                  Colors.white.withValues(alpha: 0.80),
                                ],
                        )
                      : null,
                  borderRadius: thumbRadius,
                  border: !glassActive && isDark
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                          width: 0.5,
                        )
                      : null,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.34 : 0.09,
                      ),
                      blurRadius: glassActive ? 9 : 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            );

            if (pageController != null) {
              return AnimatedBuilder(
                animation: pageController!,
                builder: (context, _) {
                  double page = selectedIndex.toDouble();
                  if (pageController!.hasClients &&
                      pageController!.position.hasContentDimensions) {
                    page = (pageController!.page ?? page)
                        .clamp(0.0, (count - 1).toDouble());
                  }
                  return Stack(
                    children: [
                      Transform.translate(
                        offset: Offset(page * segmentWidth, 0),
                        child: thumbBox,
                      ),
                      Row(
                        children: List.generate(count, (index) {
                          final factor =
                              (1.0 - (page - index).abs()).clamp(0.0, 1.0);
                          final color = Color.lerp(
                            p.textSecondary,
                            p.textPrimary,
                            factor,
                          )!;
                          return Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (index != selectedIndex) {
                                  HapticFeedback.selectionClick();
                                }
                                onSelected(index);
                              },
                              child: Center(
                                child: Text(
                                  labels[index],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: factor > 0.5
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: color,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  );
                },
              );
            }

            return Stack(
              children: [
                AnimatedSlide(
                  offset: Offset(selectedIndex.toDouble(), 0),
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: _easeOutCurve,
                  child: thumbBox,
                ),
                Row(
                  children: List.generate(count, (index) {
                    final active = index == selectedIndex;
                    return Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (!active) {
                            HapticFeedback.selectionClick();
                            onSelected(index);
                          }
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            curve: _easeOutCurve,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color: active ? p.textPrimary : p.textSecondary,
                            ),
                            child: Text(
                              labels[index],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            );
          },
        ),
      );
    }

    if (!glassActive) {
      return Container(
        height: height,
        padding: const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: p.surfaceMuted,
          borderRadius: outerRadius,
        ),
        child: buildInner(),
      );
    }

    return SizedBox(
      height: height,
      child: LiquidGlassSurface(
        borderRadius: outerRadius,
        padding: const EdgeInsets.all(_padding),
        opticalLens: true,
        useBackdropBlur: true,
        blurSigma: 8,
        lensIntensity: 0.92,
        lensTintAlpha: isDark ? 0.24 : 0.26,
        showShadow: false,
        rimIntensity: 1.0,
        rimStrokeWidth: 1.05,
        interactiveGlow: true,
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0x52D8E0EC),
        child: buildInner(),
      ),
    );
  }
}
