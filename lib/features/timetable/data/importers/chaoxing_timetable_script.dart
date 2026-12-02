import 'dart:convert';
import '../../domain/course_model.dart';

/// 学习通（Chaoxing）课表 WebView 注入脚本与 Dart 解析器
class ChaoxingTimetableScript {
  ChaoxingTimetableScript._();

  static const int _paletteSize = 7;

  /// 注入到学习通课表页面（如超星课程表 / 教务课表 H5 页）的提取脚本
  ///
  /// 优先扫描标准课表卡片节点（`.course-item` / `.kb_item` / `[data-day]`），
  /// 并兼容常见 `<table>` 网格结构与嵌套 `<iframe>`，返回 JSON 数组字符串。
  static const String extractJs = r'''
    (function() {
      var results = [];
      var seen = {};

      function parseWeekInfo(text) {
        var startWeek = 1, endWeek = 16, parity = 'all';
        var wm = text.match(/第?\s*(\d{1,2})\s*[-~至—]\s*(\d{1,2})\s*周(?:\s*[（(]?(单|双)周?[）)]?)?/);
        if (wm) {
          startWeek = parseInt(wm[1], 10) || 1;
          endWeek = parseInt(wm[2], 10) || 16;
          if (wm[3] === '单') parity = 'odd';
          if (wm[3] === '双') parity = 'even';
        } else if (text.indexOf('单周') !== -1) {
          parity = 'odd';
        } else if (text.indexOf('双周') !== -1) {
          parity = 'even';
        }
        return { startWeek: startWeek, endWeek: endWeek, parity: parity };
      }

      function parseSectionInfo(text, fallbackStart, fallbackSpan) {
        var sm = text.match(/第?\s*(\d{1,2})\s*(?:[-~至—]\s*(\d{1,2}))?\s*节/);
        if (sm) {
          var s = parseInt(sm[1], 10) || fallbackStart;
          var e = sm[2] ? (parseInt(sm[2], 10) || s) : s;
          return { startSection: s, endSection: Math.max(s, e) };
        }
        return {
          startSection: fallbackStart,
          endSection: Math.min(12, fallbackStart + Math.max(1, fallbackSpan) - 1)
        };
      }

      function pushCourse(item) {
        if (!item.name) return;
        var key = [item.name, item.weekday, item.startSection, item.endSection, item.startWeek, item.endWeek, item.parity].join('|');
        if (seen[key]) return;
        seen[key] = true;
        results.push(item);
      }

      function scanDoc(doc) {
        // 1) 学习通 H5 课表卡片选择器
        var cards = doc.querySelectorAll('.course-item, .kb_item, .schedule-item, [data-course-name], [data-day]');
        cards.forEach(function(card) {
          var text = (card.innerText || '').trim();
          if (text.length < 2) return;
          var lines = text.split(/\n+/).map(function(s) { return s.trim(); }).filter(Boolean);
          var dayAttr = parseInt(card.getAttribute('data-day') || card.getAttribute('data-weekday') || '0', 10);
          var startAttr = parseInt(card.getAttribute('data-start') || card.getAttribute('data-section') || '1', 10);
          var spanAttr = parseInt(card.getAttribute('data-span') || card.getAttribute('data-step') || '2', 10);
          if (dayAttr >= 1 && dayAttr <= 7) {
            var week = parseWeekInfo(text);
            var sec = parseSectionInfo(text, startAttr, spanAttr);
            pushCourse({
              name: (card.getAttribute('data-course-name') || lines[0] || '').slice(0, 32),
              location: (card.getAttribute('data-location') || lines[1] || '').replace(/^@/, '').slice(0, 24),
              teacher: (card.getAttribute('data-teacher') || lines[2] || '').slice(0, 16),
              weekday: dayAttr,
              startSection: sec.startSection,
              endSection: sec.endSection,
              startWeek: week.startWeek,
              endWeek: week.endWeek,
              parity: week.parity
            });
          }
        });

        // 2) 兜底扫描标准课表 table
        var tables = doc.querySelectorAll('table');
        tables.forEach(function(table) {
          var rows = table.querySelectorAll('tr');
          if (rows.length < 4) return;
          rows.forEach(function(row, rIdx) {
            if (rIdx === 0) return;
            var cells = row.querySelectorAll('td');
            cells.forEach(function(cell, cIdx) {
              if (cIdx === 0 || cIdx > 7) return;
              var text = (cell.innerText || '').trim();
              if (text.length < 3) return;
              var lines = text.split(/\n+/).map(function(s) { return s.trim(); }).filter(Boolean);
              if (lines.length === 0) return;
              var fallbackStart = Math.min(11, Math.max(1, (rIdx - 1) * 2 + 1));
              var rowSpan = parseInt(cell.getAttribute('rowspan') || '2', 10) || 2;
              var week = parseWeekInfo(text);
              var sec = parseSectionInfo(text, fallbackStart, rowSpan);
              pushCourse({
                name: lines[0].slice(0, 32),
                location: (lines[1] || '').replace(/^@/, '').slice(0, 24),
                teacher: (lines[2] || '').slice(0, 16),
                weekday: cIdx,
                startSection: sec.startSection,
                endSection: sec.endSection,
                startWeek: week.startWeek,
                endWeek: week.endWeek,
                parity: week.parity
              });
            });
          });
        });

        // 3) 递归扫描同源 iframe
        var frames = doc.querySelectorAll('iframe');
        frames.forEach(function(f) {
          try {
            if (f.contentDocument) scanDoc(f.contentDocument);
          } catch (e) {}
        });
      }

      scanDoc(document);
      return JSON.stringify(results);
    })();
  ''';

  /// 解析 `WebViewController.runJavaScriptReturningResult(extractJs)` 的返回值
  static List<Course> parseWebViewResult(Object? rawResult) {
    if (rawResult == null) return const [];
    var rawJson = rawResult.toString().trim();
    if (rawJson.isEmpty || rawJson == 'null') return const [];

    try {
      // Android WebView 返回字符串时可能多包一层 JSON 引号
      if (rawJson.startsWith('"') && rawJson.endsWith('"')) {
        final unwrapped = jsonDecode(rawJson);
        if (unwrapped is String) {
          rawJson = unwrapped;
        }
      }

      final decoded = jsonDecode(rawJson);
      if (decoded is! List) return const [];

      final results = <Course>[];
      final colorMap = <String, int>{};
      final baseTs = DateTime.now().millisecondsSinceEpoch;

      for (var i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is! Map<String, dynamic>) continue;

        final name = (item['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;

        final colorIndex = colorMap.putIfAbsent(
          name,
          () => colorMap.length % _paletteSize,
        );

        final startSection =
            ((item['startSection'] as num?)?.toInt() ?? 1).clamp(1, 12);
        final endSection =
            ((item['endSection'] as num?)?.toInt() ?? (startSection + 1))
                .clamp(startSection, 12);
        final startWeek =
            ((item['startWeek'] as num?)?.toInt() ?? 1).clamp(1, 25);
        final endWeek =
            ((item['endWeek'] as num?)?.toInt() ?? 16).clamp(startWeek, 25);

        results.add(
          Course.fromMap({
            ...item,
            'id': 'chaoxing_${baseTs}_$i',
            'name': name,
            'startSection': startSection,
            'endSection': endSection,
            'startWeek': startWeek,
            'endWeek': endWeek,
            'colorIndex': colorIndex,
          }),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }
}
