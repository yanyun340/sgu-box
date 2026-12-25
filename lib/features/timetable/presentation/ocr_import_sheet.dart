import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../data/importers/ocr_timetable_parser.dart';

class OcrImportSheet extends StatefulWidget {
  const OcrImportSheet({super.key, required this.engine, this.pickScreenshot});

  final OfflineOcrEngine engine;
  final Future<String?> Function()? pickScreenshot;

  @override
  State<OcrImportSheet> createState() => _OcrImportSheetState();
}

class _OcrImportSheetState extends State<OcrImportSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _grid = false;
  bool _hasEllipsis = false;
  bool _hasUnknownWeek = false;

  static final _ellipsisRegex = RegExp(r'\.{2,}|…');
  static final _gridHeaderRegex = RegExp(
    r'^周[一二三四五六日] 第\d+-[\d?]+节 第[\d?]+(?:-\d+)?(?:[单双]?周|周(?:\([单双]周?\))?) ',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<String?> _pickImage() async {
    final image = await ImagePicker().pickImage(source: ImageSource.gallery);
    return image?.path;
  }

  Future<void> _read({required bool screenshot}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      String text;
      if (screenshot) {
        final path = await (widget.pickScreenshot ?? _pickImage)();
        if (!mounted || path == null) return;
        final lines = await widget.engine.recognizeLines(path);
        text = lines.join('\n');
      } else {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        text = data?.text ?? '';
      }
      if (!mounted) return;
      if (text.trim().isEmpty) {
        _error = screenshot ? '未识别到文字，请换一张清晰截图或粘贴文本' : '剪贴板没有文本';
        return;
      }
      _controller.text = text;
      _grid = screenshot && _gridHeaderRegex.hasMatch(text);
      _hasEllipsis = _grid && _ellipsisRegex.hasMatch(text);
      _hasUnknownWeek = _grid && text.contains('第?周');
      if (_grid && text.contains('?')) {
        _error = '有内容被截断或未识别，请补全问号处，或删除该行';
      } else if (OcrTimetableParser.parseText(text).isEmpty) {
        _error = '未能确定上课时间，请按示例补充星期、节次和课程名';
      }
    } on PlatformException catch (e) {
      if (e.code == 'OCR_CANCELLED') return;
      final detail = e.code.startsWith('OCR_') ? e.message?.trim() : null;
      if (mounted) {
        _error = screenshot
            ? (detail != null && detail.isNotEmpty
                ? '截图读取或识别失败：$detail'
                : '截图读取或识别失败，请重新选择或粘贴文字')
            : '无法读取剪贴板';
      }
    } catch (_) {
      if (mounted) _error = screenshot ? '截图读取或识别失败，请重新选择或粘贴文字' : '无法读取剪贴板';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _preview() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final text = _controller.text.trim();
    final rows =
        text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    if (_grid && (text.contains('?') || !rows.every(_validGridRow))) {
      setState(() => _error = '请补全问号，检查节次（1–12）和周次（1–25），或删除不完整的行');
      return;
    }
    final courses = OcrTimetableParser.parseText(text);
    if (courses.isEmpty) {
      setState(() => _error = '请填写星期、节次和课程名，例如 周一 第1-2节 高等数学');
      return;
    }
    if (_grid && courses.length != rows.length) {
      setState(() => _error = '部分课程未能解析，请逐行核对星期、节次和课程名');
      return;
    }
    Navigator.of(context).pop(courses);
  }

  bool _validGridRow(String line) {
    final normalized = OcrTimetableParser.normalizeText(line).trim();
    final match = RegExp(
      r'^周[一二三四五六日天]\s+第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*节\s+第?\s*(\d{1,2})\s*(?:[-~至]\s*(\d{1,2}))?\s*(?:[单双]\s*周|周(?:\s*\(?[单双]周?\)?)?)\s+[^@\s]',
    ).firstMatch(normalized);
    if (match == null) return false;
    final start = int.parse(match[1]!);
    final end = int.parse(match[2] ?? match[1]!);
    final first = int.parse(match[3]!);
    final last = int.parse(match[4] ?? match[3]!);
    return start >= 1 &&
        end >= start &&
        end <= 12 &&
        first >= 1 &&
        last >= first &&
        last <= 25;
  }

  void _applyBatchWeekRange(String replacement) {
    final updated = _controller.text.replaceAll('第?周', replacement);
    _controller.text = updated;
    setState(() {
      _hasUnknownWeek = _grid && updated.contains('第?周');
      _hasEllipsis = _grid && _ellipsisRegex.hasMatch(updated);
      if (!updated.contains('?')) {
        _error = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppBottomSheetScaffold(
      header: Text('截图与文本导入', style: Theme.of(context).textTheme.titleMedium),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.engine.isAvailable
              ? '在手机上离线识别。支持竖屏 5 列或 7 列周视图，请保留周次、星期表头和左侧节次。'
              : '当前平台仅支持粘贴课表文本。'),
          const SizedBox(height: 12),
          Row(
            children: [
              if (widget.engine.isAvailable) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => _read(screenshot: true),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('选择课表截图'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _read(screenshot: false),
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('粘贴'),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          Text(_grid
              ? '仅导入图中显示的周次。请核对每行的星期、节次、周次和教室。'
              : '示例  周一 第1-2节 第1-16周 高等数学 @教一302'),
          if (_hasUnknownWeek) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.auto_fix_high_rounded, size: 16),
                  label: const Text('一键补全为 第1-16周'),
                  onPressed: _busy ? null : () => _applyBatchWeekRange('第1-16周'),
                ),
                ActionChip(
                  label: const Text('设为 第1-18周'),
                  onPressed: _busy ? null : () => _applyBatchWeekRange('第1-18周'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            readOnly: _busy,
            minLines: 5,
            maxLines: 10,
            onChanged: (value) {
              final nextGrid = _grid && value.trim().isNotEmpty;
              final nextEllipsis = nextGrid && _ellipsisRegex.hasMatch(value);
              final nextUnknownWeek = nextGrid && value.contains('第?周');
              if (_error != null ||
                  nextGrid != _grid ||
                  nextEllipsis != _hasEllipsis ||
                  nextUnknownWeek != _hasUnknownWeek) {
                setState(() {
                  _error = null;
                  _grid = nextGrid;
                  _hasEllipsis = nextEllipsis;
                  _hasUnknownWeek = nextUnknownWeek;
                });
              }
            },
            decoration: InputDecoration(
              hintText: '在此粘贴或校对课表文字',
              errorText: _error,
              errorMaxLines: 3,
              helperText: (_error == null && _hasEllipsis)
                  ? '检测到省略号截断，建议校对补全后导入（不阻止预览）'
                  : null,
              helperMaxLines: 2,
            ),
          ),
        ],
      ),
      footer: FilledButton(
        onPressed: _busy ? null : _preview,
        child: const Text('解析并预览'),
      ),
    );
  }
}
