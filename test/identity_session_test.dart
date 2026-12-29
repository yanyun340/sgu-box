import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/features/identity_code/data/pdd_dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/data/tuxi_dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/domain/code_entry.dart';
import 'package:sgu_box/features/identity_code/domain/dynamic_code_provider.dart';
import 'package:sgu_box/features/identity_code/presentation/identity_code_controller.dart';
import 'package:sgu_box/features/identity_code/data/pickup_collector_service.dart';
import 'package:sgu_box/features/identity_code/data/pickup_code_extractor.dart';

class _NoPdd extends Fake implements PddDynamicCodeProvider {
  @override
  Future<PddCredentials> readCredentials() async =>
      const PddCredentials(accessToken: '');
}

class _Tuxi extends Fake implements TuxiDynamicCodeProvider {
  final pending = Completer<DynamicCodeToken>();
  final started = Completer<void>();
  @override
  Future<TuxiCredentials> readCredentials() async =>
      const TuxiCredentials(unionId: 'mock');
  @override
  Future<void> clearCredentials() async {}
  @override
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
    bool forceRefresh = false,
  }) {
    started.complete();
    return pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer box;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    box = ProviderContainer();
    addTearDown(box.dispose);
  });
  test('清除凭证后在途动态码不可再回填', () async {
    final tuxi = _Tuxi();
    final c = ProviderContainer(
      overrides: [
        pddDynamicCodeProvider.overrideWithValue(_NoPdd()),
        tuxiDynamicCodeProvider.overrideWithValue(tuxi),
      ],
    );
    addTearDown(c.dispose);
    final notifier = c.read(identityCodeProvider.notifier);
    await tuxi.started.future;
    await notifier.clearTuxiCredentials();
    tuxi.pending.complete(
      DynamicCodeToken(
        codeValue: 'mock',
        expiresAt: DateTime.now().add(const Duration(minutes: 1)),
        refreshIntervalSeconds: 60,
        providerId: 'mock',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    final state = c.read(identityCodeProvider);
    expect(state.tuxiConfigured, false);
    expect(
      state
          .effectiveEntry(
            state.entries.firstWhere((e) => e.platform == CodePlatform.tuxi),
          )
          .hasValue,
      false,
    );
  });
  test('过期动态码不得继续传给条码渲染器', () {
    final entries = IdentityCodeEntry.defaults();
    final state = IdentityCodeState(
      entries: entries,
      selectedIndex: 0,
      lastRefreshedAt: DateTime.now(),
      tuxiConfigured: true,
      dynamicTokens: {
        CodePlatform.tuxi: DynamicCodeToken(
          codeValue: 'mock',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
          refreshIntervalSeconds: 60,
          providerId: 'mock',
        ),
      },
    );
    expect(
      state
          .effectiveEntry(
            entries.firstWhere((e) => e.platform == CodePlatform.tuxi),
          )
          .hasValue,
      false,
    );
  });
  test('不同驿站同码都应保留', () async {
    const sms = '【菜鸟驿站】包裹取件码1234\n【丰巢】包裹取件码1234';
    expect(PickupCodeExtractor.extract(sms).length, 2);
    expect(
      await box.read(pickupRecordsProvider.notifier).importFromText(sms),
      2,
    );
  });
  test('同时到达的两条消息分别标记', () async {
    final n = box.read(pickupRecordsProvider.notifier);
    final count = await n.importCapturedMessages([
      for (final code in ['1234', '5678'])
        CapturedPickupMessage(
          source: '短信',
          text: '【菜鸟驿站】包裹取件码$code',
          timestamp: DateTime(2026, 12, 24),
        ),
    ]);
    expect(count, 2);
    await n.togglePickedUp(box.read(pickupRecordsProvider).first.id);
    expect(
      box.read(pickupRecordsProvider).where((e) => e.isPickedUp).length,
      1,
    );
  });
}
