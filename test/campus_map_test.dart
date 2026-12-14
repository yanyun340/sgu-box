import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/core/services/launch_service.dart';
import 'package:sgu_box/features/campus_guide/data/sgu_campus_guide_data.dart';
import 'package:sgu_box/features/campus_map/data/cached_tile_provider.dart';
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
      expect(zoomedIn.length, SguCampusPois.all.length);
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
