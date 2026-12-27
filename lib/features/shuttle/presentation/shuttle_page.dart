import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/motion/app_page_transitions.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../campus_map/data/cached_tile_provider.dart';
import '../data/shuttle_eta_calculator.dart';
import '../data/shuttle_live_service.dart';
import 'live_shuttle_marker.dart';

/// 学院小白（青程出行）校园观光车常驻候车站点
@immutable
class ShuttleStop {
  const ShuttleStop({
    required this.id,
    required this.name,
    required this.desc,
    required this.location,
  });

  final String id;
  final String name;
  final String desc;
  final LatLng location;

  static const String miniProgramName = '青程出行';

  /// 青程出行「韶关1号线」官方全线 11 个精准站点（运营时间 07:05–22:55，票价 ¥1）
  static const String officialLineInfo = '韶关1号线 · 07:05–22:55 · ¥1/次';

  static const List<ShuttleStop> stops = [
    ShuttleStop(
      id: 'stop_east_gate',
      name: '东门商业楼',
      desc: '韶关1号线起点，临近东门商业区与文杏苑',
      location: LatLng(24.773182, 113.677567),
    ),
    ShuttleStop(
      id: 'stop_qingyuan',
      name: '三饭堂清园站',
      desc: '清园食堂（三饭堂）门前，辐射紫荆苑、碧桂苑',
      location: LatLng(24.771751, 113.675982),
    ),
    ShuttleStop(
      id: 'stop_south_market',
      name: '南区超市',
      desc: '南区生活商业点，辐射红棉苑、红枫苑、紫薇苑',
      location: LatLng(24.771916, 113.675194),
    ),
    ShuttleStop(
      id: 'stop_south_1',
      name: '善德楼南一教学楼',
      desc: '南区 1 号教学楼（善德楼）与行政楼片区',
      location: LatLng(24.773630, 113.675219),
    ),
    ShuttleStop(
      id: 'stop_south_tunnel',
      name: '南门隧道站',
      desc: '大学路隧道口，往返南北校区枢纽站',
      location: LatLng(24.774555, 113.674724),
    ),
    ShuttleStop(
      id: 'stop_south_2',
      name: '树德楼南二教学楼',
      desc: '南区 2 号教学楼（树德楼）与音乐学院旁',
      location: LatLng(24.774048, 113.673458),
    ),
    ShuttleStop(
      id: 'stop_tech',
      name: '科技楼立德楼站',
      desc: '科技楼（立德楼）A/B/C 座上课高峰常用停靠点',
      location: LatLng(24.772060, 113.670193),
    ),
    ShuttleStop(
      id: 'stop_library',
      name: '图书馆明德楼站',
      desc: '图书馆（明德楼）与道平广场中心枢纽',
      location: LatLng(24.773927, 113.670593),
    ),
    ShuttleStop(
      id: 'stop_west',
      name: '西区站',
      desc: '西区核心停靠点，辐射芙蓉苑、蔷薇苑、海棠苑、秋枫苑、丁香苑',
      location: LatLng(24.772982, 113.667236),
    ),
    ShuttleStop(
      id: 'stop_taoyuan',
      name: '陶园站五饭堂',
      desc: '陶园食堂（五饭堂）、行知楼与信息工程学院旁',
      location: LatLng(24.773690, 113.664535),
    ),
    ShuttleStop(
      id: 'stop_yinghua',
      name: '樱花总站',
      desc: '西侧终点站，辐射樱花苑、梧桐苑、金竹苑',
      location: LatLng(24.774094, 113.662594),
    ),
  ];

  /// 韶关1号线官方线路折线坐标（青程出行官方轨迹）
  static const List<LatLng> routePoints = [
    LatLng(24.774094, 113.662594),
    LatLng(24.773690, 113.664535),
    LatLng(24.776576, 113.665323),
    LatLng(24.775816, 113.668926),
    LatLng(24.775358, 113.668798),
    LatLng(24.775173, 113.669012),
    LatLng(24.774998, 113.669002),
    LatLng(24.774813, 113.668894),
    LatLng(24.774764, 113.668658),
    LatLng(24.774277, 113.669581),
    LatLng(24.773995, 113.670160),
    LatLng(24.773927, 113.670593),
    LatLng(24.773829, 113.671286),
    LatLng(24.773927, 113.672058),
    LatLng(24.774131, 113.673120),
    LatLng(24.773937, 113.673925),
    LatLng(24.774433, 113.674086),
    LatLng(24.774647, 113.674279),
    LatLng(24.774696, 113.674483),
    LatLng(24.774555, 113.674724),
    LatLng(24.774501, 113.674836),
    LatLng(24.774268, 113.674912),
    LatLng(24.773703, 113.674761),
    LatLng(24.773630, 113.675219),
    LatLng(24.773586, 113.675619),
    LatLng(24.773182, 113.677567),
    LatLng(24.771892, 113.677357),
    LatLng(24.771619, 113.677271),
    LatLng(24.771502, 113.677132),
    LatLng(24.771751, 113.675982),
    LatLng(24.771916, 113.675194),
    LatLng(24.772476, 113.672680),
    LatLng(24.772047, 113.671447),
    LatLng(24.771979, 113.671050),
    LatLng(24.772060, 113.670193),
    LatLng(24.772252, 113.669537),
    LatLng(24.772739, 113.668111),
    LatLng(24.772982, 113.667236),
    LatLng(24.773177, 113.666920),
    LatLng(24.773690, 113.664535),
  ];
}

/// 学院小白（青程出行）专属页面：实时到站 ETA + 到站震动提醒 + 候车站点地图 + 微信/支付宝直达
class ShuttlePage extends StatefulWidget {
  const ShuttlePage({
    super.key,
    this.autoStartLiveService = true,
  });

  final bool autoStartLiveService;

  @override
  State<ShuttlePage> createState() => _ShuttlePageState();
}

class _ShuttlePageState extends State<ShuttlePage>
    with TickerProviderStateMixin {
  static const Color _shuttleColor = Color(0xFF059669);
  static const Cubic _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  static final List<ShuttleEtaStop> _etaStops = ShuttleStop.stops
      .map(
        (s) => ShuttleEtaStop(id: s.id, name: s.name, location: s.location),
      )
      .toList(growable: false);

  static ShuttleEtaStop _etaStopFor(ShuttleStop stop) {
    return ShuttleEtaStop(
      id: stop.id,
      name: stop.name,
      location: stop.location,
    );
  }

  final MapController _mapController = MapController();
  late final CachedDiskTileProvider _tileProvider;
  late final TileUpdateTransformer _tileUpdateTransformer;
  late final ShuttleLiveService _liveService;
  ShuttleStop _selectedStop = ShuttleStop.stops.first;
  String? _selectedBusId;
  double _currentZoom = 15.6;
  bool _arrivalAlertEnabled = false;
  String? _lastTriggeredAlertKey;
  String? _arrivalAlertBanner;
  AnimationController? _flyController;

  @override
  void initState() {
    super.initState();
    _tileProvider = CachedDiskTileProvider(layerKey: 'amap_vec_2x');
    _tileUpdateTransformer = createThrottledTileUpdateTransformer();
    _liveService = ShuttleLiveService();
    _liveService.notifier.addListener(_onLiveSnapshotChanged);
    if (widget.autoStartLiveService) {
      _liveService.start();
    }
  }

  @override
  void dispose() {
    _liveService.notifier.removeListener(_onLiveSnapshotChanged);
    _liveService.dispose();
    _flyController?.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _onLiveSnapshotChanged() {
    _evaluateArrivalAlert();
  }

  ShuttleEtaResult? _computeNearestEta(List<LiveShuttleBus> buses) {
    return ShuttleEtaCalculator.estimateNearest(
      routePoints: ShuttleStop.routePoints,
      stops: _etaStops,
      targetStop: _etaStopFor(_selectedStop),
      buses: buses,
    );
  }

  void _evaluateArrivalAlert() {
    if (!_arrivalAlertEnabled || !mounted) return;
    final eta = _computeNearestEta(_liveService.snapshot.activeBuses);
    if (!ShuttleEtaCalculator.shouldTriggerArrivalAlert(eta)) return;

    final hit = eta!;
    final key = '${_selectedStop.id}|${hit.bus.busId}';
    if (_lastTriggeredAlertKey == key) return;

    _lastTriggeredAlertKey = key;
    HapticFeedback.heavyImpact();
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (mounted) HapticFeedback.heavyImpact();
    });

    final meters = hit.distanceMeters.round().clamp(1, 350);
    setState(() {
      _arrivalAlertBanner =
          '${hit.bus.busCode} 已临近${_selectedStop.name}（约 ${meters}m），请准备上车';
    });
  }

  void _toggleArrivalAlert() {
    HapticFeedback.selectionClick();
    final next = !_arrivalAlertEnabled;
    setState(() {
      _arrivalAlertEnabled = next;
      _lastTriggeredAlertKey = null;
      if (!next) {
        _arrivalAlertBanner = null;
      }
    });
    if (next) {
      _evaluateArrivalAlert();
      if (_arrivalAlertBanner == null && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '已开启「${_selectedStop.name}」到站提醒，来车进入 350m 内将震动提示',
              ),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }
  }

  void _flyToPoint(LatLng target, {double zoom = 16.6}) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _mapController.move(target, zoom);
      return;
    }

    final camera = _mapController.camera;
    final latTween = Tween<double>(
      begin: camera.center.latitude,
      end: target.latitude,
    );
    final lngTween = Tween<double>(
      begin: camera.center.longitude,
      end: target.longitude,
    );
    final zoomTween = Tween<double>(begin: camera.zoom, end: zoom);

    _flyController?.stop();
    _flyController?.dispose();
    final ctrl = AnimationController(
      duration: const Duration(milliseconds: 280),
      vsync: this,
    );
    _flyController = ctrl;

    final anim = CurvedAnimation(parent: ctrl, curve: _easeOutCurve);
    ctrl.addListener(() {
      if (!mounted) return;
      _mapController.move(
        LatLng(latTween.evaluate(anim), lngTween.evaluate(anim)),
        zoomTween.evaluate(anim),
      );
    });
    ctrl.forward();
  }

  void _flyToStop(ShuttleStop stop) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedStop = stop;
      _selectedBusId = null;
      _lastTriggeredAlertKey = null;
      _arrivalAlertBanner = null;
    });
    _flyToPoint(stop.location);
    if (_arrivalAlertEnabled) {
      _evaluateArrivalAlert();
    }
  }

  void _selectBus(LiveShuttleBus bus) {
    HapticFeedback.selectionClick();
    setState(() => _selectedBusId = bus.busId);
    _flyToPoint(bus.location, zoom: 17.0);
  }

  String _formatBusFreshness(LiveShuttleBus bus) {
    final diffSec = DateTime.now().difference(bus.receivedAt).inSeconds;
    if (diffSec < 10) return '刚刚更新';
    if (diffSec < 60) return '$diffSec 秒前更新';
    return '${diffSec ~/ 60} 分钟前更新';
  }

  Future<void> _openQingchengWeChat() async {
    await LaunchService.openWeChatMiniProgram(
      context,
      appId: 'wx20fbc1d04559f6f6',
      miniProgramName: ShuttleStop.miniProgramName,
      path: 'pages/index/index',
    );
  }

  Future<void> _openAlipayTapPay() async {
    await LaunchService.openAppByPackages(
      context,
      packages: const ['com.eg.android.AlipayGphone'],
      appName: '支付宝',
      fallbackScheme: 'alipays://',
    );
  }

  Future<void> _navigateToStop(ShuttleStop stop) async {
    final name = Uri.encodeComponent('韶关学院-${stop.name}');
    final uri = Uri.parse(
      'amapuri://route/plan/?dlat=${stop.location.latitude}&dlon=${stop.location.longitude}&dname=$name&dev=0&t=2',
    );
    var launched = false;
    try {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!launched) {
      final webUri = Uri.parse(
        'https://uri.amap.com/marker?position=${stop.location.longitude},${stop.location.latitude}&name=$name',
      );
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  static Offset _latLngToWorldPx(LatLng p, double zoom) {
    final scale = 256.0 * math.pow(2.0, zoom);
    final x = (p.longitude + 180.0) / 360.0 * scale;
    final latRad = p.latitude.clamp(-85.05112878, 85.05112878) * math.pi / 180.0;
    final y = (1.0 -
            math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        scale;
    return Offset(x, y);
  }

  /// 构建全量 11 个候车站点 Marker：
  /// 主动检测站点之间及与实时小白车之间的屏幕像素碰撞，碰撞的未选中站降级为精致站标圆点，消除叠压遮挡。
  List<Marker> _buildStopMarkers(List<LiveShuttleBus> buses) {
    final occupiedRects = <Rect>[];

    // 先为活跃车辆预留紧凑占区，避免未选中站名压住车辆标牌
    for (final bus in buses) {
      final pos = _latLngToWorldPx(bus.location, _currentZoom);
      occupiedRects.add(
        Rect.fromCenter(center: pos, width: 66, height: 34),
      );
    }

    // 选中站始终排最优先，确保完整站名清晰显示
    final orderedStops = <ShuttleStop>[
      _selectedStop,
      for (final s in ShuttleStop.stops)
        if (s.id != _selectedStop.id) s,
    ];

    final dotMarkers = <Marker>[];
    final pillMarkers = <Marker>[];
    Marker? selectedMarker;

    for (final stop in orderedStops) {
      final selected = stop.id == _selectedStop.id;
      final shortLabel = stop.name.split(' / ').first;
      final pos = _latLngToWorldPx(stop.location, _currentZoom);
      final estWidth = (shortLabel.length * 11.4 + 34.0).clamp(64.0, 134.0);
      final labelRect = Rect.fromLTWH(
        pos.dx - estWidth / 2 - 4,
        pos.dy - 40,
        estWidth + 8,
        42,
      );

      final collides = !selected &&
          occupiedRects.any((existing) => existing.overlaps(labelRect));

      if (collides) {
        dotMarkers.add(
          Marker(
            key: ValueKey<String>('stop_${stop.id}'),
            point: stop.location,
            width: 34,
            height: 34,
            alignment: Alignment.center,
            child: RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _flyToStop(stop),
                child: const Center(child: _CompactStopDot()),
              ),
            ),
          ),
        );
      } else {
        occupiedRects.add(labelRect);
        final marker = Marker(
          key: ValueKey<String>('stop_${stop.id}'),
          point: stop.location,
          width: selected ? 156 : 132,
          height: selected ? 46 : 40,
          alignment: Alignment.topCenter,
          child: RepaintBoundary(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _flyToStop(stop),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: selected ? 9.5 : 8,
                      vertical: selected ? 4.5 : 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? _shuttleColor
                          : Colors.white.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: selected
                            ? Colors.white
                            : _shuttleColor.withValues(alpha: 0.55),
                        width: selected ? 1.6 : 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: selected ? 0.24 : 0.12,
                          ),
                          blurRadius: selected ? 8 : 2.5,
                          offset: Offset(0, selected ? 2 : 1),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.electric_car_rounded,
                          size: selected ? 13.5 : 12.5,
                          color: selected ? Colors.white : _shuttleColor,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            shortLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontSize: selected ? 11.5 : 11,
                              height: 1.15,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? Colors.white
                                  : const Color(0xFF1C1C1E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: selected ? 8 : 7,
                    height: selected ? 8 : 7,
                    margin: const EdgeInsets.only(top: 2),
                    decoration: BoxDecoration(
                      color: _shuttleColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        if (selected) {
          selectedMarker = marker;
        } else {
          pillMarkers.add(marker);
        }
      }
    }

    return <Marker>[
      ...dotMarkers,
      ...pillMarkers,
      if (selectedMarker != null) selectedMarker,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    const shuttleColor = _shuttleColor;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.canvas,
        body: Stack(
          children: [
            // 1. 校园小白车候车站点地图（RepaintBoundary 隔离浮层；禁用全屏右滑返回）
            RepaintBoundary(
              child: AppFullScreenBackExclusion(
                child: FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: const LatLng(24.7745, 113.6725),
                    initialZoom: 15.6,
                    minZoom: 14.0,
                    maxZoom: 18.5,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onPositionChanged: (camera, _) {
                      final prevBucket = (_currentZoom * 2).round();
                      final nextBucket = (camera.zoom * 2).round();
                      if (prevBucket != nextBucket) {
                        setState(() => _currentZoom = camera.zoom);
                      } else {
                        _currentZoom = camera.zoom;
                      }
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=2&style=8&x={x}&y={y}&z={z}',
                      subdomains: const ['1', '2', '3', '4'],
                      tileProvider: _tileProvider,
                      tileUpdateTransformer: _tileUpdateTransformer,
                      tileDisplay: const TileDisplay.instantaneous(),
                      keepBuffer: 2,
                      panBuffer: 1,
                    ),
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: ShuttleStop.routePoints,
                          color: shuttleColor.withValues(alpha: 0.82),
                          strokeWidth: 4.5,
                          borderColor: Colors.white.withValues(alpha: 0.9),
                          borderStrokeWidth: 1.5,
                        ),
                      ],
                    ),
                    // 第一个 MarkerLayer 始终为 11 个站点（动态避让车辆与其他站名）
                    ValueListenableBuilder<ShuttleLiveSnapshot>(
                      valueListenable: _liveService.notifier,
                      builder: (context, live, _) {
                        return MarkerLayer(
                          markers: _buildStopMarkers(live.activeBuses),
                        );
                      },
                    ),
                    ValueListenableBuilder<ShuttleLiveSnapshot>(
                      valueListenable: _liveService.notifier,
                      builder: (context, live, _) {
                        if (live.activeBuses.isEmpty) {
                          return const MarkerLayer(markers: []);
                        }
                        return MarkerLayer(
                          markers: live.activeBuses.map((bus) {
                            final selected = _selectedBusId == bus.busId;
                            return Marker(
                              key: ValueKey<String>('bus_${bus.busId}'),
                              point: bus.location,
                              width: 68,
                              height: 34,
                              alignment: Alignment.center,
                              child: LiveShuttleMarker(
                                bus: bus,
                                selected: selected,
                                onTap: () => _selectBus(bus),
                              ),
                            );
                          }).toList(growable: false),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),

            // 2. 顶部毛玻璃标题栏（全页仅此 1 处轻量模糊）+ 实时车位状态胶囊 + 车近提醒横幅
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RepaintBoundary(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface.withValues(
                                alpha: isDark ? 0.86 : 0.92,
                              ),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: p.glassBorder,
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: '返回',
                                  onPressed: () => context.pop(),
                                  icon: Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 18,
                                    color: p.textPrimary,
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '学院小白 · 校园观光车',
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        ShuttleStop.officialLineInfo,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => context.push('/campus-map'),
                                  icon: const Icon(Icons.map_outlined, size: 16),
                                  label: const Text(
                                    '全校图',
                                    style: TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ValueListenableBuilder<ShuttleLiveSnapshot>(
                      valueListenable: _liveService.notifier,
                      builder: (context, live, _) {
                        final (dotColor, statusText) = switch (live.status) {
                          ShuttleLiveStatus.connected
                              when live.activeBuses.isNotEmpty =>
                            (
                              shuttleColor,
                              '实时追踪中 · ${live.activeBuses.length} 辆小白车运行中',
                            ),
                          ShuttleLiveStatus.connected => (
                              const Color(0xFFD97706),
                              '已连接 · 当前时段暂无活跃车辆',
                            ),
                          ShuttleLiveStatus.connecting => (
                              const Color(0xFF0284C7),
                              '正在连接实时车位…',
                            ),
                          ShuttleLiveStatus.error => (
                              const Color(0xFFDC2626),
                              live.errorMessage ?? '实时通道重连中…',
                            ),
                          ShuttleLiveStatus.disconnected => (
                              p.textTertiary,
                              '实时车位未连接',
                            ),
                        };

                        return GestureDetector(
                          onTap: live.activeBuses.isNotEmpty
                              ? () => _selectBus(live.activeBuses.first)
                              : null,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface.withValues(
                                alpha: isDark ? 0.90 : 0.96,
                              ),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: dotColor.withValues(alpha: 0.35),
                                width: 0.9,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: dotColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  statusText,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                                if (live.activeBuses.isNotEmpty) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.my_location_rounded,
                                    size: 13,
                                    color: dotColor,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    if (_arrivalAlertBanner != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: shuttleColor,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: shuttleColor.withValues(alpha: 0.32),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.notifications_active_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _arrivalAlertBanner!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () =>
                                  setState(() => _arrivalAlertBanner = null),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // 3. 底部功能面板：全宽出血站点横滑 + 实时 ETA 胶囊 + 到站提醒 + 直达入口
            Positioned(
              left: 14,
              right: 14,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: RepaintBoundary(
                    child: LiquidGlassSurface(
                      borderRadius: BorderRadius.circular(22),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      useBackdropBlur: false,
                      enablePrismTrack: false,
                      color: isDark
                          ? const Color(0xF5151C2B)
                          : const Color(0xFAFFFFFF),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 全宽出血横向站点选择条（padding 移入 ListView 内部，消除右缘硬裁断）
                          SizedBox(
                            height: 34,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              itemCount: ShuttleStop.stops.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 6),
                              itemBuilder: (ctx, i) {
                                final stop = ShuttleStop.stops[i];
                                final active = _selectedStop.id == stop.id;
                                return ChoiceChip(
                                  label: Text(stop.name.split(' / ').first),
                                  selected: active,
                                  onSelected: (_) => _flyToStop(stop),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  showCheckmark: false,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? (isDark
                                            ? const Color(0xFF6EE7B7)
                                            : shuttleColor)
                                        : p.textPrimary,
                                  ),
                                  selectedColor: shuttleColor.withValues(
                                    alpha: isDark ? 0.28 : 0.14,
                                  ),
                                  backgroundColor: isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : const Color(0xFFE8EEF6),
                                  side: BorderSide(
                                    color: active
                                        ? shuttleColor.withValues(alpha: 0.55)
                                        : (isDark
                                            ? Colors.white
                                                .withValues(alpha: 0.12)
                                            : Colors.transparent),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ValueListenableBuilder<ShuttleLiveSnapshot>(
                                  valueListenable: _liveService.notifier,
                                  builder: (context, live, _) {
                                    final eta =
                                        _computeNearestEta(live.activeBuses);

                                    LiveShuttleBus? selectedBus;
                                    if (_selectedBusId != null) {
                                      for (final b in live.activeBuses) {
                                        if (b.busId == _selectedBusId) {
                                          selectedBus = b;
                                          break;
                                        }
                                      }
                                    }

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // 实时到站 ETA 胶囊 + 到站震动提醒开关
                                        Row(
                                          children: [
                                            Expanded(
                                              child: GestureDetector(
                                                onTap: eta != null
                                                    ? () => _selectBus(eta.bus)
                                                    : null,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 10,
                                                    vertical: 6.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: eta != null
                                                        ? shuttleColor
                                                            .withValues(
                                                            alpha: isDark
                                                                ? 0.24
                                                                : 0.12,
                                                          )
                                                        : p.surfaceMuted
                                                            .withValues(
                                                            alpha: 0.65,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      11,
                                                    ),
                                                    border: Border.all(
                                                      color: eta != null
                                                          ? shuttleColor
                                                              .withValues(
                                                              alpha: 0.35,
                                                            )
                                                          : p.border,
                                                      width: 0.75,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        eta != null
                                                            ? Icons
                                                                .schedule_rounded
                                                            : Icons
                                                                .directions_bus_outlined,
                                                        size: 15,
                                                        color: eta != null
                                                            ? (isDark
                                                                ? const Color(
                                                                    0xFF6EE7B7,
                                                                  )
                                                                : shuttleColor)
                                                            : p.textTertiary,
                                                      ),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Text(
                                                          eta != null
                                                              ? eta.summaryLabel
                                                              : (live.status ==
                                                                      ShuttleLiveStatus
                                                                          .connecting
                                                                  ? '正在估算最近来车…'
                                                                  : '暂无顺向来车'),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: eta != null
                                                                ? (isDark
                                                                    ? const Color(
                                                                        0xFF6EE7B7,
                                                                      )
                                                                    : const Color(
                                                                        0xFF047857,
                                                                      ))
                                                                : p.textSecondary,
                                                            fontFeatures: const [
                                                              FontFeature
                                                                  .tabularFigures(),
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            InkWell(
                                              onTap: _toggleArrivalAlert,
                                              borderRadius:
                                                  BorderRadius.circular(11),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _arrivalAlertEnabled
                                                      ? shuttleColor
                                                      : p.surfaceMuted
                                                          .withValues(
                                                          alpha: 0.72,
                                                        ),
                                                  borderRadius:
                                                      BorderRadius.circular(11),
                                                  border: Border.all(
                                                    color: _arrivalAlertEnabled
                                                        ? shuttleColor
                                                        : p.border,
                                                    width: 0.75,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      _arrivalAlertEnabled
                                                          ? Icons
                                                              .notifications_active_rounded
                                                          : Icons
                                                              .notifications_none_rounded,
                                                      size: 15,
                                                      color:
                                                          _arrivalAlertEnabled
                                                              ? Colors.white
                                                              : p.textSecondary,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      _arrivalAlertEnabled
                                                          ? '提醒中'
                                                          : '到站提醒',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            _arrivalAlertEnabled
                                                                ? Colors.white
                                                                : p.textPrimary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        if (selectedBus != null)
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '学院小白 · ${selectedBus.busCode}',
                                                      style: TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: p.textPrimary,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      '${_formatBusFreshness(selectedBus)} · 实时 GPS 追踪中',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: shuttleColor,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: '聚焦车辆',
                                                onPressed: () =>
                                                    _selectBus(selectedBus!),
                                                icon: const Icon(
                                                  Icons.my_location_rounded,
                                                  color: shuttleColor,
                                                ),
                                              ),
                                            ],
                                          )
                                        else
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      _selectedStop.name,
                                                      style: TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: p.textPrimary,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      _selectedStop.desc,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: p.textSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: '导航到候车点',
                                                onPressed: () =>
                                                    _navigateToStop(
                                                  _selectedStop,
                                                ),
                                                icon: Icon(
                                                  Icons.directions_walk_rounded,
                                                  color: p.primary,
                                                ),
                                              ),
                                            ],
                                          ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 6,
                                      child: FilledButton.icon(
                                        onPressed: _openQingchengWeChat,
                                        style: FilledButton.styleFrom(
                                          backgroundColor: shuttleColor,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 11,
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.electric_car_rounded,
                                          size: 17,
                                        ),
                                        label: const Text(
                                          '青程出行看实时车位',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 4,
                                      child: FilledButton.tonalIcon(
                                        onPressed: _openAlipayTapPay,
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 11,
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.nfc_rounded,
                                          size: 17,
                                        ),
                                        label: const Text(
                                          '支付宝碰一碰',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 站点名称碰撞退让时的紧凑站标圆点（保持点击选站，杜绝与车辆或邻近站名叠压）
class _CompactStopDot extends StatelessWidget {
  const _CompactStopDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF059669), width: 3.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
    );
  }
}
