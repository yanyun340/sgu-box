import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../chaoxing/data/chaoxing_repository.dart';
import '../../exam/data/exam_repository.dart';
import '../../identity_code/data/pickup_code_extractor.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../data/backup_service.dart';

/// 本地配置一键导出 / 换机恢复底部弹层
Future<void> showBackupRestoreSheet(BuildContext context, WidgetRef _) {
  return showAppModalBottomSheet<void>(
    context: context,
    builder: (ctx) => const _BackupRestoreContent(),
  );
}

class _BackupRestoreContent extends ConsumerStatefulWidget {
  const _BackupRestoreContent();

  @override
  ConsumerState<_BackupRestoreContent> createState() =>
      _BackupRestoreContentState();
}

class _BackupRestoreContentState extends ConsumerState<_BackupRestoreContent> {
  final _pasteCtrl = TextEditingController();
  bool _busy = false;
  bool _includePickupCodes = false;
  String? _statusMsg;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _pasteCtrl.addListener(_onPasteChanged);
  }

  void _onPasteChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pasteCtrl.removeListener(_onPasteChanged);
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportAndCopy() async {
    setState(() {
      _busy = true;
      _statusMsg = null;
      _isError = false;
    });
    try {
      final result = await BackupService.exportToJson(includePickupCodes: _includePickupCodes);
      await Clipboard.setData(ClipboardData(text: result.jsonString));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMsg =
            '已复制离线备份到剪贴板（含 ${result.courseCount} 门课程、${result.taskCount} 条待办及常用配置），请妥善保管并及时清除剪贴板。';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMsg = '导出失败：$e';
      });
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '剪贴板为空，请先复制备份 JSON 内容';
      });
      return;
    }
    _pasteCtrl.text = text;
    await _restoreFromText(text);
  }

  Future<void> _restoreFromText(String raw) async {
    setState(() {
      _busy = true;
      _statusMsg = null;
      _isError = false;
    });
    try {
      final result = await BackupService.importFromJson(raw);
      if (!mounted) return;
      // 刷新相关 Riverpod 状态，让新数据立即生效
      ref.invalidate(timetableProvider);
      ref.invalidate(chaoxingDashboardProvider);
      ref.invalidate(examProvider);
      ref.invalidate(pickupRecordsProvider);
      ref.invalidate(laundryProvider);
      ref.invalidate(themeModeProvider);
      setState(() {
        _busy = false;
        _isError = result.skippedKeys.isNotEmpty;
        _statusMsg = _isError
            ? '已恢复 ${result.restoredKeys} 项。以下项目格式异常或超限，未恢复：${result.skippedKeys.join('、')}'
            : '恢复成功！已还原 ${result.courseCount} 门课程、${result.taskCount} 条待办与 ${result.restoredKeys} 项本地配置。';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMsg = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasPasteText = _pasteCtrl.text.trim().isNotEmpty;

    return AppBottomSheetScaffold(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '本地配置备份与换机恢复',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '备份含课表、考试、学习通待办、常用电话和偏好设置。JSON 为明文，请勿公开分享。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: p.textSecondary,
            ),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('包含取件码和驿站（不含短信原文）'),
            value: _includePickupCodes,
            onChanged: _busy ? null : (value) {
              setState(() => _includePickupCodes = value ?? false);
            },
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _exportAndCopy,
              icon: const Icon(Icons.copy_all_rounded, size: 18),
              label: const Text('一键导出并复制 JSON 备份'),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '换机恢复',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pasteCtrl,
            maxLines: 3,
            minLines: 2,
            style: TextStyle(fontSize: 12.5, color: p.textPrimary),
            decoration: InputDecoration(
              hintText: '粘贴此前导出的 JSON 备份文本…',
              filled: true,
              fillColor: p.surfaceMuted.withValues(alpha: 0.55),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.all(12),
            ),
          ),
          if (_statusMsg != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _isError
                    ? AppColors.danger.withValues(alpha: 0.1)
                    : p.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _statusMsg!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _isError ? AppColors.danger : p.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _pasteFromClipboard,
              icon: const Icon(Icons.content_paste_go_rounded, size: 17),
              label: const Text('从剪贴板恢复'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: (_busy || !hasPasteText)
                  ? null
                  : () => _restoreFromText(_pasteCtrl.text),
              child: const Text('恢复上方内容'),
            ),
          ),
        ],
      ),
    );
  }
}
