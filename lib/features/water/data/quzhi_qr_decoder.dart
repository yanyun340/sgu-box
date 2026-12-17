import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 相册照片解码失败（文件损坏、无法读取等），与“照片里没有二维码”区分开。
class WaterQrImageException implements Exception {
  const WaterQrImageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 水表二维码照片解码通道。
///
/// Android 端使用独立的 ZXing 实现（会按 EXIF 摆正、尝试反色与多码搜索），
/// 相机实时取景仍由 mobile_scanner 负责。
class QuzhiQrDecoder {
  const QuzhiQrDecoder._();

  static const MethodChannel _channel = MethodChannel('sgu_box/water_qr');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 返回照片中识别到的全部二维码文本；未识别到二维码时返回空列表。
  static Future<List<String>> decodeImageFile(String path) async {
    if (!_isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'decodeQrImage',
        {'path': path},
      );
      if (raw == null) return const [];
      return raw
          .map((e) => e?.toString() ?? '')
          .where((e) => e.trim().isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      throw WaterQrImageException(e.message ?? '读取照片失败');
    }
  }

  static Future<bool> hasCameraPermission() async {
    if (!_isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('hasCameraPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openAppSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}
