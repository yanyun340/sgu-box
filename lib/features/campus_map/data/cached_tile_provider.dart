import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path_provider/path_provider.dart';

/// 创建带 `onCancel` 清理与尾事件补发的瓦片更新节流转换器：
/// - 拖动/缩放期间以固定节奏触发瓦片计算（默认 80ms，约 12Hz），避免 120Hz 每帧重复计算瓦片范围
/// - 上游结束时补发最后一个待处理事件；页面销毁取消订阅时立即取消挂起 Timer 并短路后续回调
TileUpdateTransformer createThrottledTileUpdateTransformer([
  Duration duration = const Duration(milliseconds: 80),
]) {
  return StreamTransformer<TileUpdateEvent, TileUpdateEvent>.fromBind(
    (Stream<TileUpdateEvent> source) {
      late StreamController<TileUpdateEvent> controller;
      StreamSubscription<TileUpdateEvent>? sub;
      Timer? timer;
      TileUpdateEvent? pendingEvent;
      var cancelled = false;

      void emit(TileUpdateEvent event) {
        if (cancelled || controller.isClosed) return;
        controller.add(event);
        timer = Timer(duration, () {
          timer = null;
          if (cancelled || controller.isClosed) {
            pendingEvent = null;
            return;
          }
          final next = pendingEvent;
          pendingEvent = null;
          if (next != null) {
            emit(next);
          }
        });
      }

      controller = StreamController<TileUpdateEvent>(
        onListen: () {
          sub = source.listen(
            (event) {
              if (cancelled || controller.isClosed) return;
              if (event.wasTriggeredByTap()) return;
              if (timer == null) {
                emit(event);
              } else {
                pendingEvent = event;
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!cancelled && !controller.isClosed) {
                controller.addError(error, stackTrace);
              }
            },
            onDone: () {
              // 上游已结束，关闭下游时不必再次等待已完成的订阅取消。
              sub = null;
              timer?.cancel();
              timer = null;
              final tail = pendingEvent;
              pendingEvent = null;
              if (!cancelled && tail != null && !controller.isClosed) {
                controller.add(tail);
              }
              if (!controller.isClosed) {
                controller.close();
              }
            },
          );
        },
        onCancel: () {
          cancelled = true;
          timer?.cancel();
          timer = null;
          pendingEvent = null;
          return sub?.cancel();
        },
      );

      return controller.stream;
    },
  );
}

class _InFlightTile {
  _InFlightTile();

  final CancelToken cancelToken = CancelToken();
  int activeSubscribers = 0;
  bool loadStarted = false;
  bool cancelled = false;
  bool finished = false;
  bool evicted = false;
}

/// 基于本机磁盘缓存的轻量瓦片提供器（支持快速拖缩放取消在途加载、零闪屏、120fps 丝滑拖动）
class CachedDiskTileProvider extends TileProvider {
  CachedDiskTileProvider({
    required this.layerKey,
    Dio? dio,
    Future<String?> Function()? cacheDirResolver,
  })  : _dio = dio ?? _sharedDefaultDio,
        _cacheDirResolver = cacheDirResolver;

  static final Dio _sharedDefaultDio = Dio(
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
  final Future<String?> Function()? _cacheDirResolver;

  // 与全局单例 PaintingBinding.instance.imageCache 对齐：跨页面共享同 URL 在途引用计数
  static final Map<String, _InFlightTile> _inFlight = <String, _InFlightTile>{};

  static Future<String?>? _cacheDirPathFuture;
  static String? _resolvedCacheDirPath;
  static int _tmpWriteSeq = 0;
  static int _writesSincePrune = 0;
  static bool _pruning = false;
  static const int _maxDiskCacheBytes = 60 * 1024 * 1024;
  static const int _maxDiskCacheFiles = 1500;
  static const int _pruneEveryNWrites = 40;

  /// 原子落盘瓦片文件（先写临时文件再 rename），并按写入次数节流触发磁盘缓存上限回收
  static Future<void> _atomicWriteTile(File targetFile, Uint8List bytes) async {
    final tmpPath = '${targetFile.path}.tmp.${pid}_${_tmpWriteSeq++}';
    final tmpFile = File(tmpPath);
    try {
      await tmpFile.writeAsBytes(bytes, flush: false);
      await tmpFile.rename(targetFile.path);
      _writesSincePrune++;
      if (_writesSincePrune >= _pruneEveryNWrites && !_pruning) {
        _writesSincePrune = 0;
        unawaited(_pruneDiskCache(targetFile.parent.path));
      }
    } catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  static Future<void> _pruneDiskCache(String dirPath) async {
    if (_pruning) return;
    _pruning = true;
    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) return;
      final now = DateTime.now();
      final tiles = <({File file, int size, DateTime modified})>[];
      var totalBytes = 0;

      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final path = entity.path;
        try {
          final stat = await entity.stat();
          if (path.contains('.tmp.')) {
            if (now.difference(stat.modified) > const Duration(minutes: 10)) {
              await entity.delete();
            }
            continue;
          }
          if (!path.endsWith('.tile')) continue;
          totalBytes += stat.size;
          tiles.add((file: entity, size: stat.size, modified: stat.modified));
        } catch (_) {}
      }

      if (totalBytes <= _maxDiskCacheBytes &&
          tiles.length <= _maxDiskCacheFiles) {
        return;
      }

      tiles.sort((a, b) => a.modified.compareTo(b.modified));
      final targetBytes = (_maxDiskCacheBytes * 0.8).toInt();
      final targetFiles = (_maxDiskCacheFiles * 0.8).toInt();
      var remainingFiles = tiles.length;

      for (final entry in tiles) {
        if (totalBytes <= targetBytes && remainingFiles <= targetFiles) break;
        try {
          await entry.file.delete();
          totalBytes -= entry.size;
          remainingFiles--;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _pruning = false;
    }
  }

  static Future<String?> _getDefaultCacheDirPath() {
    if (kIsWeb) {
      return SynchronousFuture<String?>(null);
    }
    if (_resolvedCacheDirPath != null) {
      return SynchronousFuture<String?>(_resolvedCacheDirPath);
    }
    return _cacheDirPathFuture ??= () async {
      try {
        final base = await getTemporaryDirectory();
        final dir =
            Directory('${base.path}${Platform.pathSeparator}sgu_map_tiles_v1');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        _resolvedCacheDirPath = dir.path;
        return dir.path;
      } catch (_) {
        // 测试环境或存储不可用时安全回退，清空缓存 Future 允许后续恢复
        _cacheDirPathFuture = null;
        return null;
      }
    }();
  }

  Future<String?> _resolveCacheDirPath() {
    final custom = _cacheDirResolver;
    if (custom != null) return custom();
    return _getDefaultCacheDirPath();
  }

  /// 纯函数构造安全缓存文件名（防止路径穿越）
  static String safeTileFileName(String layer, TileCoordinates coords) {
    final safeLayer = layer.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${safeLayer}_${coords.z}_${coords.x}_${coords.y}.tile';
  }

  @override
  bool get supportsCancelLoading => true;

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
      resolveCacheDirPath: _resolveCacheDirPath,
    );
  }

  @override
  ImageProvider<Object> getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    final url = getTileUrl(coordinates, options);
    final entry = _inFlight.putIfAbsent(url, _InFlightTile.new);
    entry.activeSubscribers++;

    final provider = _CachedTileImageProvider(
      url: url,
      fileName: safeTileFileName(layerKey, coordinates),
      dio: _dio,
      resolveCacheDirPath: _resolveCacheDirPath,
      inFlight: entry,
      onSettled: () {
        if (identical(_inFlight[url], entry)) {
          _inFlight.remove(url);
        }
      },
    );

    cancelLoading.then((_) {
      entry.activeSubscribers--;
      if (entry.activeSubscribers > 0) return;

      if (identical(_inFlight[url], entry)) {
        _inFlight.remove(url);
      }

      // 若本次直接命中了内存 ImageCache（loadImage 从未触发）或加载已完成，
      // 绝不驱逐 ImageCache 中完好的已解码瓦片。
      if (!entry.loadStarted || entry.finished || entry.cancelled) return;

      entry.cancelled = true;
      if (!entry.evicted) {
        entry.evicted = true;
        PaintingBinding.instance.imageCache.evict(provider, includeLive: true);
      }
      if (!entry.cancelToken.isCancelled) {
        entry.cancelToken.cancel('tile pruned');
      }
    });

    return provider;
  }
}

class _CachedTileImageProvider extends ImageProvider<_CachedTileImageProvider> {
  const _CachedTileImageProvider({
    required this.url,
    required this.fileName,
    required this.dio,
    required this.resolveCacheDirPath,
    this.inFlight,
    this.onSettled,
  });

  final String url;
  final String fileName;
  final Dio dio;
  final Future<String?> Function() resolveCacheDirPath;
  final _InFlightTile? inFlight;
  final VoidCallback? onSettled;

  @override
  Future<_CachedTileImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CachedTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    inFlight?.loadStarted = true;
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<String>('Tile URL', url),
      ],
    );
  }

  Future<ui.Codec> _decodeTransparent(ImageDecoderCallback decode) async {
    final buffer =
        await ui.ImmutableBuffer.fromUint8List(TileProvider.transparentImage);
    return decode(buffer);
  }

  Future<ui.Codec> _loadAsync(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final tracked = inFlight;
    final cancelToken = tracked?.cancelToken ?? CancelToken();
    var localEvicted = false;

    bool isCancelled() => tracked?.cancelled == true || cancelToken.isCancelled;

    void evictOnce() {
      if (tracked != null) {
        if (tracked.evicted) return;
        tracked.evicted = true;
      } else {
        if (localEvicted) return;
        localEvicted = true;
      }
      PaintingBinding.instance.imageCache.evict(key, includeLive: true);
    }

    try {
      // 若外部在调用前已完成 cancelLoading，先让出一拍微任务以便感知取消态
      if (tracked != null) {
        await Future<void>.value();
      }
      if (isCancelled()) {
        evictOnce();
        return await _decodeTransparent(decode);
      }

      File? cacheFile;
      if (!kIsWeb) {
        try {
          final dirPath = await resolveCacheDirPath();
          if (!isCancelled() && dirPath != null) {
            cacheFile = File('$dirPath${Platform.pathSeparator}$fileName');
            if (await cacheFile.exists() && !isCancelled()) {
              final bytes = await cacheFile.readAsBytes();
              if (!isCancelled() && bytes.length > 64) {
                final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
                final codec = await decode(buffer);
                tracked?.finished = true;
                return codec;
              } else if (!isCancelled()) {
                // 清理截断/空缓存文件，避免后续反复命中坏缓存
                cacheFile.delete().catchError((Object _) => cacheFile!).ignore();
              }
            }
          }
        } catch (_) {
          // 缓存读取或损坏瓦片解码失败时异步清理坏文件，再走网络重新拉取
          final corrupted = cacheFile;
          if (corrupted != null) {
            corrupted.delete().catchError((Object _) => corrupted).ignore();
          }
        }
      }

      if (isCancelled()) {
        evictOnce();
        return await _decodeTransparent(decode);
      }

      final Response<List<int>> resp;
      try {
        resp = await dio.get<List<int>>(url, cancelToken: cancelToken);
      } on DioException catch (e) {
        if (isCancelled() || e.type == DioExceptionType.cancel) {
          evictOnce();
          return await _decodeTransparent(decode);
        }
        evictOnce();
        rethrow;
      }

      if (isCancelled()) {
        evictOnce();
        return await _decodeTransparent(decode);
      }

      final raw = resp.data;
      if (raw == null || raw.isEmpty) {
        evictOnce();
        throw Exception('瓦片数据为空: $url');
      }
      final bytes = Uint8List.fromList(raw);

      // 必须先验证可正常解码为图片，再异步落盘，防止校园网认证页 HTML 或截断响应污染磁盘缓存
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await decode(buffer);
      tracked?.finished = true;

      if (cacheFile != null && bytes.length > 64) {
        unawaited(CachedDiskTileProvider._atomicWriteTile(cacheFile, bytes));
      }

      return codec;
    } catch (_) {
      evictOnce();
      rethrow;
    } finally {
      onSettled?.call();
    }
  }

  @override
  bool operator ==(Object other) {
    return other is _CachedTileImageProvider && other.url == url;
  }

  @override
  int get hashCode => url.hashCode;
}
