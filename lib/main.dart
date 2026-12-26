import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/router/app_router.dart';
import 'core/services/changelog_service.dart';
import 'core/services/native_navigation_service.dart';
import 'core/services/quick_actions_service.dart';
import 'core/services/update_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_controller.dart';
import 'core/widgets/update_dialog.dart';
import 'core/widgets/whats_new_dialog.dart';
import 'features/automation/data/class_automation_service.dart';
import 'features/laundry/data/laundry_tracker_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: SguBoxApp()));
}

class SguBoxApp extends ConsumerStatefulWidget {
  const SguBoxApp({super.key});

  @override
  ConsumerState<SguBoxApp> createState() => _SguBoxAppState();
}

class _SguBoxAppState extends ConsumerState<SguBoxApp> {
  @override
  void initState() {
    super.initState();
    ref.read(classAutomationProvider);
    ref.read(laundryTrackerProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      QuickActionsService.init(rootNavigatorKey);
      NativeNavigationService.init();
      _runStartupDialogs();
    });
  }

  Future<void> _runStartupDialogs() async {
    // 1. 若为更新后首次进入当前版本，先展示本次更新内容弹窗
    final whatsNew = await ChangelogService.checkWhatsNew();
    final ctx1 = rootNavigatorKey.currentContext;
    if (whatsNew != null && ctx1 != null && ctx1.mounted) {
      await WhatsNewDialog.showForRelease(ctx1, whatsNew);
    }

    // 2. 再静默检查远端是否有更新版本，避免两个弹窗重叠
    final result = await UpdateService.checkForUpdate();
    final ctx2 = rootNavigatorKey.currentContext;
    if (result.hasUpdate && ctx2 != null && ctx2.mounted) {
      UpdateDialog.show(
        ctx2,
        currentVersion: result.currentVersion,
        release: result.release!,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final liquidGlass = ref.watch(liquidGlassProvider);
    final atmosphere = ref.watch(prismAtmosphereProvider);
    return MaterialApp.router(
      title: '韶院盒子',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [
        Locale('zh', 'CN'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(
        liquidGlass: liquidGlass,
        hasAmbientBackdrop: liquidGlass,
        atmosphere: atmosphere,
      ),
      darkTheme: AppTheme.dark(
        liquidGlass: liquidGlass,
        hasAmbientBackdrop: liquidGlass,
        atmosphere: atmosphere,
      ),
      themeMode: themeMode,
      scrollBehavior: const _IosScrollBehavior(),
      routerConfig: appRouter,
    );
  }
}

class _IosScrollBehavior extends MaterialScrollBehavior {
  const _IosScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
