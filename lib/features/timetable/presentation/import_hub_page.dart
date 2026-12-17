import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/tactile_card.dart';
import '../data/importers/excel_timetable_parser.dart';
import '../data/importers/ics_parser.dart';
import '../data/importers/ocr_timetable_parser.dart';
import '../data/importers/timetable_file_picker.dart';
import '../data/importers/wakeup_parser.dart';
import '../domain/course_model.dart';
import 'timetable_controller.dart';

/// 多渠道课表导入中心（iOS BottomSheet 表单 + TactileCard 统一触感体系）
class ImportHubPage extends ConsumerStatefulWidget {
  const ImportHubPage({
    super.key,
    this.ocrEngine = const StubOfflineOcrEngine(),
    this.filePicker = const NativeTimetableFilePicker(),
  });

  final OfflineOcrEngine ocrEngine;
  final TimetableFilePicker filePicker;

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
          '已从 $sourceLabel ${replace ? '覆盖' : '追加'}导入 ${parsed.length} 门课程',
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

    final action = await showAppModalBottomSheet<_ImportMode>(
      context: context,
      builder: (ctx) {
        final previewList = courses.take(6).toList();
        return AppBottomSheetScaffold(
          header: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: p.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '解析成功，共 ${courses.length} 门课程',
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
                '以下为部分识别预览，请选择导入方式：',
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              for (var idx = 0; idx < previewList.length; idx++) ...[
                if (idx > 0) const SizedBox(height: 8),
                _buildPreviewTile(p, previewList[idx]),
              ],
              if (courses.length > previewList.length) ...[
                const SizedBox(height: 8),
                Text(
                  '还有 ${courses.length - previewList.length} 门课程未展开显示',
                  style: TextStyle(color: p.textTertiary, fontSize: 12),
                ),
              ],
            ],
          ),
          footer: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(_ImportMode.append),
                  child: const Text('追加导入'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(_ImportMode.replace),
                  child: const Text('覆盖导入'),
                ),
              ),
            ],
          ),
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

  Widget _buildPreviewTile(AppSurfacePalette p, Course c) {
    final parityTag = c.parity == WeekParity.odd
        ? ' · 单周'
        : c.parity == WeekParity.even
            ? ' · 双周'
            : '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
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
              fontSize: 14.5,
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
  }

  Future<void> _openPasteImportDialog({
    required String title,
    required String subtitle,
    required String hintText,
    required String sourceLabel,
    required String emptyErrorText,
    required List<Course> Function(String raw) parser,
  }) async {
    final controller = TextEditingController();
    final p = context.palette;
    String? errorText;

    final rawText = await showAppModalBottomSheet<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AppBottomSheetScaffold(
          header: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data?.text != null && data!.text!.isNotEmpty) {
                    controller.text = data.text!;
                    if (errorText != null) {
                      setModalState(() => errorText = null);
                    }
                  }
                },
                icon: Icon(Icons.content_paste_rounded,
                    size: 16, color: p.primary),
                label: const Text('粘贴'),
              ),
            ],
          ),
          body: Column(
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
                onChanged: (_) {
                  if (errorText != null) {
                    setModalState(() => errorText = null);
                  }
                },
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: TextStyle(color: p.textTertiary, fontSize: 12),
                  errorText: errorText,
                ),
              ),
            ],
          ),
          footer: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) {
                  setModalState(() => errorText = emptyErrorText);
                  return;
                }
                Navigator.of(ctx).pop(controller.text);
              },
              child: const Text('解析并预览'),
            ),
          ),
        ),
      ),
    );

    controller.dispose();
    if (rawText == null || rawText.trim().isEmpty || !mounted) return;

    final parsed = parser(rawText);
    if (parsed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('未能从 $sourceLabel 内容中识别到有效课程，请检查格式后重试'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await _showPreviewAndConfirm(sourceLabel: sourceLabel, courses: parsed);
  }

  Future<void> _openIcsImportDialog() async {
    final controller = TextEditingController();
    final p = context.palette;
    final semesterStart = ref.read(timetableProvider).semesterStart;

    String? pickedFileName;
    List<Course>? pickedFileCourses;
    String? statusNote;
    String? errorText;
    bool pickingFile = false;

    final resultCourses = await showAppModalBottomSheet<List<Course>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AppBottomSheetScaffold(
          header: Text(
            'ICS 日历导入',
            style: TextStyle(
              color: p.textPrimary,
              fontSize: 17.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '可直接提交本地 .ics 日历文件，或在下方粘贴标准 iCalendar 文本内容：',
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: pickingFile
                          ? null
                          : () async {
                              setModalState(() {
                                pickingFile = true;
                                errorText = null;
                              });
                              try {
                                final picked = await widget.filePicker.pickFile(
                                  allowedExtensions: const ['ics', 'ical', 'txt'],
                                );
                                if (!ctx.mounted) return;
                                if (picked == null) {
                                  setModalState(() => pickingFile = false);
                                  return;
                                }
                                final parsed = IcsParser.parseBytes(
                                  picked.bytes,
                                  semesterStart: semesterStart,
                                );
                                if (parsed.isEmpty) {
                                  setModalState(() {
                                    pickingFile = false;
                                    pickedFileName = picked.name;
                                    pickedFileCourses = null;
                                    statusNote = null;
                                    errorText =
                                        '未能从「${picked.name}」识别到有效课程，请确认文件为标准 .ics 日历文件';
                                  });
                                  return;
                                }
                                setModalState(() {
                                  pickingFile = false;
                                  pickedFileName = picked.name;
                                  pickedFileCourses = parsed;
                                  statusNote =
                                      '已读取「${picked.name}」，共识别到 ${parsed.length} 门课程，可直接点击下方按钮预览导入';
                                  errorText = null;
                                });
                              } on TimetableFilePickException catch (e) {
                                if (!ctx.mounted) return;
                                setModalState(() {
                                  pickingFile = false;
                                  errorText = e.message;
                                });
                              } catch (e) {
                                if (!ctx.mounted) return;
                                setModalState(() {
                                  pickingFile = false;
                                  errorText = '读取 .ics 文件失败：$e';
                                });
                              }
                            },
                      icon: pickingFile
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: p.primary,
                              ),
                            )
                          : Icon(Icons.upload_file_rounded,
                              size: 18, color: p.primary),
                      label: Text(
                        pickedFileName == null ? '选择 .ics 文件' : '重新选择 .ics 文件',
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
                        controller.text = data.text!;
                        setModalState(() {
                          pickedFileCourses = null;
                          statusNote = null;
                          errorText = null;
                        });
                      }
                    },
                    icon: Icon(Icons.content_paste_rounded,
                        size: 18, color: p.primary),
                  ),
                ],
              ),
              if (statusNote != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_rounded,
                          size: 16, color: p.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          statusNote!,
                          style: TextStyle(color: p.primary, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLines: 7,
                minLines: 4,
                onChanged: (_) {
                  if (pickedFileCourses != null ||
                      statusNote != null ||
                      errorText != null) {
                    setModalState(() {
                      pickedFileCourses = null;
                      statusNote = null;
                      errorText = null;
                    });
                  }
                },
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText:
                      '或在此粘贴 .ics 内容：\nBEGIN:VEVENT\nSUMMARY:高等数学\nLOCATION:教一302\nDESCRIPTION:教师：张伟\nDTSTART:20260907T082000\nDTEND:20260907T100000\nEND:VEVENT',
                  hintStyle: TextStyle(color: p.textTertiary, fontSize: 12),
                  errorText: errorText,
                ),
              ),
            ],
          ),
          footer: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: pickingFile
                  ? null
                  : () {
                      final raw = controller.text.trim();
                      if (raw.isNotEmpty) {
                        final parsed = IcsParser.parse(
                          raw,
                          semesterStart: semesterStart,
                        );
                        if (parsed.isEmpty) {
                          setModalState(
                            () => errorText = '未能从粘贴的 ICS 内容中识别到有效课程，请检查格式后重试',
                          );
                          return;
                        }
                        Navigator.of(ctx).pop(parsed);
                        return;
                      }
                      if (pickedFileCourses != null &&
                          pickedFileCourses!.isNotEmpty) {
                        Navigator.of(ctx).pop(pickedFileCourses);
                        return;
                      }
                      setModalState(
                        () => errorText = '请先选择 .ics 文件或粘贴 .ics 日历内容',
                      );
                    },
              child: Text(
                pickedFileCourses != null && controller.text.trim().isEmpty
                    ? '预览并导入（${pickedFileCourses!.length} 门）'
                    : '解析并预览',
              ),
            ),
          ),
        ),
      ),
    );

    controller.dispose();
    if (resultCourses == null || resultCourses.isEmpty || !mounted) return;
    await _showPreviewAndConfirm(sourceLabel: 'ICS 日历', courses: resultCourses);
  }

  Future<void> _openExcelImportDialog() async {
    final p = context.palette;
    const excelAccent = Color(0xFF16A34A);
    final excelSoftBg =
        excelAccent.withValues(alpha: context.isDark ? 0.20 : 0.12);

    String? pickedFileName;
    List<Course>? parsedCourses;
    String? errorText;
    bool pickingFile = false;

    final resultCourses = await showAppModalBottomSheet<List<Course>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AppBottomSheetScaffold(
          header: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: excelSoftBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.table_chart_rounded,
                  color: excelAccent,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Excel 表格课表导入',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 17.5,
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
                '直接选择手机中的 Excel 课表文件（支持 .xlsx / .xls / .csv），纯本地离线解析：',
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.surfaceMuted,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '支持两种表格格式',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '1. 韶关学院教务导出的「学生个人课表」（星期一~日 × 第一~五大节矩阵表，自动处理单格多课、中午与备注行）\n'
                      '2. 通用清单式表格（表头含：课程名称、星期、节次、周次、教室、教师）',
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: pickingFile
                      ? null
                      : () async {
                          setModalState(() {
                            pickingFile = true;
                            errorText = null;
                          });
                          try {
                            final picked = await widget.filePicker.pickFile(
                              allowedExtensions: const ['xlsx', 'xls', 'csv'],
                            );
                            if (!ctx.mounted) return;
                            if (picked == null) {
                              setModalState(() => pickingFile = false);
                              return;
                            }
                            final parsed = ExcelTimetableParser.parseBytes(
                              picked.bytes,
                              fileName: picked.name,
                            );
                            if (parsed.isEmpty) {
                              setModalState(() {
                                pickingFile = false;
                                pickedFileName = picked.name;
                                parsedCourses = null;
                                errorText =
                                    '未在「${picked.name}」中识别到有效课程，请确认是教务导出的个人课表或含标准表头的 Excel 表格';
                              });
                              return;
                            }
                            setModalState(() {
                              pickingFile = false;
                              pickedFileName = picked.name;
                              parsedCourses = parsed;
                              errorText = null;
                            });
                          } on TimetableFilePickException catch (e) {
                            if (!ctx.mounted) return;
                            setModalState(() {
                              pickingFile = false;
                              errorText = e.message;
                            });
                          } catch (e) {
                            if (!ctx.mounted) return;
                            setModalState(() {
                              pickingFile = false;
                              errorText = '解析 Excel 文件失败：$e';
                            });
                          }
                        },
                  icon: pickingFile
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: excelAccent,
                          ),
                        )
                      : const Icon(
                          Icons.upload_file_rounded,
                          size: 18,
                          color: excelAccent,
                        ),
                  label: Text(
                    pickedFileName == null
                        ? '选择 Excel 文件（.xlsx / .xls）'
                        : '重新选择 Excel 文件',
                  ),
                ),
              ),
              if (parsedCourses != null && parsedCourses!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: excelSoftBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: excelAccent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '已读取「$pickedFileName」，成功识别 ${parsedCourses!.length} 门课程',
                          style: const TextStyle(
                            color: excelAccent,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (errorText != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(
                      alpha: context.isDark ? 0.18 : 0.10,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    errorText!,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
          footer: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: (pickingFile ||
                      parsedCourses == null ||
                      parsedCourses!.isEmpty)
                  ? null
                  : () => Navigator.of(ctx).pop(parsedCourses),
              child: Text(
                parsedCourses != null && parsedCourses!.isNotEmpty
                    ? '预览并导入（${parsedCourses!.length} 门）'
                    : '请先选择 Excel 课表文件',
              ),
            ),
          ),
        ),
      ),
    );

    if (resultCourses == null || resultCourses.isEmpty || !mounted) return;
    await _showPreviewAndConfirm(sourceLabel: 'Excel 表格', courses: resultCourses);
  }

  Future<void> _openOcrImportDialog() async {
    final textController = TextEditingController();
    final p = context.palette;
    String? pickedFileName;
    bool recognizing = false;
    String? statusNote;
    String? errorText;

    final rawText = await showAppModalBottomSheet<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AppBottomSheetScaffold(
          header: Text(
            '截图 / OCR 文本智能导入',
            style: TextStyle(
              color: p.textPrimary,
              fontSize: 17.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择课表截图或直接粘贴识图文本，自动提取星期、节次、周次、教室与教师。',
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
                const SizedBox(height: 10),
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
                onChanged: (_) {
                  if (errorText != null) {
                    setModalState(() => errorText = null);
                  }
                },
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText:
                      '示例：\n周一\n高等数学\n1-2节 1-16周 @教一302 张老师\n\n周三\n大学物理 第3-4节 1-15周(单) 实验楼B208 李教授',
                  hintStyle: TextStyle(color: p.textTertiary, fontSize: 12),
                  errorText: errorText,
                ),
              ),
            ],
          ),
          footer: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                if (textController.text.trim().isEmpty) {
                  setModalState(() => errorText = '请先选择截图或粘贴 OCR 课表文本');
                  return;
                }
                Navigator.of(ctx).pop(textController.text);
              },
              child: const Text('解析并预览'),
            ),
          ),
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
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
        children: [
          TactileCard(
            padding: const EdgeInsets.all(18),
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
                        '当前课表已有 ${state.courses.length} 门课程',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '支持教务直连、Excel 表格、ICS 日历、WakeUp、截图 OCR 与学习通同步',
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
          const SizedBox(height: 14),
          _ImportChannelCard(
            icon: Icons.school_rounded,
            accentColor: p.primary,
            title: '教务系统 WebView 导入',
            subtitle: '内置浏览器登录强智/正方教务系统，一键抓取个人课表',
            badge: '推荐',
            onTap: () => context.push('/jw-import'),
          ),
          const SizedBox(height: 10),
          _ImportChannelCard(
            icon: Icons.table_chart_rounded,
            accentColor: const Color(0xFF16A34A),
            title: 'Excel 表格课表导入',
            subtitle: '直接提交教务导出的 .xls / .xlsx 个人课表或自定义表格',
            badge: 'Excel',
            onTap: _openExcelImportDialog,
          ),
          const SizedBox(height: 10),
          _ImportChannelCard(
            icon: Icons.event_note_rounded,
            accentColor: AppColors.accent,
            title: 'ICS 日历导入',
            subtitle: '支持直接提交 .ics 文件或粘贴日历文本，自动映射节次与单双周',
            badge: 'iCal',
            onTap: _openIcsImportDialog,
          ),
          const SizedBox(height: 10),
          _ImportChannelCard(
            icon: Icons.schedule_send_rounded,
            accentColor: AppColors.purple,
            title: 'WakeUp 课表导入',
            subtitle: '粘贴 WakeUp 导出的 JSON 或课表分享文本',
            badge: 'WakeUp',
            onTap: () => _openPasteImportDialog(
              title: 'WakeUp 课表导入',
              subtitle: '支持 WakeUp 多行 JSON、课程数组或课表文本块：',
              hintText:
                  '[{"courseName":"数据结构","day":1,"startNode":1,"step":2,"startWeek":1,"endWeek":16,"room":"实验楼B208","teacher":"李明"}]',
              sourceLabel: 'WakeUp 课表',
              emptyErrorText: '请先粘贴 WakeUp 课表内容',
              parser: WakeUpParser.parse,
            ),
          ),
          const SizedBox(height: 10),
          _ImportChannelCard(
            icon: Icons.document_scanner_rounded,
            accentColor: AppColors.warning,
            title: '截图 / OCR 智能导入',
            subtitle: '选择课表截图或粘贴识图文字，自动识别星期、节次与教室',
            badge: '离线解析',
            onTap: _openOcrImportDialog,
          ),
          const SizedBox(height: 10),
          _ImportChannelCard(
            icon: Icons.menu_book_rounded,
            accentColor: p.primary,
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
    final softBg = accentColor.withValues(alpha: context.isDark ? 0.20 : 0.12);

    return TactileCard(
      onTap: onTap,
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
            CupertinoIcons.chevron_forward,
            color: p.textTertiary,
            size: 16,
          ),
        ],
      ),
    );
  }
}
