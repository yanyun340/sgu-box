import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sgu_box/core/router/app_router.dart';
import 'package:sgu_box/core/services/native_navigation_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/features/laundry/data/laundry_repository.dart';
import 'package:sgu_box/features/laundry/data/laundry_tracker_service.dart';
import 'package:sgu_box/features/laundry/domain/laundry_machine.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_controller.dart';
import 'package:sgu_box/features/laundry/presentation/laundry_page.dart';

class _FakeLaundryRepository extends LaundryRepository {
  _FakeLaundryRepository(this._handlers);

  final Map<LaundryCampus, Completer<List<LaundryMachine>>> _handlers;
  int saveBuildingCalls = 0;

  @override
  Future<List<LaundryMachine>> fetchCampusMachines(LaundryCampus campus) {
    return _handlers[campus]!.future;
  }

  @override
  Future<LaundryCampus> loadPreferredCampus() async => LaundryCampus.main;

  @override
  Future<void> savePreferredCampus(LaundryCampus campus) async {}

  @override
  Future<String> loadPreferredBuilding() async => '全部';

  @override
  Future<void> savePreferredBuilding(String building) async {
    saveBuildingCalls++;
  }

  @override
  Future<String> loadPreferredRoom() async => '全部';

  @override
  Future<void> savePreferredRoom(String room) async {}
}

void main() {
  group('LaundryMachine & LaundryRepository 解析测试', () {
    test('正确解析空闲洗衣机、运行中烘干机与洗鞋机字段', () {
      final washers = LaundryRepository.parseMachineList(
        const [
          {
            'MachineSn': 113257,
            'PlaceId': '2083022962788798464',
            'BuildingName': '香樟苑',
            'FloorName': '41栋',
            'RoomName': '1楼洗衣房',
            'Address': '香樟苑41栋1楼洗衣房',
            'RunningStatusDesc': '空闲',
            'MachineWorkRemainderMins': 0,
            'Distance': 645,
          },
        ],
        kind: LaundryMachineKind.washer,
      );

      final dryers = LaundryRepository.parseMachineList(
        const [
          {
            'MachineSn': 301677,
            'PlaceId': '2085971524292055040',
            'BuildingName': '黄田坝',
            'FloorName': '10栋',
            'RoomName': '1楼洗衣房',
            'Address': '黄田坝10栋1楼洗衣房',
            'RunningStatusDesc': '运行中',
            'MachineWorkRemainderMins': 19,
            'Distance': 2243,
          },
        ],
        kind: LaundryMachineKind.dryer,
      );

      final shoeWashers = LaundryRepository.parseMachineList(
        const [
          {
            'MachineSn': 301515,
            'PlaceId': '2085971524292055040',
            'BuildingName': '紫薇苑',
            'FloorName': '1楼',
            'RoomName': '洗衣房',
            'Address': '紫薇苑1楼洗衣房',
            'RunningStatusDesc': '空闲',
            'MachineWorkRemainderMins': 0,
            'Distance': 120,
          },
        ],
        kind: LaundryMachineKind.shoeWasher,
      );

      expect(washers, hasLength(1));
      expect(washers.first.isIdle, isTrue);
      expect(washers.first.displayStatusText, '空闲可用');
      expect(washers.first.roomGroupTitle, '香樟苑41栋1楼洗衣房');

      expect(dryers, hasLength(1));
      expect(dryers.first.isRunning, isTrue);
      expect(dryers.first.displayStatusText, '剩 19 分钟');
      expect(dryers.first.estimatedProgress, greaterThan(0.5));

      expect(shoeWashers, hasLength(1));
      expect(shoeWashers.first.kind, LaundryMachineKind.shoeWasher);
      expect(shoeWashers.first.isIdle, isTrue);
    });

    test('LaundryState 正确按宿舍区统计三类设备空闲数并生成首页摘要', () {
      const state = LaundryState(
        selectedBuilding: '黄田坝',
        machines: [
          LaundryMachine(
            machineSn: 1,
            placeId: 'p1',
            buildingName: '黄田坝',
            floorName: '10栋',
            roomName: '1楼',
            address: '黄田坝10栋1楼',
            kind: LaundryMachineKind.washer,
            status: LaundryStatus.idle,
            statusDesc: '空闲',
            remainderMins: 0,
            distance: 100,
          ),
          LaundryMachine(
            machineSn: 2,
            placeId: 'p1',
            buildingName: '黄田坝',
            floorName: '10栋',
            roomName: '1楼',
            address: '黄田坝10栋1楼',
            kind: LaundryMachineKind.dryer,
            status: LaundryStatus.running,
            statusDesc: '运行中',
            remainderMins: 12,
            distance: 100,
          ),
          LaundryMachine(
            machineSn: 3,
            placeId: 'p1',
            buildingName: '黄田坝',
            floorName: '10栋',
            roomName: '1楼',
            address: '黄田坝10栋1楼',
            kind: LaundryMachineKind.shoeWasher,
            status: LaundryStatus.idle,
            statusDesc: '空闲',
            remainderMins: 0,
            distance: 100,
          ),
          LaundryMachine(
            machineSn: 4,
            placeId: 'p2',
            buildingName: '紫竹苑',
            floorName: 'A栋',
            roomName: '3楼',
            address: '紫竹苑A栋3楼',
            kind: LaundryMachineKind.washer,
            status: LaundryStatus.idle,
            statusDesc: '空闲',
            remainderMins: 0,
            distance: 200,
          ),
        ],
      );

      expect(state.buildings, ['全部', '紫竹苑', '黄田坝']);
      final counts = state.counts;
      expect(counts.idleWashers, 1);
      expect(counts.totalWashers, 1);
      expect(counts.idleDryers, 0);
      expect(counts.totalDryers, 1);
      expect(counts.idleShoeWashers, 1);
      expect(counts.totalShoeWashers, 1);
      expect(state.homeTitleText, '黄田坝 · 洗衣');
      expect(state.homeSummaryText, '空 1洗 0烘 1鞋');

      final roomPinned = state.copyWith(selectedRoom: '黄田坝10栋1楼');
      expect(roomPinned.roomsInBuilding, ['全部', '黄田坝10栋1楼']);
      expect(roomPinned.shortRoomLabel('黄田坝10栋1楼'), '10栋1楼');
      expect(roomPinned.homeTitleText, '黄田坝10栋1楼');
      expect(roomPinned.homeSummaryText, '空 1洗 0烘 1鞋');

      final filtered = roomPinned.copyWith(
        selectedKind: LaundryMachineKind.dryer,
        idleOnly: true,
      );
      expect(filtered.filteredMachines, isEmpty);
      expect(filtered.counts, counts);
      expect(filtered.homeSummaryText, '空 1洗 0烘 1鞋');
    });

    test('刷新保留有效洗衣房，楼层或苑区失效时逐级回退', () async {
      final requests = <LaundryCampus, Completer<List<LaundryMachine>>>{};
      final ctrl = LaundryController(
        _FakeLaundryRepository(requests),
        autoInit: false,
      );
      addTearDown(ctrl.dispose);

      Future<void> refresh(String building, String room) async {
        requests[LaundryCampus.main] = Completer<List<LaundryMachine>>()
          ..complete(LaundryRepository.parseMachineList(
            [
              {
                'MachineSn': 1,
                'BuildingName': building,
                'Address': room,
                'RunningStatusDesc': '空闲',
              },
            ],
            kind: LaundryMachineKind.washer,
          ));
        await ctrl.refresh();
      }

      await ctrl.selectBuilding('香樟苑');
      await ctrl.selectRoom('41栋1楼');
      await refresh('香樟苑', '41栋1楼');
      expect(ctrl.state.selectedRoom, '41栋1楼');
      expect(ctrl.state.homeSummaryText, '空 1洗');
      await refresh('香樟苑', '42栋2楼');
      expect(ctrl.state.selectedBuilding, '香樟苑');
      expect(ctrl.state.selectedRoom, '全部');
      await refresh('紫竹苑', '42栋2楼');
      expect(ctrl.state.selectedBuilding, '全部');
      expect(ctrl.state.selectedRoom, '全部');
    });

    test('LaundryController 切换校区后，旧校区晚到失败或成功响应不得污染新校区状态', () async {
      final mainCompleter = Completer<List<LaundryMachine>>();
      final htbCompleter = Completer<List<LaundryMachine>>();
      final repo = _FakeLaundryRepository({
        LaundryCampus.main: mainCompleter,
        LaundryCampus.huangtianba: htbCompleter,
      });

      final ctrl = LaundryController(repo, autoInit: false);
      // 发起本校区请求（尚未返回）
      final firstRefresh = ctrl.refresh();
      // 立即切换至黄田坝
      final switchFuture = ctrl.selectCampus(LaundryCampus.huangtianba);
      await Future<void>.delayed(Duration.zero);

      // 黄田坝先返回成功
      htbCompleter.complete(const [
        LaundryMachine(
          machineSn: 301677,
          placeId: 'p1',
          buildingName: '黄田坝',
          floorName: '10栋',
          roomName: '1楼',
          address: '黄田坝10栋1楼',
          kind: LaundryMachineKind.washer,
          status: LaundryStatus.idle,
          statusDesc: '空闲',
          remainderMins: 0,
          distance: 100,
        ),
      ]);
      await switchFuture;

      // 旧的本校区请求晚到并抛出异常，不应覆盖黄田坝状态
      mainCompleter.completeError(Exception('network timeout'));
      await firstRefresh;

      expect(ctrl.state.campus, LaundryCampus.huangtianba);
      expect(ctrl.state.error, isNull);
      expect(ctrl.state.machines, hasLength(1));
      expect(ctrl.state.machines.first.buildingName, '黄田坝');
    });

    test('TrackedLaundryItem 正确解析与计算进度/余时/待取衣状态', () {
      final base = DateTime(2026, 12, 26, 14, 0);
      final item = TrackedLaundryItem.fromMap({
        'id': 'sn_113257',
        'machineSn': 113257,
        'kind': 'dryer',
        'location': '香樟苑41栋1楼',
        'startMs': base.millisecondsSinceEpoch,
        'endMs': base.add(const Duration(minutes: 60)).millisecondsSinceEpoch,
        'readyUntilMs': 0,
        'isReady': false,
      });

      expect(item.kind, LaundryMachineKind.dryer);
      expect(item.headline, '烘干机 #113257');
      final mid = base.add(const Duration(minutes: 30));
      expect(item.isReadyAt(mid), isFalse);
      expect(item.remainingMinutes(mid), 30);
      expect(item.progressAt(mid), closeTo(0.5, 0.01));

      final done = base.add(const Duration(minutes: 60));
      expect(item.isReadyAt(done), isTrue);
      expect(item.remainingMinutes(done), 0);
      expect(item.progressAt(done), 1.0);
    });

    test('focusMachineTemporarily 仅临时切换筛选展示目标机器，不覆写用户持久化常用苑区', () async {
      final repo = _FakeLaundryRepository({});
      final ctrl = LaundryController(repo, autoInit: false);
      addTearDown(ctrl.dispose);

      await ctrl.selectBuilding('香樟苑');
      final savedBefore = repo.saveBuildingCalls;

      const target = LaundryMachine(
        machineSn: 202,
        placeId: 'p2',
        buildingName: '紫竹苑',
        floorName: '2栋',
        roomName: '1楼',
        address: '紫竹苑2栋1楼',
        kind: LaundryMachineKind.dryer,
        status: LaundryStatus.running,
        statusDesc: '运行中',
        remainderMins: 15,
        distance: 100,
      );
      ctrl.toggleIdleOnly();
      ctrl.selectKind(LaundryMachineKind.washer);
      ctrl.focusMachineTemporarily(target);

      expect(ctrl.state.selectedBuilding, '紫竹苑');
      expect(ctrl.state.idleOnly, isFalse);
      expect(ctrl.state.selectedKind, isNull);
      expect(repo.saveBuildingCalls, savedBefore);
    });

    testWidgets('冷启动旧版通知后连续点击同机号不同类型通知，返回一次即到原页面', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 840);
      addTearDown(tester.view.reset);
      final repo = _FakeLaundryRepository({
        LaundryCampus.main: Completer<List<LaundryMachine>>()
          ..complete(const []),
      });
      const channel = MethodChannel('sgu_box/navigation');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'consumeInitialRoute');
        return '/laundry?highlightSn=202';
      });
      addTearDown(() {
        channel.setMethodCallHandler(null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      appRouter.go('/toolbox');
      await tester.pumpWidget(ProviderScope(
        overrides: [laundryRepositoryProvider.overrideWithValue(repo)],
        child:
            MaterialApp.router(theme: AppTheme.dark(), routerConfig: appRouter),
      ));
      await tester.pumpAndSettle();
      await NativeNavigationService.init();
      await tester.pumpAndSettle();
      LaundryPage current() =>
          tester.widget<LaundryPage>(find.byType(LaundryPage));
      expect(current().highlightMachineSn, 202);
      expect(current().highlightKind, isNull);

      for (final kind in LaundryMachineKind.values) {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(
                'navigate', '/laundry?highlightSn=202&kind=${kind.name}'),
          ),
          null,
        );
        await tester.pumpAndSettle();
        expect(current().highlightKind, kind);
        expect(find.byType(LaundryPage, skipOffstage: false), findsOneWidget);
      }
      appRouter.pop();
      await tester.pumpAndSettle();
      expect(appRouter.state.uri.path, '/toolbox');
      expect(find.byType(LaundryPage), findsNothing);
    });

    testWidgets('同号跨机型通知定位正确，连续打开时能切换且不覆盖偏好', (tester) async {
      final machines = [
        for (final kind in [
          LaundryMachineKind.washer,
          LaundryMachineKind.dryer
        ])
          LaundryMachine(
            machineSn: 202,
            placeId: kind.name,
            buildingName: kind == LaundryMachineKind.washer ? '香樟苑' : '紫竹苑',
            floorName: '2栋',
            roomName: '1楼',
            address: '2栋1楼',
            kind: kind,
            status: LaundryStatus.running,
            statusDesc: '运行中',
            remainderMins: 15,
            distance: 100,
          ),
      ];
      final repo = _FakeLaundryRepository({
        LaundryCampus.main: Completer<List<LaundryMachine>>()
          ..complete(machines),
      });
      final container = ProviderContainer(overrides: [
        laundryRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(container.dispose);
      final ctrl = container.read(laundryProvider.notifier);
      await tester.pump();
      await ctrl.selectBuilding('香樟苑');
      final savedBefore = repo.saveBuildingCalls;

      Future<void> open(LaundryMachineKind kind) async {
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: LaundryPage(highlightMachineSn: 202, highlightKind: kind),
          ),
        ));
        await tester.pumpAndSettle();
      }

      await open(LaundryMachineKind.dryer);
      expect(container.read(laundryProvider).selectedBuilding, '紫竹苑');
      await open(LaundryMachineKind.washer);
      expect(container.read(laundryProvider).selectedBuilding, '香樟苑');
      expect(repo.saveBuildingCalls, savedBefore);
    });

    testWidgets('手动定时弹窗输入文字并带退场动画关闭不触发 TextEditingController 释放崩溃',
        (tester) async {
      final completer = Completer<List<LaundryMachine>>()..complete(const []);
      final repo = _FakeLaundryRepository({LaundryCampus.main: completer});

      await tester.pumpWidget(ProviderScope(
        overrides: [
          laundryRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const LaundryPage(),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('手动定时'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '香樟苑41栋1楼');
      await tester.tap(find.textContaining('开始 洗衣机'));
      await tester.pump(const Duration(milliseconds: 80));
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pump(const Duration(milliseconds: 80));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
