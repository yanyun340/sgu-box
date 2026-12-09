import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/campus_guide/data/sgu_campus_guide_data.dart';
import 'package:sgu_box/features/campus_map/data/cached_tile_provider.dart';
import 'package:sgu_box/features/campus_map/data/sgu_campus_pois.dart';
import 'package:sgu_box/features/shuttle/presentation/shuttle_page.dart';

void main() {
  group('SguCampusPois 校园地图数据与筛选测试', () {
    test('全部地标坐标落在韶关学院合理经纬度范围内', () {
      expect(SguCampusPois.all, isNotEmpty);
      for (final poi in SguCampusPois.all) {
        expect(poi.name, isNotEmpty);
        expect(poi.location.latitude, inInclusiveRange(24.75, 24.85));
        expect(poi.location.longitude, inInclusiveRange(113.58, 113.72));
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
      expect(printers, isNotEmpty);
    });
  });
}
