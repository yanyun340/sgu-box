import 'package:flutter/material.dart';
import '../services/changelog_service.dart';
import '../theme/app_theme.dart';
import 'app_bottom_sheet.dart';

/// 更新完成后首次打开 App 的「本次更新内容」弹窗 & 全部历史更新日志 Sheet
/// - 清洗展示文本中的 Markdown 反引号，避免向用户暴露源码符号
/// - 滚动区底部增加平滑渐隐提示，避免正文半截硬切
class WhatsNewDialog {
  WhatsNewDialog._();

  static String _sanitizeCopy(String raw) {
    return raw.replaceAll('`', '').trim();
  }

  /// 弹出单次版本更新说明，关闭后记录已读不再重复弹出
  static Future<void> showForRelease(
    BuildContext context,
    ChangelogRelease release, {
    bool markSeenOnClose = true,
  }) async {
    final p = context.palette;
    final isDark = context.isDark;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) {
        return Dialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
            side: isDark
                ? BorderSide(color: p.border, width: 0.5)
                : BorderSide.none,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: p.primarySoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        release.tag,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: p.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '版本更新内容',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (release.date.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '发布日期 ${release.date}',
                    style: TextStyle(fontSize: 12, color: p.textTertiary),
                  ),
                ],
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 330),
                  child: ShaderMask(
                    shaderCallback: (rect) {
                      return const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.88, 1.0],
                      ).createShader(rect);
                    },
                    blendMode: BlendMode.dstIn,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ...release.sections.map(
                            (sec) => Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _SectionBlock(
                                section: sec,
                                sanitize: _sanitizeCopy,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          showHistorySheet(context);
                        },
                        child: const Text('全部记录'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('我知道了'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (markSeenOnClose) {
      await ChangelogService.markVersionSeen(release.version);
    }
  }

  /// 在工具箱中展示全部历史版本更新记录（统一走 iOS Sheet 曲线与 Grabber）
  static Future<void> showHistorySheet(BuildContext context) async {
    final releases = await ChangelogService.loadAll();
    if (!context.mounted) return;
    final p = context.palette;

    await showAppModalBottomSheet<void>(
      context: context,
      backgroundColor: p.canvas,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.74,
          maxChildSize: 0.92,
          builder: (_, scrollCtrl) {
            if (releases.isEmpty) {
              return Center(
                child: Text(
                  '暂无更新日志记录',
                  style: TextStyle(color: p.textSecondary),
                ),
              );
            }
            return ListView.separated(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              itemCount: releases.length + 1,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 2, left: 4),
                    child: Text(
                      '历史更新日志',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: p.textPrimary,
                      ),
                    ),
                  );
                }
                final rel = releases[index - 1];
                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: ctx.isDark
                        ? Border.all(color: p.border, width: 0.5)
                        : null,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: p.primarySoft,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              rel.tag,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: p.primary,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (rel.date.isNotEmpty)
                            Text(
                              rel.date,
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textTertiary,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...rel.sections.map(
                        (sec) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _SectionBlock(
                            section: sec,
                            sanitize: _sanitizeCopy,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _SectionBlock extends StatelessWidget {
  const _SectionBlock({
    required this.section,
    required this.sanitize,
  });

  final ChangelogSection section;
  final String Function(String) sanitize;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          section.heading,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        ...section.items.map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7, right: 8),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: p.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    sanitize(item),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.48,
                      color: p.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
