import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/features/campus_guide/data/sgu_campus_guide_data.dart';
import 'package:sgu_box/features/campus_map/data/cached_tile_provider.dart';
import 'package:sgu_box/features/campus_map/data/campus_location_service.dart';
import 'package:sgu_box/features/campus_map/data/sgu_campus_pois.dart';
import 'package:sgu_box/features/shuttle/presentation/shuttle_page.dart';

void main() {
  group('SguCampusPois 校园地图数据与筛选测试', () {
    test('全部地标坐标落在韶关学院合理经纬度范围内且 ID 唯一', () {
      expect(SguCampusPois.all, isNotEmpty);
      final ids = <String>{};
      for (final poi in SguCampusPois.all) {
        expect(poi.name, isNotEmpty);
        expect(ids.add(poi.id), isTrue, reason: '重复 POI ID: ${poi.id}');
        expect(poi.location.latitude, inInclusiveRange(24.75, 24.85));
        expect(poi.location.longitude, inInclusiveRange(113.58, 113.72));
      }
    });

    test('官方地图补全建筑（小球馆、蔡志明楼、才德楼、敏思楼等）可检索', () {
      for (final keyword in [
        '小球馆',
        '蔡志明楼',
        '才德楼',
        '敏思楼',
        '德馨楼',
        '方正湖',
        '景行苑',
        '和韵文化艺术孵化基地',
        '韶关学院幼儿园',
        '室内网球场',
        '思源楼',
        '思贤楼',
        '思齐楼',
      ]) {
        expect(
          SguCampusPois.filter(query: keyword),
          isNotEmpty,
          reason: '应能搜索到官方地图建筑: $keyword',
        );
      }
    });

    test('支持按分类和关键词/别名筛选地标', () {
      final dorms = SguCampusPois.filter(category: CampusPoiCategory.dorm);
      expect(dorms, isNotEmpty);
      expect(dorms.every((p) => p.category == CampusPoiCategory.dorm), isTrue);

      final byAlias = SguCampusPois.filter(query: '教务处');
      expect(byAlias.any((p) => p.id == 'admin_building'), isTrue);

      final byDorm = SguCampusPois.filter(query: '丁香');
      expect(byDorm.any((p) => p.laundryBuilding == '丁香苑'), isTrue);

      final services = SguCampusPois.filter(
        category: CampusPoiCategory.service,
      );
      expect(services, isNotEmpty);
      expect(services.any((p) => p.isExpressPoint), isTrue);
    });

    test('SGU导视核验名称、二级学院别名与生活服务均可检索', () {
      for (final keyword in [
        '雷为有网球场',
        '真思楼',
        '始兴园',
        '东南园',
        '美德楼',
        '行德楼',
        '知遇楼',
        '明湖',
        '阅湖',
        '望湖',
        '西门',
        '韶乐广场',
        '工商银行',
        '中国银行',
        '万客欢超市',
        '明德区快递服务点',
        '体育学院',
        '教育科学学院',
        '创新创业学院',
        '政法学院',
        '外国语学院',
        '商学院',
      ]) {
        expect(
          SguCampusPois.filter(query: keyword),
          isNotEmpty,
          reason: '应能搜索到核验后的官方地标/学院/生活服务: $keyword',
        );
      }
    });
  });

  group('CachedDiskTileProvider & Dixiu 报修校验', () {
    test('safeTileFileName 清洗非法路径字符，防止路径穿越', () {
      final name = CachedDiskTileProvider.safeTileFileName(
        '../evil/layer',
        const TileCoordinates(53461, 28109, 16),
      );
      expect(name.contains('..'), isFalse);
      expect(name.contains('/'), isFalse);
      expect(name, endsWith('_16_53461_28109.tile'));
    });

    test('宿舍报修小程序名正确指向 Dixiu，打印与小白车小程序名正确', () {
      expect(SguCampusGuideData.repairMiniProgramName, 'Dixiu');
      expect(SguCampusPois.printMiniProgramName, '印点点云快印');
      expect(ShuttleStop.miniProgramName, '青程出行');
      expect(ShuttleStop.stops, isNotEmpty);
      final printers = SguCampusPois.filter(
        category: CampusPoiCategory.printing,
      );
      expect(printers.length, 3);
      expect(printers.any((p) => p.name.contains('海棠苑')), isTrue);
      expect(printers.any((p) => p.name.contains('秋枫苑')), isTrue);
      expect(printers.any((p) => p.name.contains('丁香苑')), isTrue);

      final canteens = SguCampusPois.filter(
        category: CampusPoiCategory.dining,
      );
      expect(canteens.length, 6);
      expect(canteens.any((p) => p.name.contains('靖芯阁')), isFalse);
      expect(canteens.any((p) => p.name.contains('品园')), isTrue);
      expect(canteens.any((p) => p.name.contains('味园')), isTrue);
      expect(canteens.any((p) => p.name.contains('雅园')), isTrue);
      expect(canteens.any((p) => p.name.contains('陶园')), isTrue);
      expect(canteens.any((p) => p.name.contains('清园')), isTrue);
      expect(canteens.any((p) => p.name.contains('小南园')), isTrue);

      // 官方四大片区与德/知/思系楼名互搜 + 缩放分层过滤
      expect(SguCampusPois.filter(query: '思源区'), isNotEmpty);
      expect(
        SguCampusPois.filter(query: '立德楼').any((p) => p.id == 'tech_building'),
        isTrue,
      );
      expect(
        SguCampusPois.filter(query: '崇德楼').any((p) => p.id == 'admin_building'),
        isTrue,
      );
      final overview = SguCampusPois.filter(currentZoom: 15.5);
      final zoomedIn = SguCampusPois.filter(currentZoom: 16.6);
      expect(overview.length, lessThan(zoomedIn.length));
      expect(
        zoomedIn.length,
        SguCampusPois.all.where((p) => !p.onDemandOnly).length,
      );
      expect(
        SguCampusPois.filter(category: CampusPoiCategory.facility).length,
        SguCampusPois.all
            .where((p) => p.category == CampusPoiCategory.facility)
            .length,
      );
    });

    test('思源区楼栋核对：勤思楼/静思楼/仁思楼可检索，不再包含思德楼', () {
      for (final keyword in ['勤思楼', '静思楼', '静思楼医学书库', '仁思楼']) {
        expect(
          SguCampusPois.filter(query: keyword),
          isNotEmpty,
          reason: '应能搜索到思源区核对楼栋: $keyword',
        );
      }
      expect(
        SguCampusPois.all.any((p) => p.name.contains('思德楼')),
        isFalse,
      );
      expect(SguCampusPois.filter(query: '思德楼'), isEmpty);
    });

    test('景行苑教师公寓 1–37 栋搜索直达且不误撞黄田坝宿舍', () {
      for (final keyword in [
        '景行苑18栋',
        '景行苑 1 栋',
        '教师公寓37栋',
        '教工宿舍',
        '教师宿舍18栋',
      ]) {
        expect(
          SguCampusPois.filter(query: keyword)
              .any((p) => p.id == 'jingxing_apartments'),
          isTrue,
          reason: '应命中景行苑教师公寓群: $keyword',
        );
      }
      expect(
        SguCampusPois.filter(query: '景行苑0栋')
            .any((p) => p.id == 'jingxing_apartments'),
        isFalse,
      );
      expect(
        SguCampusPois.filter(query: '景行苑38栋')
            .any((p) => p.id == 'jingxing_apartments'),
        isFalse,
      );
      expect(
        SguCampusPois.filter(query: '1栋')
            .any((p) => p.id == 'jingxing_apartments'),
        isFalse,
      );
      expect(
        SguCampusPois.filter(query: '6栋')
            .any((p) => p.id == 'huangtianba_campus'),
        isTrue,
      );
    });

    test('便民设施按需图层：全览各缩放级别均隐藏，分类或搜索时展示', () {
      for (final zoom in [15.5, 17.5]) {
        final overview = SguCampusPois.filter(currentZoom: zoom);
        expect(
          overview.any((p) => p.category == CampusPoiCategory.facility),
          isFalse,
          reason: '全览 zoom=$zoom 不应显示按需便民设施',
        );
      }
      final facilities =
          SguCampusPois.filter(category: CampusPoiCategory.facility);
      expect(facilities, isNotEmpty);
      expect(SguCampusPois.filter(query: '卫生间'), isNotEmpty);
      expect(SguCampusPois.filter(query: '厕所'), isNotEmpty);
      expect(SguCampusPois.filter(query: '停车场'), isNotEmpty);

      // 全览模式下已选中的 pinnedPoiId 应保留显示
      final pinned = facilities.first;
      expect(
        SguCampusPois.filter(currentZoom: 15.5, pinnedPoiId: pinned.id)
            .any((p) => p.id == pinned.id),
        isTrue,
      );
    });

    test('WGS-84 → GCJ-02 纠偏、距离计算与格式化边界', () {
      const wgsLat = 24.7736;
      const wgsLng = 113.6716;
      final gcj = CampusLocationService.wgs84ToGcj02(wgsLat, wgsLng);
      expect(gcj.latitude - wgsLat, inInclusiveRange(-0.0032, -0.0025));
      expect(gcj.longitude - wgsLng, inInclusiveRange(0.0045, 0.0055));

      final abroad = CampusLocationService.wgs84ToGcj02(37.7749, -122.4194);
      expect(abroad.latitude, 37.7749);
      expect(abroad.longitude, -122.4194);

      final dist = CampusLocationService.distanceMeters(
        const LatLng(24.7736, 113.6716),
        const LatLng(24.7746, 113.6716),
      );
      expect(dist, inInclusiveRange(100, 120));

      expect(CampusLocationService.formatDistance(0), '距您 1m');
      expect(CampusLocationService.formatDistance(85), '距您 85m');
      expect(CampusLocationService.formatDistance(999.4), '距您 999m');
      expect(CampusLocationService.formatDistance(999.6), '距您 1.0km');
      expect(CampusLocationService.formatDistance(1049.6), '距您 1.0km');
      expect(CampusLocationService.formatDistance(1450), '距您 1.5km');
      expect(CampusLocationService.formatDistance(-5), '距您 --');
      expect(CampusLocationService.formatDistance(double.nan), '距您 --');
      expect(CampusLocationService.formatDistance(double.infinity), '距您 --');
    });

    test('CampusLocationService MethodChannel 契约与异常边界', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('sgu_box/campus_location');
      final prevPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      try {
        const service = CampusLocationService();
        Object? mockLocationResult;
        PlatformException? mockError;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'hasLocationPermission') return true;
          if (call.method == 'getCurrentLocation') {
            if (mockError != null) throw mockError;
            return mockLocationResult;
          }
          return null;
        });

        expect(await service.hasPermission(), isTrue);

        // 1. 正常坐标返回并纠偏
        mockLocationResult = <String, dynamic>{
          'lat': 24.7736,
          'lng': 113.6716,
          'accuracy': 18.0,
          'timestampMs': 1700000000000,
        };
        final fix = await service.fetchCurrentLocation();
        expect(fix.location.latitude - 24.7736, inInclusiveRange(-0.0032, -0.0025));
        expect(fix.accuracyMeters, 18.0);

        // 2. 越界坐标拦截为 INVALID_COORDS，不抛未捕获 ArgumentError
        mockLocationResult = <String, dynamic>{'lat': 91.0, 'lng': 113.67};
        await expectLater(
          service.fetchCurrentLocation(),
          throwsA(
            isA<CampusLocationException>()
                .having((e) => e.code, 'code', 'INVALID_COORDS'),
          ),
        );

        // 3. 空结果映射为 EMPTY_RESULT
        mockLocationResult = null;
        await expectLater(
          service.fetchCurrentLocation(),
          throwsA(
            isA<CampusLocationException>()
                .having((e) => e.code, 'code', 'EMPTY_RESULT'),
          ),
        );

        // 4. PlatformException 错误码与文案透传
        mockError = PlatformException(
          code: 'LOCATION_DISABLED',
          message: '请先开启系统定位服务',
        );
        await expectLater(
          service.fetchCurrentLocation(),
          throwsA(
            isA<CampusLocationException>()
                .having((e) => e.code, 'code', 'LOCATION_DISABLED')
                .having((e) => e.message, 'message', '请先开启系统定位服务'),
          ),
        );
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = prevPlatform;
      }
    });

    test('微信明文 URL Scheme 保留斜杠且拦截非法参数', () {
      final uri = LaunchService.buildWeChatMiniProgramUri(
        appId: 'wx1dd5a099f28e120d',
        path: 'pages/index/index',
      );
      expect(
        uri.toString(),
        'weixin://dl/business/?appid=wx1dd5a099f28e120d&path=pages/index/index',
      );
      expect(uri.toString().contains('%2F'), isFalse);

      expect(
        LaunchService.buildWeChatMiniProgramUri(
          appId: 'bad_id',
          path: 'pages/index/index',
        ),
        isNull,
      );
      expect(
        LaunchService.buildWeChatMiniProgramUri(
          appId: 'wx1dd5a099f28e120d',
          path: 'pages/index?evil=1',
        ),
        isNull,
      );
      expect(LaunchService.quzhiAlipayAppId, '2018090661238647');
      final pddIdUri = Uri.parse(LaunchService.pddIdentityCodeScheme);
      expect(pddIdUri.scheme, 'pinduoduo');
      expect(pddIdUri.host, 'com.xunmeng.pinduoduo');
      expect(pddIdUri.path, '/mdkd/package');
      expect(pddIdUri.queryParameters['tab'], 'ID_CODE');
      expect(pddIdUri.queryParameters['needs_login'], '1');
      expect(
        LaunchService.pddPackageScheme,
        'pinduoduo://com.xunmeng.pinduoduo/mdkd/package',
      );
    });
  });
}
