import 'dart:async';
import 'dart:io';
import 'dart:math' show Point;
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sgu_box/core/motion/app_page_transitions.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/core/theme/app_theme.dart';
import 'package:sgu_box/core/widgets/liquid_glass.dart';
import 'package:sgu_box/features/campus_guide/data/sgu_campus_guide_data.dart';
import 'package:sgu_box/features/campus_map/data/cached_tile_provider.dart';
import 'package:sgu_box/features/campus_map/data/campus_location_service.dart';
import 'package:sgu_box/features/campus_map/data/sgu_campus_pois.dart';
import 'package:sgu_box/features/campus_map/presentation/campus_map_page.dart';
import 'package:sgu_box/features/laundry/domain/laundry_machine.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_live_service.dart';
import 'package:sgu_box/features/shuttle/presentation/live_shuttle_marker.dart';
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
        expect(poi.location.longitude, inInclusiveRange(113.55, 113.72));
      }
    });

    test('多校区（黄田坝 / 韩家山 / 十里亭）坐标纠偏、楼栋检索与洗衣房联动', () {
      // 黄田坝中心与洗衣房坐标均纠偏至惠民北路 64 号真实位置（非韩家山）
      expect(SguCampusPois.huangtianbaCenter.latitude, inInclusiveRange(24.811, 24.814));
      expect(SguCampusPois.huangtianbaCenter.longitude, inInclusiveRange(113.589, 113.592));
      expect(LaundryCampus.huangtianba.lat, inInclusiveRange(24.811, 24.814));
      expect(LaundryCampus.huangtianba.lng, inInclusiveRange(113.589, 113.592));

      // 黄田坝 4 栋学生公寓均精准定位并关联黄田坝洗衣房
      for (final dormId in [
        'htb_dorm_6',
        'htb_dorm_9',
        'htb_dorm_10',
        'htb_dorm_12',
      ]) {
        final poi = SguCampusPois.all.firstWhere((p) => p.id == dormId);
        expect(poi.campus, MapCampus.huangtianba);
        expect(poi.campus.laundryCampus, LaundryCampus.huangtianba);
        expect(poi.laundryBuilding, '黄田坝');
        expect(poi.location.latitude, inInclusiveRange(24.811, 24.814));
        expect(poi.location.longitude, inInclusiveRange(113.589, 113.592));
      }

      // 黄田坝校门、球场、继续教育学院、快递点、实景楼栋与按需便民设施均可检索
      for (final keyword in [
        '黄田坝校区西门',
        '黄田坝校区篮球场',
        '黄田坝校区东北门',
        '继续教育学院',
        '黄田坝快递',
        '圆通快递',
        '黄田坝1栋',
        '黄田坝5栋',
        '黄田坝8栋',
        '黄田坝14栋',
        '黄田坝15栋',
        '黄田坝卫生间',
        '黄田坝停车场',
      ]) {
        expect(
          SguCampusPois.filter(query: keyword)
              .any((p) => p.campus == MapCampus.huangtianba),
          isTrue,
          reason: '应能搜索到黄田坝地标: $keyword',
        );
      }
      expect(
        SguCampusPois.all
            .firstWhere((p) => p.id == 'htb_express_yto')
            .isExpressPoint,
        isTrue,
      );

      // 韩家山校区（大学路 26 号）与十里亭校区（支持「十里坪」容错搜索）
      expect(
        SguCampusPois.filter(query: '韩家山')
            .any((p) => p.id == 'hanjiashan_campus'),
        isTrue,
      );
      expect(
        SguCampusPois.filter(query: '大学路26号')
            .any((p) => p.campus == MapCampus.hanjiashan),
        isTrue,
      );
      expect(MapCampus.hanjiashan.laundryCampus, isNull);

      for (final keyword in ['十里亭', '十里坪', '前进路48号', '韶关医学院']) {
        expect(
          SguCampusPois.filter(query: keyword)
              .any((p) => p.campus == MapCampus.shiliting),
          isTrue,
          reason: '应能搜索到十里亭校区地标: $keyword',
        );
      }
      expect(MapCampus.shiliting.laundryCampus, isNull);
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

  group('校园地图 120fps 渲染性能契约测试', () {
    Future<Uint8List> buildTestPngBytes({int size = 4}) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
        Paint()..color = const Color(0xFF007AFF),
      );
      final image = await recorder.endRecording().toImage(size, size);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return byteData!.buffer.asUint8List();
    }

    MapCamera fakeCamera(double zoom) => MapCamera(
          crs: const Epsg3857(),
          center: SguCampusPois.mainCampusCenter,
          zoom: zoom,
          rotation: 0,
          nonRotatedSize: const Point<double>(390, 844),
        );

    TileUpdateEvent moveEvent(double zoom) => TileUpdateEvent(
          mapEvent: MapEventMove(
            oldCamera: fakeCamera(zoom),
            camera: fakeCamera(zoom + 0.1),
            source: MapEventSource.onDrag,
          ),
        );

    TileUpdateEvent tapEvent() => TileUpdateEvent(
          mapEvent: MapEventTap(
            tapPosition: SguCampusPois.mainCampusCenter,
            camera: fakeCamera(15.5),
            source: MapEventSource.tap,
          ),
        );

    testWidgets('createThrottledTileUpdateTransformer 过滤 tap、节流补发尾事件并在 onDone/onCancel 清理', (tester) async {
      // 1. 过滤 tap + 节流窗口合并 + 尾事件补发
      final ctrl = StreamController<TileUpdateEvent>();
      final received = <TileUpdateEvent>[];
      var done = false;
      ctrl.stream
          .transform(
            createThrottledTileUpdateTransformer(const Duration(milliseconds: 40)),
          )
          .listen(received.add, onDone: () => done = true);

      ctrl.add(tapEvent());
      await tester.pump();
      expect(received, isEmpty);

      final e1 = moveEvent(15.0);
      final e2 = moveEvent(15.2);
      final e3 = moveEvent(15.4);
      ctrl
        ..add(e1)
        ..add(e2)
        ..add(e3);
      await tester.pump();
      expect(received, [e1]);

      await tester.pump(const Duration(milliseconds: 40));
      expect(received, [e1, e3]);
      await tester.pump(const Duration(milliseconds: 40));

      // 2. onDone 时补发窗口内最后一个尾事件
      final e4 = moveEvent(15.6);
      final e5 = moveEvent(15.8);
      ctrl
        ..add(e4)
        ..add(e5);
      unawaited(ctrl.close());
      await tester.pump();
      expect(done, isTrue);
      expect(received, [e1, e3, e4, e5]);

      // 3. onCancel 立即停止后续尾事件推送
      final ctrl2 = StreamController<TileUpdateEvent>();
      final received2 = <TileUpdateEvent>[];
      final sub2 = ctrl2.stream
          .transform(
            createThrottledTileUpdateTransformer(const Duration(milliseconds: 40)),
          )
          .listen(received2.add);
      ctrl2
        ..add(moveEvent(15.0))
        ..add(moveEvent(15.5));
      await tester.pump();
      unawaited(sub2.cancel());
      await tester.pump(const Duration(milliseconds: 60));
      expect(received2.length, 1);
      unawaited(ctrl2.close());
      await tester.pump();
    });

    test('CachedDiskTileProvider 在途取消触发 CancelToken、驱逐缓存，且共享监听不断流、脏数据不落盘', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final validPng = await buildTestPngBytes(size: 4);
      final tempDir = await Directory.systemTemp.createTemp('sgu_tile_test_');
      addTearDown(() async {
        // 等待异步落盘句柄关闭后再清理临时目录（避免 Windows 文件占用竞态）
        await Future<void>.delayed(const Duration(milliseconds: 60));
        try {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      });

      // 场景 1：在途取消（无其他监听者）应取消 Dio CancelToken、返回 1x1 透明图并允许二次加载恢复
      var cancelTokenCancelled = false;
      var requestCount = 0;
      final firstRequestStarted = Completer<void>();
      final dio1 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requestCount++;
              if (requestCount == 1) {
                if (!firstRequestStarted.isCompleted) {
                  firstRequestStarted.complete();
                }
                options.cancelToken?.whenCancel.then((err) {
                  cancelTokenCancelled = true;
                  handler.reject(err);
                });
                return;
              }
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: validPng,
                ),
              );
            },
          ),
        );

      final provider1 = CachedDiskTileProvider(
        layerKey: 'cancel_test',
        dio: dio1,
        cacheDirResolver: () async => tempDir.path,
      );
      expect(provider1.supportsCancelLoading, isTrue);

      final tileOptions1 = TileLayer(
        urlTemplate: 'https://tile.example.com/cancel/{z}/{x}/{y}.png',
        tileProvider: provider1,
      );
      const coords = TileCoordinates(53461, 28109, 16);
      final cancelCompleter = Completer<void>();
      final img1 = provider1.getImageWithCancelLoadingSupport(
        coords,
        tileOptions1,
        cancelCompleter.future,
      );
      final stream1 = img1.resolve(ImageConfiguration.empty);
      final listener1 = ImageStreamListener((_, __) {});
      stream1.addListener(listener1);
      await firstRequestStarted.future.timeout(const Duration(seconds: 3));
      stream1.removeListener(listener1);
      cancelCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(cancelTokenCancelled, isTrue);

      // 二次加载同一 URL 应重新走网络并收到 4x4 真实瓦片
      final img1Retry = provider1.getImageWithCancelLoadingSupport(
        coords,
        tileOptions1,
        Completer<void>().future,
      );
      final retryInfo = Completer<ImageInfo>();
      final retryStream = img1Retry.resolve(ImageConfiguration.empty);
      final retryListener = ImageStreamListener(
        (info, _) {
          if (!retryInfo.isCompleted) retryInfo.complete(info);
        },
        onError: (err, st) {
          if (!retryInfo.isCompleted) retryInfo.completeError(err, st);
        },
      );
      retryStream.addListener(retryListener);
      try {
        final info = await retryInfo.future.timeout(const Duration(seconds: 3));
        expect(info.image.width, 4);
        expect(info.image.height, 4);
        expect(requestCount, 2);
      } finally {
        retryStream.removeListener(retryListener);
      }

      // 场景 2：共享监听防白块（#1 取消时 #2 仍在监听，必须继续交付 4x4 真实瓦片）
      final releaseShared = Completer<void>();
      final sharedStarted = Completer<void>();
      final dio2 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (!sharedStarted.isCompleted) sharedStarted.complete();
              releaseShared.future.then((_) {
                handler.resolve(
                  Response<List<int>>(
                    requestOptions: options,
                    statusCode: 200,
                    data: validPng,
                  ),
                );
              });
            },
          ),
        );
      final provider2 = CachedDiskTileProvider(
        layerKey: 'shared_test',
        dio: dio2,
        cacheDirResolver: () async => tempDir.path,
      );
      final tileOptions2 = TileLayer(
        urlTemplate: 'https://tile.example.com/shared/{z}/{x}/{y}.png',
        tileProvider: provider2,
      );
      final cancelFirst = Completer<void>();
      final shared1 = provider2.getImageWithCancelLoadingSupport(
        coords,
        tileOptions2,
        cancelFirst.future,
      );
      final shared2 = provider2.getImageWithCancelLoadingSupport(
        coords,
        tileOptions2,
        Completer<void>().future,
      );
      final s1 = shared1.resolve(ImageConfiguration.empty);
      final s2 = shared2.resolve(ImageConfiguration.empty);
      final l1 = ImageStreamListener((_, __) {});
      final got2 = Completer<ImageInfo>();
      final l2 = ImageStreamListener(
        (info, _) {
          if (!got2.isCompleted) got2.complete(info);
        },
        onError: (err, st) {
          if (!got2.isCompleted) got2.completeError(err, st);
        },
      );
      s1.addListener(l1);
      s2.addListener(l2);
      await sharedStarted.future.timeout(const Duration(seconds: 3));
      s1.removeListener(l1);
      cancelFirst.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      releaseShared.complete();
      try {
        final info = await got2.future.timeout(const Duration(seconds: 3));
        expect(info.image.width, 4);
        expect(info.image.height, 4);
      } finally {
        s2.removeListener(l2);
      }

      // 场景 3：校园网认证页等损坏响应不得落盘，且不卡死后续重试
      var corruptCalls = 0;
      final dio3 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              corruptCalls++;
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: corruptCalls == 1
                      ? ('<html><body>campus portal login page padding' * 3)
                          .codeUnits
                      : validPng,
                ),
              );
            },
          ),
        );
      final provider3 = CachedDiskTileProvider(
        layerKey: 'corrupt_test',
        dio: dio3,
        cacheDirResolver: () async => tempDir.path,
      );
      final tileOptions3 = TileLayer(
        urlTemplate: 'https://tile.example.com/corrupt/{z}/{x}/{y}.png',
        tileProvider: provider3,
      );
      final badImg = provider3.getImageWithCancelLoadingSupport(
        coords,
        tileOptions3,
        Completer<void>().future,
      );
      final badErr = Completer<Object>();
      final badStream = badImg.resolve(ImageConfiguration.empty);
      final badListener = ImageStreamListener(
        (_, __) {},
        onError: (err, _) {
          if (!badErr.isCompleted) badErr.complete(err);
        },
      );
      badStream.addListener(badListener);
      try {
        await badErr.future.timeout(const Duration(seconds: 3));
      } finally {
        badStream.removeListener(badListener);
      }
      final corruptFile = File(
        '${tempDir.path}${Platform.pathSeparator}${CachedDiskTileProvider.safeTileFileName('corrupt_test', coords)}',
      );
      expect(await corruptFile.exists(), isFalse);

      // 坏响应被驱逐后，二次重试能成功解码 4x4 瓦片
      final recoverImg = provider3.getImageWithCancelLoadingSupport(
        coords,
        tileOptions3,
        Completer<void>().future,
      );
      final recoverInfo = Completer<ImageInfo>();
      final recoverStream = recoverImg.resolve(ImageConfiguration.empty);
      final recoverListener = ImageStreamListener(
        (info, _) {
          if (!recoverInfo.isCompleted) recoverInfo.complete(info);
        },
        onError: (err, st) {
          if (!recoverInfo.isCompleted) recoverInfo.completeError(err, st);
        },
      );
      recoverStream.addListener(recoverListener);
      try {
        final info =
            await recoverInfo.future.timeout(const Duration(seconds: 3));
        expect(info.image.width, 4);
        expect(corruptCalls, 2);
      } finally {
        recoverStream.removeListener(recoverListener);
      }

      // 场景 4：命中内存 ImageCache 的瓦片滑出裁剪后不得被误驱逐，三次加载零网络/零磁盘重读
      final cacheHitCancel = Completer<void>();
      final cachedImg = provider3.getImageWithCancelLoadingSupport(
        coords,
        tileOptions3,
        cacheHitCancel.future,
      );
      final hitInfo = Completer<ImageInfo>();
      final hitStream = cachedImg.resolve(ImageConfiguration.empty);
      final hitListener = ImageStreamListener(
        (info, _) {
          if (!hitInfo.isCompleted) hitInfo.complete(info);
        },
        onError: (err, st) {
          if (!hitInfo.isCompleted) hitInfo.completeError(err, st);
        },
      );
      hitStream.addListener(hitListener);
      try {
        final info = await hitInfo.future.timeout(const Duration(seconds: 3));
        expect(info.image.width, 4);
      } finally {
        hitStream.removeListener(hitListener);
      }
      // 模拟瓦片滑出视野触发 cancelLoading
      cacheHitCancel.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(PaintingBinding.instance.imageCache.containsKey(cachedImg), isTrue);

      // 删除磁盘文件后再次请求，验证仍直接命中内存 ImageCache 且未触发网络
      if (await corruptFile.exists()) {
        await corruptFile.delete();
      }
      final thirdImg = provider3.getImageWithCancelLoadingSupport(
        coords,
        tileOptions3,
        Completer<void>().future,
      );
      final thirdInfo = Completer<ImageInfo>();
      final thirdStream = thirdImg.resolve(ImageConfiguration.empty);
      final thirdListener = ImageStreamListener(
        (info, _) {
          if (!thirdInfo.isCompleted) thirdInfo.complete(info);
        },
        onError: (err, st) {
          if (!thirdInfo.isCompleted) thirdInfo.completeError(err, st);
        },
      );
      thirdStream.addListener(thirdListener);
      try {
        final info = await thirdInfo.future.timeout(const Duration(seconds: 3));
        expect(info.image.width, 4);
        expect(corruptCalls, 2);
      } finally {
        thirdStream.removeListener(thirdListener);
      }
    });

    testWidgets('CampusMapPage 严格限制模糊数、瓦片缓冲、缩放三档缓存失效与节流 Timer 卸载清理', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(390, 844),
                disableAnimations: true,
              ),
              child: CampusMapPage(),
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. 全页动态地图上方仅保留顶部搜索栏 1 处轻量 BackdropFilter
      expect(find.byType(BackdropFilter), findsOneWidget);

      // 2. 矢量底图瓦片缓冲控制在安全阈值内并关闭逐片淡入动画、带稳定 Key
      final vectorLayer = tester.widget<TileLayer>(find.byType(TileLayer));
      expect(vectorLayer.key, const ValueKey<String>('tile_vector'));
      expect(vectorLayer.panBuffer, lessThanOrEqualTo(1));
      expect(vectorLayer.keepBuffer, lessThanOrEqualTo(2));
      expect(vectorLayer.tileDisplay, isA<InstantaneousTileDisplay>());

      // 3. POI Marker 全部带稳定 ValueKey 且外层由 RepaintBoundary 隔离，无常驻 AnimatedScale
      final initialMarkers =
          tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers;
      expect(initialMarkers, isNotEmpty);
      expect(
        initialMarkers.every((m) => m.key is ValueKey<String>),
        isTrue,
      );
      expect(
        initialMarkers.every((m) => m.child is RepaintBoundary),
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byType(MarkerLayer),
          matching: find.byType(AnimatedScale),
        ),
        findsNothing,
      );

      // 4. 缩放跨 14.0 档位（15.5 -> 13.5 -> 15.5）后 Marker 缓存必须恢复显示
      await tester.tap(find.byIcon(Icons.remove_rounded));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.remove_rounded));
      await tester.pump();
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers,
        isEmpty,
      );
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.length,
        initialMarkers.length,
      );

      // 5. 切换卫星图层时，卫星底图 panBuffer<=1、路网叠加层 panBuffer==0 且 keepBuffer<=1
      await tester.tap(find.text('卫星'));
      await tester.pump();
      final satLayers =
          tester.widgetList<TileLayer>(find.byType(TileLayer)).toList();
      expect(satLayers.length, 2);
      expect(satLayers[0].key, const ValueKey<String>('tile_satellite'));
      expect(satLayers[0].panBuffer, lessThanOrEqualTo(1));
      expect(satLayers[0].keepBuffer, lessThanOrEqualTo(2));
      expect(satLayers[1].key, const ValueKey<String>('tile_road_overlay'));
      expect(satLayers[1].panBuffer, 0);
      expect(satLayers[1].keepBuffer, lessThanOrEqualTo(1));

      // 6. 触发一次缩放激活 80ms 节流 Timer 后立刻卸载页面，确认 onCancel 无悬挂计时器泄漏
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('ShuttlePage 与选中态 LiveShuttleMarker 在大字号缩放下零溢出且符合性能契约', (tester) async {
      final bus = LiveShuttleBus(
        busId: 'bus_1',
        busCode: '01号小白',
        location: ShuttleStop.stops.first.location,
        directionDeg: 45,
        timestampMs: 1700000000000,
        receivedAt: DateTime(2026, 12, 24, 12, 0),
        fromRetained: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              textScaler: TextScaler.linear(1.4),
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 82,
                  height: 58,
                  child: LiveShuttleMarker(bus: bus, selected: true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              textScaler: TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: ShuttlePage(autoStartLiveService: false),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(BackdropFilter), findsOneWidget);

      final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
      expect(tileLayer.panBuffer, lessThanOrEqualTo(1));
      expect(tileLayer.keepBuffer, lessThanOrEqualTo(2));
      expect(tileLayer.tileDisplay, isA<InstantaneousTileDisplay>());

      final stopMarkers =
          tester.widgetList<MarkerLayer>(find.byType(MarkerLayer)).first.markers;
      expect(stopMarkers.length, ShuttleStop.stops.length);
      expect(stopMarkers.every((m) => m.key is ValueKey<String>), isTrue);
      expect(stopMarkers.every((m) => m.child is RepaintBoundary), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('经由全局路由进入校园地图时豁免活态 GLSL 背板且关闭浮层棱镜追光', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            navigatorKey: navKey,
            theme: AppTheme.light().copyWith(
              pageTransitionsTheme: const PageTransitionsTheme(
                builders: {
                  TargetPlatform.android: AppParallaxPageTransitionsBuilder(),
                  TargetPlatform.iOS: AppParallaxPageTransitionsBuilder(),
                  TargetPlatform.windows: AppParallaxPageTransitionsBuilder(),
                  TargetPlatform.macOS: AppParallaxPageTransitionsBuilder(),
                  TargetPlatform.linux: AppParallaxPageTransitionsBuilder(),
                },
              ),
            ),
            routes: {
              '/': (_) => const LiquidGlassAmbientBackdrop(
                    forcePaint: true,
                    child: Scaffold(body: Text('RootShell')),
                  ),
              '/campus-map': (_) => const MediaQuery(
                    data: MediaQueryData(
                      size: Size(390, 844),
                      disableAnimations: true,
                    ),
                    child: CampusMapPage(),
                  ),
            },
          ),
        ),
      );
      await tester.pump();

      navKey.currentState!.pushNamed('/campus-map');
      await tester.pumpAndSettle();

      // 地图路由豁免外层 LiquidGlassAmbientBackdrop（不额外挂载全屏 30fps Shader）
      expect(
        find.ancestor(
          of: find.byType(CampusMapPage),
          matching: find.byType(LiquidGlassAmbientBackdrop),
        ),
        findsNothing,
      );
      // 地图页内所有 LiquidGlassSurface 均关闭 120Hz 棱镜追光
      final mapSurfaces = tester.widgetList<LiquidGlassSurface>(
        find.descendant(
          of: find.byType(CampusMapPage),
          matching: find.byType(LiquidGlassSurface),
        ),
      );
      expect(mapSurfaces, isNotEmpty);
      expect(mapSurfaces.every((s) => !s.enablePrismTrack), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('多校区悬浮选择器可切换黄田坝与十里亭且不增加 BackdropFilter', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(390, 844),
                disableAnimations: true,
              ),
              child: CampusMapPage(),
            ),
          ),
        ),
      );
      await tester.pump();

      final toggle = find.byKey(const ValueKey<String>('campus_picker_toggle'));
      expect(toggle, findsOneWidget);
      expect(
        find.descendant(of: toggle, matching: find.text('本校区')),
        findsOneWidget,
      );

      // 展开多校区选择面板：4 个校区全部可见，且全页仍严格只有 1 处 BackdropFilter
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('campus_picker_popover')),
        findsOneWidget,
      );
      for (final campus in MapCampus.values) {
        expect(
          find.byKey(ValueKey<String>('campus_option_${campus.id}')),
          findsOneWidget,
        );
      }
      expect(find.byType(BackdropFilter), findsOneWidget);

      // 切换至黄田坝校区：面板自动收起，按钮更新为「黄田坝」，detail 档位展开宿舍楼标
      await tester.tap(
        find.byKey(const ValueKey<String>('campus_option_huangtianba')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('campus_picker_popover')),
        findsNothing,
      );
      expect(
        find.descendant(of: toggle, matching: find.text('黄田坝')),
        findsOneWidget,
      );
      final htbMarkers =
          tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers;
      expect(
        htbMarkers.any((m) => m.key == const ValueKey<String>('poi_htb_dorm_10')),
        isTrue,
      );

      // 再切换至十里亭校区
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('campus_option_shiliting')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: toggle, matching: find.text('十里亭')),
        findsOneWidget,
      );
      final sltMarkers =
          tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers;
      expect(
        sltMarkers.any(
          (m) => m.key == const ValueKey<String>('poi_shiliting_campus'),
        ),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
