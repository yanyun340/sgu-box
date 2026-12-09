import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 从 Android 原生采集到的单条取件消息
class CapturedPickupMessage {
  const CapturedPickupMessage({
    required this.source,
    required this.text,
    required this.timestamp,
  });

  final String source;
  final String text;
  final DateTime timestamp;
}

/// Android 双通道取件码采集桥接（系统通知监听 + 可选近 7 天短信扫描，纯离线）
class PickupCollectorService {
  PickupCollectorService._();

  static const _channel = MethodChannel('sgu_box/pickup_collector');

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Future<bool> isNotificationListenerEnabled() async {
    if (!isSupported) return false;
    try {
      final res =
          await _channel.invokeMethod<bool>('isNotificationListenerEnabled');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openNotificationListenerSettings() async {
    if (!isSupported) return false;
    try {
      final res = await _channel
          .invokeMethod<bool>('openNotificationListenerSettings');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<CapturedPickupMessage>> consumeCapturedNotifications() async {
    if (!isSupported) return const [];
    try {
      final raw = await _channel
          .invokeMethod<List<dynamic>>('consumeCapturedNotifications');
      return _parseList(raw);
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> hasSmsPermission() async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('hasSmsPermission');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestSmsPermission() async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('requestSmsPermission');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<CapturedPickupMessage>> readRecentSms({
    int days = 7,
  }) async {
    if (!isSupported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'readRecentSms',
        {'days': days},
      );
      return _parseList(raw);
    } catch (_) {
      return const [];
    }
  }

  static List<CapturedPickupMessage> _parseList(List<dynamic>? raw) {
    if (raw == null || raw.isEmpty) return const [];
    final out = <CapturedPickupMessage>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final text = item['text']?.toString().trim() ?? '';
      if (text.isEmpty) continue;
      final source = item['source']?.toString().trim() ?? '';
      final tsMs = (item['timestamp'] as num?)?.toInt();
      out.add(
        CapturedPickupMessage(
          source: source,
          text: text,
          timestamp: tsMs != null
              ? DateTime.fromMillisecondsSinceEpoch(tsMs)
              : DateTime.now(),
        ),
      );
    }
    return out;
  }
}
