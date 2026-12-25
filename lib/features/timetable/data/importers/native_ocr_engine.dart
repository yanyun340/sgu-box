import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_timetable_parser.dart';

class NativeOcrEngine implements OfflineOcrEngine {
  const NativeOcrEngine();

  static const _channel = MethodChannel('sgu_box/timetable_ocr');

  static final _headerWeekRegex = RegExp(r'第(\d{1,2})(?:教学)?周');
  static final _englishWeekRegex = RegExp(r'week(\d{1,2})', caseSensitive: false);
  static final _cardWeekRegex = RegExp(
    r'[（(]?\s*第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*(?:(单|双)\s*周|周(?:\s*[（(]?(单|双)周?[)）]?)?)\s*[)）]?',
  );
  static final _roomLineRegex = RegExp(
    r'^(?:(?:教学楼|实验楼|西区实验教学楼|西区实验楼|信息楼|综合楼|外语楼|理科楼|文科楼|艺术楼|理工楼|科技楼|笃行楼|致远楼|厚德楼|明德楼|英东楼|英东|田家炳|逸夫楼|紫荆|丹霞|仁智|明辨|体育馆|体育场|田径场|游泳馆|实训楼|大礼堂|阶梯教室|机房|教[一二三四五六七八九十\d]|主楼|北楼|南楼|东楼|西楼|南区|北区|东区|西区).*|[A-Za-z]?\d{3,4}(?:[-_]\d+)?|\S*(?:楼|馆|室|场|厅|中心)[A-Za-z0-9\-一二三四五六七八九十\.…]*)$',
  );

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
    final weekMatch =
        _headerWeekRegex.firstMatch(header) ?? _englishWeekRegex.firstMatch(header);
    final week = int.tryParse(weekMatch?.group(1) ?? '');
    final weekText = week != null && week >= 1 && week <= 25 ? '$week' : '?';
    return [
      for (final card in cards.cast<Map>()) _formatCard(card, weekText),
    ];
  }

  // 周视图只能证明截图这一周有课；若卡片内本身带周次区间（如 1-16周）则优先保留，其余无法确认字段留待校对。
  static String _formatCard(Map card, String fallbackWeek) {
    final dayNum = ((card['day'] as int?) ?? 1).clamp(1, 7);
    final day = '一二三四五六日'[dayNum - 1];
    var working = OcrTimetableParser.normalizeText(
      (card['text'] as String? ?? ''),
    );

    String weekPart = '第$fallbackWeek周';
    final embeddedWeek = _cardWeekRegex.firstMatch(working);
    if (embeddedWeek != null) {
      final wStart = int.tryParse(embeddedWeek.group(1) ?? '');
      final wEnd = int.tryParse(embeddedWeek.group(2) ?? '') ?? wStart;
      if (wStart != null &&
          wEnd != null &&
          wStart >= 1 &&
          wEnd >= wStart &&
          wEnd <= 25) {
        final parity = embeddedWeek.group(3) ?? embeddedWeek.group(4) ?? '';
        final range = wStart == wEnd ? '$wStart' : '$wStart-$wEnd';
        weekPart = '第$range$parity周';
        working = working.replaceRange(
          embeddedWeek.start,
          embeddedWeek.end,
          '\n',
        );
      }
    }

    String course;
    String roomText;
    if (working.contains('@')) {
      final compact = working.replaceAll(RegExp(r'\s'), '');
      final parts = compact.split('@');
      course = parts.first.isEmpty ? '?' : parts.first;
      roomText = parts.length > 1 ? parts.skip(1).join() : '';
    } else {
      final lines = working
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'\s+'), ''))
          .map((l) => l.replaceFirst(RegExp(r'^[•·●▪📍]+'), ''))
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) {
        course = '?';
        roomText = '';
      } else if (lines.length >= 2 && _roomLineRegex.hasMatch(lines.last)) {
        roomText = lines.last;
        course = lines.sublist(0, lines.length - 1).join();
      } else {
        course = lines.join();
        roomText = '';
      }
    }

    final room = roomText.isNotEmpty ? ' @$roomText' : '';
    return '周$day 第${card['start']}-${card['end'] ?? '?'}节 $weekPart $course$room';
  }
}
