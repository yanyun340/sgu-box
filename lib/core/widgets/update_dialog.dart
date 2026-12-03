import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/launch_service.dart';
import '../services/update_service.dart';
import '../theme/app_theme.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.currentVersion,
    required this.release,
  });

  final String currentVersion;
  final ReleaseInfo release;

  static Future<void> show(
    BuildContext context, {
    required String currentVersion,
    required ReleaseInfo release,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDialog(
        currentVersion: currentVersion,
        release: release,
      ),
    );
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _downloading = false;
  double _progress = 0;
  String _progressText = '';
  String? _errorText;
  CancelToken? _cancelToken;

  Future<void> _startDownload() async {
    if (_downloading) return;
    final token = CancelToken();
    setState(() {
      _downloading = true;
      _progress = 0;
      _progressText = '正在连接高速下载节点...';
      _errorText = null;
      _cancelToken = token;
    });

    final error = await UpdateService.downloadAndInstallApk(
      release: widget.release,
      cancelToken: token,
      onProgress: (received, total) {
        if (!mounted) return;
        final totalBytes = total > 0 ? total : widget.release.apkSizeBytes;
        final ratio =
            totalBytes > 0 ? (received / totalBytes).clamp(0.0, 1.0) : 0.0;
        final rMb = (received / (1024 * 1024)).toStringAsFixed(1);
        final tMb = totalBytes > 0
            ? '/ ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '';
        setState(() {
          _progress = ratio;
          _progressText = '$rMb MB $tMb  (${(ratio * 100).round()}%)';
        });
      },
    );

    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _downloading = false;
        _errorText = error;
      });
    }
  }

  void _openInBrowser() {
    final target = widget.release.apkUrl.isNotEmpty
        ? widget.release.apkUrl
        : widget.release.htmlUrl;
    if (target.isNotEmpty) {
      LaunchService.openExternalUrl(context, target);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isAndroid = !kIsWeb && Platform.isAndroid;

    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: context.isDark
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
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.system_update_rounded,
                    color: p.primary,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '发现新版本 ${widget.release.tagName}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'v${widget.currentVersion} → v${widget.release.version}${widget.release.sizeLabel.isNotEmpty ? " · ${widget.release.sizeLabel}" : ""}',
                        style: TextStyle(fontSize: 12, color: p.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 170),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(
                child: Text(
                  widget.release.changelog.replaceAll('`', ''),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ),
            if (_downloading) ...[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 6,
                  backgroundColor: p.surfaceMuted,
                  color: p.primary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _progressText,
                style: TextStyle(fontSize: 12, color: p.textSecondary),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorText!,
                style: const TextStyle(fontSize: 12, color: AppColors.danger),
              ),
            ],
            const SizedBox(height: 16),
            if (_downloading)
              OutlinedButton(
                onPressed: () {
                  _cancelToken?.cancel();
                  setState(() => _downloading = false);
                },
                child: const Text('取消下载'),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _openInBrowser,
                      child: const Text('浏览器下载'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: isAndroid ? _startDownload : _openInBrowser,
                      child: Text(isAndroid ? '立即更新' : '前往下载'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () async {
                  await UpdateService.ignoreTag(widget.release.tagName);
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: Text('暂不更新', style: TextStyle(color: p.textSecondary)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
