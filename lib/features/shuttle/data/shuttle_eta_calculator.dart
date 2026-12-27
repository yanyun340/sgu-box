import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'shuttle_live_service.dart';

/// 供 ETA 算法使用的轻量站点结构（避免数据层反向依赖页面层）
@immutable
class ShuttleEtaStop {
  const ShuttleEtaStop({
    required this.id,
    required this.name,
    required this.location,
  });

  final String id;
  final String name;
  final LatLng location;
}

/// 单辆小白车相对于目标候车点的实时到站估算结果
@immutable
class ShuttleEtaResult {
  const ShuttleEtaResult({
    required this.bus,
    required this.targetStop,
    required this.distanceMeters,
    required this.stopsAway,
    required this.etaMinutes,
    required this.isArriving,
    required this.busProgressMeters,
    required this.stopProgressMeters,
    required this.loopLengthMeters,
  });

  final LiveShuttleBus bus;
  final ShuttleEtaStop targetStop;

  /// 沿官方环线顺向到达目标站点的预计距离（米）
  final double distanceMeters;

  /// 距本站还差几站（0 表示即将到站/已在站旁，1 表示下一站即为本站）
  final int stopsAway;

  /// 预计等待分钟数（0 表示即将到站）
  final int etaMinutes;

  /// 是否已进入即将到站阈值（< 80m）
  final bool isArriving;

  final double busProgressMeters;
  final double stopProgressMeters;
  final double loopLengthMeters;

  /// 面向学生的精简状态文案（如 `32号车 · 距本站 2 站 · 约 3 分钟`）
  String get summaryLabel {
    if (isArriving) {
      final meters = distanceMeters.round().clamp(1, 999);
      return '${bus.busCode} · 即将到站（约 ${meters}m）';
    }
    return '${bus.busCode} · 距本站 $stopsAway 站 · 约 $etaMinutes 分钟';
  }
}

/// 学院小白「韶关1号线」纯本地环线投影与到站 ETA 计算器
///
/// 利用官方 40 点闭合环线坐标与车辆实时 GPS / 车头航向角，
/// 将车辆与站点投影至同一环线里程坐标系，计算顺向站距、里程与预计等待分钟数。
class ShuttleEtaCalculator {
  ShuttleEtaCalculator._();

  /// 校园观光车平均运行速度（含限速与避让行人，约 13.2 km/h ≈ 220 m/min）
  static const double averageSpeedMetersPerMin = 220.0;

  /// 中途经停每个站点的平均停靠耗时（秒）
  static const double stopDwellSeconds = 15.0;

  /// 小于该顺向里程视为「即将到站」
  static const double arrivingThresholdMeters = 80.0;

  /// 「到站震动提醒」触发半径（米）
  static const double arrivalAlertRadiusMeters = 350.0;

  /// 偏离环线超过该距离的车辆视为非运营/场外停靠，不参与 ETA 排班
  static const double maxOffRouteMeters = 500.0;

  /// 航向角完全相反时的等效投影惩罚（米），用于在往返重合路段区分双向行驶方向
  static const double _headingMismatchPenaltyMeters = 38.0;

  /// 计算全部在线顺向来车中距离 [targetStop] 最近的车辆 ETA
  static ShuttleEtaResult? estimateNearest({
    required List<LatLng> routePoints,
    required List<ShuttleEtaStop> stops,
    required ShuttleEtaStop targetStop,
    required List<LiveShuttleBus> buses,
  }) {
    final all = estimateAll(
      routePoints: routePoints,
      stops: stops,
      targetStop: targetStop,
      buses: buses,
    );
    return all.isEmpty ? null : all.first;
  }

  /// 计算全部有效在线车辆相对 [targetStop] 的到站估算，按顺向到达先后升序排列
  static List<ShuttleEtaResult> estimateAll({
    required List<LatLng> routePoints,
    required List<ShuttleEtaStop> stops,
    required ShuttleEtaStop targetStop,
    required List<LiveShuttleBus> buses,
  }) {
    if (routePoints.length < 2 || buses.isEmpty) return const [];

    final loop = _LoopGeometry.fromRoutePoints(routePoints);
    if (loop.totalMeters <= 1.0) return const [];

    // 预计算目标站点与全部站点在环线上的里程投影
    final stopProgressMap = <String, double>{};
    for (final stop in stops) {
      final proj = loop.project(stop.location);
      stopProgressMap[stop.id] = proj.progressMeters;
    }
    final targetProgress = stopProgressMap[targetStop.id] ??
        loop.project(targetStop.location).progressMeters;

    final results = <ShuttleEtaResult>[];
    for (final bus in buses) {
      final busProj = loop.project(
        bus.location,
        headingDeg: bus.directionDeg,
      );
      if (busProj.perpendicularMeters > maxOffRouteMeters) {
        continue;
      }

      var forwardMeters = targetProgress - busProj.progressMeters;
      if (forwardMeters < 0) {
        forwardMeters += loop.totalMeters;
      }
      // 浮点数极小误差保护
      if (forwardMeters >= loop.totalMeters - 1e-3) {
        forwardMeters = 0.0;
      }

      // 判定是否即将到站 / 已到站（车在站前 80m 内，或几乎停在站牌处且刚越过 <= 15m）
      final justAtStop =
          forwardMeters <= arrivingThresholdMeters ||
              (loop.totalMeters - forwardMeters <= 15.0 &&
                  _approxMeters(bus.location, targetStop.location) <= 25.0);

      if (justAtStop) {
        final effectiveDist = forwardMeters <= arrivingThresholdMeters
            ? forwardMeters
            : _approxMeters(bus.location, targetStop.location);
        results.add(
          ShuttleEtaResult(
            bus: bus,
            targetStop: targetStop,
            distanceMeters: effectiveDist,
            stopsAway: 0,
            etaMinutes: 0,
            isArriving: true,
            busProgressMeters: busProj.progressMeters,
            stopProgressMeters: targetProgress,
            loopLengthMeters: loop.totalMeters,
          ),
        );
        continue;
      }

      // 统计车辆与目标站点之间（沿顺向环线严格处于开区间内）的途经站数
      var intermediateStops = 0;
      for (final stop in stops) {
        if (stop.id == targetStop.id) continue;
        final sp = stopProgressMap[stop.id];
        if (sp == null) continue;
        var distFromBus = sp - busProj.progressMeters;
        if (distFromBus < 0) distFromBus += loop.totalMeters;
        // 忽略与车位几乎重合的当前站（<= 25m）以及目标站本身附近（<= 25m）
        if (distFromBus > 25.0 && distFromBus < forwardMeters - 25.0) {
          intermediateStops++;
        }
      }

      final stopsAway = intermediateStops + 1;
      final travelMin = forwardMeters / averageSpeedMetersPerMin +
          (intermediateStops * stopDwellSeconds) / 60.0;
      final etaMinutes = travelMin.round().clamp(1, 99);

      results.add(
        ShuttleEtaResult(
          bus: bus,
          targetStop: targetStop,
          distanceMeters: forwardMeters,
          stopsAway: stopsAway,
          etaMinutes: etaMinutes,
          isArriving: false,
          busProgressMeters: busProj.progressMeters,
          stopProgressMeters: targetProgress,
          loopLengthMeters: loop.totalMeters,
        ),
      );
    }

    results.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return results;
  }

  /// 判断最近来车是否进入「到站震动提醒」触发半径（默认 < 350m）
  static bool shouldTriggerArrivalAlert(
    ShuttleEtaResult? eta, {
    double radiusMeters = arrivalAlertRadiusMeters,
  }) {
    if (eta == null) return false;
    return eta.distanceMeters < radiusMeters;
  }

  static double _approxMeters(LatLng a, LatLng b) {
    final avgLatRad = ((a.latitude + b.latitude) * 0.5) * math.pi / 180.0;
    const metersPerLatDeg = 111320.0;
    final metersPerLngDeg = 111320.0 * math.cos(avgLatRad);
    final dy = (b.latitude - a.latitude) * metersPerLatDeg;
    final dx = (b.longitude - a.longitude) * metersPerLngDeg;
    return math.sqrt(dx * dx + dy * dy);
  }
}

class _LoopSegment {
  const _LoopSegment({
    required this.ax,
    required this.ay,
    required this.bx,
    required this.by,
    required this.lengthMeters,
    required this.startCumMeters,
    required this.bearingDeg,
  });

  final double ax;
  final double ay;
  final double bx;
  final double by;
  final double lengthMeters;
  final double startCumMeters;
  final double bearingDeg;
}

class _LoopProjection {
  const _LoopProjection({
    required this.progressMeters,
    required this.perpendicularMeters,
  });

  final double progressMeters;
  final double perpendicularMeters;
}

class _LoopGeometry {
  const _LoopGeometry({
    required this.originLat,
    required this.originLng,
    required this.metersPerLngDeg,
    required this.segments,
    required this.totalMeters,
  });

  static const double _metersPerLatDeg = 111320.0;

  final double originLat;
  final double originLng;
  final double metersPerLngDeg;
  final List<_LoopSegment> segments;
  final double totalMeters;

  factory _LoopGeometry.fromRoutePoints(List<LatLng> points) {
    final origin = points.first;
    final metersPerLng =
        _metersPerLatDeg * math.cos(origin.latitude * math.pi / 180.0);

    (double, double) toXY(LatLng p) {
      final x = (p.longitude - origin.longitude) * metersPerLng;
      final y = (p.latitude - origin.latitude) * _metersPerLatDeg;
      return (x, y);
    }

    final closedPoints = <LatLng>[...points];
    final last = points.last;
    if ((last.latitude - origin.latitude).abs() > 1e-6 ||
        (last.longitude - origin.longitude).abs() > 1e-6) {
      closedPoints.add(origin);
    }

    final segments = <_LoopSegment>[];
    var cum = 0.0;
    for (var i = 0; i < closedPoints.length - 1; i++) {
      final (ax, ay) = toXY(closedPoints[i]);
      final (bx, by) = toXY(closedPoints[i + 1]);
      final dx = bx - ax;
      final dy = by - ay;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-3) continue;
      // 方位角：0° = 正北（+y），顺时针增加（90° = 正东 +x）
      final bearing = (math.atan2(dx, dy) * 180.0 / math.pi + 360.0) % 360.0;
      segments.add(
        _LoopSegment(
          ax: ax,
          ay: ay,
          bx: bx,
          by: by,
          lengthMeters: len,
          startCumMeters: cum,
          bearingDeg: bearing,
        ),
      );
      cum += len;
    }

    return _LoopGeometry(
      originLat: origin.latitude,
      originLng: origin.longitude,
      metersPerLngDeg: metersPerLng,
      segments: segments,
      totalMeters: cum,
    );
  }

  _LoopProjection project(LatLng point, {double? headingDeg}) {
    final px = (point.longitude - originLng) * metersPerLngDeg;
    final py = (point.latitude - originLat) * _metersPerLatDeg;

    var bestScore = double.infinity;
    var bestPerp = double.infinity;
    var bestProgress = 0.0;

    for (final seg in segments) {
      final abx = seg.bx - seg.ax;
      final aby = seg.by - seg.ay;
      final apx = px - seg.ax;
      final apy = py - seg.ay;
      final lenSq = abx * abx + aby * aby;
      final t = lenSq <= 1e-9 ? 0.0 : ((apx * abx + apy * aby) / lenSq).clamp(0.0, 1.0);
      final projX = seg.ax + abx * t;
      final projY = seg.ay + aby * t;
      final dist = math.sqrt((px - projX) * (px - projX) + (py - projY) * (py - projY));

      var score = dist;
      if (headingDeg != null && headingDeg.isFinite) {
        final angleDiff = _smallestAngleDiffDeg(headingDeg, seg.bearingDeg);
        // 0° -> 0 惩罚；90° -> 0.5 惩罚；180° -> 满惩罚
        score += (angleDiff / 180.0) * ShuttleEtaCalculator._headingMismatchPenaltyMeters;
      }

      if (score < bestScore) {
        bestScore = score;
        bestPerp = dist;
        bestProgress = seg.startCumMeters + seg.lengthMeters * t;
      }
    }

    return _LoopProjection(
      progressMeters: bestProgress,
      perpendicularMeters: bestPerp,
    );
  }

  static double _smallestAngleDiffDeg(double a, double b) {
    final diff = ((a - b) % 360.0 + 360.0) % 360.0;
    return diff > 180.0 ? 360.0 - diff : diff;
  }
}
