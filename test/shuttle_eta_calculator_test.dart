import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_eta_calculator.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_live_service.dart';
import 'package:sgu_box/features/shuttle/presentation/shuttle_page.dart';

void main() {
  final etaStops = ShuttleStop.stops
      .map((s) => ShuttleEtaStop(id: s.id, name: s.name, location: s.location))
      .toList(growable: false);

  ShuttleEtaStop stopById(String id) =>
      etaStops.firstWhere((s) => s.id == id);

  LiveShuttleBus makeBus({
    required String id,
    required String code,
    required LatLng location,
    double directionDeg = 90,
  }) {
    return LiveShuttleBus(
      busId: id,
      busCode: code,
      location: location,
      directionDeg: directionDeg,
      timestampMs: 1768037289208,
      receivedAt: DateTime(2026, 12, 20, 10, 0),
      fromRetained: false,
    );
  }

  group('ShuttleEtaCalculator 学院小白环线投影与到站 ETA 测试', () {
    test('空车队与偏离校园环线的场外车辆返回 null', () {
      final target = stopById('stop_library');

      expect(
        ShuttleEtaCalculator.estimateNearest(
          routePoints: ShuttleStop.routePoints,
          stops: etaStops,
          targetStop: target,
          buses: const [],
        ),
        isNull,
      );

      final farOffRoute = makeBus(
        id: 'off_1',
        code: '99号车',
        location: const LatLng(24.81248, 113.59060), // 位于黄田坝，远离校本部环线
      );
      expect(
        ShuttleEtaCalculator.estimateNearest(
          routePoints: ShuttleStop.routePoints,
          stops: etaStops,
          targetStop: target,
          buses: [farOffRoute],
        ),
        isNull,
      );
    });

    test('顺向来车准确计算站距、里程与分钟数（如东门商业楼 -> 南区超市途经清园站共 2 站）', () {
      final eastGate = stopById('stop_east_gate');
      final southMarket = stopById('stop_south_market');
      final busAtEastGate = makeBus(
        id: 'b32',
        code: '32号车',
        location: eastGate.location,
        directionDeg: 195, // 沿环线向南前往三饭堂清园站
      );

      final eta = ShuttleEtaCalculator.estimateNearest(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: southMarket,
        buses: [busAtEastGate],
      );

      expect(eta, isNotNull);
      expect(eta!.bus.busCode, '32号车');
      expect(eta.isArriving, isFalse);
      expect(eta.stopsAway, 2); // 途经三饭堂清园站，距南区超市 2 站
      expect(eta.distanceMeters, inInclusiveRange(300, 650));
      expect(eta.etaMinutes, inInclusiveRange(1, 5));
      expect(eta.summaryLabel, contains('32号车'));
      expect(eta.summaryLabel, contains('距本站 2 站'));
    });

    test('车辆距目标站 80m 内判定为即将到站且触发 350m 提醒阈值', () {
      final tech = stopById('stop_tech');
      // 位于 routePoints[33] -> routePoints[34](tech) 之间，距科技楼站约 35m
      final arrivingBus = makeBus(
        id: 'b07',
        code: '7号车',
        location: const LatLng(24.77202, 113.67055),
        directionDeg: 270,
      );

      final eta = ShuttleEtaCalculator.estimateNearest(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: tech,
        buses: [arrivingBus],
      );

      expect(eta, isNotNull);
      expect(eta!.isArriving, isTrue);
      expect(eta.stopsAway, 0);
      expect(eta.etaMinutes, 0);
      expect(eta.summaryLabel, contains('即将到站'));
      expect(ShuttleEtaCalculator.shouldTriggerArrivalAlert(eta), isTrue);
      expect(ShuttleEtaCalculator.shouldTriggerArrivalAlert(null), isFalse);
    });

    test('刚过站的车辆按环线绕行排后，后方顺向来车优先成为最近来车', () {
      final library = stopById('stop_library');
      // 车辆 A 刚驶过图书馆站向东开往树德楼南二站（约超过 160m）
      final justPassedBus = makeBus(
        id: 'bus_passed',
        code: '11号车',
        location: ShuttleStop.routePoints[13], // (24.773927, 113.672058)
        directionDeg: 85,
      );
      // 车辆 B 正在图书馆站西侧约 200m 顺向驶来
      final approachingBus = makeBus(
        id: 'bus_coming',
        code: '22号车',
        location: ShuttleStop.routePoints[9], // (24.774277, 113.669581)
        directionDeg: 120,
      );

      final ordered = ShuttleEtaCalculator.estimateAll(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: library,
        buses: [justPassedBus, approachingBus],
      );

      expect(ordered, hasLength(2));
      expect(ordered.first.bus.busId, 'bus_coming');
      expect(ordered.first.distanceMeters, lessThan(260));
      expect(ShuttleEtaCalculator.shouldTriggerArrivalAlert(ordered.first), isTrue);

      // 刚过站的车辆需要绕环线一周，里程远大于迎面来车
      expect(ordered.last.bus.busId, 'bus_passed');
      expect(ordered.last.distanceMeters, greaterThan(2500));
      expect(ShuttleEtaCalculator.shouldTriggerArrivalAlert(ordered.last), isFalse);
    });

    test('环线跨起点（index 39 -> 0）无缝顺向衔接，西区站来车可准确到达图书馆站', () {
      final west = stopById('stop_west');
      final library = stopById('stop_library');
      final busAtWest = makeBus(
        id: 'b_wrap',
        code: '18号车',
        location: west.location,
        directionDeg: 295, // 沿环线向西往陶园站与樱花总站行驶
      );

      final eta = ShuttleEtaCalculator.estimateNearest(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: library,
        buses: [busAtWest],
      );

      expect(eta, isNotNull);
      // 西区站 -> 陶园站 -> 樱花总站（跨 index 0）-> 图书馆站：途经陶园+樱花共 2 站，故距本站 3 站
      expect(eta!.stopsAway, 3);
      expect(eta.distanceMeters, inInclusiveRange(1200, 2400));
      expect(eta.etaMinutes, inInclusiveRange(5, 13));
    });

    test('往返重合路段结合航向角区分方向（西行进樱花总站 vs 东北行去图书馆）', () {
      final yinghua = stopById('stop_yinghua');
      final midCorridor = const LatLng(24.77389, 113.66356); // 陶园与樱花之间重合路段

      // 向西（283°）驶往樱花总站：应落在 39->0 返程段，仅 ~110m 即达樱花总站
      final westboundBus = makeBus(
        id: 'b_west',
        code: '5号车',
        location: midCorridor,
        directionDeg: 283,
      );
      // 向东（103°）离开樱花总站前往陶园/图书馆：应落在 0->1 去程段，需绕全环才回樱花总站
      final eastboundBus = makeBus(
        id: 'b_east',
        code: '6号车',
        location: midCorridor,
        directionDeg: 103,
      );

      final westEta = ShuttleEtaCalculator.estimateNearest(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: yinghua,
        buses: [westboundBus],
      );
      final eastEta = ShuttleEtaCalculator.estimateNearest(
        routePoints: ShuttleStop.routePoints,
        stops: etaStops,
        targetStop: yinghua,
        buses: [eastboundBus],
      );

      expect(westEta, isNotNull);
      expect(eastEta, isNotNull);
      expect(westEta!.distanceMeters, lessThan(220));
      expect(eastEta!.distanceMeters, greaterThan(2500));
    });
  });
}
