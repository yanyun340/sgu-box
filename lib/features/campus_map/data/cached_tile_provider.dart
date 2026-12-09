import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path_provider/path_provider.dart';

/// 基于本机磁盘缓存的轻量瓦片提供器（零闪屏、弱网秒开、120fps 丝滑拖动）
class CachedDiskTileProvider extends TileProvider {
  CachedDiskTileProvider({required this.layerKey, Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 8),
                responseType: ResponseType.bytes,
                headers: const {
                  'User-Agent': 'Mozilla/5.0 (Linux; Android 14) SGUBox/1.3',
                },
              ),
            );

  final String layerKey;
  final Dio _dio;

  static Future<Directory>? _cacheDirFuture;

  static Future<Directory> _getCacheDir() {
    return _cacheDirFuture ??= () async {
      final base = await getTemporaryDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}sgu_map_tiles_v1');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }();
  }

  /// 纯函数构造安全缓存文件名（防止路径穿越）
  static String safeTileFileName(String layer, TileCoordinates coords) {
    final safeLayer = layer.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${safeLayer}_${coords.z}_${coords.x}_${coords.y}.tile';
  }

  @override
  ImageProvider<Object> getImage(
    TileCoordinates coordinates,
    TileLayer options,
  ) {
    final url = getTileUrl(coordinates, options);
    return _CachedTileImageProvider(
      url: url,
      fileName: safeTileFileName(layerKey, coordinates),
      dio: _dio,
      cacheDirFuture: _getCacheDir(),
    );
  }
}

class _CachedTileImageProvider extends ImageProvider<_CachedTileImageProvider> {
  const _CachedTileImageProvider({
    required this.url,
    required this.fileName,
    required this.dio,
    required this.cacheDirFuture,
  });

  final String url;
  final String fileName;
  final Dio dio;
  final Future<Directory> cacheDirFuture;

  @override
  Future<_CachedTileImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CachedTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(decode),
      scale: 1.0,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<String>('Tile URL', url),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(ImageDecoderCallback decode) async {
    File? cacheFile;
    if (!kIsWeb) {
      try {
        final dir = await cacheDirFuture;
        cacheFile = File('${dir.path}${Platform.pathSeparator}$fileName');
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.length > 64) {
            final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
            return await decode(buffer);
          }
        }
      } catch (_) {
        // 缓存读取失败时直接走网络拉取
      }
    }

    final resp = await dio.get<List<int>>(url);
    final raw = resp.data;
    if (raw == null || raw.isEmpty) {
      throw Exception('瓦片数据为空: $url');
    }
    final bytes = Uint8List.fromList(raw);

    if (cacheFile != null && bytes.length > 64) {
      // 异步落盘，不阻塞帧渲染
      cacheFile.writeAsBytes(bytes, flush: false).ignore();
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    return other is _CachedTileImageProvider && other.url == url;
  }

  @override
  int get hashCode => url.hashCode;
}
