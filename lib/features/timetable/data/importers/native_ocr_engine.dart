import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_timetable_parser.dart';

class NativeOcrEngine implements OfflineOcrEngine {
  const NativeOcrEngine();

  static const _channel = MethodChannel('sgu_box/timetable_ocr');

  @override
  bool get isAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<List<String>> recognizeLines(String imagePath) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'recognize',
      {'path': imagePath},
    );
    final cards = result?['cards'] as List?;
    if (cards == null || cards.isEmpty) {
      return (result?['lines'] as List?)?.cast<String>() ?? const [];
    }
    final header =
        (result?['header'] as String? ?? '').replaceAll(RegExp(r'\s'), '');
    final week =
        int.tryParse(RegExp(r'第(\d{1,2})周').firstMatch(header)?.group(1) ?? '');
    final weekText = week != null && week >= 1 && week <= 25 ? '$week' : '?';
    return [
      for (final card in cards.cast<Map>()) _formatCard(card, weekText),
    ];
  }

  // 周视图只能证明截图这一周有课。保留无法确认的字段，校对后再导入。
  static String _formatCard(Map card, String week) {
    final day = '一二三四五六日'[(card['day'] as int) - 1];
    final raw = (card['text'] as String)
        .replaceAll(RegExp(r'\s'), '')
        .replaceAll('＠', '@');
    final parts = raw.split('@');
    final course = parts.first.isEmpty ? '?' : parts.first;
    final roomText = parts.length > 1 ? parts.skip(1).join() : '';
    final room = roomText.isNotEmpty ? ' @$roomText' : '';
    return '周$day 第${card['start']}-${card['end'] ?? '?'}节 第$week周 $course$room';
  }
}
