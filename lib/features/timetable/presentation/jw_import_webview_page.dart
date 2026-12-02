import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/course_model.dart';
import 'timetable_controller.dart';

/// 教务系统内置 WebView 导入页
/// 用户登录后点击底部按钮，注入通用课表解析脚本（适配正方/强智常见表格结构）
class JwImportWebViewPage extends ConsumerStatefulWidget {
  const JwImportWebViewPage({super.key});

  @override
  ConsumerState<JwImportWebViewPage> createState() => _JwImportWebViewPageState();
}

class _JwImportWebViewPageState extends ConsumerState<JwImportWebViewPage> {
  late final WebViewController _webController;
  late final TextEditingController _urlController;
  double _progress = 0;
  bool _importing = false;

  static const _sguScheduleUrl =
      'http://jwc.sgu.edu.cn/jsxsd/xskb/xskb_list.do';

  @override
  void initState() {
    super.initState();
    final initialUrl = ref.read(timetableProvider).jwUrl;
    _urlController = TextEditingController(text: initialUrl);
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onPageFinished: (url) {
            if (mounted && url.startsWith('http')) {
              _urlController.text = url;
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(initialUrl));
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _loadUrl() {
    var raw = _urlController.text.trim();
    if (raw.isEmpty) return;
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'https://$raw';
      _urlController.text = raw;
    }
    ref.read(timetableProvider.notifier).updateJwUrl(raw);
    _webController.loadRequest(Uri.parse(raw));
  }

  Future<void> _extractCourses() async {
    if (_importing) return;
    setState(() => _importing = true);

    const extractJs = r'''
      (function() {
        var results = [];
        function parseWeeks(str) {
          var s = 1, e = 16, parity = 'all';
          var m = str.match(/(\d+)\s*[-~]\s*(\d+)/);
          if (m) { s = parseInt(m[1], 10); e = parseInt(m[2], 10); }
          if (str.indexOf('单') >= 0) parity = 'odd';
          else if (str.indexOf('双') >= 0) parity = 'even';
          return { startWeek: s, endWeek: e, parity: parity };
        }
        function scanDoc(doc) {
          // 1. 优先适配韶关学院强智教务 (.kbcontent)
          var kbTables = doc.querySelectorAll('#kbtable, table');
          kbTables.forEach(function(table) {
            var rows = table.querySelectorAll('tr');
            if (rows.length < 4) return;
            rows.forEach(function(row, rIdx) {
              if (rIdx === 0) return;
              var cells = row.querySelectorAll('td');
              cells.forEach(function(cell, cIdx) {
                if (cIdx === 0 || cIdx > 7) return;
                var kbDiv = cell.querySelector('.kbcontent');
                var text = ((kbDiv ? kbDiv.innerText : cell.innerText) || '').trim();
                if (text.length < 4) return;
                var blocks = text.split(/-----+|={3,}/).map(function(b){ return b.trim(); }).filter(Boolean);
                blocks.forEach(function(block) {
                  var lines = block.split(/\n+/).map(function(s){ return s.trim(); }).filter(Boolean);
                  if (lines.length < 2) return;
                  var wk = parseWeeks(block);
                  var section = Math.min(11, Math.max(1, (rIdx - 1) * 2 + 1));
                  var location = '';
                  var teacher = '';
                  for (var i = 1; i < lines.length; i++) {
                    var ln = lines[i];
                    if (/周|节|\d+-\d+/.test(ln)) continue;
                    if (!teacher && ln.length <= 8 && !/\d/.test(ln)) teacher = ln;
                    else if (!location) location = ln.slice(0, 18);
                  }
                  results.push({
                    name: lines[0].slice(0, 24),
                    teacher: teacher,
                    location: location || (lines[1] ? lines[1].slice(0, 18) : ''),
                    weekday: Math.min(7, Math.max(1, cIdx)),
                    startSection: section,
                    endSection: Math.min(12, section + 1),
                    startWeek: wk.startWeek,
                    endWeek: wk.endWeek,
                    parity: wk.parity
                  });
                });
              });
            });
          });
          var frames = doc.querySelectorAll('iframe');
          frames.forEach(function(f) {
            try { if (f.contentDocument) scanDoc(f.contentDocument); } catch(e) {}
          });
        }
        scanDoc(document);
        return JSON.stringify(results);
      })();
    ''';

    try {
      final res = await _webController.runJavaScriptReturningResult(extractJs);
      var rawJson = res.toString();
      // Android WebView 返回字符串时可能多包一层引号，需要解包
      if (rawJson.startsWith('"') && rawJson.endsWith('"')) {
        rawJson = jsonDecode(rawJson) as String;
      }
      final decoded = jsonDecode(rawJson) as List<dynamic>;
      if (decoded.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('未在当前页面检测到课表表格，请先登录并进入「个人课表查询」页面后再试'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        final imported = <Course>[];
        for (var i = 0; i < decoded.length; i++) {
          final item = decoded[i] as Map<String, dynamic>;
          imported.add(
            Course.fromMap({
              ...item,
              'id': 'jw_${DateTime.now().millisecondsSinceEpoch}_$i',
              'colorIndex': i % AppColors.courseBgPalette.length,
            }),
          );
        }
        await ref.read(timetableProvider.notifier).replaceAllCourses(imported);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('成功导入 ${imported.length} 节课程！'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          Navigator.of(context).pop();
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('解析失败：$e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('教务课表导入'),
        actions: [
          TextButton(
            onPressed: () {
              _urlController.text = _sguScheduleUrl;
              _webController.loadRequest(Uri.parse(_sguScheduleUrl));
            },
            child: const Text('直达课表页'),
          ),
          IconButton(
            tooltip: '刷新页面',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _webController.reload(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _loadUrl(),
                    decoration: const InputDecoration(
                      hintText: '输入学校教务系统网址',
                      prefixIcon: Icon(Icons.language_rounded, size: 18),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _loadUrl,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                  child: const Text('前往'),
                ),
              ],
            ),
          ),
          if (_progress < 1.0)
            LinearProgressIndicator(
              value: _progress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: AppColors.primary,
            ),
          Expanded(
            child: WebViewWidget(controller: _webController),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '登录并打开课表页后点击导入（账号密码仅留本地）',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _importing ? null : _extractCourses,
                    icon: _importing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.download_done_rounded, size: 18),
                    label: const Text('解析导入'),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
