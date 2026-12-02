import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:quick_actions/quick_actions.dart';
import '../router/app_router.dart';
import 'launch_service.dart';

/// 长按桌面 App 图标快捷菜单（Android & iOS 原生支持）
class QuickActionsService {
  QuickActionsService._();

  static const _quickActions = QuickActions();
  static bool _initialized = false;

  static void init(GlobalKey<NavigatorState> navigatorKey) {
    if (kIsWeb || _initialized) return;
    _initialized = true;

    _quickActions.initialize((String shortcutType) {
      final ctx = navigatorKey.currentContext;
      switch (shortcutType) {
        case 'shower_scan':
          if (ctx != null) {
            LaunchService.openWeChatScan(ctx, sceneHint: '塔内生活');
          }
        case 'laundry_scan':
          if (ctx != null) {
            LaunchService.openWeChatScan(ctx, sceneHint: 'C+服务端');
          }
        case 'identity_code':
          appRouter.go('/code');
      }
    });

    _quickActions.setShortcutItems(const [
      ShortcutItem(
        type: 'shower_scan',
        localizedTitle: '洗澡扫码 · 塔内生活',
        icon: 'ic_launcher',
      ),
      ShortcutItem(
        type: 'laundry_scan',
        localizedTitle: '洗衣扫码 · C+服务端',
        icon: 'ic_launcher',
      ),
      ShortcutItem(
        type: 'identity_code',
        localizedTitle: '快递身份码',
        icon: 'ic_launcher',
      ),
    ]);
  }
}
