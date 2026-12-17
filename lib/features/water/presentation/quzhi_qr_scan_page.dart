import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/quzhi_qr_decoder.dart';
import '../data/quzhi_water_client.dart';

/// 趣智校园水表二维码扫描页
/// 支持实时相机扫描 + 闪光灯 + 从相册选择水表贴纸照片识别
class QuzhiQrScanPage extends StatefulWidget {
  const QuzhiQrScanPage({super.key});

  @override
  State<QuzhiQrScanPage> createState() => _QuzhiQrScanPageState();
}

class _QuzhiQrScanPageState extends State<QuzhiQrScanPage>
    with WidgetsBindingObserver {
  final MobileScannerController _scanner = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: const [
      BarcodeFormat.qrCode,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
    ],
  );
  final ImagePicker _picker = ImagePicker();

  static const String _invalidQrHint =
      '识别到二维码，但内容不是趣智水表设备码（应为 KLCXKJ-Water,M,12位MAC）';

  bool _handled = false;
  bool _torchOn = false;
  bool _analyzingImage = false;
  bool _startingCamera = false;
  String? _statusHint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeCameraIfGranted());
    }
  }

  /// 用户从系统设置授权后回到 App：插件会因上一次 permissionDenied 不再自动启动，
  /// 这里重新确认权限并手动拉起相机。
  Future<void> _resumeCameraIfGranted() async {
    if (!mounted || _handled || _startingCamera) return;
    if (_scanner.value.isRunning || _scanner.value.error == null) return;
    final granted = await QuzhiQrDecoder.hasCameraPermission();
    if (!granted || !mounted || _handled) return;
    await _retryCamera();
  }

  Future<void> _retryCamera() async {
    if (_startingCamera || _handled) return;
    setState(() => _startingCamera = true);
    try {
      try {
        await _scanner.stop();
      } catch (_) {}
      await _scanner.start();
    } catch (_) {
      // 具体错误会写入 controller.value.error，由错误面板展示
    } finally {
      if (mounted) setState(() => _startingCamera = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scanner.dispose();
    super.dispose();
  }

  /// 校验并返回识别结果；成功时关闭扫码页并把标准 MAC 交回上一页。
  bool _acceptCode(String raw) {
    if (_handled || !mounted) return false;
    final normalized = QuzhiWaterClient.normalizeDeviceInput(raw);
    if (!QuzhiWaterClient.isFormattedMac(normalized)) return false;
    _handled = true;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(normalized);
    return true;
  }

  void _onCameraDetect(BarcodeCapture capture) {
    if (_handled) return;
    var sawCode = false;
    for (final b in capture.barcodes) {
      final raw = b.rawValue?.trim() ?? '';
      if (raw.isEmpty) continue;
      sawCode = true;
      if (_acceptCode(raw)) return;
    }
    if (sawCode && mounted && !_handled && _statusHint != _invalidQrHint) {
      setState(() => _statusHint = _invalidQrHint);
    }
  }

  Future<void> _pickFromAlbum() async {
    if (_analyzingImage || _handled) return;
    setState(() {
      _analyzingImage = true;
      _statusHint = null;
    });
    try {
      final file = await _picker.pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;

      final candidates = <String>[];
      var readFailed = false;

      // 1. 首选原生 ZXing：按 EXIF 摆正，尝试反色与多码搜索，适合弱光/倾斜/小尺寸贴纸照片。
      try {
        candidates.addAll(await QuzhiQrDecoder.decodeImageFile(file.path));
      } on WaterQrImageException {
        readFailed = true;
      } catch (_) {
        // 原生通道不可用时继续用 ML Kit 兜底
      }

      // 2. ZXing 没解出内容时，再用 ML Kit 补一次（两种实现互补）。
      if (candidates.isEmpty) {
        try {
          final capture = await _scanner
              .analyzeImage(file.path)
              .timeout(const Duration(seconds: 6));
          for (final b in capture?.barcodes ?? const <Barcode>[]) {
            final raw = b.rawValue?.trim() ?? '';
            if (raw.isNotEmpty) candidates.add(raw);
          }
        } catch (_) {}
      }

      if (!mounted || _handled) return;

      var sawCode = false;
      for (final raw in candidates) {
        if (raw.trim().isEmpty) continue;
        sawCode = true;
        if (_acceptCode(raw)) return;
      }
      if (!mounted || _handled) return;

      setState(() {
        if (sawCode) {
          _statusHint = _invalidQrHint;
        } else if (readFailed) {
          _statusHint = '读取照片失败，请换一张 JPG / PNG 图片重试';
        } else {
          _statusHint = '未从所选照片中识别到水表二维码，请换一张清晰正拍图（尽量只保留水表贴纸）';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusHint = '读取照片失败，请重试或直接使用相机扫描';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _analyzingImage = false);
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _scanner.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Widget _buildCameraError(MobileScannerException error) {
    final isPermission =
        error.errorCode == MobileScannerErrorCode.permissionDenied;
    final isUnsupported = error.errorCode == MobileScannerErrorCode.unsupported;
    final detail = error.errorDetails?.message?.trim() ?? '';

    final String title;
    final String message;
    if (isPermission) {
      title = '未获得相机权限';
      message = '授权后即可实时扫描水表二维码；也可以在系统设置中为本应用开启相机权限。';
    } else if (isUnsupported) {
      title = '当前设备没有可用相机';
      message = '可以直接从相册选择水表贴纸照片识别，或手动输入 12 位 MAC 地址。';
    } else {
      title = '相机启动失败';
      message = '${detail.isNotEmpty ? '$detail。' : ''}可以重试启动，或直接从相册选图识别。';
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPermission
                  ? Icons.no_photography_rounded
                  : Icons.videocam_off_rounded,
              color: Colors.white70,
              size: 46,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            if (!isUnsupported)
              FilledButton.icon(
                onPressed: _startingCamera ? null : _retryCamera,
                icon: const Icon(Icons.camera_alt_rounded, size: 18),
                label: Text(
                  _startingCamera
                      ? '正在启动…'
                      : (isPermission ? '重新授权相机' : '重试启动相机'),
                ),
              ),
            if (isPermission) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  await QuzhiQrDecoder.openAppSettings();
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                ),
                icon: const Icon(Icons.settings_rounded, size: 18),
                label: const Text('去系统设置授权'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _analyzingImage ? null : _pickFromAlbum,
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: Text(_analyzingImage ? '识别中…' : '从相册选水表二维码'),
            ),
            if (_statusHint != null) ...[
              const SizedBox(height: 14),
              _HintBanner(text: _statusHint!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildScanOverlay() {
    return IgnorePointer(
      child: Container(
        color: Colors.black.withValues(alpha: 0.42),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 248,
              height: 248,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: const Color(0xFF3B82F6),
                  width: 2.2,
                ),
                color: Colors.transparent,
              ),
              alignment: Alignment.bottomCenter,
              padding: const EdgeInsets.only(bottom: 14),
              child: const Text(
                '自动识别 KLCXKJ-Water 二维码',
                style: TextStyle(color: Colors.white70, fontSize: 11.5),
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              '将水表贴纸上的二维码放入框内',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                '识别到 12 位设备 MAC 后自动返回并完成绑定\n宿舍光线较暗可打开下方手电筒',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
            ),
            if (_statusHint != null) ...[
              const SizedBox(height: 14),
              _HintBanner(text: _statusHint!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActions() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 48,
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ScanCircleAction(
              icon: _torchOn
                  ? Icons.flashlight_on_rounded
                  : Icons.flashlight_off_rounded,
              label: _torchOn ? '关闭手电筒' : '手电筒',
              active: _torchOn,
              onTap: _toggleTorch,
            ),
            const SizedBox(width: 48),
            _ScanCircleAction(
              icon: Icons.photo_library_rounded,
              label: _analyzingImage ? '识别中…' : '相册选图',
              active: false,
              onTap: _analyzingImage ? null : _pickFromAlbum,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: _scanner,
      builder: (context, scannerState, _) {
        final cameraError = scannerState.error;
        final hasError = cameraError != null;
        return Scaffold(
          backgroundColor: const Color(0xFF090B10),
          body: Stack(
            children: [
              MobileScanner(
                controller: _scanner,
                onDetect: _onCameraDetect,
                errorBuilder: (context, error, child) =>
                    _buildCameraError(error),
              ),
              if (!hasError) _buildScanOverlay(),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const Expanded(
                        child: Text(
                          '扫描趣智水表二维码',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _analyzingImage ? null : _pickFromAlbum,
                        style: TextButton.styleFrom(
                          backgroundColor:
                              const Color(0xFF2563EB).withValues(alpha: 0.32),
                          foregroundColor: const Color(0xFF93C5FD),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                        child: Text(_analyzingImage ? '识别中…' : '相册选图'),
                      ),
                    ],
                  ),
                ),
              ),
              if (!hasError) _buildBottomActions(),
            ],
          ),
        );
      },
    );
  }
}

class _HintBanner extends StatelessWidget {
  const _HintBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 28),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}

class _ScanCircleAction extends StatelessWidget {
  const _ScanCircleAction({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? const Color(0xFF3B82F6)
                  : Colors.white.withValues(alpha: 0.16),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}
