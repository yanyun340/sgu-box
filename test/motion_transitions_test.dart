import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/core/motion/app_page_transitions.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/app_bottom_sheet.dart';
import 'package:sgu_box/core/widgets/liquid_glass.dart';
import 'package:sgu_box/core/widgets/tactile_card.dart';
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
  group('原点弹性入场与 B 悬浮卡片回弹返回', () {
    setUp(() {
      AppRouteOriginRegistry.clear();
    });

    testWidgets('点击左上角小卡片从卡片原点弹性展开，底层页居中压栈，左缘右滑过半松手可返回',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              key: const Key('home_scaffold'),
              body: Stack(
                children: [
                  Positioned(
                    left: 16,
                    top: 60,
                    width: 140,
                    height: 90,
                    child: TactileCard(
                      key: const Key('origin_card'),
                      onTap: () {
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
                      child: const Center(child: Text('宿舍水控')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final Offset initialHomeCenter =
          tester.getCenter(find.byKey(const Key('home_scaffold')));

      // 点击左上角小卡片进入二级页
      await tester.tap(find.byKey(const Key('origin_card')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));

      // 入场前段：二级页从左上角卡片原点缩放展开（中心位于屏幕左上方且宽度 < 400）
      final Rect enterMidRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(enterMidRect.width, lessThan(395.0));
      expect(enterMidRect.center.dx, lessThan(195.0));
      expect(enterMidRect.center.dy, lessThan(395.0));

      // 完全落定后：前景页铺满 400x800，底层首页原地居中压栈不左右晃动
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect settledRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(settledRect.width, closeTo(400.0, 0.5));
      expect(settledRect.left, closeTo(0.0, 0.5));

      // 从左边缘向右滑动 200px（50% 屏幕宽度，超过 28% 阈值）并略微下移 40px
      final TestGesture gesture =
          await tester.startGesture(const Offset(12, 400));
      await gesture.moveBy(const Offset(200, 40));
      await tester.pump();

      // 前景页进入悬浮卡片态：微缩 + 右移 + 轻微 Y 轴浮起；背景页中心保持居中不横向晃动
      final Rect dragRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(dragRect.width, lessThan(380.0));
      expect(dragRect.center.dy, greaterThan(402.0));
      expect(
        tester.getCenter(find.byKey(const Key('home_scaffold'))).dx,
        closeTo(initialHomeCenter.dx, 0.5),
      );

      // 松手完成返回动画，底层首页恢复原尺寸 400x800
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('second_page')), findsNothing);
      final Rect restoredHomeRect =
          tester.getRect(find.byKey(const Key('home_scaffold')));
      expect(restoredHomeRect.width, closeTo(400.0, 0.5));
      expect(restoredHomeRect.center.dx, closeTo(initialHomeCenter.dx, 0.5));
    });

    testWidgets('左缘慢速短距离右滑未达阈值时松手欠阻尼弹回，保留当前页且复原全屏',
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

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 仅缓慢右滑 60px（15% < 28%）并带轻微下拖，松手应欠阻尼回弹
      final TestGesture gesture =
          await tester.startGesture(const Offset(12, 400));
      await gesture.moveBy(const Offset(60, 30));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();

      // 采样回弹动画过程确认可见欠阻尼微过冲（width 略 > 400 或 left 略 < 0），随后平稳收敛至 400x800
      bool sawOvershoot = false;
      for (int i = 0; i < 18; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final Rect r =
            tester.getRect(find.byKey(const Key('second_scaffold')));
        if (r.width > 400.3 || r.left < -0.3) {
          sawOvershoot = true;
        }
      }
      await tester.pumpAndSettle();

      expect(sawOvershoot, isTrue);
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect settled =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(settled.width, closeTo(400.0, 0.5));
      expect(settled.left, closeTo(0.0, 0.5));
      expect(settled.top, closeTo(0.0, 0.5));
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('Android 预测性返回呈现悬浮卡片微缩与 Y 轴浮起，取消弹性回弹、提交无缝滑出零跳变',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              key: const Key('home_scaffold'),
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

      final double initialHomeCenterX =
          tester.getCenter(find.byKey(const Key('home_scaffold'))).dx;

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);

      // 模拟 Android 右边缘向左滑（swipeEdge: 1），进度推进到 0.5 且手指下移 50dp
      await _sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': <double>[390.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 1,
      });
      await _sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': <double>[220.0, 450.0],
        'progress': 0.5,
        'swipeEdge': 1,
      });
      await tester.pump();

      // 悬浮卡片预览：缩成卡片（width < 400）、向右偏移、Y 轴跟随下移且背景保持居中不横移
      final Rect slideRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(slideRect.width, lessThan(380.0));
      expect(slideRect.left, greaterThan(150.0));
      expect(slideRect.center.dy, greaterThan(405.0));
      expect(PrismPointerField.instance.isSuspendedForTransition, isTrue);
      expect(
        tester.getCenter(find.byKey(const Key('home_scaffold'))).dx,
        closeTo(initialHomeCenterX, 0.5),
      );

      // 取消返回 → 欠阻尼弹回铺满全屏且恢复指针光场
      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect restoredRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(restoredRect.width, closeTo(400.0, 0.5));
      expect(restoredRect.left, closeTo(0.0, 0.5));
      expect(restoredRect.top, closeTo(0.0, 0.5));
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
      expect(beforeCommitLeft, greaterThan(180.0));

      await _sendBackGesture(tester, 'commitBackGesture');
      await tester.pump(const Duration(milliseconds: 16));
      final double afterCommitLeft =
          tester.getRect(find.byKey(const Key('second_scaffold'))).left;
      expect(afterCommitLeft, greaterThanOrEqualTo(beforeCommitLeft));
      expect(afterCommitLeft - beforeCommitLeft, lessThan(45.0));

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('second_page')), findsNothing);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('全屏任意位置向右滑（非左边缘）呈现悬浮卡片跟手且不松手绝不消失',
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

      // 未松手时：原页面绝不退出，卡片仍停留在右侧边缘区域内
      expect(find.byKey(const Key('second_page')), findsOneWidget);
      final Rect holdingRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(holdingRect.width, closeTo(400.0 * 0.88, 2.0));
      expect(holdingRect.left, greaterThan(340.0));
      expect(holdingRect.left, lessThan(410.0));

      // 松手后无缝滑出退出
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('second_page')), findsNothing);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
    });

    testWidgets('无锚点进入居中弹性展开，点击返回走不透明微缩卡片滑出并自动恢复指针光场',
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

      // 1. 无卡片锚点进入二级页中段：降级为居中弹性展开，宽度 < 400 且水平居中
      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      final Rect enterMidRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(enterMidRect.width, lessThan(400.0));
      expect(enterMidRect.center.dx, closeTo(200.0, 1.0));

      await tester.pumpAndSettle();
      expect(PrismPointerField.instance.transitionSuspendCount, 0);

      // 2. 点击返回中段：B 方案微缩卡片右滑退出（宽度 < 400、左缘 > 40、结构零整页 Opacity saveLayer / ClipRRect）
      await tester.tap(find.byKey(const Key('pop_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final Rect exitMidRect =
          tester.getRect(find.byKey(const Key('second_scaffold')));
      expect(exitMidRect.width, lessThan(390.0));
      expect(exitMidRect.left, greaterThan(40.0));
      expect(PrismPointerField.instance.isSuspendedForTransition, isTrue);

      expect(
        find.ancestor(
          of: find.byKey(const Key('second_scaffold')),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byKey(const Key('second_scaffold')),
          matching: find.byType(ClipRRect),
        ),
        findsNothing,
      );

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

    testWidgets('系统开启减弱动态效果时退化为柔和淡入淡出，不做位移缩放；回弹中途强退不泄漏手势态',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

      // 1. 验证 disableAnimations 降级
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TactileCard(
                    key: const Key('rm_card'),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const Scaffold(
                            key: Key('rm_second'),
                            body: Center(child: Text('无动画二级页')),
                          ),
                        ),
                      );
                    },
                    child: const Text('进入'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('rm_card')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final Rect rmRect = tester.getRect(find.byKey(const Key('rm_second')));
      expect(rmRect.width, closeTo(400.0, 0.5));
      expect(rmRect.left, closeTo(0.0, 0.5));
      await tester.pumpAndSettle();

      // 2. 验证取消回弹中途路由被外部强行移除时，userGestureInProgress 不会永久锁死
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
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
                          body: Center(child: Text('待强退页', key: Key('kill_page'))),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('push_btn')));
      await tester.pumpAndSettle();
      final TestGesture gesture =
          await tester.startGesture(const Offset(12, 400));
      await gesture.moveBy(const Offset(55, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 32));

      // 回弹中途直接由外部强制 popUntil 移除该路由
      navKey.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('kill_page')), findsNothing);
      expect(navKey.currentState!.userGestureInProgress, isFalse);
      expect(PrismPointerField.instance.transitionSuspendCount, 0);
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
