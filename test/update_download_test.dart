import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_filex/open_filex.dart';
import 'package:sgu_box/core/services/update_service.dart';

class _FixtureAdapter implements HttpClientAdapter {
  final requests = <Uri>[];
  final bytes = [0x50, 0x4b, 3, 4, 1, 2, 3, 4];
  bool corruptFirst = false;
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    final body = [...bytes];
    if (corruptFirst && requests.length == 1) body.last++;
    return ResponseBody.fromBytes(body, status, headers: {
      Headers.contentLengthHeader: ['${body.length}'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sgu_box/app_launcher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory cache;
  late _FixtureAdapter adapter;
  late Dio client;
  late ReleaseInfo release;
  late List<String> verified;
  late List<String> opened;
  late Future<bool> Function() verify;
  late Future<OpenResult> Function() open;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('sgu-download-test-');
    adapter = _FixtureAdapter();
    client = Dio()..httpClientAdapter = adapter;
    release = UpdateService.parseLatestMetaJson({
      'tagName': 'v2.2.0',
      'apkSizeBytes': adapter.bytes.length,
      'sha256': sha256.convert(adapter.bytes).toString(),
    })!;
    verified = [];
    opened = [];
    verify = () async => true;
    open = () async => OpenResult();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'verifyUpdatePackage');
      expect(call.arguments['version'], '2.2.0');
      final path = call.arguments['path'] as String;
      verified.add(path);
      expect(await File(path).readAsBytes(), adapter.bytes);
      return verify();
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    client.close(force: true);
    await cache.delete(recursive: true);
  });

  Future<String?> download({CancelToken? token}) =>
      UpdateService.downloadAndroidUpdate(
        release: release,
        onProgress: (_, __) {},
        cancelToken: token ?? CancelToken(),
        client: client,
        cacheDirectory: () async => cache,
        openInstaller: (path) async {
          opened.add(path);
          return open();
        },
      );

  test('缺少摘要时不创建下载文件或联络镜像', () async {
    release = UpdateService.parseLatestMetaJson({'tagName': 'v2.2.0'})!;
    expect(await download(), contains('校验信息'));
    expect(adapter.requests, isEmpty);
    expect(cache.listSync(), isEmpty);
    expect(opened, isEmpty);
  });

  test('首个镜像文件损坏时仅将校验通过的第二份交给安装器', () async {
    adapter.corruptFirst = true;
    expect(await download(), isNull);
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.first, isNot(adapter.requests.last));
    expect(verified, hasLength(1));
    expect(opened, verified);
    expect(File(opened.single).existsSync(), isTrue);
  });

  test('所有节点均为 404 时最后尝试直连，清理文件并提示正在构建', () async {
    adapter.status = 404;
    expect(await download(), contains('正在构建'));
    expect(adapter.requests.last.host, 'github.com');
    expect(verified, isEmpty);
    expect(opened, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  test('所有镜像返回错误长度时丢弃文件且不进入系统校验', () async {
    adapter.bytes.add(0);
    expect(await download(), contains('校验未通过'));
    expect(adapter.requests.last.host, 'github.com');
    expect(verified, isEmpty);
    expect(opened, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  test('签名校验通道不可用时不进入安装流程', () async {
    messenger.setMockMethodCallHandler(channel, null);
    expect(await download(), contains('无法核对'));
    expect(adapter.requests, hasLength(1));
    expect(opened, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  test('用户拒绝安装权限时不切换镜像重试', () async {
    open = () async =>
        OpenResult(type: ResultType.permissionDenied, message: '没有安装权限');
    expect(await download(), contains('没有安装权限'));
    expect(adapter.requests, hasLength(1));
    expect(opened, hasLength(1));
    expect(cache.listSync(), isEmpty);
  });

  test('系统不认可安装包时终止，避免重复下载和拉起安装器', () async {
    verify = () async => false;
    expect(await download(), contains('停止安装'));
    expect(adapter.requests, hasLength(1));
    expect(verified, hasLength(1));
    expect(opened, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  test('签名校验时取消并重试，迟到的旧结果不安装也不删除新文件', () async {
    final started = Completer<void>();
    final pending = Completer<bool>();
    verify = () {
      started.complete();
      return pending.future;
    };
    final token = CancelToken();
    final old = download(token: token);
    await started.future.timeout(const Duration(seconds: 5));
    token.cancel();
    verify = () async => true;
    expect(await download(), isNull);
    pending.complete(true);
    expect(await old, contains('已取消'));
    expect(verified.toSet(), hasLength(2));
    expect(opened, [verified.last]);
    expect(File(verified.first).existsSync(), isFalse);
    expect(File(verified.last).existsSync(), isTrue);
  });

  test('安装器通道抛错只报一次，禁止重复拉起或重新下载', () async {
    open = () async => throw PlatformException(code: 'INSTALLER_BUSY');
    final message = await download();
    expect(adapter.requests, hasLength(1));
    expect(opened, hasLength(1));
    expect(message, contains('安装器'));
    expect(cache.listSync(), isEmpty);
  });
}
