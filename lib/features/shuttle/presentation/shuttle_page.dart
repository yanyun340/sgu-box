import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../campus_map/data/cached_tile_provider.dart';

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

  /// 基于高德 z=17 实景底图校对的主干道与宿舍区常驻候车点
  static const List<ShuttleStop> stops = [
    ShuttleStop(
      id: 'stop_yingdong',
      name: '英东楼 / 西区路口',
      desc: '大学路西段，辐射丁香苑、芙蓉苑、蔷薇苑与西区教学楼',
      location: LatLng(24.7753, 113.6682),
    ),
    ShuttleStop(
      id: 'stop_library',
      name: '道平广场 / 图书馆',
      desc: '大学路中段，前往图书馆与中心教学楼群便捷下车点',
      location: LatLng(24.7758, 113.6710),
    ),
    ShuttleStop(
      id: 'stop_south_admin',
      name: '行政楼 / 南区教学楼',
      desc: '大学路南侧，辐射南区 1/2 号教学楼、行政楼与紫竹苑片区',
      location: LatLng(24.7746, 113.6744),
    ),
    ShuttleStop(
      id: 'stop_north_gym',
      name: '体育馆 / 北区入口',
      desc: '大学路北侧，辐射体育馆、体操馆、北区篮球场与香樟/碧桃苑',
      location: LatLng(24.7755, 113.6762),
    ),
    ShuttleStop(
      id: 'stop_tech',
      name: '科技楼路口',
      desc: '南区科技楼周边上课高峰常用停靠点',
      location: LatLng(24.7716, 113.6704),
    ),
  ];
}

/// 学院小白（青程出行）专属页面：候车站点地图 + 微信青程出行直达 + 支付宝碰一碰付费引导
class ShuttlePage extends StatefulWidget {
  const ShuttlePage({super.key});

  @override
  State<ShuttlePage> createState() => _ShuttlePageState();
}

class _ShuttlePageState extends State<ShuttlePage>
    with TickerProviderStateMixin {
  final MapController _mapController = MapController();
  late final CachedDiskTileProvider _tileProvider;
  ShuttleStop _selectedStop = ShuttleStop.stops.first;
  AnimationController? _flyController;

  @override
  void initState() {
    super.initState();
    _tileProvider = CachedDiskTileProvider(layerKey: 'amap_vec_2x');
  }

  @override
  void dispose() {
    _flyController?.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _flyToStop(ShuttleStop stop) {
    HapticFeedback.selectionClick();
    setState(() => _selectedStop = stop);

    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _mapController.move(stop.location, 16.6);
      return;
    }

    final camera = _mapController.camera;
    final latTween = Tween<double>(
      begin: camera.center.latitude,
      end: stop.location.latitude,
    );
    final lngTween = Tween<double>(
      begin: camera.center.longitude,
      end: stop.location.longitude,
    );
    final zoomTween = Tween<double>(begin: camera.zoom, end: 16.6);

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

  Future<void> _openQingchengWeChat() async {
    await Clipboard.setData(
      const ClipboardData(text: ShuttleStop.miniProgramName),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('已复制「青程出行」，请在微信搜索小程序查看小白车实时定位'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
    await LaunchService.openAppByPackages(
      context,
      packages: const ['com.tencent.mm'],
      appName: '微信',
      fallbackScheme: 'weixin://',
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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    const shuttleColor = Color(0xFF059669);

    return Scaffold(
      body: Stack(
        children: [
          // 1. 校园小白车候车站点地图（预留实时车位图层接入点）
          FlutterMap(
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
                keepBuffer: 4,
                panBuffer: 2,
              ),
              MarkerLayer(
                markers: ShuttleStop.stops.map((stop) {
                  final selected = _selectedStop.id == stop.id;
                  return Marker(
                    point: stop.location,
                    width: selected ? 156 : 132,
                    height: selected ? 44 : 36,
                    alignment: Alignment.topCenter,
                    child: GestureDetector(
                      onTap: () => _flyToStop(stop),
                      child: AnimatedScale(
                        scale: selected ? 1.06 : 1.0,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOut,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? shuttleColor
                                    : Colors.white.withValues(alpha: 0.96),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: selected
                                      ? Colors.white
                                      : shuttleColor.withValues(alpha: 0.5),
                                  width: selected ? 1.6 : 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: selected ? 0.24 : 0.14,
                                    ),
                                    blurRadius: selected ? 10 : 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.electric_car_rounded,
                                    size: 13,
                                    color:
                                        selected ? Colors.white : shuttleColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      stop.name.split(' / ').first,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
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
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(top: 2),
                              decoration: BoxDecoration(
                                color: shuttleColor,
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: Colors.white, width: 1.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(growable: false),
              ),
            ],
          ),

          // 2. 顶部毛玻璃标题栏
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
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
                                '青程出行实时看车 · 支付宝碰一碰秒付',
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
                child: TactileCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 常用候车点横滑选择
                      SizedBox(
                        height: 32,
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
                                color: active ? shuttleColor : p.textSecondary,
                              ),
                              selectedColor:
                                  shuttleColor.withValues(alpha: 0.14),
                              backgroundColor: p.surfaceMuted.withValues(
                                alpha: 0.5,
                              ),
                              side: BorderSide(
                                color: active
                                    ? shuttleColor.withValues(alpha: 0.45)
                                    : Colors.transparent,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(99),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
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
        ],
      ),
    );
  }
}
