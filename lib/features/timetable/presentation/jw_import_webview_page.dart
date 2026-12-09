import 'dart:async';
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
  ConsumerState<JwImportWebViewPage> createState() =>
      _JwImportWebViewPageState();
}

class _JwImportWebViewPageState extends ConsumerState<JwImportWebViewPage> {
  late final WebViewController _webController;
  late final TextEditingController _urlController;
  Timer? _timeoutTimer;

  double _progress = 0;
  bool _isLoading = true;
  bool _importing = false;
  bool _autoSwitchedToWebVpn = false;
  String? _errorTitle;
  String? _errorDetail;

  static const _campusDirectUrl = 'http://jwc.sgu.edu.cn/jsxsd/';
  static const _webVpnUrl = 'https://webvpn.sgu.edu.cn/users/sign_in';
  static const _sguScheduleUrl =
      'http://jwc.sgu.edu.cn/jsxsd/xskb/xskb_list.do';
  static const _loadTimeout = Duration(seconds: 8);

  /// 教务课表 DOM 解析脚本（适配韶关学院强智教务 `#kbtable` 及通用课表表格）
  static const String extractCoursesJs = r'''
      (function() {
        var results = [];
        var seenKeys = {};

        function cleanText(s) {
          return (s || '').replace(/\u00a0/g, ' ').replace(/\s+/g, ' ').trim();
        }

        function parseHtmlFragment(html) {
          return new DOMParser().parseFromString(html || '', 'text/html').body;
        }

        function htmlToLines(html) {
          var withBreaks = (html || '')
            .replace(/<br\s*\/?>/gi, '\n')
            .replace(/<\/(p|div|li|tr)>/gi, '\n');
          var body = parseHtmlFragment(withBreaks);
          return (body.textContent || '')
            .replace(/\u00a0/g, ' ')
            .split(/\n+/)
            .map(function(s) { return s.replace(/\s+/g, ' ').trim(); })
            .filter(Boolean);
        }

        function parseWeekSegments(str) {
          var raw = cleanText(str);
          if (!raw) return [{ startWeek: 1, endWeek: 16, parity: 'all' }];
          var parity = 'all';
          if (raw.indexOf('单') >= 0) parity = 'odd';
          else if (raw.indexOf('双') >= 0) parity = 'even';

          // 去掉括号里的节次标注如 [01-02节]，保留周次部分
          var weekPart = raw.replace(/\[[^\]]*\]/g, ' ');
          var mBlock = weekPart.match(/(\d+(?:\s*[-~]\s*\d+)?(?:\s*[,，、]\s*\d+(?:\s*[-~]\s*\d+)?)*)\s*[\(（]?\s*[单双]?周/);
          var expr = mBlock ? mBlock[1] : weekPart;
          var parts = expr.split(/[,，、]/);
          var segs = [];
          for (var i = 0; i < parts.length; i++) {
            var p = parts[i].trim();
            if (!p) continue;
            var rm = p.match(/^(\d+)\s*[-~]\s*(\d+)$/);
            if (rm) {
              var s = parseInt(rm[1], 10);
              var e = parseInt(rm[2], 10);
              if (s >= 1 && s <= 25 && e >= s && e <= 25) {
                segs.push({ startWeek: s, endWeek: e, parity: parity });
              }
              continue;
            }
            var sm = p.match(/^(\d+)$/);
            if (sm) {
              var w = parseInt(sm[1], 10);
              if (w >= 1 && w <= 25) {
                segs.push({ startWeek: w, endWeek: w, parity: parity });
              }
            }
          }
          if (segs.length === 0) {
            var fbRange = raw.match(/(\d+)\s*[-~]\s*(\d+)/);
            if (fbRange) {
              segs.push({
                startWeek: parseInt(fbRange[1], 10),
                endWeek: parseInt(fbRange[2], 10),
                parity: parity
              });
            } else {
              var fbSingle = raw.match(/(\d+)\s*[\(（]?\s*[单双]?周/);
              if (fbSingle) {
                var sw = parseInt(fbSingle[1], 10);
                segs.push({ startWeek: sw, endWeek: sw, parity: parity });
              } else {
                segs.push({ startWeek: 1, endWeek: 16, parity: parity });
              }
            }
          }
          return segs;
        }

        function parseSectionRange(label, fallbackIndex) {
          var t = cleanText(label).replace(/\s+/g, '');
          if (!t) {
            var base = Math.min(11, Math.max(1, fallbackIndex * 2 + 1));
            return [base, Math.min(12, base + 1)];
          }
          if (/(中午|午休|备注|说明|合计)/.test(t) && !/大节|第?\d+[-~]\d+/.test(t)) {
            return null;
          }
          var bigMap = {
            '一': [1, 2], '1': [1, 2],
            '二': [3, 4], '2': [3, 4],
            '三': [5, 6], '3': [5, 6],
            '四': [7, 8], '4': [7, 8],
            '五': [9, 10], '5': [9, 10],
            '六': [11, 12], '6': [11, 12]
          };
          var bm = t.match(/第?([一二三四五六1-6])大节/);
          if (bm && bigMap[bm[1]]) return bigMap[bm[1]];

          var rm = t.match(/(\d{1,2})\s*[-~,、]\s*(\d{1,2})/);
          if (rm) {
            var s = parseInt(rm[1], 10);
            var e = parseInt(rm[2], 10);
            if (s >= 1 && e >= s && e <= 12) return [s, e];
          }
          var cm = t.match(/(0[1-9]|1[0-2])(0[1-9]|1[0-2])/);
          if (cm) {
            var cs = parseInt(cm[1], 10);
            var ce = parseInt(cm[2], 10);
            if (cs >= 1 && ce >= cs && ce <= 12) return [cs, ce];
          }
          var fb = Math.min(11, Math.max(1, fallbackIndex * 2 + 1));
          return [fb, Math.min(12, fb + 1)];
        }

        function isNoiseLine(ln) {
          return /^(分组名|选课人数|课程编号|班级|学分|考核方式|总学时|教学班)\s*[:：]/.test(ln) ||
                 /^[-\s=_]+$/.test(ln);
        }

        function isWeekLine(ln) {
          return /(\d+\s*[-~]\s*\d+|\d+)\s*[\(（]?\s*[单双]?周/.test(ln) ||
                 /^第?\s*\d+\s*[-~]\s*\d+\s*周/.test(ln);
        }

        function isTeacherLine(ln) {
          return /(教授|副教授|讲师|助教|未评定|实验师|研究员|工程师|老师|教练)/.test(ln);
        }

        function isLocationLine(ln) {
          return /(楼|教室|室|球场|操场|场|馆|区|实验室|机房|中心|基地|田径)/.test(ln);
        }

        function parseBlockHtml(segHtml) {
          var tmp = parseHtmlFragment(segHtml);
          var lines = htmlToLines(segHtml);
          if (lines.length < 2) return null;

          var name = lines[0];
          if (!name || isNoiseLine(name)) return null;

          var teacherEl = tmp.querySelector('font[title*="老师"], font[title*="教师"]');
          var weekEl = tmp.querySelector('font[title*="周次"]');
          var locEl = tmp.querySelector('font[title*="教室"], font[title*="地点"]');

          var teacher = teacherEl ? cleanText(teacherEl.textContent) : '';
          var weekText = weekEl ? cleanText(weekEl.textContent) : '';
          var location = locEl ? cleanText(locEl.textContent) : '';

          for (var i = 1; i < lines.length; i++) {
            var ln = lines[i];
            if (isNoiseLine(ln)) continue;
            if (!weekText && isWeekLine(ln)) {
              weekText = ln;
              continue;
            }
            if (!teacher && (isTeacherLine(ln) || (i === 1 && ln.length <= 16 && !/\d/.test(ln) && !isLocationLine(ln)))) {
              teacher = ln;
              continue;
            }
            if (!location && !isWeekLine(ln) && !isTeacherLine(ln)) {
              location = ln;
            }
          }

          return {
            name: name.slice(0, 32),
            teacher: teacher.slice(0, 24),
            location: location.slice(0, 28),
            weekText: weekText || lines.join(' ')
          };
        }

        function scanTable(doc, table) {
          var rows = table.querySelectorAll('tr');
          if (rows.length < 4) return;
          var validSectionRowIdx = 0;

          rows.forEach(function(row) {
            var rowAllText = cleanText(row.textContent);
            if ((rowAllText.indexOf('星期一') >= 0 && rowAllText.indexOf('星期二') >= 0) ||
                (rowAllText.indexOf('周一') >= 0 && rowAllText.indexOf('周二') >= 0)) {
              return;
            }

            var ths = Array.prototype.slice.call(row.querySelectorAll('th'));
            var tds = Array.prototype.slice.call(row.querySelectorAll('td'));
            if (tds.length === 0) return;

            var rowLabel = '';
            var dayCells = [];
            if (ths.length > 0) {
              rowLabel = ths.map(function(el) { return cleanText(el.textContent); }).join(' ');
              // 强智教务：th 为节次列，后面 7 个 td 依次为星期一..星期日
              dayCells = tds.length > 7 ? tds.slice(tds.length - 7) : tds;
            } else if (tds.length >= 8) {
              // 通用教务：第 0 个 td 为节次列，后面 7 个 td 为星期一..星期日
              rowLabel = cleanText(tds[0].textContent);
              dayCells = tds.slice(1, 8);
            } else if (tds.length === 7) {
              dayCells = tds;
            } else {
              return;
            }

            var secRange = parseSectionRange(rowLabel, validSectionRowIdx);
            if (!secRange) return; // 跳过「中午」「备注」等非上课行
            validSectionRowIdx++;

            dayCells.forEach(function(cell, dayIdx) {
              if (dayIdx < 0 || dayIdx > 6) return;
              var weekday = dayIdx + 1;
              var kbDiv = cell.querySelector('.kbcontent') || cell.querySelector('.kbcontent1');
              var container = kbDiv || cell;
              var rawText = cleanText(container.textContent);
              if (rawText.length < 3) return;

              var rawHtml = container.innerHTML || '';
              var segments = rawHtml.split(/-{5,}|={3,}/).filter(function(s) {
                return cleanText(s.replace(/<[^>]+>/g, '')).length >= 3;
              });

              segments.forEach(function(segHtml) {
                var parsed = parseBlockHtml(segHtml);
                if (!parsed) return;
                var weekSegs = parseWeekSegments(parsed.weekText);
                weekSegs.forEach(function(wk) {
                  var dedupKey = [
                    parsed.name,
                    weekday,
                    secRange[0],
                    secRange[1],
                    wk.startWeek,
                    wk.endWeek,
                    wk.parity
                  ].join('|');
                  if (seenKeys[dedupKey]) return;
                  seenKeys[dedupKey] = true;
                  results.push({
                    name: parsed.name,
                    teacher: parsed.teacher,
                    location: parsed.location,
                    weekday: weekday,
                    startSection: secRange[0],
                    endSection: secRange[1],
                    startWeek: wk.startWeek,
                    endWeek: wk.endWeek,
                    parity: wk.parity
                  });
                });
              });
            });
          });
        }

        function scanDoc(doc) {
          var primary = doc.querySelector('#kbtable');
          if (primary) {
            scanTable(doc, primary);
          } else {
            var tables = doc.querySelectorAll('table');
            tables.forEach(function(t) { scanTable(doc, t); });
          }
          var frames = doc.querySelectorAll('iframe');
          frames.forEach(function(f) {
            try { if (f.contentDocument) scanDoc(f.contentDocument); } catch(e) {}
          });
        }

        scanDoc(document);
        return JSON.stringify(results);
      })();
    ''';

  String _activeMainUrl = '';

  @override
  void initState() {
    super.initState();
    final initialUrl = ref.read(timetableProvider).jwUrl;
    _activeMainUrl = initialUrl;
    _urlController = TextEditingController(text: initialUrl);
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted) return;
            if (url.startsWith('http')) {
              _activeMainUrl = url;
            }
            _startTimeoutWatch();
            setState(() {
              _isLoading = true;
              _progress = 0.08;
              _errorTitle = null;
              _errorDetail = null;
            });
          },
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _progress = (p / 100).clamp(0.0, 1.0);
              if (p >= 100) {
                _isLoading = false;
                _timeoutTimer?.cancel();
              }
            });
          },
          onPageFinished: (url) {
            _timeoutTimer?.cancel();
            if (!mounted) return;
            if (url.startsWith('http')) {
              _urlController.text = url;
            }
            setState(() {
              _isLoading = false;
              _progress = 1.0;
            });
          },
          onWebResourceError: (error) {
            if (!(error.isForMainFrame ?? true)) return;
            _timeoutTimer?.cancel();
            if (!mounted) return;
            if (_tryAutoFallbackToWebVpn()) return;
            setState(() {
              _isLoading = false;
              _progress = 1.0;
              _errorTitle = '无法连接教务系统\n请连接校园网或使用 WebVPN';
              _errorDetail = error.description.isNotEmpty
                  ? '错误详情：${error.description}\n错误码：${error.errorCode}'
                  : '网络连接超时或被拒绝（错误码：${error.errorCode}）';
            });
          },
          onHttpError: (error) {
            final status = error.response?.statusCode;
            if (status == null || status < 400) return;
            final reqUri = error.request?.uri;
            final curUri = Uri.tryParse(
              _activeMainUrl.isNotEmpty
                  ? _activeMainUrl
                  : _urlController.text.trim(),
            );
            if (reqUri != null) {
              final pathLower = reqUri.path.toLowerCase();
              const staticExts = [
                '.ico', '.png', '.jpg', '.jpeg', '.gif', '.svg', '.webp',
                '.css', '.js', '.woff', '.woff2', '.ttf', '.eot', '.map',
              ];
              if (staticExts.any(pathLower.endsWith)) return;
              // 仅忽略跨第三方域名的子资源报错；同主域的站内跳转错误正常提示
              if (curUri != null &&
                  reqUri.host.isNotEmpty &&
                  curUri.host.isNotEmpty &&
                  reqUri.host != curUri.host) {
                return;
              }
            }
            _timeoutTimer?.cancel();
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _progress = 1.0;
              _errorTitle = '教务系统暂不可访问（HTTP $status）';
              _errorDetail = '请确认已连接校园网或学校 VPN，或检查教务系统网址是否正确';
            });
          },
        ),
      );
    _navigateTo(initialUrl, persist: false);
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  void _startTimeoutWatch() {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(_loadTimeout, () {
      if (!mounted || !_isLoading) return;
      if (_tryAutoFallbackToWebVpn()) return;
      setState(() {
        _isLoading = false;
        _progress = 1.0;
        _errorTitle = '无法连接教务系统\n请连接校园网或使用 WebVPN';
        _errorDetail = '连接已超过 ${_loadTimeout.inSeconds} 秒未响应\n校外网络请点击下方「校外 WebVPN 进入」';
      });
    });
  }

  /// 校内直连不可达时自动切到公网可直通的韶关学院 WebVPN（免装 VPN 客户端）
  bool _tryAutoFallbackToWebVpn() {
    final current = _urlController.text.trim();
    if (_autoSwitchedToWebVpn || !current.contains('jwc.sgu.edu.cn')) {
      return false;
    }
    _autoSwitchedToWebVpn = true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('校内直连不可达，已自动切换至韶关学院 WebVPN（校内外通用）'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
    _navigateTo(_webVpnUrl, persist: false);
    return true;
  }

  void _navigateTo(String rawUrl, {bool persist = true}) {
    var raw = rawUrl.trim();
    if (raw.isEmpty) return;
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'https://$raw';
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('请输入有效的教务系统网址'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    _urlController.text = raw;
    if (persist) {
      ref.read(timetableProvider.notifier).updateJwUrl(raw);
    }
    _startTimeoutWatch();
    setState(() {
      _isLoading = true;
      _progress = 0.08;
      _errorTitle = null;
      _errorDetail = null;
    });
    _webController.loadRequest(uri);
  }

  void _loadUrl() => _navigateTo(_urlController.text);

  void _toggleSchemeAndRetry() {
    final current = _urlController.text.trim();
    if (current.startsWith('https://')) {
      _navigateTo(current.replaceFirst('https://', 'http://'));
    } else if (current.startsWith('http://')) {
      _navigateTo(current.replaceFirst('http://', 'https://'));
    } else {
      _navigateTo('https://$current');
    }
  }

  Future<void> _extractCourses() async {
    if (_importing) return;
    setState(() => _importing = true);

    try {
      final res = await _webController.runJavaScriptReturningResult(
        extractCoursesJs,
      );
      var rawJson = res.toString();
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
              content: Text('成功导入 ${imported.length} 门课程！'),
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
    final p = context.palette;
    final currentUrl = _urlController.text.trim();
    final isHttps = currentUrl.startsWith('https://');
    final isWebVpn = currentUrl.contains('webvpn.sgu.edu.cn');

    return Scaffold(
      appBar: AppBar(
        title: const Text('教务课表导入'),
        actions: [
          TextButton(
            onPressed: () => _navigateTo(_sguScheduleUrl, persist: false),
            child: const Text('直达课表页'),
          ),
          IconButton(
            tooltip: '刷新页面',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadUrl,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _loadUrl(),
                    style: TextStyle(color: p.textPrimary, fontSize: 13),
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
                    backgroundColor: p.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  child: const Text('前往'),
                ),
              ],
            ),
          ),
          // 校内直连 / 校外 WebVPN 一键切换栏（公网/5G/代理下走 WebVPN 免装 VPN 软件）
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    selected: !isWebVpn,
                    showCheckmark: false,
                    label: const SizedBox(
                      width: double.infinity,
                      child: Text(
                        '校内直连（HTTP）',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    onSelected: (_) {
                      _autoSwitchedToWebVpn = true;
                      _navigateTo(_campusDirectUrl, persist: false);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    selected: isWebVpn,
                    showCheckmark: false,
                    label: const SizedBox(
                      width: double.infinity,
                      child: Text(
                        '校外 WebVPN（通用）',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    onSelected: (_) {
                      _autoSwitchedToWebVpn = true;
                      _navigateTo(_webVpnUrl, persist: false);
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_isLoading || _progress < 1.0)
            LinearProgressIndicator(
              value: _progress > 0.1 ? _progress : null,
              minHeight: 2.5,
              backgroundColor: p.surfaceMuted,
              color: p.primary,
            ),
          Expanded(
            child: Stack(
              children: [
                WebViewWidget(controller: _webController),
                if (_isLoading && _progress < 0.35 && _errorTitle == null)
                  Container(
                    color: p.canvas,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.6,
                            color: p.primary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '正在连接教务系统…',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '校外网络需先连接校园 VPN 才能访问教务系统',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_errorTitle != null)
                  Container(
                    color: p.canvas,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: p.surfaceMuted,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            Icons.wifi_off_rounded,
                            size: 28,
                            color: p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _errorTitle!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        if (_errorDetail != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _errorDetail!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: [
                            if (!isWebVpn)
                              FilledButton.icon(
                                onPressed: () {
                                  _autoSwitchedToWebVpn = true;
                                  _navigateTo(_webVpnUrl, persist: false);
                                },
                                icon: const Icon(Icons.vpn_lock_rounded, size: 18),
                                label: const Text('校外 WebVPN 进入'),
                              ),
                            FilledButton.tonalIcon(
                              onPressed: _loadUrl,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('重试连接'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _toggleSchemeAndRetry,
                              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                              label: Text(isHttps ? '改用 HTTP' : '改用 HTTPS'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '登录并打开课表页后点击导入（账号密码仅留本地）',
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed:
                        (_importing || _errorTitle != null) ? null : _extractCourses,
                    icon: _importing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.download_done_rounded, size: 18),
                    label: const Text('解析导入'),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.primary,
                      foregroundColor: Colors.white,
                    ),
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
