import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../features/automation/presentation/class_assistant.dart';
import '../../features/campus_guide/presentation/campus_guide_page.dart';
import '../../features/campus_map/presentation/campus_map_page.dart';
import '../../features/chaoxing/domain/chaoxing_homework_models.dart';
import '../../features/chaoxing/presentation/chaoxing_homework_detail_page.dart';
import '../../features/chaoxing/presentation/chaoxing_homework_page.dart';
import '../../features/chaoxing/presentation/chaoxing_webview_page.dart';
import '../../features/exam/presentation/exam_page.dart';
import '../../features/home/presentation/home_page.dart';
import '../../features/identity_code/presentation/cainiao_code_webview_page.dart';
import '../../features/identity_code/presentation/identity_code_page.dart';
import '../../features/identity_code/presentation/pdd_code_webview_page.dart';
import '../../features/identity_code/presentation/pdd_login_webview_page.dart';
import '../../features/laundry/domain/laundry_machine.dart';
import '../../features/laundry/presentation/laundry_page.dart';
import '../../features/shuttle/presentation/shuttle_page.dart';
import '../../features/timetable/presentation/import_hub_page.dart';
import '../../features/timetable/presentation/jw_import_webview_page.dart';
import '../../features/timetable/presentation/timetable_page.dart';
import '../../features/toolbox/presentation/toolbox_page.dart';
import '../../features/water/presentation/quzhi_qr_scan_page.dart';
import '../../features/water/presentation/water_page.dart';
import '../widgets/anchored_blur_menu.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/telegram_floating_nav_bar.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/home',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return _MainShell(navigationShell: navigationShell);
      },
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) => const HomePage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/timetable',
              builder: (context, state) => const TimetablePage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/code',
              builder: (context, state) => const IdentityCodePage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/toolbox',
              builder: (context, state) => const ToolboxPage(),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/class-assistant',
      builder: (context, state) => const ClassAssistantPage(),
    ),
    GoRoute(
      path: '/exams',
      builder: (context, state) => const ExamPage(),
    ),
    GoRoute(
      path: '/import-hub',
      builder: (context, state) => const ImportHubPage(),
    ),
    GoRoute(
      path: '/jw-import',
      builder: (context, state) => const JwImportWebViewPage(),
    ),
    GoRoute(
      path: '/chaoxing',
      builder: (context, state) => ChaoxingWebViewPage(
        initialUrl: state.uri.queryParameters['url'],
        initialMode: state.uri.queryParameters['mode'],
      ),
    ),
    GoRoute(
      path: '/chaoxing/homework',
      builder: (context, state) => const ChaoxingHomeworkPage(),
    ),
    GoRoute(
      path: '/chaoxing/homework/detail',
      builder: (context, state) {
        final item = state.extra;
        if (item is ChaoxingHomeworkItem) {
          return ChaoxingHomeworkDetailPage(item: item);
        }
        return const ChaoxingHomeworkPage();
      },
    ),
    GoRoute(
      path: '/cainiao-code',
      builder: (context, state) => CainiaoCodeWebViewPage(
        initialOpenLogin: state.uri.queryParameters['login'] == '1',
      ),
    ),
    GoRoute(
      path: '/pdd-code',
      builder: (context, state) => PddCodeWebViewPage(
        initialOpenLogin: state.uri.queryParameters['login'] == '1',
      ),
    ),
    GoRoute(
      path: '/pdd-login',
      builder: (context, state) => const PddLoginWebViewPage(),
    ),
    GoRoute(
      path: '/laundry',
      builder: (context, state) => LaundryPage(
        highlightMachineSn:
            int.tryParse(state.uri.queryParameters['highlightSn'] ?? ''),
        highlightKind: LaundryMachineKind.values
            .where((kind) => kind.name == state.uri.queryParameters['kind'])
            .firstOrNull,
      ),
    ),
    GoRoute(
      path: '/campus-guide',
      builder: (context, state) => const CampusGuidePage(),
    ),
    GoRoute(
      path: '/campus-map',
      name: '/campus-map',
      builder: (context, state) => CampusMapPage(
        initialPoiId: state.uri.queryParameters['poiId'],
      ),
    ),
    GoRoute(
      path: '/shuttle',
      name: '/shuttle',
      builder: (context, state) => const ShuttlePage(),
    ),
    GoRoute(
      path: '/water',
      builder: (context, state) => const WaterPage(),
    ),
    GoRoute(
      path: '/quzhi-scan',
      name: '/quzhi-scan',
      builder: (context, state) => const QuzhiQrScanPage(),
    ),
  ],
);

class _MainShell extends StatelessWidget {
  const _MainShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: anchoredBlurBackdropKey,
      child: LiquidGlassAmbientBackdrop(
        forcePaint: true,
        child: Scaffold(
          extendBody: true,
          body: navigationShell,
          bottomNavigationBar: TelegramFloatingNavBar(
            currentIndex: navigationShell.currentIndex,
            onSelected: (idx) {
              navigationShell.goBranch(
                idx,
                initialLocation: idx == navigationShell.currentIndex,
              );
            },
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
              TelegramNavItem(
                icon: CupertinoIcons.qrcode,
                selectedIcon: CupertinoIcons.qrcode_viewfinder,
                label: '身份码',
              ),
              TelegramNavItem(
                icon: CupertinoIcons.square_grid_2x2,
                selectedIcon: CupertinoIcons.square_grid_2x2_fill,
                label: '工具箱',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
