import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

/// Apple iOS 风格平滑滑动分段控件
/// - 支持独立切换模式，或绑定 PageController 实现跟手滑动 + 文字连续插值
/// - 满足 HIG 44pt 最小触控高度与同心圆角（外 12 / padding 3 / 滑块 9）
/// - 深色模式下选中滑块（surfaceElevated）明确亮于底槽（surfaceMuted），层次不反转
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
  static const double _outerRadius = 12;
  static const double _padding = 3;
  static const double _thumbRadius = _outerRadius - _padding; // 同心圆角 9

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

    return CustomPaint(
      foregroundPainter: glassActive
          ? LiquidGlassRimPainter(
              borderRadius: outerRadius,
              isDark: isDark,
              strokeWidth: 0.9,
              intensity: 0.82,
              accentTint: p.primary,
            )
          : null,
      child: Container(
        height: height,
        padding: const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: glassActive
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.46))
              : p.surfaceMuted,
          borderRadius: outerRadius,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segmentWidth = count > 0 ? constraints.maxWidth / count : 0.0;

            final Widget thumbBox = CustomPaint(
              foregroundPainter: glassActive
                  ? LiquidGlassRimPainter(
                      borderRadius: thumbRadius,
                      isDark: isDark,
                      strokeWidth: 0.95,
                      intensity: 1.12,
                      accentTint: p.primary,
                    )
                  : null,
              child: Container(
                width: segmentWidth,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: glassActive ? null : p.surfaceElevated,
                  gradient: glassActive
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isDark
                              ? [
                                  Colors.white.withValues(alpha: 0.22),
                                  Colors.white.withValues(alpha: 0.11),
                                ]
                              : [
                                  Colors.white.withValues(alpha: 0.96),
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
                        alpha: isDark ? 0.32 : 0.08,
                      ),
                      blurRadius: glassActive ? 8 : 6,
                      offset: const Offset(0, 1.5),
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
      ),
    );
  }
}
