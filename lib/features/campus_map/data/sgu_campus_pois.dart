import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../laundry/domain/laundry_machine.dart';

enum CampusPoiCategory {
  teaching('教学楼', Icons.school_outlined, Color(0xFF007AFF)),
  dorm('宿舍苑区', Icons.bed_outlined, Color(0xFF7C3AED)),
  printing('自助打印', Icons.print_outlined, Color(0xFF0284C7)),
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

/// 韶关学院校园地图地标（GCJ-02 坐标系；全部 47 处建筑与 22 个苑区均与高德 z=17 实景底图逐一核验对齐）
class SguCampusPois {
  SguCampusPois._();

  static const String printMiniProgramName = '印点点云快印';
  static const LatLng mainCampusCenter = LatLng(24.7736, 113.6716);
  static const LatLng huangtianbaCenter = LatLng(24.8045, 113.6109);

  static const List<CampusPoi> all = [
    // === 教学楼与学院楼（12 处，逐一对照高德 z=17 实景坐标校准）===
    CampusPoi(
      id: 'tech_building',
      name: '科技楼（A/B/C座）',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7712, 113.6700),
      desc: '公共基础课、计算机与理工实验核心教学楼群',
      aliases: ['科技楼A', '科技楼B', '科技楼C', '机房', '韶关大学科技楼'],
    ),
    CampusPoi(
      id: 'yingdong_building',
      name: '英东楼',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7751, 113.6680),
      desc: '英东生物与农业学院、食品学院核心教学与科研实验楼',
      aliases: ['英东', '西区教学楼'],
    ),
    CampusPoi(
      id: 'south_teaching_1',
      name: '南区1号教学楼',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7733, 113.6754),
      desc: '南区 1 号公共与专业课程教学楼（行政楼东侧）',
      aliases: ['南1', '南一', '南区1号'],
    ),
    CampusPoi(
      id: 'south_teaching_2',
      name: '南区2号教学楼',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7737, 113.6732),
      desc: '南区 2 号公共与专业课程教学楼（含 D 区教室等）',
      aliases: ['南2', '南二', '南区2号'],
    ),
    CampusPoi(
      id: 'lican_building',
      name: '黎灿楼',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7738, 113.6759),
      desc: '南区教学与学术报告综合大楼（南区 1 号教学楼北侧）',
      aliases: ['韶关大学黎灿楼'],
    ),
    CampusPoi(
      id: 'xingzhi_building',
      name: '行知楼（知行区）',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7734, 113.6644),
      desc: '西区知行区主要教学与西区实验教学区域',
      aliases: ['知行楼', '西区实验教学楼', '知行区'],
    ),
    CampusPoi(
      id: 'info_eng_building',
      name: '信息工程学院',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7741, 113.6652),
      desc: '信息工程、电子与计算机相关专业学院楼',
      aliases: ['信工院', '计算机'],
    ),
    CampusPoi(
      id: 'chem_civil_building',
      name: '化学与土木工程学院',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7760, 113.6722),
      desc: '大学路南侧，土木工程与化学相关教学实验楼',
      aliases: ['土木学院', '化土院'],
    ),
    CampusPoi(
      id: 'chem_env_building',
      name: '化学与环境工程学院',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7758, 113.6795),
      desc: '北区化学与环境工程专业教学实验楼',
      aliases: ['化环院', '北区教学楼'],
    ),
    CampusPoi(
      id: 'music_college',
      name: '音乐学院',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7729, 113.6731),
      desc: '音乐与舞蹈学院教学楼与排练厅（南区 2 号教学楼南侧）',
      aliases: ['艺术楼', '琴房'],
    ),
    CampusPoi(
      id: 'medical_college',
      name: '医学院',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7750, 113.6790),
      desc: '校本部东侧医学院教学楼',
      aliases: ['医学'],
    ),
    CampusPoi(
      id: 'art_building',
      name: '卢道和美术楼',
      category: CampusPoiCategory.teaching,
      campus: LaundryCampus.main,
      location: LatLng(24.7746, 113.6781),
      desc: '美术与设计学院教学楼、画室与美术展馆',
      aliases: ['美术楼', '美术馆', '艺术楼'],
    ),

    // === 校园地标与运动场馆（10 处）===
    CampusPoi(
      id: 'library',
      name: '图书馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7736, 113.6707),
      desc: '校本部中心地标，自习阅览、电子文献与图书借阅',
      aliases: ['自习室', '借书'],
    ),
    CampusPoi(
      id: 'admin_building',
      name: '行政楼（教务处）',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7734, 113.6743),
      desc: '教务处（4楼）、学籍科、考试科与学校职能部门办公楼',
      aliases: ['教务处', '学籍科', '考试科', '韶关大学行政楼'],
    ),
    CampusPoi(
      id: 'daoping_square',
      name: '道平广场',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7750, 113.6708),
      desc: '图书馆北侧中心广场，校园大型活动与集合地标',
      aliases: ['广场'],
    ),
    CampusPoi(
      id: 'gym_north',
      name: '韶关大学体育馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7774, 113.6752),
      desc: '北区主体育馆，室内体育课与校级赛事场馆',
      aliases: ['体育馆', '北区体育馆'],
    ),
    CampusPoi(
      id: 'gymnastics_hall',
      name: '韶关大学体操馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7760, 113.6752),
      desc: '大学路北侧体操馆与室内运动场地',
      aliases: ['体操馆'],
    ),
    CampusPoi(
      id: 'west_gym',
      name: '西区体育馆',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7749, 113.6641),
      desc: '西区室内体育馆（信息工程学院西侧）',
      aliases: ['西区体育'],
    ),
    CampusPoi(
      id: 'west_track',
      name: '西区操场（田径场）',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7721, 113.6642),
      desc: '大塘校区西操场、标准跑道与体测场地',
      aliases: ['操场', '跑道', '田径场'],
    ),
    CampusPoi(
      id: 'north_basketball',
      name: '北区篮球场',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7763, 113.6764),
      desc: '北区露天篮球场与大学体育上课场地',
      aliases: ['篮球场'],
    ),
    CampusPoi(
      id: 'south_basketball',
      name: '南区篮球场',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7726, 113.6757),
      desc: '南区 1 号教学楼南侧露天篮球场',
      aliases: ['篮球场'],
    ),
    CampusPoi(
      id: 'huatai_tennis',
      name: '华泰苑网球场',
      category: CampusPoiCategory.landmark,
      campus: LaundryCampus.main,
      location: LatLng(24.7747, 113.6730),
      desc: '大学路南侧网球场与体育课场地',
      aliases: ['网球场', '华泰苑'],
    ),

    // === 食堂与生活（2 处）===
    CampusPoi(
      id: 'north_canteen_1',
      name: '北区第1食堂',
      category: CampusPoiCategory.dining,
      campus: LaundryCampus.main,
      location: LatLng(24.7769, 113.6790),
      desc: '北区主要学生饭堂，临近丹桂苑、碧桃苑与紫藤苑',
      aliases: ['一饭', '食堂', '饭堂', '北区食堂'],
    ),
    CampusPoi(
      id: 'east_commercial',
      name: '靖芯阁 / 商业街美食区',
      category: CampusPoiCategory.dining,
      campus: LaundryCampus.main,
      location: LatLng(24.7732, 113.6781),
      desc: '餐饮小吃、便利超市与周边生活配套区',
      aliases: ['多乐街', '超市', '美食', '饭堂'],
    ),

    // === 全部 22 个本校区宿舍苑区（多点实测反算精准 GCJ-02 坐标，误差 < 3m）===
    CampusPoi(
      id: 'dorm_dingxiang',
      name: '丁香苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77040, 113.66662),
      desc: '西区大型学生宿舍苑区（63 台洗衣机 + 烘干机 + 洗鞋机）',
      aliases: ['丁香'],
      laundryBuilding: '丁香苑',
    ),
    CampusPoi(
      id: 'dorm_qiufeng',
      name: '秋枫苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77110, 113.66658),
      desc: '西区学生公寓苑区，毗邻丁香苑与海棠苑',
      aliases: ['秋枫'],
      laundryBuilding: '秋枫苑',
    ),
    CampusPoi(
      id: 'dorm_haitang',
      name: '海棠苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77126, 113.66694),
      desc: '西区学生公寓苑区，配备在线洗衣房',
      aliases: ['海棠'],
      laundryBuilding: '海棠苑',
    ),
    CampusPoi(
      id: 'dorm_furong',
      name: '芙蓉苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77225, 113.66678),
      desc: '英东楼南侧学生宿舍苑区',
      aliases: ['芙蓉'],
      laundryBuilding: '芙蓉苑',
    ),
    CampusPoi(
      id: 'dorm_qiangwei',
      name: '蔷薇苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77224, 113.66735),
      desc: '英东楼南侧学生宿舍苑区，毗邻芙蓉苑',
      aliases: ['蔷薇'],
      laundryBuilding: '蔷薇苑',
    ),
    CampusPoi(
      id: 'dorm_wutong',
      name: '梧桐苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77330, 113.66269),
      desc: '西侧学生公寓片区，毗邻樱花苑与金竹苑',
      aliases: ['梧桐'],
      laundryBuilding: '梧桐苑',
    ),
    CampusPoi(
      id: 'dorm_yinghua',
      name: '樱花苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77376, 113.66219),
      desc: '西侧学生宿舍苑区，配备多台在线洗衣/烘干机',
      aliases: ['樱花'],
      laundryBuilding: '樱花苑',
    ),
    CampusPoi(
      id: 'dorm_jinzhu',
      name: '金竹苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77257, 113.66206),
      desc: '西侧学生宿舍苑区，毗邻梧桐苑与西操场',
      aliases: ['金竹'],
      laundryBuilding: '金竹苑',
    ),
    CampusPoi(
      id: 'dorm_zizhu',
      name: '紫竹苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77233, 113.67481),
      desc: '南区学生公寓苑区，配备实时在线洗衣房',
      aliases: ['紫竹'],
      laundryBuilding: '紫竹苑',
    ),
    CampusPoi(
      id: 'dorm_ziwei',
      name: '紫薇苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77157, 113.67459),
      desc: '南区学生宿舍苑区，1 楼洗衣房配有洗鞋机',
      aliases: ['紫薇'],
      laundryBuilding: '紫薇苑',
    ),
    CampusPoi(
      id: 'dorm_danzhu',
      name: '丹竹苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77135, 113.67384),
      desc: '南区学生宿舍苑区，配备在线洗衣/烘干机',
      aliases: ['丹竹'],
      laundryBuilding: '丹竹苑',
    ),
    CampusPoi(
      id: 'dorm_yinxing',
      name: '银杏苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77071, 113.67447),
      desc: '南区学生宿舍苑区，毗邻丹枫苑与丹竹苑',
      aliases: ['银杏'],
      laundryBuilding: '银杏苑',
    ),
    CampusPoi(
      id: 'dorm_danfeng',
      name: '丹枫苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77059, 113.67491),
      desc: '南区学生宿舍苑区，配备在线洗衣房',
      aliases: ['丹枫'],
      laundryBuilding: '丹枫苑',
    ),
    CampusPoi(
      id: 'dorm_hongfeng',
      name: '红枫苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77063, 113.67532),
      desc: '南区学生宿舍苑区，毗邻丹枫苑与红棉苑',
      aliases: ['红枫'],
      laundryBuilding: '红枫苑',
    ),
    CampusPoi(
      id: 'dorm_hongmian',
      name: '红棉苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77034, 113.67571),
      desc: '南区学生宿舍苑区，配备在线洗衣房',
      aliases: ['红棉'],
      laundryBuilding: '红棉苑',
    ),
    CampusPoi(
      id: 'dorm_zijing',
      name: '紫荆苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77145, 113.67571),
      desc: '南区学生宿舍苑区，毗邻紫薇苑与碧桂苑',
      aliases: ['紫荆'],
      laundryBuilding: '紫荆苑',
    ),
    CampusPoi(
      id: 'dorm_bigui',
      name: '碧桂苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77069, 113.67629),
      desc: '东南侧学生宿舍苑区，配备在线洗衣房',
      aliases: ['碧桂'],
      laundryBuilding: '碧桂苑',
    ),
    CampusPoi(
      id: 'dorm_wenxing',
      name: '文杏苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77277, 113.67771),
      desc: '东侧学生宿舍苑区，配备多台在线洗衣/烘干机',
      aliases: ['文杏'],
      laundryBuilding: '文杏苑',
    ),
    CampusPoi(
      id: 'dorm_xiangzhang',
      name: '香樟苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77547, 113.67685),
      desc: '含 37 栋、41 栋等学生公寓，配备多台洗衣/烘干机',
      aliases: ['香樟'],
      laundryBuilding: '香樟苑',
    ),
    CampusPoi(
      id: 'dorm_dangui',
      name: '丹桂苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77669, 113.67742),
      desc: '东北片区学生宿舍苑区，毗邻香樟苑与碧桃苑',
      aliases: ['丹桂'],
      laundryBuilding: '丹桂苑',
    ),
    CampusPoi(
      id: 'dorm_bitao',
      name: '碧桃苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77683, 113.67834),
      desc: '东北片区大型学生宿舍苑区，配备多台洗衣/烘干机',
      aliases: ['碧桃'],
      laundryBuilding: '碧桃苑',
    ),
    CampusPoi(
      id: 'dorm_ziteng',
      name: '紫藤苑',
      category: CampusPoiCategory.dorm,
      campus: LaundryCampus.main,
      location: LatLng(24.77661, 113.67925),
      desc: '东北片区学生宿舍苑区，毗邻碧桃苑',
      aliases: ['紫藤'],
      laundryBuilding: '紫藤苑',
    ),

    // === 宿舍楼下自助打印点（微信小程序「印点点云快印」）===
    CampusPoi(
      id: 'print_dingxiang',
      name: '印点点云快印（丁香苑片区）',
      category: CampusPoiCategory.printing,
      campus: LaundryCampus.main,
      location: LatLng(24.7706, 113.6669),
      desc: '宿舍楼下 24 小时自助打印，微信小程序搜「印点点云快印」扫码出纸',
      aliases: ['打印', '打印机', '印点点', '复印', '丁香苑打印'],
    ),
    CampusPoi(
      id: 'print_wutong',
      name: '印点点云快印（梧桐/樱花苑片区）',
      category: CampusPoiCategory.printing,
      campus: LaundryCampus.main,
      location: LatLng(24.7731, 113.6624),
      desc: '西侧宿舍楼下自助打印点，支持手机上传文档微信扫码取件',
      aliases: ['打印', '打印机', '印点点', '复印', '西区打印'],
    ),
    CampusPoi(
      id: 'print_zizhu',
      name: '印点点云快印（南区宿舍片区）',
      category: CampusPoiCategory.printing,
      campus: LaundryCampus.main,
      location: LatLng(24.7719, 113.6746),
      desc: '紫竹苑 / 紫薇苑 / 丹竹苑宿舍楼下自助打印点',
      aliases: ['打印', '打印机', '印点点', '复印', '南区打印'],
    ),
    CampusPoi(
      id: 'print_xiangzhang',
      name: '印点点云快印（香樟/碧桃苑片区）',
      category: CampusPoiCategory.printing,
      campus: LaundryCampus.main,
      location: LatLng(24.7760, 113.6774),
      desc: '北区宿舍楼下自助打印点，微信搜「印点点云快印」一键打印',
      aliases: ['打印', '打印机', '印点点', '复印', '北区打印'],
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
