import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/chaoxing_homework_repository.dart';
import '../data/chaoxing_homework_session.dart';
import '../domain/chaoxing_homework_models.dart';

/// 学习通原生只读作业详情页：
/// 展示题目、题干配图、选项、附件、我的作答与批阅得分；
/// 需要作答时一键跳转手机端学习通 App（未安装时自动回退内置网页）。
class ChaoxingHomeworkDetailPage extends ConsumerStatefulWidget {
  const ChaoxingHomeworkDetailPage({
    super.key,
    required this.item,
  });

  final ChaoxingHomeworkItem item;

  @override
  ConsumerState<ChaoxingHomeworkDetailPage> createState() =>
      _ChaoxingHomeworkDetailPageState();
}

class _ChaoxingHomeworkDetailPageState
    extends ConsumerState<ChaoxingHomeworkDetailPage> {
  ChaoxingHomeworkDetail? _detail;
  bool _loading = true;
  String? _errorMessage;
  ChaoxingHomeworkError _errorKind = ChaoxingHomeworkError.none;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
      _errorKind = ChaoxingHomeworkError.none;
    });
    try {
      final detail = await ref
          .read(chaoxingHomeworkProvider.notifier)
          .loadDetail(widget.item);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on ChaoxingHomeworkException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _errorKind = e.kind;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = '详情加载失败：$e';
        _errorKind = ChaoxingHomeworkError.offline;
        _loading = false;
      });
    }
  }

  Future<void> _openChaoxingApp() async {
    final opened = await LaunchService.openChaoxingApp();
    if (opened || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('未检测到学习通 App，已改为在内置网页打开'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    await _openInWebView();
  }

  Future<void> _openInWebView() async {
    final targetUrl = (_detail?.pageUrl.isNotEmpty ?? false)
        ? _detail!.pageUrl
        : widget.item.buildWebUrl(cpiFallback: _detail?.cpi ?? '');
    await context.push(
      '/chaoxing?url=${Uri.encodeQueryComponent(targetUrl)}',
    );
    if (!mounted) return;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final detail = _detail;

    return Scaffold(
      appBar: AppBar(
        title: const Text('作业详情'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          TextButton.icon(
            onPressed: _openChaoxingApp,
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: Text(widget.item.isDone ? '打开学习通' : '去作答'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? _ErrorView(
                  message: _errorMessage!,
                  errorKind: _errorKind,
                  onRetry: _load,
                  onOpenApp: _openChaoxingApp,
                  onOpenWebView: _openInWebView,
                )
              : detail == null
                  ? const SizedBox.shrink()
                  : SelectionArea(
                      child: RefreshIndicator(
                        onRefresh: _load,
                        child: Scrollbar(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
                            children: [
                              _DetailHeaderCard(
                                item: widget.item,
                                detail: detail,
                                onOpenApp: _openChaoxingApp,
                              ),
                              if (detail.attachments.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                _AttachmentsCard(
                                  attachments: detail.attachments,
                                ),
                              ],
                              const SizedBox(height: 14),
                              if (detail.hasStructure)
                                ..._buildQuestionWidgets(context, detail)
                              else
                                TactileCard(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '页面原文预览',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        detail.fallbackText.isNotEmpty
                                            ? detail.fallbackText
                                            : '未能识别题目结构，请点击右上角跳转学习通 App 查看。',
                                        style: TextStyle(
                                          fontSize: 13,
                                          height: 1.55,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
    );
  }

  List<Widget> _buildQuestionWidgets(
    BuildContext context,
    ChaoxingHomeworkDetail detail,
  ) {
    final widgets = <Widget>[];
    String? lastGroupId;

    for (var i = 0; i < detail.questions.length; i++) {
      final q = detail.questions[i];
      if (i > 0) widgets.add(const SizedBox(height: 10));

      if (q.groupId.isNotEmpty &&
          q.groupId != lastGroupId &&
          q.groupStem.isNotEmpty) {
        lastGroupId = q.groupId;
        widgets.add(_GroupStemCard(stem: q.groupStem));
        widgets.add(const SizedBox(height: 8));
      }

      widgets.add(
        _QuestionCard(
          question: q,
          fetchImage: (url) =>
              ref.read(chaoxingHomeworkProvider.notifier).fetchImageBytes(url),
        ),
      );
    }
    return widgets;
  }
}

class _DetailHeaderCard extends StatelessWidget {
  const _DetailHeaderCard({
    required this.item,
    required this.detail,
    required this.onOpenApp,
  });

  final ChaoxingHomeworkItem item;
  final ChaoxingHomeworkDetail detail;
  final VoidCallback onOpenApp;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final title = detail.title.isNotEmpty && detail.title != '作业详情'
        ? detail.title
        : item.name;
    final course =
        detail.courseName.isNotEmpty ? detail.courseName : item.courseName;

    return TactileCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              height: 1.3,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (course.isNotEmpty)
                _MetaChip(
                  icon: Icons.menu_book_outlined,
                  label: course,
                  bg: p.surfaceMuted,
                  fg: p.textSecondary,
                ),
              if (detail.fullScore != null)
                _MetaChip(
                  icon: Icons.stars_outlined,
                  label: '满分 ${_fmtScore(detail.fullScore!)}',
                  bg: p.primarySoft,
                  fg: p.primary,
                ),
              if (detail.myTotalScore != null)
                _MetaChip(
                  icon: Icons.emoji_events_outlined,
                  label: '得分 ${_fmtScore(detail.myTotalScore!)}',
                  bg: isDark
                      ? const Color(0xFF133834)
                      : const Color(0xFFCCFBF1),
                  fg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                ),
              if (item.statusText.isNotEmpty)
                _MetaChip(
                  icon: Icons.flag_outlined,
                  label: item.statusText,
                  bg: p.surfaceMuted,
                  fg: p.textSecondary,
                ),
            ],
          ),
          if (detail.deadlineText.isNotEmpty || item.leftText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              detail.deadlineText.isNotEmpty
                  ? '截止时间：${detail.deadlineText}'
                  : '剩余时间：${item.leftText}',
              style: TextStyle(fontSize: 12.5, color: p.textSecondary),
            ),
          ],
          if (!item.isDone && !item.isExpired) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onOpenApp,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('前往学习通 App 作答'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _fmtScore(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentsCard extends StatelessWidget {
  const _AttachmentsCard({required this.attachments});

  final List<ChaoxingHomeworkAttachment> attachments;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactileCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '作业附件（${attachments.length}）',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < attachments.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            InkWell(
              onTap: attachments[i].href.isNotEmpty
                  ? () => LaunchService.openExternalUrl(
                        context,
                        attachments[i].href,
                      )
                  : null,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: p.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.attach_file_rounded, size: 16, color: p.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        attachments[i].size.isNotEmpty
                            ? '${attachments[i].name} (${attachments[i].size})'
                            : attachments[i].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (attachments[i].href.isNotEmpty)
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 15,
                        color: p.textTertiary,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GroupStemCard extends StatelessWidget {
  const _GroupStemCard({required this.stem});

  final String stem;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.primarySoft.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '材料 / 综合题干',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: p.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            stem,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.55,
              color: p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.question,
    required this.fetchImage,
  });

  final ChaoxingHomeworkQuestion question;
  final Future<Uint8List> Function(String url) fetchImage;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final answerNormalized = question.existingAnswer.toUpperCase();

    return TactileCard(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '第 ${question.index} 题 · ${question.kind.label}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: p.primary,
                  ),
                ),
              ),
              const Spacer(),
              if (question.score != null)
                Text(
                  '${_fmt(question.score!)} 分',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            question.stem,
            style: TextStyle(
              fontSize: 14,
              height: 1.55,
              color: p.textPrimary,
            ),
          ),
          if (question.stemImages.isNotEmpty) ...[
            const SizedBox(height: 10),
            _AuthImageStrip(
              urls: question.stemImages,
              fetchImage: fetchImage,
            ),
          ],
          if (question.options.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (var i = 0; i < question.options.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _OptionRow(
                option: question.options[i],
                selected: answerNormalized.contains(
                  question.options[i].key.toUpperCase(),
                ),
              ),
            ],
          ],
          if (question.existingAnswer.isNotEmpty ||
              question.myAnswerImages.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '我的作答',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: p.textSecondary,
                    ),
                  ),
                  if (question.existingAnswer.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      question.existingAnswer,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                  if (question.myAnswerImages.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _AuthImageStrip(
                      urls: question.myAnswerImages,
                      fetchImage: fetchImage,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.option,
    required this.selected,
  });

  final ChaoxingQuestionOption option;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: selected ? p.primarySoft : p.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected ? p.primary.withValues(alpha: 0.45) : Colors.transparent,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${option.label}.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: selected ? p.primary : p.textSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              option.text,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthImageStrip extends StatelessWidget {
  const _AuthImageStrip({
    required this.urls,
    required this.fetchImage,
  });

  final List<String> urls;
  final Future<Uint8List> Function(String url) fetchImage;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final url in urls)
          _AuthImageThumb(url: url, fetchImage: fetchImage),
      ],
    );
  }
}

class _AuthImageThumb extends StatefulWidget {
  const _AuthImageThumb({
    required this.url,
    required this.fetchImage,
  });

  final String url;
  final Future<Uint8List> Function(String url) fetchImage;

  @override
  State<_AuthImageThumb> createState() => _AuthImageThumbState();
}

class _AuthImageThumbState extends State<_AuthImageThumb> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.fetchImage(widget.url);
  }

  @override
  void didUpdateWidget(covariant _AuthImageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _future = widget.fetchImage(widget.url);
    }
  }

  void _openLightbox(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return Container(
            width: 96,
            height: 76,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return Container(
            width: 96,
            height: 76,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.broken_image_outlined,
              size: 20,
              color: p.textTertiary,
            ),
          );
        }
        return GestureDetector(
          onTap: () => _openLightbox(bytes),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              bytes,
              width: 112,
              height: 88,
              fit: BoxFit.cover,
            ),
          ),
        );
      },
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.errorKind,
    required this.onRetry,
    required this.onOpenApp,
    required this.onOpenWebView,
  });

  final String message;
  final ChaoxingHomeworkError errorKind;
  final VoidCallback onRetry;
  final VoidCallback onOpenApp;
  final VoidCallback onOpenWebView;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final needsWebAuth = errorKind == ChaoxingHomeworkError.needLogin ||
        errorKind == ChaoxingHomeworkError.captcha ||
        errorKind == ChaoxingHomeworkError.forbidden;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              errorKind == ChaoxingHomeworkError.face
                  ? Icons.face_retouching_natural_rounded
                  : Icons.warning_amber_rounded,
              size: 44,
              color: p.primary,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: needsWebAuth ? onOpenWebView : onOpenApp,
                  icon: Icon(
                    needsWebAuth
                        ? Icons.open_in_browser_rounded
                        : Icons.open_in_new_rounded,
                    size: 18,
                  ),
                  label: Text(needsWebAuth ? '前往内置学习通验证' : '打开学习通 App'),
                ),
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重试'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
