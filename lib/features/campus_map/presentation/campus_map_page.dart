import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/motion/app_page_transitions.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../laundry/presentation/laundry_controller.dart';
import '../../shuttle/data/shuttle_live_service.dart';
import '../../shuttle/presentation/live_shuttle_marker.dart';
import '../data/cached_tile_provider.dart';
import '../data/campus_location_service.dart';
import '../data/campus_poi_matcher.dart';
import '../data/sgu_campus_pois.dart';

/// 韶关学院交互式校园地图（矢量/卫星底图 + 磁盘缓存 + 智能防碰撞地标分层）
class CampusMapPage extends ConsumerStatefulWidget {
  const CampusMapPage({super.key, this.initialPoiId});

  /// 可选初始聚焦地标 ID（例如从首页课程卡、课表详情或考试考场一键直达）
  final String? initialPoiId;

  @override
  ConsumerState<CampusMapPage> createState() => _CampusMapPageState();
}

class _CampusMapPageState extends ConsumerState<CampusMapPage>
    with TickerProviderStateMixin {
  static final int _regularPoiCount =
      SguCampusPois.all.where((item) => !item.onDemandOnly).length;
  static const Cubic _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  /// 概览视角优先保留完整胶囊标签的核心校园地标 ID
  static const Set<String> _primaryLandmarkIds = {
    'library',
    'admin_building',
    'tech_building',
    'south_teaching_1',
    'south_teaching_2',
    'caide_building',
    'xingzhi_building',
    'yingdong_building',
    'lican_building',
    'shensi_building',
    'gate_west',
    'huangtianba_campus',
    'hanjiashan_campus',
    'shiliting_campus',
  };

  final MapController _mapController = MapController();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  late final CachedDiskTileProvider _vectorProvider;
  late final CachedDiskTileProvider _satelliteProvider;
  late final CachedDiskTileProvider _roadOverlayProvider;
  late final TileUpdateTransformer _vectorTileUpdater;
  late final TileUpdateTransformer _satelliteTileUpdater;
  late final TileUpdateTransformer _roadTileUpdater;
  late final ShuttleLiveService _shuttleLiveService;
  final CampusLocationService _locationService = const CampusLocationService();

  bool _isSatellite = false;
  bool _showLiveShuttle = false;
  bool _isLocating = false;
  bool _showCampusPicker = false;
  CampusLocationFix? _userLocation;
  MapCampus _activeCampus = MapCampus.main;
  CampusPoiCategory? _selectedCategory;
  String _query = '';
  CampusPoi? _selectedPoi;
  CampusPoi? _pendingInitialPoi;
  double _currentZoom = 15.5;
  AnimationController? _flyController;
  int _locationRequestSeq = 0;

  // 缓存经过分级与屏幕像素碰撞避让后的 POI Marker 列表
  static const double _basePoiRevealZoom = 14.0;
  bool _markerCacheReady = false;
  CampusPoiCategory? _cachedCategory;
  String _cachedQuery = '';
  int _cachedZoomBucket = 31;
  String? _cachedSelectedPoiId;
  List<Marker> _cachedPoiMarkers = const [];

  static int _zoomBucketFor(double zoom) {
    if (zoom < _basePoiRevealZoom) return -1;
    // 每 0.5 级缩放重新执行一次屏幕像素碰撞排版，同时保证跨 detailRevealZoom 精准刷新
    if (zoom >= SguCampusPois.detailRevealZoom) {
      return 100 + (zoom * 2).floor();
    }
    return (zoom * 2).floor();
  }

  /// Web Mercator 世界像素投影（无旋转地图下直接等价于屏幕像素相对坐标）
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

  static int _poiLabelPriority(CampusPoi poi, String? selectedId) {
    if (poi.id == selectedId) return 1000;
    if (_primaryLandmarkIds.contains(poi.id)) return 90;
    if (poi.minZoom <= _basePoiRevealZoom && !poi.onDemandOnly) {
      return switch (poi.category) {
        CampusPoiCategory.teaching => 76,
        CampusPoiCategory.landmark => 68,
        CampusPoiCategory.dining => 62,
        CampusPoiCategory.dorm => 58,
        CampusPoiCategory.service => 54,
        CampusPoiCategory.printing => 50,
        CampusPoiCategory.facility => 20,
      };
    }
    return switch (poi.category) {
      CampusPoiCategory.teaching => 46,
      CampusPoiCategory.landmark => 40,
      CampusPoiCategory.dining => 36,
      CampusPoiCategory.dorm => 32,
      CampusPoiCategory.service => 28,
      CampusPoiCategory.printing => 24,
      CampusPoiCategory.facility => 15,
    };
  }

  static MapCampus? _detectCampusNear(LatLng center) {
    MapCampus? closest;
    double minMeters = double.infinity;
    for (final campus in MapCampus.values) {
      final radius = campus == MapCampus.main ? 1800.0 : 900.0;
      final meters = CampusLocationService.distanceMeters(center, campus.center);
      if (meters <= radius && meters < minMeters) {
        minMeters = meters;
        closest = campus;
      }
    }
    return closest;
  }

  @override
  void initState() {
    super.initState();
    _vectorProvider = CachedDiskTileProvider(layerKey: 'amap_vec_2x');
    _satelliteProvider = CachedDiskTileProvider(layerKey: 'amap_sat');
    _roadOverlayProvider = CachedDiskTileProvider(layerKey: 'amap_road');
    _vectorTileUpdater = createThrottledTileUpdateTransformer();
    _satelliteTileUpdater = createThrottledTileUpdateTransformer();
    _roadTileUpdater = createThrottledTileUpdateTransformer();
    _shuttleLiveService = ShuttleLiveService();

    final initialPoi = CampusPoiMatcher.findById(widget.initialPoiId);
    if (initialPoi != null) {
      _activeCampus = initialPoi.campus;
      _selectedPoi = initialPoi;
      _pendingInitialPoi = initialPoi;
      _currentZoom = initialPoi.campus.defaultZoom;
    }

    _silentRefreshLocationIfGranted();
  }

  Future<void> _silentRefreshLocationIfGranted() async {
    final granted = await _locationService.hasPermission();
    if (!granted || !mounted || _isLocating) return;
    final seq = ++_locationRequestSeq;
    try {
      final fix = await _locationService.fetchCurrentLocation();
      if (!mounted || seq != _locationRequestSeq) return;
      setState(() => _userLocation = fix);
    } catch (_) {
      // 静默刷新失败时不打扰用户
    }
  }

  Future<void> _handleLocateTap() async {
    HapticFeedback.selectionClick();
    if (_isLocating) return;

    if (!_locationService.isSupported) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('当前平台暂不支持原生校园定位'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    final seq = ++_locationRequestSeq;
    setState(() => _isLocating = true);
    try {
      var granted = await _locationService.hasPermission();
      if (!granted) {
        granted = await _locationService.requestPermission();
      }
      if (!mounted || seq != _locationRequestSeq) return;
      if (!granted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('未授予定位权限，无法显示当前位置'),
              behavior: SnackBarBehavior.floating,
              action: SnackBarAction(
                label: '去设置',
                onPressed: () {
                  _locationService.openAppSettings();
                },
              ),
            ),
          );
        return;
      }

      final fix = await _locationService.fetchCurrentLocation();
      if (!mounted || seq != _locationRequestSeq) return;
      setState(() => _userLocation = fix);
      _animatedMove(fix.location, 16.8);
    } on CampusLocationException catch (e) {
      if (!mounted) return;
      if (e.code == 'LOCATION_CANCELLED' && seq != _locationRequestSeq) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(e.message),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted && seq == _locationRequestSeq) {
        setState(() => _isLocating = false);
      }
    }
  }

  @override
  void dispose() {
    _shuttleLiveService.dispose();
    _flyController?.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _toggleLiveShuttle() {
    HapticFeedback.selectionClick();
    setState(() => _showLiveShuttle = !_showLiveShuttle);
    if (_showLiveShuttle) {
      _shuttleLiveService.start();
    } else {
      _shuttleLiveService.stop();
    }
  }

  void _animatedMove(LatLng destLocation, double destZoom) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final clampedZoom = destZoom.clamp(11.5, 18.5);
    if (reduceMotion) {
      _mapController.move(destLocation, clampedZoom);
      return;
    }

    final camera = _mapController.camera;
    final latTween = Tween<double>(
      begin: camera.center.latitude,
      end: destLocation.latitude,
    );
    final lngTween = Tween<double>(
      begin: camera.center.longitude,
      end: destLocation.longitude,
    );
    final zoomTween = Tween<double>(
      begin: camera.zoom,
      end: clampedZoom,
    );

    _flyController?.stop();
    _flyController?.dispose();
    final controller = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _flyController = controller;

    final animation = CurvedAnimation(
      parent: controller,
      curve: _easeOutCurve,
    );

    controller.addListener(() {
      if (!mounted) return;
      _mapController.move(
        LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
        zoomTween.evaluate(animation),
      );
    });

    controller.forward();
  }

  void _switchCampus(MapCampus campus) {
    HapticFeedback.selectionClick();
    setState(() {
      _activeCampus = campus;
      _selectedPoi = null;
      _showCampusPicker = false;
    });
    _animatedMove(campus.center, campus.defaultZoom);
  }

  void _selectPoi(CampusPoi poi) {
    HapticFeedback.selectionClick();
    _searchFocus.unfocus();
    setState(() {
      _selectedPoi = poi;
      _activeCampus = poi.campus;
      _showCampusPicker = false;
    });
    _animatedMove(poi.location, 17.2);
  }

  Future<void> _openAmapNavigation(CampusPoi poi) async {
    final name = Uri.encodeComponent(poi.name);
    final amapUri = Uri.parse(
      'amapuri://route/plan/?dlat=${poi.location.latitude}&dlon=${poi.location.longitude}&dname=$name&dev=0&t=2',
    );
    var launched = false;
    try {
      launched = await launchUrl(amapUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!launched) {
      final webUri = Uri.parse(
        'https://uri.amap.com/marker?position=${poi.location.longitude},${poi.location.latitude}&name=$name',
      );
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openBaiduNavigation(CampusPoi poi) async {
    final name = Uri.encodeComponent(poi.name);
    final baiduUri = Uri.parse(
      'baidumap://map/direction?destination=name:$name|latlng:${poi.location.latitude},${poi.location.longitude}&coord_type=gcj02&mode=walking&src=edu.sgu.sgu_box',
    );
    var launched = false;
    try {
      launched = await launchUrl(baiduUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!launched && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('未检测到百度地图客户端，已建议使用高德导航'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _openDormLaundry(CampusPoi poi) async {
    final building = poi.laundryBuilding;
    final laundryCampus = poi.campus.laundryCampus;
    if (building == null || laundryCampus == null) return;
    final ctrl = ref.read(laundryProvider.notifier);
    await ctrl.selectCampus(laundryCampus);
    await ctrl.selectBuilding(building);
    if (mounted) {
      context.push('/laundry');
    }
  }

  Future<void> _openPrintMiniProgram() async {
    await LaunchService.openWeChatScan(
      context,
      sceneHint: SguCampusPois.printMiniProgramName,
    );
  }

  List<Marker> _getOrRebuildPoiMarkers() {
    final zoomBucket = _zoomBucketFor(_currentZoom);
    final trimmedQuery = _query.trim();
    final selectedId = _selectedPoi?.id;
    if (_markerCacheReady &&
        _cachedCategory == _selectedCategory &&
        _cachedQuery == trimmedQuery &&
        _cachedZoomBucket == zoomBucket &&
        _cachedSelectedPoiId == selectedId) {
      return _cachedPoiMarkers;
    }

    final visiblePois = SguCampusPois.filter(
      category: _selectedCategory,
      query: trimmedQuery,
      currentZoom: _currentZoom,
      pinnedPoiId: selectedId,
    );

    // 按优先级排序执行屏幕像素级防碰撞避让：
    // 高优先级地标与选中地标保留完整胶囊标签；碰撞的次级地标平滑降级为精致可点定位圆点，彻底杜绝互相压字
    final prioritized = [...visiblePois]
      ..sort(
        (a, b) => _poiLabelPriority(b, selectedId)
            .compareTo(_poiLabelPriority(a, selectedId)),
      );

    final placedLabelRects = <Rect>[];
    final dotMarkers = <Marker>[];
    final pillMarkers = <Marker>[];
    Marker? selectedMarker;

    for (final poi in prioritized) {
      final selected = selectedId == poi.id;
      if (poi.onDemandOnly && !selected) {
        dotMarkers.add(
          Marker(
            key: ValueKey<String>('poi_${poi.id}'),
            point: poi.location,
            width: 36,
            height: 36,
            alignment: Alignment.center,
            child: RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectPoi(poi),
                child: Center(child: _FacilityDotMarker(poi: poi)),
              ),
            ),
          ),
        );
        continue;
      }

      final worldPos = _latLngToWorldPx(poi.location, _currentZoom);
      final shortLabel = CampusPoiMatcher.shortName(poi);
      final estWidth = (shortLabel.length * 11.8 + 34.0).clamp(58.0, 128.0);
      final labelRect = Rect.fromLTWH(
        worldPos.dx - estWidth / 2 - 5,
        worldPos.dy - 40,
        estWidth + 10,
        42,
      );

      final collides = !selected &&
          placedLabelRects.any((existing) => existing.overlaps(labelRect));

      if (collides) {
        dotMarkers.add(
          Marker(
            key: ValueKey<String>('poi_${poi.id}'),
            point: poi.location,
            width: 34,
            height: 34,
            alignment: Alignment.center,
            child: RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectPoi(poi),
                child: Center(child: _CompactPoiDotMarker(poi: poi)),
              ),
            ),
          ),
        );
      } else {
        placedLabelRects.add(labelRect);
        final marker = Marker(
          key: ValueKey<String>('poi_${poi.id}'),
          point: poi.location,
          width: selected ? 172 : 124,
          height: selected ? 48 : 40,
          alignment: Alignment.topCenter,
          child: RepaintBoundary(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _selectPoi(poi),
              child: _PoiMarkerChip(poi: poi, selected: selected),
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

    // 绘制层级：圆点底层 -> 普通胶囊中层 -> 选中胶囊最顶层
    _cachedPoiMarkers = <Marker>[
      ...dotMarkers,
      ...pillMarkers,
      if (selectedMarker != null) selectedMarker,
    ];

    _cachedCategory = _selectedCategory;
    _cachedQuery = trimmedQuery;
    _cachedZoomBucket = zoomBucket;
    _cachedSelectedPoiId = selectedId;
    _markerCacheReady = true;
    return _cachedPoiMarkers;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final poiMarkers = _getOrRebuildPoiMarkers();
    final showSearchDropdown = _query.trim().isNotEmpty && _searchFocus.hasFocus;
    final searchMatches = showSearchDropdown
        ? SguCampusPois.filter(
            category: _selectedCategory,
            query: _query,
          )
        : const <CampusPoi>[];
    final selectedDistanceLabel = _userLocation == null || _selectedPoi == null
        ? null
        : CampusPoiMatcher.formatWalkingSummary(
            CampusLocationService.distanceMeters(
              _userLocation!.location,
              _selectedPoi!.location,
            ),
          );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _isSatellite
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.canvas,
        body: Stack(
          children: [
            // 1. 全屏交互式校园地图底图（RepaintBoundary 隔离浮层重绘；禁用全屏右滑返回）
            RepaintBoundary(
              child: AppFullScreenBackExclusion(
                child: FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _pendingInitialPoi?.campus.center ??
                        SguCampusPois.mainCampusCenter,
                    initialZoom: _pendingInitialPoi?.campus.defaultZoom ?? 15.5,
                    minZoom: 11.5,
                    maxZoom: 18.5,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onMapReady: () {
                      final target = _pendingInitialPoi;
                      if (target != null) {
                        _pendingInitialPoi = null;
                        _animatedMove(target.location, 17.2);
                      }
                    },
                    onPositionChanged: (camera, _) {
                      final z = camera.zoom;
                      final prevBucket = _zoomBucketFor(_currentZoom);
                      final nextBucket = _zoomBucketFor(z);
                      final isFlying = _flyController?.isAnimating ?? false;
                      final detectedCampus =
                          isFlying ? null : _detectCampusNear(camera.center);
                      final campusChanged = detectedCampus != null &&
                          detectedCampus != _activeCampus;
                      if (prevBucket != nextBucket || campusChanged) {
                        setState(() {
                          _currentZoom = z;
                          if (campusChanged) {
                            _activeCampus = detectedCampus;
                          }
                        });
                      } else {
                        _currentZoom = z;
                      }
                    },
                    onTap: (_, __) {
                      _searchFocus.unfocus();
                      if (_selectedPoi != null || _showCampusPicker) {
                        setState(() {
                          _selectedPoi = null;
                          _showCampusPicker = false;
                        });
                      }
                    },
                  ),
                  children: [
                    if (!_isSatellite)
                      TileLayer(
                        key: const ValueKey<String>('tile_vector'),
                        urlTemplate:
                            'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=2&style=8&x={x}&y={y}&z={z}',
                        subdomains: const ['1', '2', '3', '4'],
                        tileProvider: _vectorProvider,
                        tileUpdateTransformer: _vectorTileUpdater,
                        tileDisplay: const TileDisplay.instantaneous(),
                        retinaMode: false,
                        keepBuffer: 2,
                        panBuffer: 1,
                      )
                    else ...[
                      TileLayer(
                        key: const ValueKey<String>('tile_satellite'),
                        urlTemplate:
                            'https://webst0{s}.is.autonavi.com/appmaptile?style=6&x={x}&y={y}&z={z}',
                        subdomains: const ['1', '2', '3', '4'],
                        tileProvider: _satelliteProvider,
                        tileUpdateTransformer: _satelliteTileUpdater,
                        tileDisplay: const TileDisplay.instantaneous(),
                        keepBuffer: 2,
                        panBuffer: 1,
                      ),
                      TileLayer(
                        key: const ValueKey<String>('tile_road_overlay'),
                        urlTemplate:
                            'https://webst0{s}.is.autonavi.com/appmaptile?style=8&x={x}&y={y}&z={z}',
                        subdomains: const ['1', '2', '3', '4'],
                        tileProvider: _roadOverlayProvider,
                        tileUpdateTransformer: _roadTileUpdater,
                        tileDisplay: const TileDisplay.instantaneous(),
                        keepBuffer: 1,
                        panBuffer: 0,
                      ),
                    ],
                    if (_userLocation != null) ...[
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: _userLocation!.location,
                            radius: _userLocation!.accuracyMeters
                                .clamp(12.0, 80.0),
                            useRadiusInMeter: true,
                            color:
                                const Color(0xFF007AFF).withValues(alpha: 0.14),
                            borderColor:
                                const Color(0xFF007AFF).withValues(alpha: 0.36),
                            borderStrokeWidth: 1.2,
                          ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            key: const ValueKey<String>('user_location'),
                            point: _userLocation!.location,
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            child: const RepaintBoundary(
                              child: _UserLocationDot(),
                            ),
                          ),
                        ],
                      ),
                    ],
                    MarkerLayer(markers: poiMarkers),
                    if (_showLiveShuttle)
                      ValueListenableBuilder<ShuttleLiveSnapshot>(
                        valueListenable: _shuttleLiveService.notifier,
                        builder: (context, live, _) {
                          if (live.activeBuses.isEmpty) {
                            return const MarkerLayer(markers: []);
                          }
                          return MarkerLayer(
                            markers: live.activeBuses.map((bus) {
                              return Marker(
                                key: ValueKey<String>('bus_${bus.busId}'),
                                point: bus.location,
                                width: 68,
                                height: 34,
                                alignment: Alignment.center,
                                child: LiveShuttleMarker(
                                  bus: bus,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _animatedMove(bus.location, 17.0);
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            '学院小白 · ${bus.busCode} 实时运行中',
                                          ),
                                          duration: const Duration(seconds: 2),
                                          behavior: SnackBarBehavior.floating,
                                          action: SnackBarAction(
                                            label: '专线页',
                                            onPressed: () =>
                                                context.push('/shuttle'),
                                          ),
                                        ),
                                      );
                                  },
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

            // 2. 顶部浮动毛玻璃搜索栏（全页仅保留此 1 处轻量实时模糊）+ 分类筛选胶囊
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _GlassBar(
                      isDark: isDark,
                      useBlur: true,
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
                            child: TextField(
                              controller: _searchCtrl,
                              focusNode: _searchFocus,
                              onTap: () {
                                if (_showCampusPicker) {
                                  setState(() => _showCampusPicker = false);
                                }
                              },
                              onChanged: (v) => setState(() {
                                _query = v;
                                _showCampusPicker = false;
                              }),
                              style: TextStyle(
                                fontSize: 14.5,
                                color: p.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: '搜索教学楼、学院、黄田坝、十里亭或食堂…',
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  color: p.textTertiary,
                                ),
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                isDense: true,
                              ),
                            ),
                          ),
                          if (_query.isNotEmpty)
                            IconButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: p.textTertiary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // 分类筛选胶囊行
                    SizedBox(
                      height: 34,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _CategoryPill(
                            label: '全部 ($_regularPoiCount)',
                            selected: _selectedCategory == null,
                            color: p.primary,
                            onTap: () => setState(() {
                              _selectedCategory = null;
                              _showCampusPicker = false;
                            }),
                          ),
                          const SizedBox(width: 6),
                          ...CampusPoiCategory.values.map(
                            (cat) => Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: _CategoryPill(
                                label: cat.label,
                                icon: cat.icon,
                                selected: _selectedCategory == cat,
                                color: cat.color,
                                onTap: () => setState(() {
                                  _selectedCategory =
                                      _selectedCategory == cat ? null : cat;
                                  _showCampusPicker = false;
                                }),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 实时搜索联想列表
                    if (showSearchDropdown) ...[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: _GlassBar(
                          isDark: isDark,
                          borderRadius: 16,
                          child: searchMatches.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Text(
                                    '未找到匹配的校园地标',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  itemCount: searchMatches.length,
                                  separatorBuilder: (_, __) => Divider(
                                    height: 1,
                                    indent: 44,
                                    color: p.border,
                                  ),
                                  itemBuilder: (ctx, i) {
                                    final item = searchMatches[i];
                                    return ListTile(
                                      dense: true,
                                      leading: Icon(
                                        item.markerIcon ?? item.category.icon,
                                        size: 18,
                                        color: item.category.color,
                                      ),
                                      title: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: item.zone.color.withValues(
                                                alpha: 0.12,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              item.zone.label,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: item.zone.color,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      subtitle: Text(
                                        item.desc,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                      onTap: () => _selectPoi(item),
                                    );
                                  },
                                ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // 3. 右侧悬浮控制组（小白车叠加、矢量/卫星、定位、校区飞镜、缩放）
            if (!showSearchDropdown)
              Positioned(
                right: 14,
                top: MediaQuery.paddingOf(context).top + 112,
                bottom: _selectedPoi != null ? 216 : 34,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ValueListenableBuilder<ShuttleLiveSnapshot>(
                          valueListenable: _shuttleLiveService.notifier,
                          builder: (context, live, _) {
                            final count = live.activeBuses.length;
                            final label = !_showLiveShuttle
                                ? '小白车'
                                : (count > 0 ? '小白($count)' : '追踪中');
                            return _FloatingMapButton(
                              isDark: isDark,
                              icon: Icons.electric_car_rounded,
                              label: label,
                              active: _showLiveShuttle,
                              activeColor: LiveShuttleMarker.shuttleAccent,
                              onTap: _toggleLiveShuttle,
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        _FloatingMapButton(
                          isDark: isDark,
                          icon: _isSatellite
                              ? Icons.map_outlined
                              : Icons.satellite_alt_rounded,
                          label: _isSatellite ? '矢量' : '卫星',
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _isSatellite = !_isSatellite);
                          },
                        ),
                        const SizedBox(height: 8),
                        _FloatingMapButton(
                          isDark: isDark,
                          icon: Icons.my_location_rounded,
                          label: _isLocating ? '定位中' : '定位',
                          active: _userLocation != null || _isLocating,
                          onTap: _handleLocateTap,
                        ),
                        const SizedBox(height: 8),
                        _FloatingMapButton(
                          key: const ValueKey<String>('campus_picker_toggle'),
                          isDark: isDark,
                          icon: Icons.location_city_rounded,
                          label: _activeCampus.shortLabel,
                          active: _showCampusPicker,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _searchFocus.unfocus();
                            setState(
                              () => _showCampusPicker = !_showCampusPicker,
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        _GlassBar(
                          isDark: isDark,
                          borderRadius: 14,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () => _animatedMove(
                                  _mapController.camera.center,
                                  _mapController.camera.zoom + 1.0,
                                ),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(14),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(
                                    Icons.add_rounded,
                                    size: 20,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              Container(height: 0.6, width: 28, color: p.border),
                              InkWell(
                                onTap: () => _animatedMove(
                                  _mapController.camera.center,
                                  _mapController.camera.zoom - 1.0,
                                ),
                                borderRadius: const BorderRadius.vertical(
                                  bottom: Radius.circular(14),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(
                                    Icons.remove_rounded,
                                    size: 20,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // 3.5 多校区飞镜选择悬浮面板（右侧触发点原点微缩展开 + 遵循 Reduce Motion + 零新增 BackdropFilter）
            if (!showSearchDropdown)
              Positioned(
                right: 76,
                top: MediaQuery.paddingOf(context).top + 112,
                bottom: _selectedPoi != null ? 216 : 88,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    reverseDuration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    switchInCurve: _easeOutCurve,
                    switchOutCurve: _easeOutCurve,
                    transitionBuilder: (child, animation) {
                      if (reduceMotion) {
                        return FadeTransition(opacity: animation, child: child);
                      }
                      return FadeTransition(
                        opacity: animation,
                        child: ScaleTransition(
                          alignment: Alignment.centerRight,
                          scale: Tween<double>(begin: 0.95, end: 1.0)
                              .animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: !_showCampusPicker
                        ? const SizedBox.shrink()
                        : _CampusPickerPopover(
                            key: const ValueKey<String>(
                              'campus_picker_popover',
                            ),
                            isDark: isDark,
                            activeCampus: _activeCampus,
                            onSelect: _switchCampus,
                          ),
                  ),
                ),
              ),

            // 4. 底部选中地标详情与导航卡片（高遮蔽实底隔离底层地图文字，遵循 Reduce Motion）
            Positioned(
              left: 14,
              right: 14,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 210),
                    reverseDuration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    switchInCurve: _easeOutCurve,
                    switchOutCurve: _easeOutCurve,
                    transitionBuilder: (child, animation) {
                      if (reduceMotion) {
                        return FadeTransition(opacity: animation, child: child);
                      }
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.08),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: _selectedPoi == null
                        ? const SizedBox.shrink()
                        : _PoiDetailCard(
                            key: ValueKey(_selectedPoi!.id),
                            poi: _selectedPoi!,
                            distanceLabel: selectedDistanceLabel,
                            onClose: () => setState(() => _selectedPoi = null),
                            onOpenAmap: () =>
                                _openAmapNavigation(_selectedPoi!),
                            onOpenBaidu: () =>
                                _openBaiduNavigation(_selectedPoi!),
                            onOpenLaundry:
                                _selectedPoi!.laundryBuilding != null &&
                                        _selectedPoi!.campus.laundryCampus !=
                                            null
                                    ? () => _openDormLaundry(_selectedPoi!)
                                    : null,
                            onOpenPrint: _selectedPoi!.category ==
                                    CampusPoiCategory.printing
                                ? _openPrintMiniProgram
                                : null,
                            onOpenPickup: _selectedPoi!.isExpressPoint
                                ? () => context.go('/code')
                                : null,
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

class _GlassBar extends StatelessWidget {
  const _GlassBar({
    required this.child,
    required this.isDark,
    this.borderRadius = 22,
    this.useBlur = false,
  });

  final Widget child;
  final bool isDark;
  final double borderRadius;
  final bool useBlur;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(borderRadius);
    if (p.liquidGlassEnabled) {
      // 动态地图上方严格仅允许顶部搜索栏（useBlur=true）启用 1 处轻量实时模糊，
      // 其余悬浮控件保留液态玻璃切面高光与棱镜边但不增加离屏 BackdropFilter Pass，锁定 120fps。
      return RepaintBoundary(
        child: LiquidGlassSurface(
          borderRadius: radius,
          useBackdropBlur: useBlur,
          blurSigma: 8,
          showShadow: true,
          enablePrismTrack: false,
          rimIntensity: 1.05,
          color: useBlur
              ? (isDark ? const Color(0xCC141B2B) : const Color(0xDCFFFFFF))
              : (isDark ? const Color(0xEE141B2B) : const Color(0xF5FFFFFF)),
          child: child,
        ),
      );
    }
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface.withValues(
          alpha: useBlur ? (isDark ? 0.80 : 0.86) : (isDark ? 0.94 : 0.97),
        ),
        borderRadius: radius,
        border: Border.all(color: p.glassBorder, width: 0.85),
      ),
      child: child,
    );

    final Widget clipped = useBlur
        ? ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: surface,
            ),
          )
        : ClipRRect(
            borderRadius: radius,
            child: surface,
          );

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: clipped,
      ),
    );
  }
}

class _CategoryPill extends StatefulWidget {
  const _CategoryPill({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  State<_CategoryPill> createState() => _CategoryPillState();
}

class _CategoryPillState extends State<_CategoryPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final glassActive = p.liquidGlassEnabled;
    final pillRadius = BorderRadius.circular(99);
    final Widget pillBody = AnimatedContainer(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 160),
      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: widget.selected
            ? widget.color
            : (glassActive
                ? (isDark ? const Color(0xD8141B2B) : const Color(0xEBFFFFFF))
                : p.surface.withValues(alpha: 0.96)),
        borderRadius: pillRadius,
        border: Border.all(
          color: widget.selected
              ? Colors.white.withValues(alpha: 0.45)
              : (glassActive
                  ? (isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.90))
                  : p.border),
          width: 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.icon != null) ...[
            Icon(
              widget.icon,
              size: 14,
              color: widget.selected ? Colors.white : widget.color,
            ),
            const SizedBox(width: 4),
          ],
          Text(
            widget.label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w600,
              color: widget.selected ? Colors.white : p.textPrimary,
            ),
          ),
        ],
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.96 : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 90 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: pillBody,
      ),
    );
  }
}

class _FloatingMapButton extends StatefulWidget {
  const _FloatingMapButton({
    super.key,
    required this.isDark,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.activeColor,
  });

  final bool isDark;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color? activeColor;

  @override
  State<_FloatingMapButton> createState() => _FloatingMapButtonState();
}

class _FloatingMapButtonState extends State<_FloatingMapButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final tint = widget.active ? (widget.activeColor ?? p.primary) : null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.95 : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 90 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: _GlassBar(
          isDark: widget.isDark,
          borderRadius: 14,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 19, color: tint ?? p.textPrimary),
                const SizedBox(height: 2),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: tint ?? p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CampusPickerPopover extends StatelessWidget {
  const _CampusPickerPopover({
    super.key,
    required this.isDark,
    required this.activeCampus,
    required this.onSelect,
  });

  final bool isDark;
  final MapCampus activeCampus;
  final ValueChanged<MapCampus> onSelect;

  static Color _accentFor(MapCampus campus, Color primary) {
    return switch (campus) {
      MapCampus.main => primary,
      MapCampus.huangtianba => CampusZone.huangtianba.color,
      MapCampus.hanjiashan => CampusZone.hanjiashan.color,
      MapCampus.shiliting => CampusZone.shiliting.color,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 236),
      child: _GlassBar(
        isDark: isDark,
        borderRadius: 16,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                child: Text(
                  '切换校区',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: p.textTertiary,
                  ),
                ),
              ),
              for (int i = 0; i < MapCampus.values.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 28,
                    endIndent: 12,
                    color: p.border,
                  ),
                Builder(
                  builder: (context) {
                    final campus = MapCampus.values[i];
                    final selected = campus == activeCampus;
                    final accent = _accentFor(campus, p.primary);
                    return InkWell(
                      key: ValueKey<String>('campus_option_${campus.id}'),
                      onTap: () => onSelect(campus),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    campus.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: selected ? accent : p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    campus.address,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: accent,
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UserLocationDot extends StatelessWidget {
  const _UserLocationDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF007AFF).withValues(alpha: 0.32),
            blurRadius: 10,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Container(
        width: 14,
        height: 14,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFF007AFF),
        ),
      ),
    );
  }
}

/// 碰撞退让后的紧凑 POI 定位圆点（保持全部地标可点击，同时彻底消除胶囊压字）
class _CompactPoiDotMarker extends StatelessWidget {
  const _CompactPoiDotMarker({required this.poi});

  final CampusPoi poi;

  @override
  Widget build(BuildContext context) {
    final tint = poi.category.color;
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: tint,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.20),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Icon(
        poi.markerIcon ?? poi.category.icon,
        size: 10,
        color: Colors.white,
      ),
    );
  }
}

class _FacilityDotMarker extends StatelessWidget {
  const _FacilityDotMarker({required this.poi});

  final CampusPoi poi;

  @override
  Widget build(BuildContext context) {
    final isParking = poi.markerIcon == Icons.local_parking_rounded;
    final tint = isParking ? const Color(0xFF0284C7) : poi.category.color;
    return Center(
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.96),
          shape: BoxShape.circle,
          border: Border.all(color: tint.withValues(alpha: 0.65), width: 1.25),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 2.5,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Icon(
          poi.markerIcon ?? poi.category.icon,
          size: 14,
          color: tint,
        ),
      ),
    );
  }
}

class _PoiMarkerChip extends StatelessWidget {
  const _PoiMarkerChip({required this.poi, required this.selected});

  final CampusPoi poi;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final isParking = poi.markerIcon == Icons.local_parking_rounded;
    final color = isParking ? const Color(0xFF0284C7) : poi.category.color;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: selected ? 9.5 : 8,
            vertical: selected ? 5 : 4,
          ),
          decoration: BoxDecoration(
            color: selected ? color : Colors.white.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: selected ? Colors.white : color.withValues(alpha: 0.52),
              width: selected ? 1.6 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: selected ? 0.24 : 0.12),
                blurRadius: selected ? 8 : 2.5,
                offset: Offset(0, selected ? 2 : 1),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                poi.markerIcon ?? poi.category.icon,
                size: selected ? 14 : 13,
                color: selected ? Colors.white : color,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  poi.name.split('（').first.split(' / ').first,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: selected ? 12 : 11.5,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : const Color(0xFF1C1C1E),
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
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 1.5),
          ),
        ),
      ],
    );
  }
}

class _PoiDetailCard extends StatelessWidget {
  const _PoiDetailCard({
    super.key,
    required this.poi,
    required this.onClose,
    required this.onOpenAmap,
    required this.onOpenBaidu,
    this.distanceLabel,
    this.onOpenLaundry,
    this.onOpenPrint,
    this.onOpenPickup,
  });

  final CampusPoi poi;
  final VoidCallback onClose;
  final VoidCallback onOpenAmap;
  final VoidCallback onOpenBaidu;
  final String? distanceLabel;
  final VoidCallback? onOpenLaundry;
  final VoidCallback? onOpenPrint;
  final VoidCallback? onOpenPickup;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final isParking = poi.markerIcon == Icons.local_parking_rounded;
    final accentColor = isParking ? const Color(0xFF0284C7) : poi.category.color;
    final radius = BorderRadius.circular(20);

    // 底部地标详情卡使用高不透明度洁净实底，杜绝底层地图街道与文字透出干扰阅读
    final cardFill = isDark
        ? (p.isWarm ? const Color(0xFA1D1B18) : const Color(0xFA141824))
        : (p.isWarm ? const Color(0xFCFFFDF9) : const Color(0xFCFFFFFF));

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: radius,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.08),
            width: 0.85,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      poi.markerIcon ?? poi.category.icon,
                      size: 18,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          poi.name,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: poi.zone.color.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                poi.zone.label,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: poi.zone.color,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                poi.zone.label == poi.campus.shortLabel
                                    ? poi.category.label
                                    : '${poi.campus.shortLabel} · ${poi.category.label}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: accentColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: p.textTertiary,
                    ),
                  ),
                ],
              ),
              if (distanceLabel != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.directions_walk_rounded,
                        size: 14,
                        color: p.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        distanceLabel!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: p.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                poi.desc,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onOpenAmap,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.directions_walk_rounded, size: 17),
                      label: const Text(
                        '高德步行导航',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: onOpenBaidu,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    child: const Text('百度地图', style: TextStyle(fontSize: 13)),
                  ),
                  if (onOpenLaundry != null) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: onOpenLaundry,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(
                        Icons.local_laundry_service_outlined,
                        size: 16,
                      ),
                      label: const Text(
                        '洗衣机',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  if (onOpenPrint != null) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: onOpenPrint,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.print_outlined, size: 16),
                      label: const Text(
                        '印点点',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  if (onOpenPickup != null) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: onOpenPickup,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.inventory_2_outlined, size: 16),
                      label: const Text(
                        '取件码',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
