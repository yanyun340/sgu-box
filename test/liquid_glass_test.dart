import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/theme/theme_controller.dart';
import 'package:sgu_box/core/widgets/app_bottom_sheet.dart';
import 'package:sgu_box/core/widgets/ios_segmented_control.dart';
import 'package:sgu_box/core/widgets/liquid_glass.dart';
import 'package:sgu_box/core/widgets/tactile_card.dart';
import 'package:sgu_box/core/widgets/telegram_floating_nav_bar.dart';
import 'package:sgu_box/features/toolbox/presentation/toolbox_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiquidGlassNotifier & AppTheme tokens', () {
    test('defaults to enabled and persists toggled state', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(liquidGlassProvider), isTrue);

      await container.read(liquidGlassProvider.notifier).setEnabled(false);
      expect(container.read(liquidGlassProvider), isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('sgu_box_liquid_glass_v1'), isFalse);

      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      restored.read(liquidGlassProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(restored.read(liquidGlassProvider), isFalse);
    });

    test('AppTheme exposes Liquid Glass palette and transparent scaffold only with ambient backdrop', () {
      final defaultLight = AppTheme.light();
      expect(
        defaultLight.extension<AppSurfacePalette>()!.liquidGlassEnabled,
        isTrue,
      );
      expect(defaultLight.scaffoldBackgroundColor, AppSurfacePalette.light.canvas);

      final backdropLight = AppTheme.light(
        liquidGlass: true,
        hasAmbientBackdrop: true,
      );
      expect(backdropLight.scaffoldBackgroundColor, Colors.transparent);

      final flatDark = AppTheme.dark(
        liquidGlass: false,
        hasAmbientBackdrop: true,
      );
      expect(
        flatDark.extension<AppSurfacePalette>()!.liquidGlassEnabled,
        isFalse,
      );
      expect(
        flatDark.scaffoldBackgroundColor,
        AppSurfacePalette.classicDark.canvas,
      );
      expect(
        defaultLight.extension<AppSurfacePalette>()!.surface.a,
        lessThan(1.0),
      );
      expect(
        AppTheme.light(liquidGlass: false)
            .extension<AppSurfacePalette>()!
            .surface
            .a,
        1.0,
      );
      expect(
        AppTheme.light(
          liquidGlass: true,
          atmosphere: PrismAtmosphere.warmAlabaster,
        ).extension<AppSurfacePalette>()!.isWarm,
        isTrue,
      );
    });

    test('PrismAtmosphereNotifier defaults to obsidianCaustics and persists selection', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(prismAtmosphereProvider),
        PrismAtmosphere.obsidianCaustics,
      );
      await container
          .read(prismAtmosphereProvider.notifier)
          .setAtmosphere(PrismAtmosphere.liquidMica);
      expect(
        container.read(prismAtmosphereProvider),
        PrismAtmosphere.liquidMica,
      );

      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      restored.read(prismAtmosphereProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        restored.read(prismAtmosphereProvider),
        PrismAtmosphere.liquidMica,
      );
    });

    test('PrismPointerField shared ambient clock ticks when acquired and stops when released', () async {
      final field = PrismPointerField.instance;
      final before = field.ambientTimeSec.value;
      field.setTargetParallax(const Offset(0.8, -0.6));
      field.acquireClock();
      try {
        expect(field.activeClockHolders, greaterThanOrEqualTo(1));
        await Future<void>.delayed(const Duration(milliseconds: 90));
        expect(field.ambientTimeSec.value, greaterThan(before));
        expect(field.parallax.value.dx, greaterThan(0.0));
      } finally {
        field.clearTargetParallax();
        field.releaseClock();
      }
      expect(field.activeClockHolders, 0);
      final pausedAt = field.ambientTimeSec.value;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(field.ambientTimeSec.value, pausedAt);
    });
  });

  group('Liquid Glass widgets', () {
    testWidgets('renders LiquidGlassAmbientBackdrop, TactileCard, Pill, SegmentedControl, NavBar, and Glass Sheet in light & dark modes', (tester) async {
      for (final theme in [
        AppTheme.light(liquidGlass: true, hasAmbientBackdrop: true),
        AppTheme.dark(liquidGlass: true, hasAmbientBackdrop: true),
        AppTheme.light(liquidGlass: false),
      ]) {
        var selected = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: LiquidGlassAmbientBackdrop(
              child: Scaffold(
                body: Builder(
                  builder: (ctx) => ListView(
                    children: [
                      const LiquidGlassPill(child: Text('第 16 教学周')),
                      TactileCard(
                        padding: const EdgeInsets.all(16),
                        onTap: () {},
                        child: const Text('液态玻璃卡片'),
                      ),
                      IosSlidingSegmentedControl(
                        labels: const ['选项一', '选项二'],
                        selectedIndex: selected,
                        onSelected: (i) => selected = i,
                      ),
                      FilledButton(
                        onPressed: () {
                          showDialog<void>(
                            context: ctx,
                            builder: (_) => const LiquidGlassDialog(
                              child: Text('玻璃弹窗'),
                            ),
                          );
                        },
                        child: const Text('打开弹窗'),
                      ),
                      FilledButton(
                        onPressed: () {
                          showAppModalBottomSheet<void>(
                            context: ctx,
                            builder: (_) => const AppBottomSheetScaffold(
                              header: Text('玻璃弹层'),
                              body: Text('弹层正文'),
                              footer: Text('确定'),
                            ),
                          );
                        },
                        child: const Text('打开弹层'),
                      ),
                    ],
                  ),
                ),
                bottomNavigationBar: TelegramFloatingNavBar(
                  currentIndex: 0,
                  onSelected: (_) {},
                  items: const [
                    TelegramNavItem(
                      icon: CupertinoIcons.sun_max,
                      selectedIcon: CupertinoIcons.sun_max_fill,
                      label: '今日',
                    ),
                    TelegramNavItem(
                      icon: CupertinoIcons.calendar,
                      selectedIcon: CupertinoIcons.calendar_today,
                      label: '课表',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('第 16 教学周'), findsOneWidget);
        expect(find.text('液态玻璃卡片'), findsOneWidget);
        expect(find.text('选项一'), findsOneWidget);
        // 背景已固定为静态光学画布，挂载后不占用全局 30fps 时钟
        expect(PrismPointerField.instance.activeClockHolders, 0);

        if (theme.extension<AppSurfacePalette>()!.liquidGlassEnabled) {
          // L1 内容卡克制去彩虹追光、低边框强度；L2 悬浮胶囊保留通透真模糊与高光边
          final cardSurface = tester.widget<LiquidGlassSurface>(
            find.descendant(
              of: find.byType(TactileCard),
              matching: find.byType(LiquidGlassSurface),
            ),
          );
          expect(cardSurface.useBackdropBlur, isFalse);
          expect(cardSurface.enablePrismTrack, isFalse);
          expect(cardSurface.rimIntensity, lessThan(0.8));

          final pillSurface = tester.widget<LiquidGlassSurface>(
            find.descendant(
              of: find.byType(LiquidGlassPill),
              matching: find.byType(LiquidGlassSurface),
            ),
          );
          expect(pillSurface.useBackdropBlur, isTrue);
          expect(pillSurface.blurSigma, lessThanOrEqualTo(20));
          expect(pillSurface.rimIntensity, greaterThanOrEqualTo(1.0));
          expect(pillSurface.color!.a, lessThan(0.7));
        }

        await tester.tap(find.text('打开弹窗'));
        await tester.pumpAndSettle();
        expect(find.text('玻璃弹窗'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.tap(find.text('打开弹层'));
        await tester.pumpAndSettle();
        expect(find.text('玻璃弹层'), findsOneWidget);
        expect(find.text('弹层正文'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('ToolboxPage displays and toggles Liquid Glass switch', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ToolboxPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggleLabel = find.text('液态玻璃质感（iOS 风格）');
      await tester.scrollUntilVisible(toggleLabel, 300);
      await tester.pumpAndSettle();

      expect(toggleLabel, findsOneWidget);
      expect(find.textContaining('已开启 · 柔光氛围背板'), findsOneWidget);

      final switchFinder = find.descendant(
        of: find.ancestor(of: toggleLabel, matching: find.byType(Row)).first,
        matching: find.byType(Switch),
      );
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(find.textContaining('已关闭 · 使用经典纯色卡片'), findsOneWidget);
    });

    testWidgets('LiquidGlassPill scales on press and respects disableAnimations', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(liquidGlass: true, hasAmbientBackdrop: true),
          home: Scaffold(
            body: Center(
              child: LiquidGlassPill(
                onTap: () => tapped++,
                child: const Text('第 16 教学周'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pillFinder = find.byType(LiquidGlassPill);
      final scaleFinder = find.descendant(
        of: pillFinder,
        matching: find.byType(AnimatedScale),
      );
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 1.0);

      final gesture = await tester.startGesture(tester.getCenter(pillFinder));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, lessThan(1.0));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 1.0);
      expect(tapped, 1);

      // Reduced motion 时禁用位压缩放，点击回调仍正常触发
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: AppTheme.dark(liquidGlass: true, hasAmbientBackdrop: true),
            home: Scaffold(
              body: Center(
                child: LiquidGlassPill(
                  onTap: () => tapped++,
                  child: const Text('第 16 教学周'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final reducedGesture =
          await tester.startGesture(tester.getCenter(pillFinder));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 1.0);
      await reducedGesture.up();
      await tester.pumpAndSettle();
      expect(tapped, 2);
    });
  });
}
