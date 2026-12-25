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

/// 学院小白（青程出行）专属页面：候车站点地图 + 微信青程出行直达 + 支付宝碰一碰付费引导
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

  final MapController _mapController = MapController();
  late final CachedDiskTileProvider _tileProvider;
  late final TileUpdateTransformer _tileUpdateTransformer;
  late final ShuttleLiveService _liveService;
  ShuttleStop _selectedStop = ShuttleStop.stops.first;
  String? _selectedBusId;
  AnimationController? _flyController;
  String? _cachedSelectedStopId;
  List<Marker> _cachedStopMarkers = const [];

  @override
  void initState() {
    super.initState();
    _tileProvider = CachedDiskTileProvider(layerKey: 'amap_vec_2x');
    _tileUpdateTransformer = createThrottledTileUpdateTransformer();
    _liveService = ShuttleLiveService();
    if (widget.autoStartLiveService) {
      _liveService.start();
    }
  }

  @override
  void dispose() {
    _liveService.dispose();
    _flyController?.dispose();
    _mapController.dispose();
    super.dispose();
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
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _flyController = ctrl;

    final anim = CurvedAnimation(parent: ctrl, curve: Curves.easeOutCubic);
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
    });
    _flyToPoint(stop.location);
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

  List<Marker> _getOrRebuildStopMarkers() {
    if (_cachedSelectedStopId == _selectedStop.id &&
        _cachedStopMarkers.isNotEmpty) {
      return _cachedStopMarkers;
    }

    _cachedStopMarkers = ShuttleStop.stops.map((stop) {
      final selected = _selectedStop.id == stop.id;
      return Marker(
        key: ValueKey<String>('stop_${stop.id}'),
        point: stop.location,
        width: selected ? 160 : 132,
        height: selected ? 48 : 40,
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
                    horizontal: selected ? 10 : 9,
                    vertical: selected ? 5 : 4,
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
                        size: selected ? 14 : 13,
                        color: selected ? Colors.white : _shuttleColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          stop.name.split(' / ').first,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: selected ? 12 : 11.5,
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
    }).toList(growable: false);

    _cachedSelectedStopId = _selectedStop.id;
    return _cachedStopMarkers;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    const shuttleColor = _shuttleColor;
    final stopMarkers = _getOrRebuildStopMarkers();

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
                options: const MapOptions(
                  initialCenter: LatLng(24.7745, 113.6725),
                  initialZoom: 15.6,
                  minZoom: 14.0,
                  maxZoom: 18.5,
                  interactionOptions: InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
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
                  MarkerLayer(markers: stopMarkers),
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
                            width: 82,
                            height: 58,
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

          // 2. 顶部毛玻璃标题栏（全页仅此 1 处轻量模糊）+ 实时车位状态胶囊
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
                          color: p.surface.withValues(alpha: isDark ? 0.84 : 0.90),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: p.glassBorder, width: 0.8),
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
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                              label: const Text('全校图', style: TextStyle(fontSize: 12.5)),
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
                        ShuttleLiveStatus.connected when live.activeBuses.isNotEmpty => (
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
                            color: p.surface.withValues(alpha: isDark ? 0.86 : 0.94),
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
                ],
              ),
            ),
          ),

          // 3. 底部功能面板：常驻站点切换 + 青程出行 & 支付宝碰一碰直达
          Positioned(
            left: 14,
            right: 14,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                // 动态地图底部大面板保留液态玻璃半透明与高光边，关闭实时 BackdropFilter 避免双模糊掉帧
                child: RepaintBoundary(
                  child: LiquidGlassSurface(
                    borderRadius: BorderRadius.circular(22),
                    padding: const EdgeInsets.all(14),
                    useBackdropBlur: false,
                    enablePrismTrack: false,
                    color: isDark
                        ? const Color(0xE6151C2B)
                        : const Color(0xF0FFFFFF),
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 常用候车点横滑选择
                      SizedBox(
                        height: 34,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: ShuttleStop.stops.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 6),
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
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w500,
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
                                        ? Colors.white.withValues(alpha: 0.12)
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
                      ValueListenableBuilder<ShuttleLiveSnapshot>(
                        valueListenable: _liveService.notifier,
                        builder: (context, live, _) {
                          LiveShuttleBus? selectedBus;
                          if (_selectedBusId != null) {
                            for (final b in live.activeBuses) {
                              if (b.busId == _selectedBusId) {
                                selectedBus = b;
                                break;
                              }
                            }
                          }
                          if (selectedBus != null) {
                            return Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '学院小白 · ${selectedBus.busCode}',
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_formatBusFreshness(selectedBus)} · 实时 GPS 追踪中',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: shuttleColor,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: '聚焦车辆',
                                  onPressed: () => _selectBus(selectedBus!),
                                  icon: const Icon(
                                    Icons.my_location_rounded,
                                    color: shuttleColor,
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _selectedStop.name,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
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
                                onPressed: () => _navigateToStop(_selectedStop),
                                icon: Icon(
                                  Icons.directions_walk_rounded,
                                  color: p.primary,
                                ),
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
                              icon: const Icon(Icons.nfc_rounded, size: 17),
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
