import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// 统一根导航底部弹层入口（iOS Sheet 阻尼曲线 + 非对称入/出时长 + 同心圆角）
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
  final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  const iosDrawerCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    clipBehavior: Clip.antiAlias,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    backgroundColor: backgroundColor ?? p.surface,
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
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) {
      if (!showDragHandle) return builder(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: ctx.palette.textTertiary.withValues(alpha: 0.36),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          Flexible(child: builder(ctx)),
        ],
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
    final mq = MediaQuery.of(context);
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
                  color: p.surface,
                  border: Border(
                    top: BorderSide(
                      color: p.border,
                      width: 0.5,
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
