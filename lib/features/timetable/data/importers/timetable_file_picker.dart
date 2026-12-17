import 'package:flutter/services.dart';

/// 从系统文件选择器读取到的课表文件载荷
class PickedTimetableFile {
  const PickedTimetableFile({
    required this.name,
    required this.bytes,
  });

  final String name;
  final Uint8List bytes;

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }
}

/// 文件选择或读取失败异常
class TimetableFilePickException implements Exception {
  const TimetableFilePickException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 课表文件选择器抽象接口（便于离线单测与平台解耦）
abstract class TimetableFilePicker {
  const TimetableFilePicker();

  /// 打开系统文件选择器；用户取消时返回 `null`。
  Future<PickedTimetableFile?> pickFile({
    List<String> allowedExtensions = const [],
  });
}

/// 基于 Android 原生 Storage Access Framework (ACTION_OPEN_DOCUMENT) 的零权限文件选择器
class NativeTimetableFilePicker extends TimetableFilePicker {
  const NativeTimetableFilePicker();

  static const _channel = MethodChannel('sgu_box/file_picker');

  @override
  Future<PickedTimetableFile?> pickFile({
    List<String> allowedExtensions = const [],
  }) async {
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'pickFile',
        {'allowedExtensions': allowedExtensions},
      );
      if (result == null) return null;

      final name = (result['name'] as String?)?.trim() ?? 'timetable_file';
      final rawBytes = result['bytes'];
      if (rawBytes is! Uint8List) {
        throw const TimetableFilePickException('读取文件内容失败，请重新选择文件');
      }
      if (rawBytes.isEmpty) {
        throw const TimetableFilePickException('所选文件为空，请检查后重试');
      }

      return PickedTimetableFile(name: name, bytes: rawBytes);
    } on PlatformException catch (e) {
      throw TimetableFilePickException(e.message ?? '无法读取所选文件');
    } on MissingPluginException {
      throw const TimetableFilePickException('当前运行环境暂不支持系统文件选择，请改用文本粘贴或 Android 客户端');
    }
  }
}
