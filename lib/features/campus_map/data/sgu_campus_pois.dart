import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../laundry/domain/laundry_machine.dart';

enum CampusPoiCategory {
  teaching('教学楼', Icons.school_outlined, Color(0xFF007AFF)),
  dorm('宿舍苑区', Icons.bed_outlined, Color(0xFF7C3AED)),
  dining('食堂生活', Icons.restaurant_outlined, Color(0xFFD97706)),
  landmark('校园地标', Icons.account_balance_outlined, Color(0xFF0D9488));

  const CampusPoiCategory(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

@immutable
class CampusPoi {
  const CampusPoi({
    required this.id,
    required this.name,
    required this.category,
    required this.campus,
    required this.location,
    required this.desc,
    this.aliases = const [],
    this.laundryBuilding,
  });

  final String id;
  final String name;
  final CampusPoiCategory category;
  final LaundryCampus campus;
  final LatLng location;
  final String desc;
  final List<String> aliases;

  /// 若该地标关联 C+服务端宿舍洗衣房，点击可直接跳转到该苑区实时洗衣看板
  final String? laundryBuilding;

  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (name.toLowerCase().contains(q)) return true;
    if (desc.toLowerCase().contains(q)) return true;
    if (category.label.toLowerCase().contains(q)) return true;
    return aliases.any((a) => a.toLowerCase().contains(q));
  }
}

/// 韶关学院精选校园地图地标（GCJ-02 坐标系，与高德矢量/卫星底图对齐）
class SguCampusPois {
  SguCampusPois._();

  static const LatLng mainCampusCenter = LatLng(24.7735, 113.6742);
  static const LatLng huangtianbaCenter = LatLng(24.8045, 113.6109);

  static const List<CampusPoi> all = [
    // === 校园地标 ===
    CampusPoi(
      id: 'south_gate',
      name: '韶关学院主校门（大学路）',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7742, 113.6746),
      desc: '大学路 288 号主干道入口，公交与网约车主要上下客点',
      aliases: ['校门', '大门', '正门', '南门'],
    ),
    CampusPoi(
      id: 'admin_building',
      name: '行政楼 / 教务处',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7736, 113.6730),
      desc: '教务处（4楼）、学籍科、考试科与学校职能部门办公楼',
      aliases: ['教务处', '学籍科', '考试科'],
    ),
    CampusPoi(
      id: 'library',
      name: '图书馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7748, 113.6738),
      desc: '校本部中心地标，自习阅览、电子文献与图书借阅',
      aliases: ['自习室', '借书'],
    ),
    CampusPoi(
      id: 'gym',
      name: '韶关大学体育馆 / 体操馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7760, 113.6748),
      desc: '室内体育馆、体操馆、羽毛球/篮球场与田径跑道',
      aliases: ['操场', '运动场', '跑道', '体育馆'],
    ),

    // === 教学楼 ===
    CampusPoi(
      id: 'tech_building',
      name: '科技楼 / 教研区',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7731, 113.6758),
      desc: '公共基础课、计算机与理工实验核心教学楼群',
      aliases: ['科技楼A', '科技楼B', '科技楼C', '机房'],
    ),
    CampusPoi(
      id: 'houde_building',
      name: '南区教学楼群（厚德/求真）',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7728, 113.6736),
      desc: '南区 2 号教学楼及通识、专业课程主要教学楼',
      aliases: ['教学楼', '南区2号', '厚德楼', '求真楼'],
    ),
    CampusPoi(
      id: 'bowen_building',
      name: '土木 / 音乐与实验楼群',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7746, 113.6716),
      desc: '土木工程学院、音乐学院与西区综合实验教学楼',
      aliases: ['实验楼', '文科楼', '博文楼', '音乐学院'],
    ),

    // === 食堂与生活 ===
    CampusPoi(
      id: 'canteen_1',
      name: '中心饭堂 / 生活区',
      category: CampusPoiCategory.dining,
      campus: LaundryCampus.main,
      location: LatLng(24.7752, 113.6762),
      desc: '校本部主要学生食堂与周边便利店、校园商业街',
      aliases: ['一饭', '食堂', '饭堂'],
    ),
    CampusPoi(
      id: 'canteen_2',
      name: '华泰苑球场 / 西区生活区',
      category: CampusPoiCategory.dining,
      campus: LaundryCampus.main,
      location: LatLng(24.7736, 113.6718),
      desc: '华泰苑网球场、西区饭堂与菜鸟/兔喜/多多买菜快递驿站',
      aliases: ['二饭', '三饭', '快递', '驿站', '菜鸟', '华泰苑'],
    ),

    // === 核心宿舍苑区（支持一键联动实时洗衣看板）===
    CampusPoi(
      id: 'dorm_zizhu',
      name: '紫竹苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7715, 113.6740),
      desc: '校本部学生公寓苑区，配备实时在线洗衣房',
      aliases: ['紫竹'],
      laundryBuilding: '紫竹苑',
    ),
    CampusPoi(
      id: 'dorm_danfeng',
      name: '丹竹苑 / 丹枫苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7703, 113.6730),
      desc: '南区学生宿舍苑区，配备实时在线洗衣/烘干机',
      aliases: ['丹竹', '丹枫', '丹桂'],
      laundryBuilding: '丹枫苑',
    ),
    CampusPoi(
      id: 'dorm_bigui',
      name: '碧桂苑 / 碧桃苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7702, 113.6760),
      desc: '东南侧学生宿舍片区，配备在线洗衣房',
      aliases: ['碧桂', '碧桃', '紫薇'],
      laundryBuilding: '碧桂苑',
    ),
    CampusPoi(
      id: 'dorm_dingxiang',
      name: '丁香苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7764, 113.6772),
      desc: '含 A/C/E 等楼栋，配备洗衣机、烘干机与洗鞋机',
      aliases: ['丁香', '宿舍'],
      laundryBuilding: '丁香苑',
    ),
    CampusPoi(
      id: 'dorm_xiangzhang',
      name: '香樟苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7746, 113.6776),
      desc: '含 37 栋、41 栋等学生公寓，配备多台洗衣/烘干机',
      aliases: ['香樟'],
      laundryBuilding: '香樟苑',
    ),
    CampusPoi(
      id: 'dorm_wutong',
      name: '梧桐苑 / 紫薇苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.7720, 113.6710),
      desc: '西侧学生公寓片区，紫薇苑 1 楼配有洗鞋机',
      aliases: ['梧桐', '紫薇', '海棠'],
      laundryBuilding: '紫薇苑',
    ),

    // === 黄田坝校区 ===
    CampusPoi(
      id: 'huangtianba_campus',
      name: '黄田坝校区（6/9/10/12栋）',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.huangtianba,
      location: LatLng(24.8045, 113.6109),
      desc: '韶关学院黄田坝校区，含 6/9/10/12 栋学生公寓与独立洗衣房',
      aliases: ['黄田坝', '分校区'],
      laundryBuilding: '黄田坝',
    ),
  ];

  static List<CampusPoi> filter({
    CampusPoiCategory? category,
    String query = '',
  }) {
    return all.where((poi) {
      if (category != null && poi.category != category) return false;
      return poi.matchesQuery(query);
    }).toList(growable: false);
  }
}
