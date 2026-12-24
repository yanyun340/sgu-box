import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/liquid_glass_optics.dart';
import '../../../core/widgets/telegram_floating_nav_bar.dart';
import '../domain/course_model.dart';
import 'timetable_appearance_controller.dart';
import 'timetable_controller.dart';

class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({super.key});

  @override
  ConsumerState<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends ConsumerState<TimetablePage> {
  static const _weekDayLabels = ['一', '二', '三', '四', '五', '六', '日'];
  static const double _rowHeight = 60;
  static const double _timeColumnWidth = 48;

  late final ScrollController _headerHScroll;
  late final ScrollController _gridHScroll;
  bool _syncingHScroll = false;

  @override
  void initState() {
    super.initState();
    _headerHScroll = ScrollController()..addListener(_onHeaderHScroll);
    _gridHScroll = ScrollController()..addListener(_onGridHScroll);
  }

  @override
  void dispose() {
    _headerHScroll.removeListener(_onHeaderHScroll);
    _gridHScroll.removeListener(_onGridHScroll);
    _headerHScroll.dispose();
    _gridHScroll.dispose();
    super.dispose();
  }

  void _onHeaderHScroll() {
    if (_syncingHScroll || !_gridHScroll.hasClients) return;
    _syncingHScroll = true;
    final target = _headerHScroll.offset.clamp(
      0.0,
      _gridHScroll.position.maxScrollExtent,
    );
    _gridHScroll.jumpTo(target);
    _syncingHScroll = false;
  }

  void _onGridHScroll() {
    if (_syncingHScroll || !_headerHScroll.hasClients) return;
    _syncingHScroll = true;
    final target = _gridHScroll.offset.clamp(
      0.0,
      _headerHScroll.position.maxScrollExtent,
    );
    _headerHScroll.jumpTo(target);
    _syncingHScroll = false;
  }

  @override
  Widget build(BuildContext context) {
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
        titleSpacing: 16,
        title: Row(
          children: [
            const Text('课表'),
            const SizedBox(width: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                _showWeekPicker(
                  context,
                  state.selectedWeek,
                  state.currentWeek,
                  notifier,
                );
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.center,
                child: LiquidGlassSurface(
                  borderRadius: BorderRadius.circular(99),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  opticalLens: true,
                  useBackdropBlur: true,
                  blurSigma: 8,
                  lensIntensity: 1.08,
                  showShadow: true,
                  interactiveGlow: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '第 ${state.selectedWeek} 周',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: p.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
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
          LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth =
                  (constraints.maxWidth - _timeColumnWidth).clamp(240.0, 2000.0);
              // 宽屏一屏展示 7 天；常规手机屏默认一屏 5 天（周一至周五），支持横向平滑滑到周六/周日
              final dayWidth = (availableWidth / 7 >= 68)
                  ? availableWidth / 7
                  : availableWidth / 5;
              final gridWidth = dayWidth * 7;
              final totalHeight = _rowHeight * 12;

              return Column(
                children: [
                  // 星期表头（左侧节次固定，右侧与网格同步横向滚动）
                  ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: p.liquidGlassEnabled ? 16 : 0,
                        sigmaY: p.liquidGlassEnabled ? 16 : 0,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: hasBg
                              ? p.surface.withValues(alpha: 0.78)
                              : (p.liquidGlassEnabled
                                  ? p.glassFill
                                  : p.surface),
                          border: Border(
                            bottom: BorderSide(
                              color: p.liquidGlassEnabled
                                  ? p.glassBorder
                                  : p.border,
                            ),
                          ),
                        ),
                        child: Row(
                      children: [
                        SizedBox(
                          width: _timeColumnWidth,
                          child: Center(
                            child: Text(
                              '节次',
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 11,
                                color: p.textTertiary,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: _headerHScroll,
                            scrollDirection: Axis.horizontal,
                            physics: const ClampingScrollPhysics(),
                            child: Row(
                              children: List.generate(7, (index) {
                                final weekday = index + 1;
                                final isToday = weekday == todayWeekday &&
                                    state.selectedWeek == state.currentWeek;
                                return SizedBox(
                                  width: dayWidth,
                                  child: Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isToday
                                            ? p.primary
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        '周${_weekDayLabels[index]}',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: isToday
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          color: isToday
                                              ? Colors.white
                                              : p.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
                  // 课表主体网格（纵向滚 12 节，右侧横向滚 7 天）
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.only(
                        bottom: TelegramFloatingNavBar.totalBottomInset(context),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 固定左侧时间列（宽度 >= 48dp，防止大字体缩放压字）
                          SizedBox(
                            width: _timeColumnWidth,
                            child: Column(
                              children: List.generate(12, (idx) {
                                final sec = SectionTime.defaults[idx];
                                return Container(
                                  height: _rowHeight,
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 2),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: p.border.withValues(
                                          alpha: hasBg ? 0.35 : 0.7,
                                        ),
                                        width: 0.7,
                                      ),
                                      right: BorderSide(
                                        color: p.border.withValues(
                                          alpha: hasBg ? 0.3 : 0.5,
                                        ),
                                        width: 0.6,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        '${sec.section}',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                          height: 1.1,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          sec.start,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: p.textSecondary,
                                            height: 1.1,
                                          ),
                                        ),
                                      ),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          sec.end,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            color: p.textTertiary,
                                            height: 1.1,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ),
                          ),
                          // 右侧 7 天课程网格（支持横向滑动查看周六/周日）
                          Expanded(
                            child: SingleChildScrollView(
                              controller: _gridHScroll,
                              scrollDirection: Axis.horizontal,
                              physics: const ClampingScrollPhysics(),
                              child: SizedBox(
                                width: gridWidth,
                                height: totalHeight,
                                child: Stack(
                                  children: [
                                    // 水平辅助线
                                    Column(
                                      children: List.generate(12, (_) {
                                        return Container(
                                          height: _rowHeight,
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: p.border.withValues(
                                                  alpha: hasBg ? 0.35 : 0.7,
                                                ),
                                                width: 0.7,
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                    ),
                                    // 课程块（支持半透明磨砂玻璃与深色模式高对比度）
                                    ...activeCourses.map((course) {
                                      final left =
                                          (course.weekday - 1) * dayWidth + 2.5;
                                      final top =
                                          (course.startSection - 1) * _rowHeight +
                                              2.5;
                                      final height =
                                          course.span * _rowHeight - 5;
                                      final paletteIdx =
                                          course.colorIndex % bgPalette.length;
                                      final bg = bgPalette[paletteIdx]
                                          .withValues(
                                        alpha: appearance.cardOpacity,
                                      );
                                      final fg = fgPalette[paletteIdx];

                                      return Positioned(
                                        left: left,
                                        top: top,
                                        width: dayWidth - 5,
                                        height: height,
                                        child: _TimetableCourseBlock(
                                          course: course,
                                          bg: bg,
                                          fg: fg,
                                          isDark: isDark,
                                          onTap: () => _showCourseDetail(
                                            context,
                                            ref,
                                            course,
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _showAppearanceSheet(BuildContext context, WidgetRef ref) {
    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final app = ref.watch(timetableAppearanceProvider);
            final notifier = ref.read(timetableAppearanceProvider.notifier);
            final p = ctx.palette;
            return AppBottomSheetScaffold(
              header: Text(
                '课表背景与磨砂外观',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              body: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: kIsWeb
                              ? null
                              : () async {
                                  await notifier.pickBackgroundImage();
                                },
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: const Text(kIsWeb ? '请在手机端选图' : '从相册选择壁纸'),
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
                      Text(
                        '课程卡片不透明度',
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                      const Spacer(),
                      Text(
                        '${(app.cardOpacity * 100).round()}%',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
                      Text(
                        '背景高斯模糊度',
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                      const Spacer(),
                      Text(
                        app.backgroundBlur.toStringAsFixed(0),
                        style: TextStyle(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return AppBottomSheetScaffold(
          horizontalPadding: 16,
          header: Row(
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
          body: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 44,
            ),
            itemCount: 20,
            itemBuilder: (ctx, i) {
              final w = i + 1;
              final active = w == selectedWeek;
              final isCurrent = w == currentWeek;
              final p = ctx.palette;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.setSelectedWeek(w);
                  Navigator.pop(ctx);
                },
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active
                        ? p.primary
                        : (isCurrent ? p.primarySoft : p.surfaceMuted),
                    borderRadius: BorderRadius.circular(12),
                    border: (!active && isCurrent)
                        ? Border.all(
                            color: p.primary.withValues(alpha: 0.45),
                            width: 1,
                          )
                        : null,
                  ),
                  child: Text(
                    '第$w周',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: (active || isCurrent)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: active
                          ? Colors.white
                          : (isCurrent ? p.primary : p.textPrimary),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _showCourseDetail(BuildContext context, WidgetRef ref, Course course) {
    final p = context.palette;
    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final parityLabel = switch (course.parity) {
          WeekParity.all => '每周',
          WeekParity.odd => '单周',
          WeekParity.even => '双周',
        };
        return AppBottomSheetScaffold(
          header: Text(
            course.name,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow(
                ctx,
                Icons.location_on_outlined,
                '教室',
                course.location.isEmpty ? '未填写' : course.location,
              ),
              _detailRow(
                ctx,
                Icons.person_outline_rounded,
                '教师',
                course.teacher.isEmpty ? '未填写' : course.teacher,
              ),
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
            ],
          ),
          footer: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    ref
                        .read(timetableProvider.notifier)
                        .deleteCourse(course.id);
                  },
                  icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                  label: const Text(
                    '删除',
                    style: TextStyle(color: AppColors.danger),
                  ),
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
        );
      },
    );
  }

  Widget _detailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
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

  void _showCourseEditor(
    BuildContext context,
    WidgetRef ref, {
    Course? editing,
  }) {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController(text: editing?.name ?? '');
    final locationCtrl = TextEditingController(text: editing?.location ?? '');
    final teacherCtrl = TextEditingController(text: editing?.teacher ?? '');
    int weekday = editing?.weekday ?? DateTime.now().weekday;
    int startSec = editing?.startSection ?? 1;
    int endSec = editing?.endSection ?? 2;
    int startWeek = editing?.startWeek ?? 1;
    int endWeek = editing?.endWeek ?? 16;
    WeekParity parity = editing?.parity ?? WeekParity.all;

    showAppModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            void submit() {
              if (!(formKey.currentState?.validate() ?? false)) return;
              final name = nameCtrl.text.trim();
              final course = Course(
                id: editing?.id ?? 'c_${DateTime.now().microsecondsSinceEpoch}',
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
                    (name.hashCode.abs() % AppColors.courseBgPalette.length),
              );
              ref.read(timetableProvider.notifier).addOrUpdateCourse(course);
              Navigator.pop(ctx);
            }

            return AppBottomSheetScaffold(
              header: Text(
                editing == null ? '添加课程' : '编辑课程',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              body: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      textInputAction: TextInputAction.next,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                      decoration: const InputDecoration(
                        hintText: '课程名称（必填）',
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return '请输入课程名称';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: locationCtrl,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(hintText: '上课教室'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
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
                                value: i + 1,
                                child: Text('第${i + 1}节'),
                              ),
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
                                value: i + 1,
                                child: Text('第${i + 1}节'),
                              ),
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
                                value: i + 1,
                                child: Text('第${i + 1}周'),
                              ),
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
                                value: i + 1,
                                child: Text('第${i + 1}周'),
                              ),
                            ),
                            onChanged: (v) => setModalState(
                              () => endWeek =
                                  (v ?? startWeek).clamp(startWeek, 20),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<WeekParity>(
                            initialValue: parity,
                            decoration: const InputDecoration(labelText: '单双周'),
                            items: const [
                              DropdownMenuItem(
                                value: WeekParity.all,
                                child: Text('每周'),
                              ),
                              DropdownMenuItem(
                                value: WeekParity.odd,
                                child: Text('单周'),
                              ),
                              DropdownMenuItem(
                                value: WeekParity.even,
                                child: Text('双周'),
                              ),
                            ],
                            onChanged: (v) => setModalState(
                              () => parity = v ?? WeekParity.all,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              footer: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: submit,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('保存课程'),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 课表课程块：补全 iOS 非对称按压缩放（100ms 压下 / 170ms 回弹）与 >= 11pt 可读字号
class _TimetableCourseBlock extends StatefulWidget {
  const _TimetableCourseBlock({
    required this.course,
    required this.bg,
    required this.fg,
    required this.isDark,
    required this.onTap,
  });

  final Course course;
  final Color bg;
  final Color fg;
  final bool isDark;
  final VoidCallback onTap;

  @override
  State<_TimetableCourseBlock> createState() => _TimetableCourseBlockState();
}

class _TimetableCourseBlockState extends State<_TimetableCourseBlock> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final glassActive = p.liquidGlassEnabled && !highContrast;
    final radius = BorderRadius.circular(11);
    final glassBg = glassActive
        ? widget.bg.withValues(
            alpha: (widget.bg.a * (widget.isDark ? 0.78 : 0.84))
                .clamp(0.45, 0.92),
          )
        : widget.bg;
    final sheenTop = glassActive
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: widget.isDark ? 0.14 : 0.44),
            glassBg,
          )
        : glassBg;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.965 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 170),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: ClipRRect(
          borderRadius: radius,
          child: CustomPaint(
            foregroundPainter: glassActive
                ? LiquidGlassRimPainter(
                    borderRadius: radius,
                    isDark: widget.isDark,
                    strokeWidth: 0.95,
                    intensity: 0.92,
                    accentTint: widget.fg,
                    lightListenable: LiquidGlassOptics.instance.lightVector,
                  )
                : null,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: glassActive ? null : widget.bg,
                gradient: glassActive
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [sheenTop, glassBg],
                      )
                    : null,
                borderRadius: radius,
                border: glassActive
                    ? null
                    : Border.all(
                        color: widget.fg
                            .withValues(alpha: widget.isDark ? 0.34 : 0.2),
                        width: 0.75,
                      ),
              ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.course.name,
                  maxLines: widget.course.span >= 2 ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: widget.fg,
                  ),
                ),
                if (widget.course.location.isNotEmpty) ...[
                  const Spacer(),
                  Text(
                    '@${widget.course.location}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.15,
                      fontWeight:
                          widget.isDark ? FontWeight.w500 : FontWeight.w400,
                      color: widget.fg.withValues(
                        alpha: widget.isDark ? 0.92 : 0.88,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}
