import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/course_model.dart';
import 'timetable_appearance_controller.dart';
import 'timetable_controller.dart';

class TimetablePage extends ConsumerWidget {
  const TimetablePage({super.key});

  static const _weekDayLabels = ['一', '二', '三', '四', '五', '六', '日'];
  static const double _rowHeight = 58;
  static const double _timeColumnWidth = 42;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isDark = context.isDark;
    final state = ref.watch(timetableProvider);
    final appearance = ref.watch(timetableAppearanceProvider);
    final notifier = ref.read(timetableProvider.notifier);
    final todayWeekday = DateTime.now().weekday;
    final activeCourses = state.courses
        .where((c) => c.isActiveInWeek(state.selectedWeek))
        .toList();

    final hasBg = appearance.hasBackground;
    final bgPalette =
        isDark ? AppColors.courseDarkBgPalette : AppColors.courseBgPalette;
    final fgPalette =
        isDark ? AppColors.courseDarkFgPalette : AppColors.courseFgPalette;

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _showWeekPicker(
            context,
            state.selectedWeek,
            state.currentWeek,
            notifier,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('第 ${state.selectedWeek} 周'),
              const SizedBox(width: 4),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
              if (state.selectedWeek != state.currentWeek) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '非本周',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: p.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: '课表壁纸与磨砂外观',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => _showAppearanceSheet(context, ref),
          ),
          IconButton(
            tooltip: '多渠道课表导入中心',
            icon: const Icon(Icons.cloud_download_outlined),
            onPressed: () => context.push('/import-hub'),
          ),
          IconButton(
            tooltip: '手动添加课程',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _showCourseEditor(context, ref),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (hasBg) ...[
            Image.file(
              File(appearance.backgroundImagePath!),
              fit: BoxFit.cover,
            ),
            if (appearance.backgroundBlur > 0)
              BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: appearance.backgroundBlur,
                  sigmaY: appearance.backgroundBlur,
                ),
                child: Container(
                  color: (isDark ? Colors.black : Colors.white)
                      .withValues(alpha: isDark ? 0.36 : 0.25),
                ),
              ),
          ],
          Column(
            children: [
              // 星期表头
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: hasBg
                      ? p.surface.withValues(alpha: 0.78)
                      : p.surface,
                  border: Border(bottom: BorderSide(color: p.border)),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: _timeColumnWidth,
                      child: Center(
                        child: Text(
                          '节次',
                          style: TextStyle(fontSize: 11, color: p.textTertiary),
                        ),
                      ),
                    ),
                    ...List.generate(7, (index) {
                      final weekday = index + 1;
                      final isToday = weekday == todayWeekday &&
                          state.selectedWeek == state.currentWeek;
                      return Expanded(
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isToday ? p.primary : Colors.transparent,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '周${_weekDayLabels[index]}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight:
                                      isToday ? FontWeight.w700 : FontWeight.w500,
                                  color:
                                      isToday ? Colors.white : p.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
              // 课表主体网格
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 108),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final dayWidth =
                          (constraints.maxWidth - _timeColumnWidth) / 7;
                      final totalHeight = _rowHeight * 12;

                      return SizedBox(
                        height: totalHeight,
                        child: Stack(
                          children: [
                            // 节次标尺 + 水平辅助线
                            Column(
                              children: List.generate(12, (idx) {
                                final sec = SectionTime.defaults[idx];
                                return Container(
                                  height: _rowHeight,
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: p.border.withValues(
                                            alpha: hasBg ? 0.35 : 0.7),
                                        width: 0.7,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: _timeColumnWidth,
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              '${sec.section}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                            Text(
                                              sec.start,
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                color: p.textTertiary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ),
                            // 课程块（支持半透明磨砂玻璃）
                            ...activeCourses.map((course) {
                              final left = _timeColumnWidth +
                                  (course.weekday - 1) * dayWidth +
                                  2;
                              final top =
                                  (course.startSection - 1) * _rowHeight + 2;
                              final height = course.span * _rowHeight - 4;
                              final paletteIdx =
                                  course.colorIndex % bgPalette.length;
                              final bg = bgPalette[paletteIdx]
                                  .withValues(alpha: appearance.cardOpacity);
                              final fg = fgPalette[paletteIdx];

                              return Positioned(
                                left: left,
                                top: top,
                                width: dayWidth - 4,
                                height: height,
                                child: GestureDetector(
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    _showCourseDetail(context, ref, course);
                                  },
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(11),
                                    child: Container(
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        color: bg,
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: fg.withValues(alpha: 0.24),
                                          width: 0.9,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            course.name,
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              height: 1.2,
                                              fontWeight: FontWeight.w700,
                                              color: fg,
                                            ),
                                          ),
                                          if (course.location.isNotEmpty) ...[
                                            const Spacer(),
                                            Text(
                                              '@${course.location}',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                height: 1.15,
                                                color:
                                                    fg.withValues(alpha: 0.88),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showAppearanceSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.palette.surface,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final app = ref.watch(timetableAppearanceProvider);
            final notifier = ref.read(timetableAppearanceProvider.notifier);
            final p = ctx.palette;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '课表背景与磨砂外观',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: kIsWeb
                                ? null
                                : () async {
                                    await notifier.pickBackgroundImage();
                                  },
                            icon: const Icon(Icons.photo_library_outlined, size: 18),
                            label: Text(kIsWeb ? '请在手机端选图' : '从相册选择壁纸'),
                          ),
                        ),
                        if (app.hasBackground) ...[
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: notifier.clearBackground,
                            child: const Text('恢复纯色'),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text('课程卡片不透明度',
                            style: TextStyle(color: p.textSecondary, fontSize: 13)),
                        const Spacer(),
                        Text('${(app.cardOpacity * 100).round()}%',
                            style: TextStyle(
                                color: p.textPrimary, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    Slider(
                      value: app.cardOpacity,
                      min: 0.5,
                      max: 1.0,
                      onChanged: notifier.setCardOpacity,
                    ),
                    Row(
                      children: [
                        Text('背景高斯模糊度',
                            style: TextStyle(color: p.textSecondary, fontSize: 13)),
                        const Spacer(),
                        Text(app.backgroundBlur.toStringAsFixed(0),
                            style: TextStyle(
                                color: p.textPrimary, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    Slider(
                      value: app.backgroundBlur,
                      min: 0,
                      max: 20,
                      onChanged: notifier.setBackgroundBlur,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showWeekPicker(
    BuildContext context,
    int selectedWeek,
    int currentWeek,
    TimetableNotifier notifier,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.palette.surface,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '切换教学周',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        notifier.setSelectedWeek(currentWeek);
                        Navigator.pop(ctx);
                      },
                      child: Text('回到本周（第$currentWeek周）'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(20, (i) {
                    final w = i + 1;
                    final active = w == selectedWeek;
                    return ChoiceChip(
                      label: Text('第$w周'),
                      selected: active,
                      onSelected: (_) {
                        notifier.setSelectedWeek(w);
                        Navigator.pop(ctx);
                      },
                    );
                  }),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCourseDetail(BuildContext context, WidgetRef ref, Course course) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: p.surface,
      builder: (ctx) {
        final parityLabel = switch (course.parity) {
          WeekParity.all => '每周',
          WeekParity.odd => '单周',
          WeekParity.even => '双周',
        };
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.name,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                _detailRow(ctx, Icons.location_on_outlined, '教室',
                    course.location.isEmpty ? '未填写' : course.location),
                _detailRow(ctx, Icons.person_outline_rounded, '教师',
                    course.teacher.isEmpty ? '未填写' : course.teacher),
                _detailRow(
                  ctx,
                  Icons.schedule_rounded,
                  '时间',
                  '周${_weekDayLabels[course.weekday - 1]} 第${course.startSection}-${course.endSection}节 (${SectionTime.rangeText(course.startSection, course.endSection)})',
                ),
                _detailRow(
                  ctx,
                  Icons.date_range_rounded,
                  '周次',
                  '第${course.startWeek}-${course.endWeek}周 · $parityLabel',
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          ref
                              .read(timetableProvider.notifier)
                              .deleteCourse(course.id);
                        },
                        icon: const Icon(Icons.delete_outline,
                            color: AppColors.danger),
                        label: const Text('删除',
                            style: TextStyle(color: AppColors.danger)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showCourseEditor(context, ref, editing: course);
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('编辑课程'),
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
  }

  Widget _detailRow(
      BuildContext context, IconData icon, String label, String value) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: p.textSecondary),
          const SizedBox(width: 8),
          Text('$label：', style: TextStyle(color: p.textSecondary)),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  void _showCourseEditor(BuildContext context, WidgetRef ref, {Course? editing}) {
    final nameCtrl = TextEditingController(text: editing?.name ?? '');
    final locationCtrl = TextEditingController(text: editing?.location ?? '');
    final teacherCtrl = TextEditingController(text: editing?.teacher ?? '');
    int weekday = editing?.weekday ?? DateTime.now().weekday;
    int startSec = editing?.startSection ?? 1;
    int endSec = editing?.endSection ?? 2;
    int startWeek = editing?.startWeek ?? 1;
    int endWeek = editing?.endWeek ?? 16;
    WeekParity parity = editing?.parity ?? WeekParity.all;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.palette.surface,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      editing == null ? '添加课程' : '编辑课程',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(hintText: '课程名称（必填）'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: locationCtrl,
                            decoration: const InputDecoration(hintText: '上课教室'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: teacherCtrl,
                            decoration: const InputDecoration(hintText: '任课教师'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: weekday,
                            decoration: const InputDecoration(labelText: '星期'),
                            items: List.generate(
                              7,
                              (i) => DropdownMenuItem(
                                value: i + 1,
                                child: Text('周${_weekDayLabels[i]}'),
                              ),
                            ),
                            onChanged: (v) =>
                                setModalState(() => weekday = v ?? 1),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: startSec,
                            decoration: const InputDecoration(labelText: '开始节'),
                            items: List.generate(
                              12,
                              (i) => DropdownMenuItem(
                                  value: i + 1, child: Text('第${i + 1}节')),
                            ),
                            onChanged: (v) {
                              setModalState(() {
                                startSec = v ?? 1;
                                if (endSec < startSec) endSec = startSec;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: endSec,
                            decoration: const InputDecoration(labelText: '结束节'),
                            items: List.generate(
                              12,
                              (i) => DropdownMenuItem(
                                  value: i + 1, child: Text('第${i + 1}节')),
                            ),
                            onChanged: (v) {
                              setModalState(() {
                                endSec = (v ?? startSec).clamp(startSec, 12);
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: startWeek,
                            decoration: const InputDecoration(labelText: '起始周'),
                            items: List.generate(
                              20,
                              (i) => DropdownMenuItem(
                                  value: i + 1, child: Text('第${i + 1}周')),
                            ),
                            onChanged: (v) {
                              setModalState(() {
                                startWeek = v ?? 1;
                                if (endWeek < startWeek) endWeek = startWeek;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: endWeek,
                            decoration: const InputDecoration(labelText: '结束周'),
                            items: List.generate(
                              20,
                              (i) => DropdownMenuItem(
                                  value: i + 1, child: Text('第${i + 1}周')),
                            ),
                            onChanged: (v) => setModalState(() =>
                                endWeek = (v ?? startWeek).clamp(startWeek, 20)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<WeekParity>(
                            initialValue: parity,
                            decoration: const InputDecoration(labelText: '单双周'),
                            items: const [
                              DropdownMenuItem(
                                  value: WeekParity.all, child: Text('每周')),
                              DropdownMenuItem(
                                  value: WeekParity.odd, child: Text('单周')),
                              DropdownMenuItem(
                                  value: WeekParity.even, child: Text('双周')),
                            ],
                            onChanged: (v) =>
                                setModalState(() => parity = v ?? WeekParity.all),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          final course = Course(
                            id: editing?.id ??
                                'c_${DateTime.now().microsecondsSinceEpoch}',
                            name: name,
                            teacher: teacherCtrl.text.trim(),
                            location: locationCtrl.text.trim(),
                            weekday: weekday,
                            startSection: startSec,
                            endSection: endSec,
                            startWeek: startWeek,
                            endWeek: endWeek,
                            parity: parity,
                            colorIndex: editing?.colorIndex ??
                                (name.hashCode.abs() %
                                    AppColors.courseBgPalette.length),
                          );
                          ref
                              .read(timetableProvider.notifier)
                              .addOrUpdateCourse(course);
                          Navigator.pop(ctx);
                        },
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        child: const Text('保存课程'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
