import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/core/services/update_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/update_dialog.dart';

void main() {
  const repo = 'https://github.com/yanyun340/sgu-box/releases';
  const page = '$repo/tag/v2.2.0';
  const apk = '$repo/download/v2.2.0/sgu-box-v2.2.0-arm64.apk';
  final bytes = [0x50, 0x4b, 3, 4, 5, 6, 7, 8];
  final hash = sha256.convert(bytes).toString();

  test('rejects mismatched versions, asset tags and malformed checksums', () {
    for (final override in [
      {'version': '2.2.1'},
      {'apkUrl': '$repo/download/v2.1.1/old.apk'},
      {'sha256': 'not-a-checksum'},
      {'apkSizeBytes': -1},
    ]) {
      expect(
          UpdateService.parseLatestMetaJson({
            'tagName': 'v2.2.0',
            ...override,
          }),
          isNull);
    }
  });

  test('selects the matching GitHub arm64 asset and its digest', () {
    final release = UpdateService.parseGitHubRelease({
      'tag_name': 'v2.2.0',
      'assets': [
        {'name': 'other.apk', 'size': 1},
        {
          'name': 'sgu-box-v2.2.0-arm64.apk',
          'browser_download_url': apk,
          'size': bytes.length,
          'digest': 'sha256:${hash.toUpperCase()}',
        },
      ],
    }, fallbackHtmlUrl: page)!;
    expect(release.canInstallInApp, isTrue);
    expect(release.sha256, hash);
    expect(release.browserUrl, apk);
    expect(release.apkSizeBytes, bytes.length);
  });

  test('validates length, header and a mandatory matching digest', () async {
    final dir = await Directory.systemTemp.createTemp('sgu-update-test-');
    final file = File('${dir.path}/fixture.apk');
    addTearDown(() => dir.delete(recursive: true));
    Future<bool> check(String digest, {int size = 0}) =>
        UpdateService.verifyDownloadedApk(
          file,
          expectedSha256: digest,
          expectedSizeBytes: size,
        );
    expect(await check(hash), isFalse);
    await file.writeAsBytes(bytes);
    expect(await check(hash, size: bytes.length), isTrue);
    expect(await check(hash.toUpperCase()), isTrue);
    expect(await check(hash, size: bytes.length + 1), isFalse);
    expect(await check(''), isFalse);
    expect(await check('abcd'), isFalse);
    expect(await check(sha256.convert([0]).toString()), isFalse);
    for (final invalid in [
      [0x50, 0x4b],
      [0x50, 0x4b, 0, 0],
      '<html>'.codeUnits
    ]) {
      await file.writeAsBytes(invalid);
      expect(await check(sha256.convert(invalid).toString()), isFalse);
    }
  });

  testWidgets('没有摘要时仅引导用户查看 GitHub 发布页', (tester) async {
    final release = UpdateService.parseLatestMetaJson({'tagName': 'v2.2.0'})!;
    expect(release.canInstallInApp, isFalse);
    expect(release.browserUrl, page);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
          body: UpdateDialog(currentVersion: '2.1.1', release: release)),
    ));
    await tester.pump();
    expect(find.text('前往官方发布页'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);
    expect(find.text('浏览器下载'), findsNothing);
  });
}
