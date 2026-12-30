import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../timetable/data/importers/chaoxing_timetable_script.dart';
import '../../timetable/data/importers/timetable_file_picker.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../data/chaoxing_homework_repository.dart';
import '../data/chaoxing_homework_session.dart';
import '../data/chaoxing_repository.dart';
import '../domain/chaoxing_homework_models.dart';

/// 学习通内置移动端页面（严格只读聚合 + 便捷作答承载，不含自动签到等违规功能）
class ChaoxingWebViewPage extends ConsumerStatefulWidget {
  const ChaoxingWebViewPage({
    super.key,
    this.initialUrl,
    this.initialMode,
  });

  /// 可选初始打开的学习通页面地址（例如从原生作业详情一键直达手机版作答页）
  final String? initialUrl;

  /// 可选场景模式（如 `timetable` 表示从课表导入中心进入，展示一键提取课表底栏）
  final String? initialMode;

  @override
  ConsumerState<ChaoxingWebViewPage> createState() =>
      _ChaoxingWebViewPageState();
}

enum _ChaoxingMenuAction {
  nativeHomework,
  extractTimetable,
  toggleMobileLayout,
  syncCurrentPage,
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
  final ImagePicker _imagePicker = ImagePicker();
  final NativeTimetableFilePicker _filePicker =
      const NativeTimetableFilePicker();

  final List<String> _uploadTempPaths = <String>[];
  double _progress = 0;
  bool _syncing = false;
  bool _extractingTimetable = false;
  int _navigationId = 0;
  String? _lastSyncedOwner;
  bool _mobileReflowEnabled = true;
  String? _pageErrorTitle;
  String? _pageErrorSubtitle;

  bool get _isTimetableMode =>
      widget.initialMode?.trim().toLowerCase() == 'timetable';

  String _resolveInitialUrl() {
    final raw = widget.initialUrl?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri != null && isChaoxingHost(uri)) {
      return raw;
    }
    return _homeUrl;
  }

  @override
  void dispose() {
    _cleanupSessionUploadTemps();
    super.dispose();
  }

  void _cleanupSessionUploadTemps() {
    for (final path in _uploadTempPaths) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _uploadTempPaths.clear();
  }

  Future<void> _pruneStaleUploadTemps(Directory tempDir) async {
    try {
      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      await for (final entity in tempDir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (!name.startsWith('cx_upload_')) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(ChaoxingHomeworkSession.mobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.navigate;
            // 仅在 WebView 内加载 http/https，拦截 chaoxing:// 等外链避免点击异常
            if (uri.scheme != 'http' && uri.scheme != 'https') {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (_) {
            if (!mounted) return;
            _navigationId++;
            setState(() {
              _progress = 0.08;
              _pageErrorTitle = null;
              _pageErrorSubtitle = null;
            });
            _injectWebViewCompat();
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = (p / 100).clamp(0.0, 1.0));
          },
          onHttpError: (error) {
            final status = error.response?.statusCode ?? 0;
            final reqPath = error.request?.uri.path.toLowerCase() ?? '';
            const staticExts = [
              '.ico',
              '.png',
              '.jpg',
              '.jpeg',
              '.gif',
              '.svg',
              '.webp',
              '.css',
              '.js',
              '.woff',
              '.woff2',
              '.ttf',
              '.eot',
              '.map',
            ];
            if (staticExts.any(reqPath.endsWith)) return;
            if (status == 404 || status >= 500) {
              if (!mounted) return;
              setState(() {
                _pageErrorTitle = status == 404
                    ? '作业页地址已失效，请返回主页或重试'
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
            final id = ++_navigationId;
            bool isCurrent() => mounted && id == _navigationId;
            setState(() => _progress = 1.0);

            await _injectWebViewCompat();

            final page = Uri.tryParse(url);
            if (!isCurrent() || page == null || !isChaoxingHost(page)) return;
            final homework = ref.read(chaoxingHomeworkProvider.notifier);
            final changed = await homework.repository.syncAccount();
            if (!isCurrent()) return;
            final cookies = homework.repository.session.cookieStore;
            final owner = cookies.syncSucceeded ? cookies.cacheOwner : null;
            if (changed || owner == null) _lastSyncedOwner = null;

            final isNotFoundPage = await _detectNotFoundContent();
            if (!isCurrent()) return;
            if (isNotFoundPage) {
              setState(() {
                _pageErrorTitle = '作业页地址已失效，请返回主页重试';
                _pageErrorSubtitle = '检测到页面不存在（404），可先返回学习通主页进入具体课程查看作业。';
              });
              return;
            }

            final isLoggedInArea = switch (page.host) {
              'i.chaoxing.com' => page.path.startsWith('/base'),
              'mooc1-api.chaoxing.com' => page.path.startsWith('/work') ||
                  page.path.startsWith('/mooc-ans/work'),
              'mooc2-ans.chaoxing.com' => true,
              'mooc1.chaoxing.com' => page.path.startsWith('/mooc-ans'),
              _ => false,
            };
            if (page.host == 'i.chaoxing.com') {
              await _polishMobileHomeLayout();
            }
            if (!isCurrent() ||
                !isLoggedInArea ||
                owner == null ||
                cookies.cacheOwner != owner ||
                !cookies.syncSucceeded) {
              return;
            }
            await ref
                .read(chaoxingDashboardProvider.notifier)
                .markConnectedAndClearDemo();
            if (!isCurrent() || _lastSyncedOwner == owner) return;
            _lastSyncedOwner = owner;
            final snapshot = await homework.refresh(force: true);
            if (isCurrent() &&
                snapshot.error == ChaoxingHomeworkError.needLogin) {
              _lastSyncedOwner = null;
            }
          },
        ),
      );

    _initControllerAndLoad();
  }

  /// 配置 Android WebView 必需能力（第三方 Cookie、WideViewPort、JS 弹窗与文件/图片上传），
  /// 全部就绪后再发起首次页面加载，彻底解决页面按钮无反应问题。
  Future<void> _initControllerAndLoad() async {
    try {
      await _controller.setOnJavaScriptAlertDialog(_handleJsAlert);
      await _controller.setOnJavaScriptConfirmDialog(_handleJsConfirm);
      await _controller.setOnJavaScriptTextInputDialog(_handleJsPrompt);

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final platform = _controller.platform;
        if (platform is AndroidWebViewController) {
          final cookiePlatform = WebViewCookieManager().platform;
          if (cookiePlatform is AndroidWebViewCookieManager) {
            await cookiePlatform.setAcceptThirdPartyCookies(platform, true);
          }
          await platform.setUseWideViewPort(true);
          await platform.setOnShowFileSelector(_handleAndroidFileSelector);
        }
      }
    } catch (_) {}

    if (!mounted) return;
    await _controller.loadRequest(Uri.parse(_resolveInitialUrl()));
  }

  Future<void> _handleJsAlert(JavaScriptAlertDialogRequest req) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('提示'),
        content: Text(req.message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<bool> _handleJsConfirm(JavaScriptConfirmDialogRequest req) async {
    if (!mounted) return false;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('请确认'),
        content: Text(req.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  Future<String> _handleJsPrompt(JavaScriptTextInputDialogRequest req) async {
    if (!mounted) return '';
    final textCtrl = TextEditingController(text: req.defaultText ?? '');
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('请输入'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (req.message.isNotEmpty) ...[
              Text(req.message),
              const SizedBox(height: 10),
            ],
            TextField(controller: textCtrl, autofocus: true),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(''),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textCtrl.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    return res ?? '';
  }

  /// 处理学习通网页中的 `<input type="file">`（上传图片 / 附件）
  Future<List<String>> _handleAndroidFileSelector(
    FileSelectorParams params,
  ) async {
    try {
      final acceptsImage = params.acceptTypes.isEmpty ||
          params.acceptTypes.any(
            (t) =>
                t.toLowerCase().contains('image') ||
                t.toLowerCase().endsWith('.jpg') ||
                t.toLowerCase().endsWith('.png'),
          );
      final acceptsNonImage = params.acceptTypes.any(
        (t) =>
            t.trim().isNotEmpty &&
            t.trim() != '*/*' &&
            !t.toLowerCase().contains('image'),
      );

      if (acceptsImage && !acceptsNonImage) {
        if (params.mode == FileSelectorMode.openMultiple) {
          final files = await _imagePicker.pickMultiImage(imageQuality: 88);
          return files.map((f) => Uri.file(f.path).toString()).toList();
        }
        final file = await _imagePicker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 88,
        );
        if (file == null) return const [];
        return [Uri.file(file.path).toString()];
      }

      // 通用附件/混合选择：走零权限 Android SAF 文件选择器并落到缓存文件供 WebView 读取
      final picked = await _filePicker.pickFile();
      if (picked == null || picked.bytes.isEmpty) return const [];
      final tempDir = await getTemporaryDirectory();
      await _pruneStaleUploadTemps(tempDir);
      final safeName = picked.name.replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fa5]'), '_');
      final outFile = File(
        '${tempDir.path}/cx_upload_${DateTime.now().millisecondsSinceEpoch}_$safeName',
      );
      await outFile.writeAsBytes(picked.bytes, flush: true);
      _uploadTempPaths.add(outFile.path);
      return [Uri.file(outFile.path).toString()];
    } catch (_) {
      return const [];
    }
  }

  /// 注入单窗口导航与移动端单列自适应排版脚本：
  /// 1. 覆写 `window.open` 与 `target="_blank"`，防止 `webview_flutter_android` 多窗口丢弃点击；
  /// 2. 针对超星纯 Web 作答页（`mooc2/work/task` / `dowork`），将 PC 固定 1200px 宽容器
  ///    重排为手机单列大字大热区布局，兼顾 100% 标准 Web 交互与手机单手操作手感。
  Future<void> _injectWebViewCompat() async {
    final enableReflow = _mobileReflowEnabled ? 'true' : 'false';
    final js = '''
      (function() {
        try {
          if (!window.__sguCxSingleWindow) {
            window.__sguCxSingleWindow = true;
            window.open = function(url) {
              if (url && typeof url === 'string' && url !== 'about:blank') {
                window.location.href = url;
              }
              return window;
            };
            document.addEventListener('click', function(e) {
              var el = e.target;
              while (el && el.tagName !== 'A') {
                el = el.parentElement;
              }
              if (el && el.tagName === 'A') {
                var target = (el.getAttribute('target') || '').toLowerCase();
                var href = el.getAttribute('href') || '';
                if (target === '_blank' && href && href.indexOf('javascript:') !== 0 && href !== '#') {
                  el.setAttribute('target', '_self');
                }
              }
            }, true);
          }

          var links = document.querySelectorAll('a[target="_blank"], form[target="_blank"]');
          for (var i = 0; i < links.length; i++) {
            links[i].setAttribute('target', '_self');
          }

          var head = document.head || document.documentElement;
          var isPcWorkPage = /\\/mooc2\\/work\\/(task|dowork)|doHomeWorkNew/i.test(location.pathname + location.search);

          if (head) {
            var vp = document.querySelector('meta[name="viewport"]');
            if ($enableReflow && isPcWorkPage) {
              if (!vp) {
                vp = document.createElement('meta');
                vp.name = 'viewport';
                head.appendChild(vp);
              }
              vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes';
            } else if (!vp) {
              vp = document.createElement('meta');
              vp.name = 'viewport';
              vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes';
              head.appendChild(vp);
            }
          }

          var oldReflow = document.getElementById('sgu-box-mobile-work-reflow');
          if (!$enableReflow && oldReflow) {
            oldReflow.remove();
          }

          if (head && $enableReflow && isPcWorkPage && !document.getElementById('sgu-box-mobile-work-reflow')) {
            var st = document.createElement('style');
            st.id = 'sgu-box-mobile-work-reflow';
            st.textContent = [
              'html, body { width: 100% !important; min-width: 0 !important; margin: 0 !important; padding: 0 !important; background: #F4F5F7 !important; -webkit-text-size-adjust: 100%; }',
              '.subNav, .header, .top_nav { width: 100% !important; min-width: 0 !important; padding: 10px 12px !important; height: auto !important; box-sizing: border-box !important; }',
              '.fanyaMarking, .marking_content, .mark_table, .padBom50, .fanyaMarking_left, .fanyaMarking_right, .borderBom, .width1200, .main, .container, .workContent, .Cy_TItle, .TiMu { width: 100% !important; min-width: 0 !important; max-width: 100% !important; float: none !important; position: static !important; margin-left: 0 !important; margin-right: 0 !important; box-sizing: border-box !important; }',
              '.fanyaMarking { padding: 10px 10px 88px 10px !important; }',
              '.fanyaMarking_left { padding: 14px 12px !important; border-radius: 14px !important; background: #fff !important; }',
              '.fanyaMarking_right { margin-top: 14px !important; padding: 12px !important; border-radius: 14px !important; background: #fff !important; }',
              '.mark_title { font-size: 18px !important; line-height: 1.4 !important; padding: 0 !important; }',
              '.mark_name, .qtContent, .colorDeep, .stem_answer, .answerBg, .answer_p { font-size: 15.5px !important; line-height: 1.65 !important; word-break: break-word !important; }',
              '.stem_answer .clearfix, .answerBg, .addChoice { padding: 10px 10px !important; margin: 6px 0 !important; border-radius: 10px !important; }',
              '.num_option, .num_option_dx { width: 28px !important; height: 28px !important; line-height: 26px !important; font-size: 14px !important; }',
              '.edui-editor, .edui-editor-iframeholder, .edui-editor iframe, iframe.edui-body-frame { width: 100% !important; max-width: 100% !important; height: auto !important; min-height: 120px !important; box-sizing: border-box !important; }',
              '.edui-body-container, .stuAnswerContent, .mark_answer, .answerCon { width: 100% !important; height: auto !important; max-height: none !important; overflow: visible !important; box-sizing: border-box !important; }',
              'textarea, input[type="text"] { width: 100% !important; max-width: 100% !important; box-sizing: border-box !important; font-size: 15px !important; }',
              'img { max-width: 100% !important; height: auto !important; }',
              'table { max-width: 100% !important; display: block !important; overflow-x: auto !important; }',
              '.bottomBtn, .saveBt, .jb_btn, .btnBlue, .btnGray { min-height: 40px !important; font-size: 15px !important; border-radius: 10px !important; }'
            ].join('\\n');
            head.appendChild(st);
          } else if (head && !document.getElementById('sgu-box-mobile-img-fit')) {
            var st2 = document.createElement('style');
            st2.id = 'sgu-box-mobile-img-fit';
            st2.textContent = 'img { max-width: 100%; height: auto; }';
            head.appendChild(st2);
          }
        } catch (e) {}
      })();
    ''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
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

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _handleMenuSelected(_ChaoxingMenuAction action) async {
    switch (action) {
      case _ChaoxingMenuAction.nativeHomework:
        if (mounted) context.push('/chaoxing/homework');
      case _ChaoxingMenuAction.extractTimetable:
        await _extractTimetableFromWebView();
      case _ChaoxingMenuAction.toggleMobileLayout:
        setState(() => _mobileReflowEnabled = !_mobileReflowEnabled);
        await _injectWebViewCompat();
        _showToast(
          _mobileReflowEnabled ? '已切换为手机自适应排版' : '已切换为原版电脑排版（可双指缩放）',
        );
      case _ChaoxingMenuAction.syncCurrentPage:
        final snap = await ref
            .read(chaoxingHomeworkProvider.notifier)
            .refresh(force: true);
        if (!mounted) return;
        if (snap.hasItems && snap.error == ChaoxingHomeworkError.none) {
          _showToast('已刷新原生学习通作业（待交 ${snap.summary.todoCount} 项）');
        } else {
          await _syncTasksFromWebView(silent: false);
        }
      case _ChaoxingMenuAction.workList:
        _navigate(_todoWorkUrl);
      case _ChaoxingMenuAction.courses:
        _navigate(_courseListUrl);
      case _ChaoxingMenuAction.home:
        _navigate(_homeUrl);
      case _ChaoxingMenuAction.openApp:
        final ok = await LaunchService.openChaoxingApp();
        if (!ok && mounted) {
          _showToast('未检测到学习通客户端，可直接在当前页使用');
        }
    }
  }

  /// 从当前学习通课表页提取课程并弹窗预览确认导入
  Future<void> _extractTimetableFromWebView() async {
    if (_extractingTimetable) return;
    setState(() => _extractingTimetable = true);
    try {
      final raw = await _controller
          .runJavaScriptReturningResult(ChaoxingTimetableScript.extractJs);
      final courses = ChaoxingTimetableScript.parseWebViewResult(raw);
      if (!mounted) return;
      if (courses.isEmpty) {
        _showToast('当前页未检测到课表，请先进入学习通「课程表」页面后再试');
        return;
      }

      final p = context.palette;
      const weekdays = ['', '周一', '周二', '周三', '周四', '周五', '周六', '周日'];
      final mode = await showAppModalBottomSheet<String>(
        context: context,
        builder: (ctx) => AppBottomSheetScaffold(
          header: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: p.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '提取成功，共 ${courses.length} 门课程',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '请核对课程信息后选择导入方式：',
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < courses.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: p.surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        courses[i].name,
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${weekdays[courses[i].weekday.clamp(1, 7)]} 第${courses[i].startSection}-${courses[i].endSection}节 · ${courses[i].startWeek}-${courses[i].endWeek}周'
                        '${courses[i].location.isNotEmpty ? ' · ${courses[i].location}' : ''}',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          footer: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop('append'),
                  child: const Text('追加导入'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).pop('replace'),
                  child: const Text('覆盖导入'),
                ),
              ),
            ],
          ),
        ),
      );

      if (!mounted || mode == null) return;
      final notifier = ref.read(timetableProvider.notifier);
      if (mode == 'replace') {
        await notifier.replaceAllCourses(courses);
      } else {
        final existing = ref.read(timetableProvider).courses;
        await notifier.replaceAllCourses([...existing, ...courses]);
      }
      if (!mounted) return;
      _showToast(
        '已从学习通${mode == 'replace' ? '覆盖' : '追加'}导入 ${courses.length} 门课程',
      );
    } catch (e) {
      if (mounted) _showToast('课表提取失败：$e');
    } finally {
      if (mounted) setState(() => _extractingTimetable = false);
    }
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

      if (!mounted || silent) return;
      if (result.isSuccess) {
        _showToast(
          '同步成功：新增 ${result.addedTasks} 条待办、${result.addedNotices} 条通知',
        );
      } else if (extractedCount > 0) {
        _showToast('已是最新（当前页检测到 $extractedCount 条待办，均已同步）');
      } else {
        _showToast('当前页未检测到未交作业，已改用原生作业中心自动同步');
      }
    } catch (e) {
      if (!silent && mounted) {
        _showToast('同步失败：$e');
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
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.nativeHomework,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.view_list_rounded, size: 20),
                    title: Text('原生作业中心'),
                  ),
                ),
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.extractTimetable,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.calendar_month_outlined, size: 20),
                    title: Text('提取当前页课表'),
                  ),
                ),
                PopupMenuItem(
                  value: _ChaoxingMenuAction.toggleMobileLayout,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _mobileReflowEnabled
                          ? Icons.desktop_windows_outlined
                          : Icons.phone_android_rounded,
                      size: 20,
                    ),
                    title: Text(
                      _mobileReflowEnabled ? '切换原版电脑排版' : '恢复手机自适应排版',
                    ),
                  ),
                ),
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.syncCurrentPage,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.sync_rounded, size: 20),
                    title: Text('同步当前页待办'),
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.workList,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.assignment_outlined, size: 20),
                    title: Text('作业列表'),
                  ),
                ),
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.courses,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.menu_book_outlined, size: 20),
                    title: Text('课程列表'),
                  ),
                ),
                const PopupMenuItem(
                  value: _ChaoxingMenuAction.home,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.home_outlined, size: 20),
                    title: Text('返回主页'),
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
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
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_progress < 1.0)
                LinearProgressIndicator(
                  value: _progress > 0.1 ? _progress : null,
                  minHeight: 2.5,
                  backgroundColor: p.surfaceMuted,
                  color: p.primary,
                ),
              Expanded(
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
                                    icon: const Icon(
                                      Icons.home_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('返回学习通主页'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => _navigate(_courseListUrl),
                                    icon: const Icon(
                                      Icons.menu_book_outlined,
                                      size: 18,
                                    ),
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
              if (_isTimetableMode && _pageErrorTitle == null)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border(
                      top: BorderSide(color: p.border, width: 0.6),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '登录后进入「课程表」页面，点击右侧一键导入',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: _extractingTimetable
                            ? null
                            : _extractTimetableFromWebView,
                        icon: _extractingTimetable
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 17),
                        label: const Text('提取课表'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
