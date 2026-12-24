import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';
import 'liquid_glass_optics.dart';

/// 统一根导航底部弹层入口（iOS 26 光学液态玻璃弹层 + 陀螺仪高光顶边 + 阻尼曲线 + 同心圆角）
/// - 强制 `useRootNavigator: true`，避免在 `StatefulShellRoute` 中被悬浮导航栏遮挡
/// - 强制 `useSafeArea: true` 与 `isScrollControlled: true`，适配键盘弹起与全面屏手势区
Future<T?> showAppModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  bool showDragHandle = true,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  final p = context.palette;
  final isDark = context.isDark;
  final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
  final glassActive =
      p.liquidGlassEnabled && !highContrast && backgroundColor == null;
  const iosDrawerCurve = Cubic(0.32, 0.72, 0.0, 1.0);
  const sheetRadius = BorderRadius.vertical(top: Radius.circular(30));

  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    clipBehavior: Clip.antiAlias,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.52 : 0.30),
    backgroundColor:
        glassActive ? Colors.transparent : (backgroundColor ?? p.surface),
    sheetAnimationStyle: AnimationStyle(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 280),
      reverseDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: iosDrawerCurve,
      reverseCurve: iosDrawerCurve,
    ),
    shape: const RoundedRectangleBorder(borderRadius: sheetRadius),
    builder: (ctx) {
      final Widget content = !showDragHandle
          ? builder(ctx)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Container(
                    width: 40,
                    height: 5,
                    decoration: BoxDecoration(
                      color: glassActive
                          ? (isDark
                              ? Colors.white.withValues(alpha: 0.36)
                              : Colors.black.withValues(alpha: 0.20))
                          : ctx.palette.textTertiary.withValues(alpha: 0.36),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                Flexible(child: builder(ctx)),
              ],
            );

      if (!glassActive) return content;

      final optics = LiquidGlassOptics.instance;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(ctx) ?? 2.5;
      final sheetFill = isDark
          ? const Color(0xBA121722)
          : const Color(0xCCFFFFFF);
      final topSheen = Color.alphaBlend(
        Colors.white.withValues(alpha: isDark ? 0.14 : 0.52),
        sheetFill,
      );

      return ClipRRect(
        borderRadius: sheetRadius,
        child: AnimatedBuilder(
          animation: Listenable.merge([optics.shaderReady, optics.lightVector]),
          builder: (context, child) {
            final filter = optics.buildFilter(
              blurSigma: 16,
              radiusPx: 30 * dpr,
              isDark: isDark,
              intensity: 0.72,
              tintAlpha: isDark ? 0.42 : 0.50,
              useOpticalLens: true,
            );
            return BackdropFilter(filter: filter, child: child);
          },
          child: CustomPaint(
            foregroundPainter: LiquidGlassRimPainter(
              borderRadius: sheetRadius,
              isDark: isDark,
              strokeWidth: 1.3,
              intensity: 1.24,
              accentTint: p.primary,
              lightListenable: optics.lightVector,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: sheetRadius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.22, 1.0],
                  colors: [topSheen, sheetFill, sheetFill],
                ),
              ),
              child: content,
            ),
          ),
        ),
      );
    },
  );
}

/// 表单类底部弹层标准骨架：
/// 中间内容区可滚动（`Flexible` + `SingleChildScrollView`），底部确认按钮固定吸底，
/// 自动计入键盘 `viewInsets.bottom` 与底部安全区 `padding.bottom`。
class AppBottomSheetScaffold extends StatelessWidget {
  const AppBottomSheetScaffold({
    super.key,
    required this.body,
    this.header,
    this.footer,
    this.horizontalPadding = 20,
    this.maxHeightFactor = 0.86,
  });

  final Widget? header;
  final Widget body;
  final Widget? footer;
  final double horizontalPadding;
  final double maxHeightFactor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final mq = MediaQuery.of(context);
    final highContrast = mq.highContrast;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final keyboardInset = mq.viewInsets.bottom;
    final safeBottom = mq.padding.bottom;
    final bottomSpace = keyboardInset > 0 ? keyboardInset : safeBottom;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: mq.size.height * maxHeightFactor,
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomSpace),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  2,
                  horizontalPadding,
                  12,
                ),
                child: header!,
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  header == null ? 4 : 2,
                  horizontalPadding,
                  footer == null ? 22 : 14,
                ),
                child: body,
              ),
            ),
            if (footer != null)
              Container(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  12,
                  horizontalPadding,
                  14,
                ),
                decoration: BoxDecoration(
                  color: glassActive
                      ? (isDark
                          ? const Color(0x52141822)
                          : const Color(0x88FFFFFF))
                      : p.surface,
                  border: Border(
                    top: BorderSide(
                      color: glassActive ? p.glassBorder : p.border,
                      width: 0.7,
                    ),
                  ),
                ),
                child: footer!,
              ),
          ],
        ),
      ),
    );
  }
}
