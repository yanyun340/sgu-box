import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../router/app_router.dart';

/// 接收 Android 通知点击传递的定向路由（兼容冷启动与后台热唤醒）。
class NativeNavigationService {
  static const _channel = MethodChannel('sgu_box/navigation');
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'navigate' && call.arguments is String) {
        _dispatchRoute(call.arguments as String);
      }
    });

    try {
      final initial =
          await _channel.invokeMethod<String>('consumeInitialRoute');
      if (initial != null && initial.isNotEmpty) {
        _dispatchRoute(initial);
      }
    } catch (_) {
      // 忽略测试环境或非原生实现下的通道异常
    }
  }

  static void _dispatchRoute(String raw) {
    final route = raw.trim();
    if (route == '/timetable') {
      appRouter.go('/timetable');
      return;
    }
    if (route == '/laundry' || route.startsWith('/laundry?highlightSn=')) {
      // push 后 currentConfiguration.uri 仍指向底层页面，需要查看栈顶路由。
      if (appRouter.routerDelegate.currentConfiguration.isNotEmpty &&
          appRouter.state.uri.path == '/laundry') {
        appRouter.replace(route);
      } else {
        appRouter.push(route);
      }
    }
  }
}
