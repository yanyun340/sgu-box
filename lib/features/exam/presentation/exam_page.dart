import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../campus_map/data/campus_poi_matcher.dart';
import '../../campus_map/data/sgu_campus_pois.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../data/exam_repository.dart';
import '../domain/exam_model.dart';

/// 期末考试倒计时与考场日程板
class ExamPage extends ConsumerStatefulWidget {
  const ExamPage({super.key});

  @override
  ConsumerState<ExamPage> createState() => _ExamPageState();
}

class _ExamPageState extends ConsumerState<ExamPage> {
  static const _weekDayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  Timer? _minuteTimer;
  DateTime _now = DateTime.now();
  bool _showEnded = false;

  @override
  void initState() {
    super.initState();
    _minuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _minuteTimer?.cancel();
    super.dispose();
  }

  void _openEditor({ExamEntry? editing}) {
    showAppModalBottomSheet<void>(
      context: context,
      builder: (_) => _ExamEditorSheet(editing: editing),
    );
  }

  void _openBatchImport() {
    showAppModalBottomSheet<void>(
      context: context,
      builder: (_) => const _BatchImportExamSheet(),
    );
  }

  Future<void> _confirmClearEnded(int count) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = ctx.palette;
        return LiquidGlassDialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '清空已结束考试',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '将移除 $count 场已结束的考试记录，即将开考的日程不会受影响。',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('清空'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (confirmed == true) {
      await ref.read(examProvider.notifier).clearEndedExams(now: _now);
    }
  }

  String _formatDateLine(ExamEntry exam) {
    final date = DateFormat('M月d日').format(exam.startTime);
    final weekday = _weekDayNames[exam.startTime.weekday - 1];
    return '$date $weekday · ${exam.timeRangeText}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final state = ref.watch(examProvider);
    final upcoming = state.upcomingExams(now: _now);
    final ended = state.endedExams(now: _now);

    return Scaffold(
      appBar: AppBar(
        title: const Text('考试倒计时'),
        actions: [
          IconButton(
            tooltip: '批量粘贴导入',
            icon: const Icon(Icons.content_paste_go_rounded),
            onPressed: _openBatchImport,
          ),
          IconButton(
            tooltip: '添加考试',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      body: state.isLoading && state.exams.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : (upcoming.isEmpty && ended.isEmpty)
              ? _buildEmptyState(context)
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    MediaQuery.paddingOf(context).bottom + 28,
                  ),
                  children: [
                    if (upcoming.isNotEmpty) ...[
                      _buildHeroExamCard(context, upcoming.first),
                      const SizedBox(height: 18),
                      if (upcoming.length > 1) ...[
                        _SectionTitle(
                          title: '后续待考',
                          countLabel: '${upcoming.length - 1} 场',
                        ),
                        const SizedBox(height: 8),
                        for (final exam in upcoming.skip(1)) ...[
                          _ExamListCard(
                            exam: exam,
                            now: _now,
                            dateLine: _formatDateLine(exam),
                            isEnded: false,
                            onTap: () => _openEditor(editing: exam),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ] else ...[
                      TactileCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 22,
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.celebration_outlined,
                              size: 30,
                              color: p.primary,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '当前没有待考科目',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '所有已记录的考试均已结束，祝你出分顺利',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: p.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: () => _openEditor(),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('添加考试'),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: _openBatchImport,
                                  icon: const Icon(
                                    Icons.content_paste_go_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('批量粘贴'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],

                    if (ended.isNotEmpty) ...[
                      Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _showEnded = !_showEnded);
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '已结束（${ended.length} 场）',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: p.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  _showEnded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: p.textTertiary,
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => _confirmClearEnded(ended.length),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: isDark
                                  ? const Color(0xFFFF8A80)
                                  : AppColors.danger,
                            ),
                            child: const Text(
                              '清空已结束',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                      if (_showEnded) ...[
                        const SizedBox(height: 8),
                        for (final exam in ended) ...[
                          _ExamListCard(
                            exam: exam,
                            now: _now,
                            dateLine: _formatDateLine(exam),
                            isEnded: true,
                            onTap: () => _openEditor(editing: exam),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ],
                  ],
                ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: TactileCard(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.event_note_rounded,
                  size: 28,
                  color: p.primary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '安排你的考场日程',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '支持从本学期课表一键选课免打字，或直接粘贴教务考试通知批量导入；临近考试会自动在首页浮现倒计时与考场导航。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _openEditor(),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 19),
                  label: const Text('添加一场考试'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _openBatchImport,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.content_paste_go_rounded, size: 18),
                  label: const Text('粘贴教务文本批量导入'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroExamCard(BuildContext context, ExamEntry exam) {
    final p = context.palette;
    final isDark = context.isDark;
    final urgent = exam.isUrgent(now: _now);
    final accent = urgent ? AppColors.danger : exam.type.color;
    final accentFg = urgent
        ? (isDark ? const Color(0xFFFF6B6B) : AppColors.danger)
        : (isDark ? Color.lerp(accent, Colors.white, 0.32)! : accent);
    final heroParts = exam.countdownHeroParts(now: _now);
    final matchedPoi = CampusPoiMatcher.match(exam.location);

    return TactileCard(
      onTap: () => _openEditor(editing: exam),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  urgent ? '临近开考 · ${exam.type.label}' : '下一场 · ${exam.type.label}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: accentFg,
                  ),
                ),
              ),
              const Spacer(),
              Icon(
                Icons.edit_outlined,
                size: 16,
                color: p.textTertiary,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      exam.courseName,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _formatDateLine(exam),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    heroParts.value,
                    style: TextStyle(
                      fontSize: 34,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.0,
                      color: accentFg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    heroParts.unit,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _InfoChip(
                icon: Icons.location_on_outlined,
                text: exam.location.isEmpty ? '待定考场' : exam.location,
              ),
              if (exam.seatNumber.isNotEmpty)
                _InfoChip(
                  icon: Icons.event_seat_outlined,
                  text: '座位 ${exam.seatNumber}',
                ),
              _InfoChip(
                icon: Icons.timer_outlined,
                text: '${exam.durationMinutes} 分钟',
              ),
            ],
          ),
          if (exam.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              exam.note,
              style: TextStyle(fontSize: 12.5, color: p.textSecondary),
            ),
          ],
          if (matchedPoi != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  context.push('/campus-map?poiId=${matchedPoi.id}');
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                icon: const Icon(Icons.near_me_rounded, size: 16),
                label: Text(
                  '去考场 · ${CampusPoiMatcher.shortName(matchedPoi)}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.countLabel});

  final String title;
  final String countLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            countLabel,
            style: TextStyle(fontSize: 12.5, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: p.surfaceMuted.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: p.textSecondary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExamListCard extends StatelessWidget {
  const _ExamListCard({
    required this.exam,
    required this.now,
    required this.dateLine,
    required this.isEnded,
    required this.onTap,
  });

  final ExamEntry exam;
  final DateTime now;
  final String dateLine;
  final bool isEnded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final urgent = !isEnded && exam.isUrgent(now: now);
    final accent = isEnded
        ? p.textTertiary
        : (urgent ? AppColors.danger : exam.type.color);
    final accentFg = isEnded
        ? p.textTertiary
        : (urgent
            ? (isDark ? const Color(0xFFFF6B6B) : AppColors.danger)
            : (isDark ? Color.lerp(accent, Colors.white, 0.32)! : accent));
    final matchedPoi = isEnded ? null : CampusPoiMatcher.match(exam.location);

    final roomText = [
      if (exam.location.isNotEmpty) exam.location else '待定考场',
      if (exam.seatNumber.isNotEmpty) '${exam.seatNumber}座',
    ].join(' · ');

    return Opacity(
      opacity: isEnded ? 0.68 : 1.0,
      child: TactileCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 48,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          exam.courseName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: isDark ? 0.2 : 0.11),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          exam.type.label,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: accentFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dateLine,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    roomText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.textTertiary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    exam.countdownBadge(now: now),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: accentFg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (matchedPoi != null) ...[
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      context.push('/campus-map?poiId=${matchedPoi.id}');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: p.primarySoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.near_me_rounded,
                            size: 12,
                            color: p.primary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '去考场',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: p.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 添加 / 编辑考试弹层（支持从本学期课表一键选课免打字）
class _ExamEditorSheet extends ConsumerStatefulWidget {
  const _ExamEditorSheet({this.editing});

  final ExamEntry? editing;

  @override
  ConsumerState<_ExamEditorSheet> createState() => _ExamEditorSheetState();
}

class _ExamEditorSheetState extends ConsumerState<_ExamEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _seatCtrl;
  late final TextEditingController _noteCtrl;

  late ExamType _type;
  late DateTime _date;
  late TimeOfDay _time;
  late int _durationMinutes;
  CampusPoi? _matchedPoi;

  static const _durationPresets = [90, 120, 150, 180];

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    final defaultDate = DateTime.now().add(const Duration(days: 7));
    _nameCtrl = TextEditingController(text: e?.courseName ?? '');
    _locationCtrl = TextEditingController(text: e?.location ?? '');
    _seatCtrl = TextEditingController(text: e?.seatNumber ?? '');
    _noteCtrl = TextEditingController(text: e?.note ?? '');
    _type = e?.type ?? ExamType.finalExam;
    _date = e != null
        ? DateTime(e.startTime.year, e.startTime.month, e.startTime.day)
        : DateTime(defaultDate.year, defaultDate.month, defaultDate.day);
    _time = e != null
        ? TimeOfDay(hour: e.startTime.hour, minute: e.startTime.minute)
        : const TimeOfDay(hour: 8, minute: 30);
    _durationMinutes = e?.durationMinutes ?? 120;
    _matchedPoi = CampusPoiMatcher.match(_locationCtrl.text);
    _locationCtrl.addListener(_onLocationChanged);
  }

  void _onLocationChanged() {
    final next = CampusPoiMatcher.match(_locationCtrl.text);
    if (next?.id != _matchedPoi?.id && mounted) {
      setState(() => _matchedPoi = next);
    }
  }

  @override
  void dispose() {
    _locationCtrl.removeListener(_onLocationChanged);
    _nameCtrl.dispose();
    _locationCtrl.dispose();
    _seatCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDate: _date,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2032, 12, 31),
      helpText: '选择考试日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked != null && mounted) {
      setState(() => _date = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time,
      helpText: '选择开考时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final start = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    final entry = ExamEntry(
      id: widget.editing?.id ?? 'exam_${DateTime.now().microsecondsSinceEpoch}',
      courseName: _nameCtrl.text.trim(),
      type: _type,
      startTime: start,
      durationMinutes: _durationMinutes,
      location: _locationCtrl.text.trim(),
      seatNumber: _seatCtrl.text.trim(),
      note: _noteCtrl.text.trim(),
    );
    await ref.read(examProvider.notifier).addOrUpdateExam(entry);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final editing = widget.editing;
    if (editing == null) return;
    await ref.read(examProvider.notifier).deleteExam(editing.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final courses = ref.watch(timetableProvider).courses;

    // 按课程名去重，供一键选课免打字
    final uniqueCourses = <String, String>{};
    for (final c in courses) {
      final n = c.name.trim();
      if (n.isNotEmpty && !uniqueCourses.containsKey(n)) {
        uniqueCourses[n] = c.location.trim();
      }
    }

    final dateLabel = DateFormat('yyyy年M月d日').format(_date);
    final timeLabel =
        '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

    return AppBottomSheetScaffold(
      header: Text(
        widget.editing == null ? '添加考试' : '编辑考试',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        ),
      ),
      body: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (uniqueCourses.isNotEmpty) ...[
              Text(
                '从本学期课表一键选课',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: uniqueCourses.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (ctx, i) {
                    final courseName = uniqueCourses.keys.elementAt(i);
                    final selected = _nameCtrl.text.trim() == courseName;
                    return ChoiceChip(
                      label: Text(courseName),
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _nameCtrl.text = courseName;
                        });
                      },
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? p.primary : p.textSecondary,
                      ),
                      selectedColor: p.primarySoft,
                      backgroundColor: p.surfaceMuted.withValues(alpha: 0.65),
                      side: BorderSide(
                        color: selected ? p.primary : p.border,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.next,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              decoration: const InputDecoration(
                hintText: '考试科目名称（必填）',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) return '请输入考试科目名称';
                return null;
              },
            ),
            const SizedBox(height: 12),
            Text(
              '考试类型',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final t in ExamType.values)
                  ChoiceChip(
                    label: Text(t.label),
                    selected: _type == t,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _type = t);
                    },
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight:
                          _type == t ? FontWeight.w700 : FontWeight.w500,
                      color: _type == t
                          ? (isDark
                              ? Color.lerp(t.color, Colors.white, 0.35)
                              : t.color)
                          : p.textSecondary,
                    ),
                    selectedColor:
                        t.color.withValues(alpha: isDark ? 0.24 : 0.13),
                    backgroundColor: p.surfaceMuted.withValues(alpha: 0.55),
                    side: BorderSide(
                      color: _type == t ? t.color : p.border,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: _PickerFieldTile(
                    icon: Icons.calendar_today_rounded,
                    label: '考试日期',
                    value: dateLabel,
                    onTap: _pickDate,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: _PickerFieldTile(
                    icon: Icons.schedule_rounded,
                    label: '开考时间',
                    value: timeLabel,
                    onTap: _pickTime,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '时长',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final mins in _durationPresets)
                        ChoiceChip(
                          label: Text('$mins分'),
                          selected: _durationMinutes == mins,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() => _durationMinutes = mins);
                          },
                          labelStyle: TextStyle(
                            fontSize: 12,
                            fontWeight: _durationMinutes == mins
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _durationMinutes == mins
                                ? p.primary
                                : p.textSecondary,
                          ),
                          selectedColor: p.primarySoft,
                          backgroundColor:
                              p.surfaceMuted.withValues(alpha: 0.55),
                          side: BorderSide(
                            color: _durationMinutes == mins
                                ? p.primary
                                : p.border,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: TextFormField(
                    controller: _locationCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '考场教室（如 善德楼302）',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: TextFormField(
                    controller: _seatCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '座位号（可选）',
                    ),
                  ),
                ),
              ],
            ),
            if (_matchedPoi != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.check_circle_outline_rounded,
                    size: 14,
                    color: Color(0xFF059669),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '已关联校园地图：${_matchedPoi!.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF059669),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            TextFormField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                hintText: '备注（如 开卷、需带计算器与学生证）',
              ),
            ),
          ],
        ),
      ),
      footer: Row(
        children: [
          if (widget.editing != null) ...[
            OutlinedButton.icon(
              onPressed: _delete,
              icon: const Icon(
                Icons.delete_outline,
                size: 18,
                color: AppColors.danger,
              ),
              label: const Text(
                '删除',
                style: TextStyle(color: AppColors.danger),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: FilledButton(
              onPressed: _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              child: const Text('保存考试'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PickerFieldTile extends StatelessWidget {
  const _PickerFieldTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: p.surfaceMuted.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.border, width: 0.8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: p.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 10.5, color: p.textTertiary),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 粘贴教务文本纯本地正则批量导入弹层
class _BatchImportExamSheet extends ConsumerStatefulWidget {
  const _BatchImportExamSheet();

  @override
  ConsumerState<_BatchImportExamSheet> createState() =>
      _BatchImportExamSheetState();
}

class _BatchImportExamSheetState extends ConsumerState<_BatchImportExamSheet> {
  final _textCtrl = TextEditingController();
  List<ExamEntry> _parsed = const [];

  static const _sampleText =
      '高等数学A1  2026-01-12 08:30-10:30  善德楼302  座位号：28\n'
      '大学英语四级  2026-01-14 09:00-11:20  立德楼A201  15座\n'
      '数据结构  2026-01-16 14:40-16:40  才德楼301  09号';

  @override
  void initState() {
    super.initState();
    _textCtrl.addListener(_reparse);
  }

  @override
  void dispose() {
    _textCtrl.removeListener(_reparse);
    _textCtrl.dispose();
    super.dispose();
  }

  void _reparse() {
    final items = ExamRepository.parseBatchText(_textCtrl.text);
    setState(() => _parsed = items);
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _textCtrl.text = text;
  }

  Future<void> _importAll() async {
    if (_parsed.isEmpty) return;
    final added = await ref.read(examProvider.notifier).addBatchExams(_parsed);
    if (!mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            added > 0 ? '已成功导入 $added 场考试安排' : '所选考试均已在日程中，无需重复导入',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppBottomSheetScaffold(
      header: Row(
        children: [
          Expanded(
            child: Text(
              '批量粘贴导入考试',
              style: TextStyle(
                fontSize: 17.5,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: _pasteClipboard,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.content_paste_rounded, size: 16),
            label: const Text('粘贴'),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '从教务系统考试查询页或班级群直接复制多行安排粘贴到下方，纯本地离线自动提取科目、时间、考场与座位号。',
            style: TextStyle(fontSize: 12.5, height: 1.45, color: p.textSecondary),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _textCtrl,
            maxLines: 5,
            minLines: 4,
            style: TextStyle(fontSize: 13, color: p.textPrimary),
            decoration: const InputDecoration(
              hintText: '每行一场考试，例如：\n概率论 2026-01-14 14:30-16:30 善德楼302 28座',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                _parsed.isEmpty ? '等待识别有效考试行' : '已识别 ${_parsed.length} 场考试',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _parsed.isEmpty ? p.textTertiary : p.primary,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => _textCtrl.text = _sampleText,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('填入示例格式', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (_parsed.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final item in _parsed)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: p.surfaceMuted.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.border, width: 0.6),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.courseName}（${item.type.label}）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${DateFormat('yyyy-MM-dd').format(item.startTime)} ${item.timeRangeText}'
                            '${item.location.isEmpty ? "" : " · ${item.location}"}'
                            '${item.seatNumber.isEmpty ? "" : " · ${item.seatNumber}座"}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (CampusPoiMatcher.match(item.location) != null)
                      const Padding(
                        padding: EdgeInsets.only(left: 6),
                        child: Icon(
                          Icons.map_outlined,
                          size: 16,
                          color: Color(0xFF059669),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
      footer: SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _parsed.isEmpty ? null : _importAll,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
          child: Text(
            _parsed.isEmpty ? '导入考试' : '导入 ${_parsed.length} 场考试',
          ),
        ),
      ),
    );
  }
}
