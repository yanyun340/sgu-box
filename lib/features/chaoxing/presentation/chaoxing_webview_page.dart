import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/motion/app_page_transitions.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/chaoxing_homework_repository.dart';
import '../data/chaoxing_homework_session.dart';
import '../data/chaoxing_repository.dart';

/// 学习通内置移动端页面（严格只读聚合，不含自动签到等违规功能）
/// 登录后可自动或一键提取未交作业/考试 DDL 与课程通知同步到首页看板
class ChaoxingWebViewPage extends ConsumerStatefulWidget {
  const ChaoxingWebViewPage({super.key, this.initialUrl});

  /// 可选初始打开的学习通页面地址（例如从原生作业详情一键直达作答页）
  final String? initialUrl;

  @override
  ConsumerState<ChaoxingWebViewPage> createState() =>
      _ChaoxingWebViewPageState();
}

enum _ChaoxingMenuAction {
  nativeHomework,
  workList,
  courses,
  home,
  openApp,
}

class _ChaoxingWebViewPageState extends ConsumerState<ChaoxingWebViewPage> {
  static const _homeUrl = 'https://i.chaoxing.com/';
  static const _todoWorkUrl =
      'https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work';
  static const _courseListUrl =
      'https://mooc2-ans.chaoxing.com/mooc2-ans/visit/interaction';

  late final WebViewController _controller;
  double _progress = 0;
  bool _syncing = false;
  bool _autoSyncedOnce = false;
  bool _nativeSyncedOnce = false;
  String? _pageErrorTitle;
  String? _pageErrorSubtitle;
  String _statusBanner = '登录后自动同步原生作业，也可点「同步待办」更新首页';

  String _resolveInitialUrl() {
    final raw = widget.initialUrl?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.toLowerCase().endsWith('chaoxing.com')) {
      return raw;
    }
    return _homeUrl;
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(ChaoxingHomeworkSession.mobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _progress = 0.08;
              _pageErrorTitle = null;
              _pageErrorSubtitle = null;
            });
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = (p / 100).clamp(0.0, 1.0));
          },
          onHttpError: (error) {
            final status = error.response?.statusCode ?? 0;
            final reqPath = error.request?.uri.path.toLowerCase() ?? '';
            const staticExts = [
              '.ico', '.png', '.jpg', '.jpeg', '.gif', '.svg', '.webp',
              '.css', '.js', '.woff', '.woff2', '.ttf', '.eot', '.map',
            ];
            if (staticExts.any(reqPath.endsWith)) return;
            if (status == 404 || status >= 500) {
              if (!mounted) return;
              setState(() {
                _pageErrorTitle = status == 404
                    ? '作业页地址已失效，请返回主页或更新版本'
                    : '学习通页面暂时不可用（HTTP $status）';
                _pageErrorSubtitle = '可先返回学习通主页重新进入对应课程查看作业，或稍后重试。';
              });
            }
          },
          onWebResourceError: (error) {
            if (!(error.isForMainFrame ?? true)) return;
            if (!mounted) return;
            setState(() {
              _pageErrorTitle = '无法打开学习通页面';
              _pageErrorSubtitle = error.description.isNotEmpty
                  ? '网络异常：${error.description}'
                  : '请检查网络连接后重试。';
            });
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            setState(() => _progress = 1.0);

            // 检测超星 404 页面正文（部分情况下返回 200 但页面内容为 404 提示）
            final isNotFoundPage = await _detectNotFoundContent();
            if (isNotFoundPage) {
              if (!mounted) return;
              setState(() {
                _pageErrorTitle = '作业页地址已失效，请更新版本';
                _pageErrorSubtitle = '检测到页面不存在（404），可先返回学习通主页进入具体课程查看作业。';
              });
              return;
            }

            final isWorkListPage = url.contains('mooc1-api.chaoxing.com/work') ||
                url.contains('mooc1-api.chaoxing.com/mooc-ans/work') ||
                url.contains('mooc2-ans.chaoxing.com/mooc2-ans/work');
            final isLoggedInArea = url.contains('i.chaoxing.com/base') ||
                isWorkListPage ||
                url.contains('mooc2-ans.chaoxing.com') ||
                url.contains('mooc1.chaoxing.com/mooc-ans');
            if (url.contains('i.chaoxing.com') &&
                !url.contains('passport2.chaoxing.com')) {
              await _polishMobileHomeLayout();
            }
            await _ensureMobileViewport();
            if (isLoggedInArea) {
              await ref
                  .read(chaoxingDashboardProvider.notifier)
                  .markConnectedAndClearDemo();
              if (!_nativeSyncedOnce) {
                _nativeSyncedOnce = true;
                // 静默复用 WebView 登录态 Cookie 刷新原生作业列表
                ref
                    .read(chaoxingHomeworkProvider.notifier)
                    .refresh(force: true);
              }
              if (isWorkListPage) {
                Future<void>.delayed(const Duration(milliseconds: 900), () {
                  if (mounted && !_syncing) {
                    _syncTasksFromWebView(silent: true);
                  }
                });
              } else if (!_autoSyncedOnce) {
                _autoSyncedOnce = true;
                await _syncTasksFromWebView(silent: true);
              }
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(_resolveInitialUrl()));
  }

  /// 修正学习通手机主页在 Android WebView 下的两处官方样式瑕疵：
  /// 1) 白色功能卡片首项顶边被裁切；2) 列表项 CSS 精灵图尺寸偏大导致相邻图标露出。
  Future<void> _polishMobileHomeLayout() async {
    const polishJs = r'''
      (function() {
        try {
          var styleId = 'sgu-box-cx-polish';
          if (!document.getElementById(styleId)) {
            var st = document.createElement('style');
            st.id = styleId;
            st.textContent = [
              'li, .funclist li, .appList li, [class*="menu"] li {',
              '  box-sizing: border-box;',
              '}',
              'li i, li span[class*="icon"], li em[class*="icon"], .funclist i, .appList i {',
              '  background-repeat: no-repeat !important;',
              '  overflow: hidden !important;',
              '  vertical-align: middle !important;',
              '}'
            ].join('\n');
            (document.head || document.documentElement).appendChild(st);
          }

          // 1. 修复白色功能卡片首项（如「日程表」）顶边被父容器裁半
          var candidates = document.querySelectorAll('ul, .funclist, .appList, [class*="list"]');
          for (var i = 0; i < candidates.length; i++) {
            var ul = candidates[i];
            var items = ul.querySelectorAll('li');
            if (items.length < 4) continue;
            var ulRect = ul.getBoundingClientRect();
            var firstRect = items[0].getBoundingClientRect();
            if (ulRect.height > 120 && firstRect.height > 20 && firstRect.top < ulRect.top + 4) {
              ul.style.paddingTop = '10px';
            }
            // 2. 修复精灵图图标露出相邻图块（收紧为 22x22 裁切窗并居中对齐）
            for (var j = 0; j < items.length; j++) {
              var icons = items[j].querySelectorAll('i, span, em, b');
              for (var k = 0; k < icons.length; k++) {
                var el = icons[k];
                var cs = window.getComputedStyle(el);
                if (!cs.backgroundImage || cs.backgroundImage === 'none') continue;
                var w = parseFloat(cs.width) || 0;
                var h = parseFloat(cs.height) || 0;
                if (w >= 28 && w <= 48 && h >= 28 && h <= 48) {
                  el.style.width = '24px';
                  el.style.height = '24px';
                  el.style.overflow = 'hidden';
                  el.style.backgroundRepeat = 'no-repeat';
                  el.style.verticalAlign = 'middle';
                }
              }
            }
          }
        } catch (e) {}
      })();
    ''';
    try {
      await _controller.runJavaScript(polishJs);
    } catch (_) {}
  }

  /// 为缺少 viewport 的老版超星页面补齐移动端自适应视口，防止文字过小或横向溢出
  Future<void> _ensureMobileViewport() async {
    const js = r'''
      (function() {
        try {
          var head = document.head || document.documentElement;
          if (!head) return;
          var vp = document.querySelector('meta[name="viewport"]');
          if (!vp) {
            vp = document.createElement('meta');
            vp.name = 'viewport';
            vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes';
            head.appendChild(vp);
          }
          if (!document.getElementById('sgu-box-mobile-fit')) {
            var st = document.createElement('style');
            st.id = 'sgu-box-mobile-fit';
            st.textContent = 'html, body { max-width: 100vw !important; overflow-x: auto; } img { max-width: 100% !important; height: auto !important; }';
            head.appendChild(st);
          }
        } catch (e) {}
      })();
    ''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<bool> _detectNotFoundContent() async {
    try {
      const checkJs = r'''
        (function() {
          var title = (document.title || '').toLowerCase();
          var text = (document.body ? (document.body.innerText || '') : '').slice(0, 400);
          var hit = text.indexOf('您所浏览的页面不存在') >= 0 ||
                    text.indexOf('404') >= 0 && text.indexOf('不存在') >= 0 ||
                    title.indexOf('404') >= 0;
          return hit ? '1' : '0';
        })();
      ''';
      final raw = await _controller.runJavaScriptReturningResult(checkJs);
      final cleaned = raw.toString().replaceAll('"', '').trim();
      return cleaned == '1';
    } catch (_) {
      return false;
    }
  }

  void _navigate(String url) {
    setState(() {
      _pageErrorTitle = null;
      _pageErrorSubtitle = null;
    });
    _controller.loadRequest(Uri.parse(url));
  }

  Future<void> _handleMenuSelected(_ChaoxingMenuAction action) async {
    switch (action) {
      case _ChaoxingMenuAction.nativeHomework:
        if (mounted) context.push('/chaoxing/homework');
      case _ChaoxingMenuAction.workList:
        _navigate(_todoWorkUrl);
      case _ChaoxingMenuAction.courses:
        _navigate(_courseListUrl);
      case _ChaoxingMenuAction.home:
        _navigate(_homeUrl);
      case _ChaoxingMenuAction.openApp:
        final ok = await LaunchService.openChaoxingApp();
        if (!ok && mounted) {
          setState(() => _statusBanner = '未检测到学习通客户端，可直接在当前页使用');
        }
    }
  }

  /// 只读提取当前页面及同源 iframe 中的未交作业/考试/通知，写入首页看板
  Future<void> _syncTasksFromWebView({bool silent = false}) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      if (!silent) {
        _statusBanner = '正在读取当前页面的未交作业与通知…';
      }
    });

    const extractJs = r'''
      (function() {
        var tasks = [];
        var notices = [];
        var seenTask = {};
        var seenNotice = {};

        function parseDeadline(text) {
          var now = new Date();
          var mDate = text.match(/(20\d{2})[-/.年](\d{1,2})[-/.月](\d{1,2})日?(?:\s*(\d{1,2}):(\d{2}))?/);
          if (mDate) {
            return new Date(
              parseInt(mDate[1], 10),
              parseInt(mDate[2], 10) - 1,
              parseInt(mDate[3], 10),
              mDate[4] ? parseInt(mDate[4], 10) : 23,
              mDate[5] ? parseInt(mDate[5], 10) : 59
            ).toISOString();
          }
          var mRem = text.match(/剩余\s*(?:(\d+)\s*天)?\s*(?:(\d+)\s*小时)?\s*(?:(\d+)\s*分钟?)?/);
          if (mRem && (mRem[1] || mRem[2] || mRem[3])) {
            var ms = ((parseInt(mRem[1] || '0', 10) * 24 + parseInt(mRem[2] || '0', 10)) * 60 + parseInt(mRem[3] || '0', 10)) * 60000;
            return new Date(now.getTime() + ms).toISOString();
          }
          return new Date(now.getTime() + 90 * 24 * 3600000).toISOString();
        }

        function isBadgeToken(s) {
          return /^(作业|考试|测验|未提交|未交|待完成|待提交|进行中|已完成|已提交|已批阅|已过期|已结束|新|NEW)$/i.test(s);
        }

        function extractTitleAndCourse(lines, raw) {
          var courseMatch = raw.match(/《([^》]+)》/);
          var course = courseMatch ? courseMatch[1].trim() : '';
          var title = '';
          for (var i = 0; i < lines.length; i++) {
            var ln = lines[i].trim();
            if (!ln || isBadgeToken(ln)) continue;
            if (/^剩余\s*\d/.test(ln) || /^截止/.test(ln)) continue;
            if (course && ln.indexOf('《' + course + '》') >= 0 && ln.replace(/《[^》]+》/g, '').trim().length === 0) {
              continue;
            }
            if (!title) {
              title = ln.replace(/^(未提交|未交|待完成)\s*/, '').trim();
            } else if (!course) {
              course = ln.replace(/[《》]/g, '').trim();
            }
          }
          return {
            title: (title || lines[0] || '学习通作业').slice(0, 48),
            course: (course || '学习通课程').slice(0, 28)
          };
        }

        function scanDoc(doc) {
          if (!doc) return;
          var primary = doc.querySelectorAll('.bottomList li, .ulDiv li, .work-list li, .task-item, .notice-item, tr');
          var candidates = [];
          primary.forEach(function(el) { candidates.push(el); });
          // 兼容 mooc1-api 移动端作业列表（非传统 PC 类名）
          var fallbackEls = doc.querySelectorAll('li, [class*="work"], [class*="item"], [class*="list"] > div');
          fallbackEls.forEach(function(el) {
            if (el.querySelector && el.querySelector('li')) return;
            candidates.push(el);
          });

          candidates.forEach(function(el, idx) {
            var raw = (el.innerText || '').trim();
            if (raw.length < 6 || raw.length > 360) return;
            var lines = raw.split(/\n+/).map(function(s){ return s.trim(); }).filter(Boolean);
            if (lines.length < 2) return;

            var isDone = /已完成|已提交|已批阅|已过期|已结束/.test(raw);
            var isWork = /未提交|未交|待完成|待提交|剩余\s*\d|截止|测验|考试/.test(raw);
            var isNotice = /通知|公告/.test(raw) && !isWork;

            if (isWork && !isDone) {
              var parsed = extractTitleAndCourse(lines, raw);
              var key = parsed.course + '::' + parsed.title;
              if (!seenTask[key]) {
                seenTask[key] = true;
                tasks.push({
                  id: 'cx_sync_' + Date.now() + '_' + idx,
                  title: parsed.title,
                  courseName: parsed.course,
                  deadline: parseDeadline(raw),
                  isExam: /考试|测验/.test(raw),
                  isCompleted: false
                });
              }
            } else if (isNotice) {
              var nTitle = lines[0].slice(0, 48);
              var nCourse = lines.length >= 2 ? lines[1].slice(0, 24) : '课程通知';
              var nKey = nCourse + '::' + nTitle;
              if (!seenNotice[nKey]) {
                seenNotice[nKey] = true;
                notices.push({
                  id: 'cxn_sync_' + Date.now() + '_' + idx,
                  title: nTitle,
                  courseName: nCourse,
                  content: lines.slice(1).join(' · ').slice(0, 140),
                  publishedAt: new Date().toISOString()
                });
              }
            }
          });

          var frames = doc.querySelectorAll('iframe');
          frames.forEach(function(f) {
            try { if (f.contentDocument) scanDoc(f.contentDocument); } catch(e) {}
          });
        }

        scanDoc(document);
        return JSON.stringify({ tasks: tasks, notices: notices });
      })();
    ''';

    try {
      final raw = await _controller.runJavaScriptReturningResult(extractJs);
      var jsonStr = raw.toString();
      if (jsonStr.startsWith('"') && jsonStr.endsWith('"')) {
        jsonStr = jsonDecode(jsonStr) as String;
      }

      var extractedCount = 0;
      try {
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map<String, dynamic>) {
          final t = decoded['tasks'];
          final n = decoded['notices'];
          if (t is List) extractedCount += t.length;
          if (n is List) extractedCount += n.length;
        }
      } catch (_) {}

      final result = await ref
          .read(chaoxingDashboardProvider.notifier)
          .importFromWebViewJson(jsonStr);

      if (!mounted) return;
      if (result.isSuccess) {
        setState(() {
          _statusBanner =
              '同步成功：新增 ${result.addedTasks} 条待办、${result.addedNotices} 条通知';
        });
      } else if (extractedCount > 0) {
        setState(() {
          _statusBanner = '已是最新（当前页共检测到 $extractedCount 条待办，均已同步到首页）';
        });
      } else if (!silent) {
        setState(() {
          _statusBanner = '当前页未检测到未交作业，请先进入「作业列表」后再点同步';
        });
      }
    } catch (e) {
      if (!silent && mounted) {
        setState(() {
          _statusBanner = '同步失败：$e';
        });
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        try {
          if (await _controller.canGoBack()) {
            await _controller.goBack();
            return;
          }
        } catch (_) {}
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回上一页',
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
            onPressed: () async {
              try {
                if (await _controller.canGoBack()) {
                  await _controller.goBack();
                  return;
                }
              } catch (_) {}
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
          title: const Text('学习通'),
          actions: [
            IconButton(
              tooltip: '关闭学习通',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
            IconButton(
              tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              setState(() {
                _pageErrorTitle = null;
                _pageErrorSubtitle = null;
              });
              _controller.reload();
            },
          ),
          PopupMenuButton<_ChaoxingMenuAction>(
            tooltip: '更多操作',
            popUpAnimationStyle: const AnimationStyle(
              duration: Duration(milliseconds: 180),
              reverseDuration: Duration(milliseconds: 130),
              curve: Cubic(0.23, 1.0, 0.32, 1.0),
              reverseCurve: Cubic(0.23, 1.0, 0.32, 1.0),
            ),
            onSelected: _handleMenuSelected,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _ChaoxingMenuAction.nativeHomework,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.view_list_rounded, size: 20),
                  title: Text('原生作业中心'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: _ChaoxingMenuAction.workList,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.assignment_outlined, size: 20),
                  title: Text('作业列表'),
                ),
              ),
              PopupMenuItem(
                value: _ChaoxingMenuAction.courses,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.menu_book_outlined, size: 20),
                  title: Text('课程列表'),
                ),
              ),
              PopupMenuItem(
                value: _ChaoxingMenuAction.home,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.home_outlined, size: 20),
                  title: Text('返回主页'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: _ChaoxingMenuAction.openApp,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.open_in_new_rounded, size: 20),
                  title: Text('打开学习通 App'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_progress < 1.0)
            LinearProgressIndicator(
              value: _progress > 0.1 ? _progress : null,
              minHeight: 2.5,
              backgroundColor: p.surfaceMuted,
              color: p.primary,
            ),
          Expanded(
            child: AppFullScreenBackExclusion(
              child: Stack(
                children: [
                  WebViewWidget(controller: _controller),
                if (_pageErrorTitle != null)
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
                            Icons.link_off_rounded,
                            size: 28,
                            color: p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _pageErrorTitle!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        if (_pageErrorSubtitle != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _pageErrorSubtitle!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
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
                            FilledButton.icon(
                              onPressed: () => _navigate(_homeUrl),
                              icon: const Icon(Icons.home_outlined, size: 18),
                              label: const Text('返回学习通主页'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _navigate(_courseListUrl),
                              icon: const Icon(Icons.menu_book_outlined, size: 18),
                              label: const Text('打开课程列表'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 底部两行布局：提示条 + 操作按钮，杜绝按钮压字与双文案重叠
          SafeArea(
            top: false,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1.5),
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: p.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _statusBanner,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _navigate(_todoWorkUrl),
                          icon: const Icon(Icons.assignment_outlined, size: 17),
                          label: const Text('作业列表'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _syncing || _pageErrorTitle != null
                              ? null
                              : () => _syncTasksFromWebView(),
                          icon: _syncing
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded, size: 17),
                          label: const Text('同步待办'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}
