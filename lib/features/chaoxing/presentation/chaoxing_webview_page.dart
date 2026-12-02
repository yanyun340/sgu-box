import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/chaoxing_repository.dart';

/// 学习通内置移动端页面（严格只读聚合，不含自动签到等违规功能）
/// 登录后可自动或一键提取未交作业/考试 DDL 与课程通知同步到首页看板
class ChaoxingWebViewPage extends ConsumerStatefulWidget {
  const ChaoxingWebViewPage({super.key});

  @override
  ConsumerState<ChaoxingWebViewPage> createState() =>
      _ChaoxingWebViewPageState();
}

class _ChaoxingWebViewPageState extends ConsumerState<ChaoxingWebViewPage> {
  static const _homeUrl = 'https://i.chaoxing.com/';
  static const _todoWorkUrl =
      'https://mooc2-ans.chaoxing.com/mooc2-ans/work/stu-work';

  late final WebViewController _controller;
  double _progress = 0;
  bool _syncing = false;
  bool _autoSyncedOnce = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onPageFinished: (url) {
            final isLoggedInArea = url.contains('i.chaoxing.com/base') ||
                url.contains('mooc2-ans.chaoxing.com');
            if (isLoggedInArea && !_autoSyncedOnce) {
              _autoSyncedOnce = true;
              _syncTasksFromWebView(silent: true);
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(_homeUrl));
  }

  void _navigate(String url) {
    _controller.loadRequest(Uri.parse(url));
  }

  /// 只读提取当前页面及同源 iframe 中的未交作业/考试/通知，写入首页看板
  Future<void> _syncTasksFromWebView({bool silent = false}) async {
    if (_syncing) return;
    setState(() => _syncing = true);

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
          var mRem = text.match(/剩余\s*(?:(\d+)\s*天)?\s*(?:(\d+)\s*小时)?\s*(?:(\d+)\s*分)?/);
          if (mRem && (mRem[1] || mRem[2] || mRem[3])) {
            var ms = ((parseInt(mRem[1] || '0', 10) * 24 + parseInt(mRem[2] || '0', 10)) * 60 + parseInt(mRem[3] || '0', 10)) * 60000;
            return new Date(now.getTime() + ms).toISOString();
          }
          return new Date(now.getTime() + 48 * 3600000).toISOString();
        }

        function scanDoc(doc) {
          if (!doc) return;
          var items = doc.querySelectorAll('.bottomList li, .ulDiv li, .work-list li, .task-item, .notice-item, tr');
          items.forEach(function(el, idx) {
            var raw = (el.innerText || '').trim();
            if (raw.length < 4 || raw.length > 400) return;
            var lines = raw.split(/\n+/).map(function(s){ return s.trim(); }).filter(Boolean);
            if (lines.length < 2) return;

            var isDone = /已完成|已提交|已批阅|已过期|已结束/.test(raw);
            var isWork = /未交|待完成|剩余|截止|作业|测验|考试/.test(raw);
            var isNotice = /通知|公告/.test(raw) && !isWork;

            if (isWork && !isDone) {
              var title = lines[0].slice(0, 48);
              var course = lines.length >= 2 ? lines[1].slice(0, 28) : '学习通课程';
              var key = course + '::' + title;
              if (!seenTask[key]) {
                seenTask[key] = true;
                tasks.push({
                  id: 'cx_sync_' + Date.now() + '_' + idx,
                  title: title,
                  courseName: course,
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

      final result = await ref
          .read(chaoxingDashboardProvider.notifier)
          .importFromWebViewJson(jsonStr);

      if (!mounted) return;
      if (result.isSuccess) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '同步成功：新增 ${result.addedTasks} 条待办、${result.addedNotices} 条通知',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
      } else if (!silent) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('当前页未检测到未交作业，请先点右上角「作业页」进入待办列表后再点同步'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 3),
            ),
          );
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('同步失败：$e'),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('学习通'),
        actions: [
          IconButton(
            tooltip: '作业列表页',
            icon: const Icon(Icons.assignment_outlined),
            onPressed: () => _navigate(_todoWorkUrl),
          ),
          IconButton(
            tooltip: '返回主页',
            icon: const Icon(Icons.home_outlined),
            onPressed: () => _navigate(_homeUrl),
          ),
          IconButton(
            tooltip: '打开学习通 App',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () async {
              final ok = await LaunchService.openChaoxingApp();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('未检测到学习通客户端，可直接在当前页使用'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _controller.reload(),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_progress < 1.0)
            LinearProgressIndicator(
              value: _progress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: AppColors.primary,
            ),
          Expanded(
            child: WebViewWidget(controller: _controller),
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
                      '登录并进入「作业 / 课程」页面后点击同步到首页看板',
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _syncing ? null : () => _syncTasksFromWebView(),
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
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
