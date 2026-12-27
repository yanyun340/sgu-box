import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/services/changelog_service.dart';
import 'package:sgu_box/core/services/update_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/whats_new_dialog.dart';
import 'package:sgu_box/features/identity_code/domain/code_entry.dart';
import 'package:sgu_box/features/timetable/domain/course_model.dart';

void main() {
  group('SemesterCalendar', () {
    test('computes current week accurately from semester Monday', () {
      final start = DateTime(2026, 9, 7); // Monday
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 7)), 1);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 13)), 1);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 14)), 2);
      expect(SemesterCalendar.computeWeekNumber(start, DateTime(2026, 9, 1)), 1);
    });

    test('does not shift by an extra week when semester starts on Sunday', () {
      final sundayStart = DateTime(2026, 9, 13); // Sunday
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 14)),
        1,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 19)),
        1,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 9, 20)),
        2,
      );
      expect(
        SemesterCalendar.computeWeekNumber(sundayStart, DateTime(2026, 12, 3)),
        12,
      );
    });

    test('defaultSemesterStart aligns 2026-12-09 to SGU week 14', () {
      final start = SemesterCalendar.defaultSemesterStart(DateTime(2026, 12, 9));
      expect(start, DateTime(2026, 9, 7));
      expect(
        SemesterCalendar.computeWeekNumber(start, DateTime(2026, 12, 9)),
        14,
      );
      expect(
        SemesterCalendar.defaultSemesterStart(DateTime(2027, 1, 11)),
        DateTime(2026, 9, 7),
      );
    });
  });

  group('Course model', () {
    test('respects week range and odd/even parity', () {
      const oddCourse = Course(
        id: '1',
        name: '形势与政策',
        teacher: '张老师',
        location: '大礼堂',
        weekday: 4,
        startSection: 7,
        endSection: 8,
        startWeek: 1,
        endWeek: 8,
        parity: WeekParity.odd,
      );

      expect(oddCourse.isActiveInWeek(1), isTrue);
      expect(oddCourse.isActiveInWeek(2), isFalse);
      expect(oddCourse.isActiveInWeek(7), isTrue);
      expect(oddCourse.isActiveInWeek(9), isFalse);
      expect(oddCourse.span, 2);
    });

    test('round-trips JSON encoding and decoding', () {
      const list = [
        Course(
          id: 'c1',
          name: '数据结构',
          teacher: '林老师',
          location: '教一 302',
          weekday: 1,
          startSection: 1,
          endSection: 2,
          startWeek: 1,
          endWeek: 16,
          parity: WeekParity.even,
          colorIndex: 2,
        ),
      ];
      final raw = Course.encodeList(list);
      final decoded = Course.decodeList(raw);
      expect(decoded.length, 1);
      expect(decoded.first.name, '数据结构');
      expect(decoded.first.parity, WeekParity.even);
      expect(decoded.first.colorIndex, 2);
    });

    test('matches SGU official section times for sections 1-10', () {
      expect(SectionTime.rangeText(1, 2), '08:00 - 09:40');
      expect(SectionTime.rangeText(3, 4), '10:00 - 11:40');
      expect(SectionTime.rangeText(5, 6), '14:40 - 16:20');
      expect(SectionTime.rangeText(7, 8), '16:40 - 18:10');
      expect(SectionTime.rangeText(9, 10), '19:30 - 21:10');
      expect(SectionTime.defaults[0].end, '08:45');
      expect(SectionTime.defaults[1].start, '08:55');
      expect(SectionTime.defaults[7].start, '17:25');
    });
  });

  group('IdentityCodeEntry', () {
    test('round-trips JSON serialization', () {
      final defaults = IdentityCodeEntry.defaults();
      final updated = [
        defaults.first.copyWith(codeValue: 'PDD12345678', pickupNote: '12-3-4056'),
        ...defaults.skip(1),
      ];
      final decoded = IdentityCodeEntry.decodeList(
        IdentityCodeEntry.encodeList(updated),
      );
      expect(decoded.first.codeValue, 'PDD12345678');
      expect(decoded.first.pickupNote, '12-3-4056');
      expect(decoded.first.hasValue, isTrue);
    });
  });

  group('UpdateService', () {
    test('compares semantic versions accurately', () {
      expect(UpdateService.compareVersions('v1.1.0', '1.0.0'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.0', '1.0.0'), 0);
      expect(UpdateService.compareVersions('1.0.0', '1.2.0'), lessThan(0));
      expect(UpdateService.compareVersions('v2.0.0', '1.9.9'), greaterThan(0));
    });

    test('parses static latest.json string with remote mirrors and sha256', () {
      const sampleJson = '''
      {
        "version": "1.6.0",
        "tagName": "v1.6.0",
        "apkName": "sgu-box-v1.6.0-arm64.apk",
        "apkSizeBytes": 30492879,
        "sha256": "A387F2B2F51ED2C2D71D92144632C9C6EFE73049958EE9FFBA1FC74470FF1E66",
        "changelog": "新增学习通原生只读作业中心",
        "downloadMirrorPrefixes": ["https://mirror.example.com", "https://ghfast.top", "https://gh-proxy.com/"]
      }
      ''';
      final info = UpdateService.parseLatestMetaJson(sampleJson);
      expect(info, isNotNull);
      expect(info!.version, '1.6.0');
      expect(info.tagName, 'v1.6.0');
      expect(info.apkSizeBytes, 30492879);
      expect(
        info.apkUrl,
        'https://github.com/yanyun340/sgu-box/releases/download/v1.6.0/sgu-box-v1.6.0-arm64.apk',
      );
      expect(
        info.sha256,
        'a387f2b2f51ed2c2d71d92144632c9c6efe73049958ee9ffba1fc74470ff1e66',
      );
      expect(info.mirrorPrefixes, ['https://ghfast.top', 'https://gh-proxy.com/']);
    });

    test('extracts release tag from 302 Location header or HTML canonical', () {
      expect(
        UpdateService.extractReleaseTagFromRedirect(
          locationHeader:
              'https://github.com/yanyun340/sgu-box/releases/tag/v1.6.0',
        ),
        'v1.6.0',
      );
      expect(
        UpdateService.extractReleaseTagFromRedirect(
          body:
              '<link rel="canonical" href="https://github.com/yanyun340/sgu-box/releases/tag/1.7.0" />',
        ),
        'v1.7.0',
      );
      expect(
        UpdateService.extractReleaseTagFromRedirect(body: '<html>404</html>'),
        isNull,
      );
    });

    test('merges remote and fallback download mirrors safely without duplicates',
        () {
      const apkUrl =
          'https://github.com/yanyun340/sgu-box/releases/download/v1.6.0/sgu-box-v1.6.0-arm64.apk';
      final urls = UpdateService.buildDownloadCandidateUrls(
        apkUrl: apkUrl,
        remoteMirrorPrefixes: const [
          'https://fast-mirror.example.com',
          'http://insecure.example.com/',
          'https://ghfast.top',
          'https://gh-proxy.com/',
        ],
        fallbackMirrorPrefixes: const [
          'https://gh-proxy.com/',
          'https://hk.gh-proxy.com/',
          '',
        ],
      );
      expect(urls, [
        'https://ghfast.top/$apkUrl',
        'https://gh-proxy.com/$apkUrl',
        'https://hk.gh-proxy.com/$apkUrl',
        apkUrl,
      ]);
    });
  });

  group('ChangelogService', () {
    test('parses multi-version CHANGELOG.md sections and items accurately', () {
      const sample = '''
# 更新日志

## [v1.1.4] - 2026-12-02
### ✨ 新增
- 更新完成后首次打开自动弹窗
- 工具箱新增更新日志入口

### 🐛 修复
- 修复某处小问题

## [v1.1.3] - 2026-12-01
### ✨ 新增
- 拼多多动态码支持
''';
      final releases = ChangelogService.parseMarkdown(sample);
      expect(releases, hasLength(2));
      expect(releases.first.version, '1.1.4');
      expect(releases.first.tag, 'v1.1.4');
      expect(releases.first.date, '2026-12-02');
      expect(releases.first.sections, hasLength(2));
      expect(releases.first.sections[0].heading, '✨ 新增');
      expect(releases.first.sections[0].items, hasLength(2));
      expect(releases.first.sections[1].heading, '🐛 修复');
      expect(releases.first.totalItems, 3);
      expect(releases[1].version, '1.1.3');
    });

    test('does not repeatedly prompt for preview builds falling back to latest changelog release', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      const sampleReleases = [
        ChangelogRelease(
          version: '1.6.5',
          date: '2026-12-18',
          sections: [
            ChangelogSection(heading: '优化', items: ['测试条目']),
          ],
        ),
      ];
      ChangelogService.currentVersionOverride = () async => '1.6.5-preview';
      ChangelogService.loadAllOverride = () async => sampleReleases;
      addTearDown(() {
        ChangelogService.currentVersionOverride = null;
        ChangelogService.loadAllOverride = null;
      });

      // 首次启动展示回退日志 1.6.5
      final first = await ChangelogService.checkWhatsNew();
      expect(first, isNotNull);
      expect(first!.version, '1.6.5');

      // 关闭弹窗（传入 release.version = 1.6.5）后，再次启动不再重复弹出
      await ChangelogService.markVersionSeen(first.version);
      final second = await ChangelogService.checkWhatsNew();
      expect(second, isNull);

      // 若之前已读过正式版 1.6.5，安装同日志版本的 1.6.5-preview 也不再重复打扰
      SharedPreferences.setMockInitialValues({
        'sgu_box_last_seen_changelog_version_v1': '1.6.5',
      });
      final third = await ChangelogService.checkWhatsNew();
      expect(third, isNull);

      // 真正升级到新正式版 1.6.6 时正常弹出一次
      ChangelogService.currentVersionOverride = () async => '1.6.6';
      ChangelogService.loadAllOverride = () async => const [
            ChangelogRelease(
              version: '1.6.6',
              date: '2026-12-25',
              sections: [
                ChangelogSection(heading: '新增', items: ['新版本']),
              ],
            ),
            ...sampleReleases,
          ];
      final upgraded = await ChangelogService.checkWhatsNew();
      expect(upgraded, isNotNull);
      expect(upgraded!.version, '1.6.6');
    });

    testWidgets('WhatsNewDialog 点击全部记录后串行等待历史弹窗关闭，避免启动期叠加 UpdateDialog', (tester) async {
      SharedPreferences.setMockInitialValues({});
      const release = ChangelogRelease(
        version: '1.6.6',
        date: '2026-12-25',
        sections: [
          ChangelogSection(heading: '优化', items: ['测试条目']),
        ],
      );
      ChangelogService.currentVersionOverride = () async => '1.6.6';
      ChangelogService.loadAllOverride = () async => const [release];
      addTearDown(() {
        ChangelogService.currentVersionOverride = null;
        ChangelogService.loadAllOverride = null;
      });

      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostContext = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      var dialogFlowFinished = false;
      final flow = WhatsNewDialog.showForRelease(hostContext, release)
          .whenComplete(() => dialogFlowFinished = true);
      await tester.pumpAndSettle();

      await tester.tap(find.text('全部记录'));
      await tester.pumpAndSettle();

      // 历史日志 BottomSheet 仍在展示期间，showForRelease 不得提前返回
      expect(dialogFlowFinished, isFalse);

      // 关闭历史日志 Sheet 后流程才结束，且版本号已记为已读
      Navigator.of(hostContext).pop();
      await tester.pumpAndSettle();
      await flow;
      expect(dialogFlowFinished, isTrue);
      expect(await ChangelogService.checkWhatsNew(), isNull);
    });
  });
}
