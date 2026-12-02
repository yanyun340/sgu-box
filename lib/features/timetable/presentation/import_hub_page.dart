import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/theme/app_theme.dart';
import '../data/importers/ics_parser.dart';
import '../data/importers/ocr_timetable_parser.dart';
import '../data/importers/wakeup_parser.dart';
import '../domain/course_model.dart';
import 'timetable_controller.dart';

/// 多渠道课表导入中心
class ImportHubPage extends ConsumerStatefulWidget {
  const ImportHubPage({
    super.key,
    this.ocrEngine = const StubOfflineOcrEngine(),
  });

  final OfflineOcrEngine ocrEngine;

  @override
  ConsumerState<ImportHubPage> createState() => _ImportHubPageState();
}

class _ImportHubPageState extends ConsumerState<ImportHubPage> {
  final ImagePicker _imagePicker = ImagePicker();

  static const _weekdayLabels = ['', '周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  Future<void> _applyImport(
    List<Course> parsed, {
    required bool replace,
    required String sourceLabel,
  }) async {
    final notifier = ref.read(timetableProvider.notifier);
    if (replace) {
      await notifier.replaceAllCourses(parsed);
    } else {
      final existing = ref.read(timetableProvider).courses;
      await notifier.replaceAllCourses([...existing, ...parsed]);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已从$sourceLabel${replace ? '覆盖' : '追加'}导入 ${parsed.length} 节课程',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showPreviewAndConfirm({
    required String sourceLabel,
    required List<Course> courses,
  }) async {
    if (!mounted) return;
    final p = context.palette;

    final action = await showDialog<_ImportMode>(
      context: context,
      builder: (ctx) {
        final previewList = courses.take(6).toList();
        return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: p.border),
          ),
          title: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: p.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '解析成功 · 共 ${courses.length} 节',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '以下为部分识别预览，请选择导入方式：',
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: previewList.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final c = previewList[idx];
                      final parityTag = c.parity == WeekParity.odd
                          ? ' · 单周'
                          : c.parity == WeekParity.even
                              ? ' · 双周'
                              : '';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: p.surfaceMuted,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_weekdayLabels[c.weekday]} 第${c.startSection}-${c.endSection}节 · ${c.startWeek}-${c.endWeek}周$parityTag'
                              '${c.location.isNotEmpty ? ' · ${c.location}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (courses.length > previewList.length) ...[
                  const SizedBox(height: 8),
                  Text(
                    '还有 ${courses.length - previewList.length} 节课程未展开显示',
                    style: TextStyle(color: p.textTertiary, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('取消', style: TextStyle(color: p.textSecondary)),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(_ImportMode.append),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: p.primary),
                foregroundColor: p.primary,
              ),
              child: const Text('追加导入'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(_ImportMode.replace),
              style: FilledButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('覆盖导入'),
            ),
          ],
        );
      },
    );

    if (action == null) return;
    await _applyImport(
      courses,
      replace: action == _ImportMode.replace,
      sourceLabel: sourceLabel,
    );
  }

  Future<void> _openPasteImportDialog({
    required String title,
    required String subtitle,
    required String hintText,
    required String sourceLabel,
    required List<Course> Function(String raw) parser,
  }) async {
    final controller = TextEditingController();
    final p = context.palette;

    final rawText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border),
        ),
        title: Text(
          title,
          style: TextStyle(
            color: p.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subtitle,
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLines: 8,
                minLines: 5,
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: TextStyle(color: p.textTertiary, fontSize: 12),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    if (data?.text != null && data!.text!.isNotEmpty) {
                      controller.text = data.text!;
                    }
                  },
                  icon: Icon(Icons.content_paste_rounded,
                      size: 16, color: p.primary),
                  label: Text('从剪贴板粘贴', style: TextStyle(color: p.primary)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('取消', style: TextStyle(color: p.textSecondary)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            style: FilledButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('解析预览'),
          ),
        ],
      ),
    );

    controller.dispose();
    if (rawText == null || rawText.trim().isEmpty || !mounted) return;

    final parsed = parser(rawText);
    if (parsed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('未能从$sourceLabel内容中识别到有效课程，请检查格式后重试'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await _showPreviewAndConfirm(sourceLabel: sourceLabel, courses: parsed);
  }

  Future<void> _openOcrImportDialog() async {
    final textController = TextEditingController();
    final p = context.palette;
    String? pickedFileName;
    bool recognizing = false;
    String? statusNote;

    final rawText = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: p.border),
          ),
          title: Text(
            '截图 / OCR 文本智能导入',
            style: TextStyle(
              color: p.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '选择课表截图或直接粘贴 OCR 识别文本，系统会自动提取星期、节次、周次、教室与教师。',
                    style: TextStyle(color: p.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: recognizing
                              ? null
                              : () async {
                                  final picked = await _imagePicker.pickImage(
                                    source: ImageSource.gallery,
                                  );
                                  if (picked == null) return;
                                  setModalState(() {
                                    pickedFileName = picked.name;
                                    recognizing = true;
                                    statusNote = null;
                                  });
                                  if (widget.ocrEngine.isAvailable) {
                                    final lines = await widget.ocrEngine
                                        .recognizeLines(picked.path);
                                    textController.text = lines.join('\n');
                                    setModalState(() {
                                      recognizing = false;
                                      statusNote = lines.isEmpty
                                          ? '未在图片中识别到文字，请手动粘贴或补充'
                                          : '已完成离线 OCR 识别，可校对下方文本';
                                    });
                                  } else {
                                    setModalState(() {
                                      recognizing = false;
                                      statusNote =
                                          '已选择截图（$pickedFileName），当前环境未启用本地 OCR 插件，请粘贴系统/微信识图文本后解析';
                                    });
                                  }
                                },
                          icon: Icon(Icons.photo_library_outlined,
                              size: 18, color: p.primary),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: p.border),
                            foregroundColor: p.textPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                          ),
                          label: Text(
                            pickedFileName == null ? '选择课表截图' : '重新选择截图',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: '从剪贴板粘贴',
                        onPressed: () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          if (data?.text != null && data!.text!.isNotEmpty) {
                            textController.text = data.text!;
                          }
                        },
                        icon: Icon(Icons.content_paste_rounded,
                            size: 18, color: p.primary),
                      ),
                    ],
                  ),
                  if (statusNote != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: p.primarySoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        statusNote!,
                        style: TextStyle(color: p.primary, fontSize: 12),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: textController,
                    maxLines: 8,
                    minLines: 5,
                    style: TextStyle(color: p.textPrimary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: '示例：\n周一\n高等数学\n1-2节 1-16周 @教一302 张老师\n\n周三\n大学物理 第3-4节 1-15周(单) 实验楼B208 李教授',
                      hintStyle: TextStyle(color: p.textTertiary, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('取消', style: TextStyle(color: p.textSecondary)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(textController.text),
              style: FilledButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('解析预览'),
            ),
          ],
        ),
      ),
    );

    textController.dispose();
    if (rawText == null || rawText.trim().isEmpty || !mounted) return;

    final parsed = OcrTimetableParser.parseText(rawText);
    if (parsed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('未能从 OCR 文本中识别到有效课程，请确认包含星期、课程名与节次（如 1-2节）'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await _showPreviewAndConfirm(sourceLabel: 'OCR 文本', courses: parsed);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(timetableProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('多渠道课表导入中心'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // 顶部状态概览卡片
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.calendar_month_rounded,
                    color: p.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前课表已有 ${state.courses.length} 节课程',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '支持教务直连、ICS 日历、WakeUp 分享、截图 OCR 与学习通同步',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _ImportChannelCard(
            icon: Icons.school_rounded,
            accentColor: p.primary,
            title: '教务系统 WebView 导入',
            subtitle: '内置浏览器登录正方/强智教务系统，一键抓取个人课表',
            badge: '推荐',
            onTap: () => context.push('/jw-import'),
          ),
          const SizedBox(height: 12),
          _ImportChannelCard(
            icon: Icons.event_note_rounded,
            accentColor: AppColors.accent,
            title: 'ICS 日历文本导入',
            subtitle: '粘贴标准 .ics (iCalendar) 日历内容，自动映射节次与单双周',
            badge: 'iCal',
            onTap: () => _openPasteImportDialog(
              title: 'ICS 日历文本导入',
              subtitle: '粘贴以 BEGIN:VCALENDAR 或 BEGIN:VEVENT 开头的 .ics 文本内容：',
              hintText:
                  'BEGIN:VEVENT\nSUMMARY:高等数学\nLOCATION:教一302\nDESCRIPTION:教师：张伟\nDTSTART:20260907T082000\nDTEND:20260907T100000\nEND:VEVENT',
              sourceLabel: 'ICS 日历',
              parser: (raw) => IcsParser.parse(
                raw,
                semesterStart: ref.read(timetableProvider).semesterStart,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _ImportChannelCard(
            icon: Icons.schedule_send_rounded,
            accentColor: AppColors.purple,
            title: 'WakeUp 课表分享 / JSON 导入',
            subtitle: '粘贴 WakeUp 导出的 .wakeup_schedule JSON 或课表分享文本',
            badge: 'WakeUp',
            onTap: () => _openPasteImportDialog(
              title: 'WakeUp 课表分享 / JSON 导入',
              subtitle: '支持 WakeUp 多行 JSON、课程数组或课表文本块：',
              hintText:
                  '[{"courseName":"数据结构","day":1,"startNode":1,"step":2,"startWeek":1,"endWeek":16,"room":"实验楼B208","teacher":"李明"}]',
              sourceLabel: 'WakeUp 课表',
              parser: WakeUpParser.parse,
            ),
          ),
          const SizedBox(height: 12),
          _ImportChannelCard(
            icon: Icons.document_scanner_rounded,
            accentColor: AppColors.warning,
            title: '截图 / OCR 文本智能导入',
            subtitle: '选择课表截图或粘贴识图文字，自动识别星期、节次、周次与教室',
            badge: '离线解析',
            onTap: _openOcrImportDialog,
          ),
          const SizedBox(height: 12),
          _ImportChannelCard(
            icon: Icons.menu_book_rounded,
            accentColor: AppColors.primary,
            title: '学习通课表同步',
            subtitle: '打开超星学习通页面，登录后可直接同步课程表信息',
            badge: '学习通',
            onTap: () => context.push('/chaoxing'),
          ),
        ],
      ),
    );
  }
}

enum _ImportMode { replace, append }

class _ImportChannelCard extends StatelessWidget {
  const _ImportChannelCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
  });

  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final softBg = accentColor.withValues(alpha: context.isDark ? 0.18 : 0.11);

    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: softBg,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: accentColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: softBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge,
                            style: TextStyle(
                              color: accentColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: p.textTertiary,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
