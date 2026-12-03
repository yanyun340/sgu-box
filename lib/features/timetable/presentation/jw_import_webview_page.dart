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

  @override
  void initState() {
    super.initState();
    final initialUrl = ref.read(timetableProvider).jwUrl;
    _urlController = TextEditingController(text: initialUrl);
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted) return;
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
