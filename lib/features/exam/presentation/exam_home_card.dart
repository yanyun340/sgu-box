import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../campus_map/data/campus_poi_matcher.dart';
import '../data/exam_repository.dart';
import '../domain/exam_model.dart';

/// 首页临考倒计时卡片
///
/// 无未结束考试时完全隐藏（返回 `SizedBox.shrink()`），不占首页版面；
/// 有未结束考试时展示最近 2 场倒计时，并提供一键管理与考场地图导航。
class ExamHomeCard extends ConsumerWidget {
  const ExamHomeCard({super.key, this.now});

  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(examProvider);
    final current = now ?? DateTime.now();
    final upcoming = state.upcomingExams(now: current);
    if (upcoming.isEmpty) return const SizedBox.shrink();

    final p = context.palette;
    final isDark = context.isDark;
    final preview = upcoming.take(2).toList(growable: false);
    final hasUrgent = preview.any((e) => e.isUrgent(now: current));

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: TactileCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: hasUrgent
                        ? AppColors.danger.withValues(alpha: isDark ? 0.22 : 0.12)
                        : p.primarySoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.event_note_rounded,
                    size: 16,
                    color: hasUrgent ? AppColors.danger : p.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '考试倒计时',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: p.surfaceMuted,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${upcoming.length} 场待考',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: p.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => context.push('/exams'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('考场日程', style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < preview.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 14,
                  thickness: 0.6,
                  color: p.border,
                ),
              _ExamHomeRow(exam: preview[i], now: current),
            ],
            if (upcoming.length > 2) ...[
              const SizedBox(height: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  context.push('/exams');
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '还有 ${upcoming.length - 2} 场待考，查看全部',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.primary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15,
                      color: p.primary,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExamHomeRow extends StatelessWidget {
  const _ExamHomeRow({required this.exam, required this.now});

  final ExamEntry exam;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final urgent = exam.isUrgent(now: now);
    final badgeColor = urgent ? AppColors.danger : exam.type.color;
    final matchedPoi = CampusPoiMatcher.match(exam.location);
    final dateText = DateFormat('M月d日 HH:mm').format(exam.startTime);

    final metaParts = <String>[
      dateText,
      if (exam.location.isNotEmpty) exam.location,
      if (exam.seatNumber.isNotEmpty) '${exam.seatNumber}座',
    ];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        context.push('/exams');
      },
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 64),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              exam.countdownBadge(now: now),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: urgent
                    ? (isDark ? const Color(0xFFFF6B6B) : AppColors.danger)
                    : (isDark
                        ? Color.lerp(badgeColor, Colors.white, 0.32)!
                        : badgeColor),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  exam.courseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  metaParts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (matchedPoi != null) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                context.push('/campus-map?poiId=${matchedPoi.id}');
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: p.primarySoft,
                foregroundColor: p.primary,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.near_me_rounded, size: 13),
              label: const Text(
                '去考场',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
