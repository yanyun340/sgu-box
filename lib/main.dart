import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/router/app_router.dart';
import 'core/services/quick_actions_service.dart';
import 'core/services/update_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_controller.dart';
import 'core/widgets/update_dialog.dart';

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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      QuickActionsService.init(rootNavigatorKey);
      _silentCheckUpdate();
    });
  }

  Future<void> _silentCheckUpdate() async {
    final result = await UpdateService.checkForUpdate();
    final ctx = rootNavigatorKey.currentContext;
    if (result.hasUpdate && ctx != null && ctx.mounted) {
      UpdateDialog.show(
        ctx,
        currentVersion: result.currentVersion,
        release: result.release!,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp.router(
      title: '韶院盒子',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: appRouter,
    );
  }
}
