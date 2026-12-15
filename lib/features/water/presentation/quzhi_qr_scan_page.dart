import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../data/quzhi_water_client.dart';

/// 趣智校园水表二维码扫描页
/// 支持实时相机扫描 + 闪光灯 + 从相册选择水表贴纸照片识别
class QuzhiQrScanPage extends StatefulWidget {
  const QuzhiQrScanPage({super.key});

  @override
  State<QuzhiQrScanPage> createState() => _QuzhiQrScanPageState();
}

class _QuzhiQrScanPageState extends State<QuzhiQrScanPage> {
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

  bool _handled = false;
  bool _torchOn = false;
  bool _analyzingImage = false;
  String? _statusHint;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  void _handleRawCode(String raw, {bool fromAlbum = false}) {
    if (_handled || !mounted) return;
    final normalized = QuzhiWaterClient.normalizeDeviceInput(raw);
    if (QuzhiWaterClient.isFormattedMac(normalized)) {
      _handled = true;
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(normalized);
      return;
    }

    if (fromAlbum) {
      setState(() {
        _statusHint = '识别到内容但未包含 12 位水表 MAC，请对准趣智水表贴纸二维码';
      });
    } else if (_statusHint == null) {
      setState(() {
        _statusHint = '暂未识别到 12 位水表 MAC，请对准水表上的趣智二维码';
      });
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
      final capture = await _scanner.analyzeImage(file.path);
      if (!mounted) return;
      final barcodes = capture?.barcodes ?? const <Barcode>[];
      for (final b in barcodes) {
        final raw = b.rawValue?.trim() ?? '';
        if (raw.isEmpty) continue;
        final normalized = QuzhiWaterClient.normalizeDeviceInput(raw);
        if (QuzhiWaterClient.isFormattedMac(normalized)) {
          _handleRawCode(raw, fromAlbum: true);
          return;
        }
      }
      setState(() {
        _statusHint = '未从所选照片中识别到趣智水表二维码，请换一张清晰正拍图';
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090B10),
      body: Stack(
        children: [
          MobileScanner(
            controller: _scanner,
            onDetect: (capture) {
              for (final b in capture.barcodes) {
                final raw = b.rawValue?.trim() ?? '';
                if (raw.isNotEmpty) {
                  _handleRawCode(raw);
                  if (_handled) return;
                }
              }
            },
            errorBuilder: (context, error, child) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.videocam_off_rounded,
                        color: Colors.white70,
                        size: 44,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '无法启动相机，请授予相机权限或点下方「相册选图」识别水表二维码',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 13.5),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _pickFromAlbum,
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('从相册选水表二维码'),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // 半透明遮罩 + 居中学校蓝圆角取景框
          IgnorePointer(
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
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                      ),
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
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 28),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _statusHint!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 顶部导航栏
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

          // 底部手电筒 & 相册选图双按钮
          Positioned(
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
          ),
        ],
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
