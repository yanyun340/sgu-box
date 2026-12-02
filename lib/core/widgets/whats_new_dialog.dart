import 'package:flutter/material.dart';
import '../services/changelog_service.dart';
import '../theme/app_theme.dart';

/// 更新完成后首次打开 App 的「本次更新内容」弹窗 & 全部历史更新日志弹窗
class WhatsNewDialog {
  WhatsNewDialog._();

  /// 弹出单次版本更新说明，关闭后记录已读不再重复弹出
  static Future<void> showForRelease(
    BuildContext context,
    ChangelogRelease release, {
    bool markSeenOnClose = true,
  }) async {
    final p = context.palette;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
          contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '版本更新内容',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (release.date.isNotEmpty) ...[
                    Text(
                      '发布日期：${release.date}',
                      style: TextStyle(fontSize: 12, color: p.textTertiary),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ...release.sections.map(
                    (sec) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _SectionBlock(section: sec),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                showHistorySheet(context);
              },
              child: const Text('全部记录'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('我知道了'),
            ),
          ],
        );
      },
    );

    if (markSeenOnClose) {
      await ChangelogService.markVersionSeen(release.version);
    }
  }

  /// 在工具箱中展示全部历史版本更新记录
  static Future<void> showHistorySheet(BuildContext context) async {
    final releases = await ChangelogService.loadAll();
    if (!context.mounted) return;
    final p = context.palette;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: p.canvas,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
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
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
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
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: p.border),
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
                          child: _SectionBlock(section: sec),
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
  const _SectionBlock({required this.section});

  final ChangelogSection section;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          section.heading,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        ...section.items.map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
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
                    item,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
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
