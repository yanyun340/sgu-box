import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/core/motion/app_page_transitions.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/app_bottom_sheet.dart';
import 'package:sgu_box/core/widgets/liquid_glass.dart';
import 'package:sgu_box/core/widgets/telegram_floating_nav_bar.dart';

Future<void> _sendBackGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  final ByteData message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, arguments),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    message,
    (_) {},
  );
}

void main() {
  group('Telegram 风格轻盈转场与圆角预测性返回', () {
    testWidgets('180ms 轻盈进入且背景稳住不动，左缘右滑过半松手可返回', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: SizedBox.expand(
                child: Center(
                  child: ElevatedButton(
                    key: const Key('push_btn'),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const Scaffold(
                            body: Center(
                              child: Text('二级页面', key: Key('second_page')),
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('进入二级页'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final double initialBtnX =
          tester.getTopLeft(find.byKey(const Key('push_btn'))).dx;

      // 推入二级页并在 180ms 轻盈进入后完成
      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 从左边缘向右滑动 200px（50% 屏幕宽度，超过 42% 阈值）
      final TestGesture gesture =
          await tester.startGesture(const Offset(12, 400));
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();

      // 背景页保持静止不动，不晃动
      final double midBtnX =
          tester.getTopLeft(find.byKey(const Key('push_btn'))).dx;
      expect(midBtnX, closeTo(initialBtnX, 0.5));

      // 松手完成返回动画
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('second_page')), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('push_btn'))).dx,
        closeTo(initialBtnX, 0.5),
      );
    });

    testWidgets('左缘慢速短距离右滑未达阈值时松手回弹，保留当前页', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('push_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: Center(
                            child: Text('二级页面', key: Key('second_page')),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入二级页'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 仅缓慢右滑 60px（15% < 42%），松手应回弹
      final TestGesture gesture =
          await tester.startGesture(const Offset(12, 400));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('second_page')), findsOneWidget);
    });

    testWidgets('Android 预测性返回 1:1 跟手水平右滑，取消回弹、提交无缝衔接零跳变',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('push_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          key: Key('second_scaffold'),
                          body: Center(
                            child: Text('二级页面', key: Key('second_page')),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入二级页'),
                ),
              ),
            ),
          ),
        ),
      );

      final double initialBtnX =
          tester.getTopLeft(find.byKey(const Key('push_btn'))).dx;

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 模拟 Android 右边缘向左滑（swipeEdge: 1），进度推进到 0.5
      await _sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': <double>[390.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 1,
      });
      await _sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': <double>[220.0, 400.0],
        'progress': 0.5,
        'swipeEdge': 1,
      });
      await tester.pump();

      // 纯 GPU 水平滑出预览：保持原尺寸不缩放，且按 progress = 0.5 精确右移 200dp
      final Rect slideRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(slideRect.width, closeTo(400.0, 0.5));
      expect(slideRect.left, closeTo(200.0, 0.5));
      expect(PrismPointerField.instance.isSuspendedForTransition, isTrue);
      expect(
        tester.getTopLeft(find.byKey(const Key('push_btn'))).dx,
        closeTo(initialBtnX, 0.5),
      );

      // 取消返回 → 应沿水平路径无缝回弹留在二级页且恢复指针光场
      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect restoredRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(restoredRect.width, closeTo(400.0, 0.5));
      expect(restoredRect.left, closeTo(0.0, 0.5));
      expect(PrismPointerField.instance.transitionSuspendCount, 0);

      // 再次从左边缘向右滑到 0.6 并提交返回：验证松手瞬间零瞬移跳变
      await _sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': <double>[10.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await _sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': <double>[180.0, 400.0],
        'progress': 0.6,
        'swipeEdge': 0,
      });
      await tester.pump();
      final double beforeCommitLeft =
          tester.getRect(find.byKey(const Key('second_scaffold'))).left;
      expect(beforeCommitLeft, closeTo(240.0, 0.5));

      await _sendBackGesture(tester, 'commitBackGesture');
      await tester.pump(const Duration(milliseconds: 16));
      final double afterCommitLeft =
          tester.getRect(find.byKey(const Key('second_scaffold'))).left;
      expect(afterCommitLeft, greaterThanOrEqualTo(beforeCommitLeft));
      expect(afterCommitLeft - beforeCommitLeft, lessThan(40.0));

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsNothing);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('全屏任意位置向右滑（非左边缘）1:1 跟手且不松手绝不消失', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('push_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          key: Key('second_scaffold'),
                          body: Center(
                            child: Text('全屏右滑页', key: Key('second_page')),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入二级页'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 从屏幕中间 x = 160（远离左边缘）一路拖满整屏（+400px）且不松手
      final TestGesture gesture =
          await tester.startGesture(const Offset(160, 400));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(370, 0));
      await tester.pump();

      // 未松手时：原页面绝不退出且左缘停在 95% 屏宽（380dp）仍留在屏幕内
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect holdingRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(holdingRect.width, closeTo(400.0, 0.5));
      expect(holdingRect.left, closeTo(380.0, 1.0));
      expect(holdingRect.left, lessThan(400.0));

      // 松手后无缝滑出退出
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('second_page')), findsNothing);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('进入保留原地微缩淡入，点击返回走不透明纯水平右滑并自动恢复指针光场',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('push_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Builder(
                          builder: (pageCtx) => Scaffold(
                            key: const Key('second_scaffold'),
                            body: Center(
                              child: ElevatedButton(
                                key: const Key('pop_btn'),
                                onPressed: () => Navigator.of(pageCtx).pop(),
                                child: const Text('返回'),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入二级页'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. 进入二级页中段：保持原地居中微缩放与淡入，而非从右侧滑入
      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final Rect enterMidRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(enterMidRect.width, lessThan(400.0));
      expect(enterMidRect.center.dx, closeTo(200.0, 1.0));
      final Opacity enterOpacity = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const Key('second_scaffold')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(enterOpacity.opacity, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(PrismPointerField.instance.transitionSuspendCount, 0);

      // 2. 点击返回中段：纯水平不透明右滑（宽度 400 不缩放、左缘 > 0、不触发透明 saveLayer）
      await tester.tap(find.byKey(const Key('pop_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final Rect exitMidRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(exitMidRect.width, closeTo(400.0, 0.5));
      expect(exitMidRect.left, greaterThan(40.0));
      expect(PrismPointerField.instance.isSuspendedForTransition, isTrue);

      final Opacity pageOpacity = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const Key('second_scaffold')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(pageOpacity.opacity, 1.0);

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pop_btn')), findsNothing);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('AppFullScreenBackExclusion 区域内中间右滑不误触返回，左边缘仍可返回',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('push_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: AppFullScreenBackExclusion(
                            child: SizedBox.expand(
                              child: Center(
                                child: Text('地图豁免页', key: Key('map_page')),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('打开地图'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map_page')), findsOneWidget);

      // 地图中间右滑 → 不触发返回
      final TestGesture mapDrag =
          await tester.startGesture(const Offset(160, 400));
      await mapDrag.moveBy(const Offset(220, 0));
      await tester.pump();
      await mapDrag.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map_page')), findsOneWidget);

      // 左边缘右滑 → 正常返回
      final TestGesture edgeDrag =
          await tester.startGesture(const Offset(10, 400));
      await edgeDrag.moveBy(const Offset(220, 0));
      await tester.pump();
      await edgeDrag.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map_page')), findsNothing);
    });
  });

  group('底部弹窗与悬浮导航栏键盘协同', () {
    testWidgets('弹出时背景保持原尺寸不缩小，支持正常下滑关闭', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: SizedBox.expand(
                key: const Key('bg_root'),
                child: Center(
                  child: ElevatedButton(
                    key: const Key('open_sheet'),
                    onPressed: () {
                      showAppModalBottomSheet<void>(
                        context: context,
                        builder: (_) => const SizedBox(
                          key: Key('sheet_content'),
                          width: double.infinity,
                          height: 320,
                          child: Center(child: Text('测试底部弹窗')),
                        ),
                      );
                    },
                    child: const Text('打开弹窗'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open_sheet')));
      await tester.pumpAndSettle();

      // 背景页面保持原尺寸（400x800，top = 0），不进行缩放
      final Rect bgRect = tester.getRect(find.byKey(const Key('bg_root')));
      expect(bgRect.width, closeTo(400.0, 0.5));
      expect(bgRect.top, closeTo(0.0, 0.5));

      // 向下拖拽可正常关闭弹窗
      final Offset dragStart =
          tester.getCenter(find.byKey(const Key('sheet_content')));
      final TestGesture gesture = await tester.startGesture(dragStart);
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 260));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sheet_content')), findsNothing);
    });

    testWidgets('键盘弹起时底部悬浮胶囊导航栏平滑淡出隐藏并屏蔽点击', (tester) async {
      Widget buildHarness(double keyboardHeight) {
        return MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(400, 800),
              viewInsets: EdgeInsets.only(bottom: keyboardHeight),
            ),
            child: Scaffold(
              body: const SizedBox.expand(),
              bottomNavigationBar: TelegramFloatingNavBar(
                currentIndex: 0,
                onSelected: (_) {},
                items: const [
                  TelegramNavItem(
                    icon: Icons.wb_sunny_outlined,
                    selectedIcon: Icons.wb_sunny,
                    label: '今日',
                  ),
                  TelegramNavItem(
                    icon: Icons.calendar_today_outlined,
                    selectedIcon: Icons.calendar_today,
                    label: '课表',
                  ),
                ],
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(0));
      await tester.pumpAndSettle();
      final AnimatedOpacity visibleOpacity = tester.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(TelegramFloatingNavBar),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(visibleOpacity.opacity, 1.0);

      // 模拟键盘弹起 300px
      await tester.pumpWidget(buildHarness(300));
      await tester.pumpAndSettle();
      final AnimatedOpacity hiddenOpacity = tester.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(TelegramFloatingNavBar),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(hiddenOpacity.opacity, 0.0);
    });
  });
}
