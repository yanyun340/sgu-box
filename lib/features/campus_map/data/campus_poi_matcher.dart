import 'sgu_campus_pois.dart';

/// 教室 / 考场文本与校园地图 POI 的纯本地智能匹配器
///
/// 支持韶关学院教务课表与考场安排中常见的新旧楼名、简称、房间号后缀
/// （如 `科技楼-A102`、`立德楼A302`、`南1-302`、`教一 204`、`外语楼301` 等）。
class CampusPoiMatcher {
  CampusPoiMatcher._();

  static final Map<String, CampusPoi> _byId = {
    for (final poi in SguCampusPois.all) poi.id: poi,
  };

  /// 非线下实体教室的占位关键词（命中且不包含真实楼名时返回 null）
  static final RegExp _nonPhysicalRegex = RegExp(
    r'^(待定|暂定|未定|无|待安排|线上|网络|网课|慕课|mooc|超星|学习通|雨课堂|腾讯会议|钉钉|线上教学|自主学习|自修)$',
    caseSensitive: false,
  );

  /// 规则按「特指优先 → 通用简称兜底」有序排列，每条指向 `SguCampusPois.all` 中的精确 ID
  static final List<_PoiAliasRule> _rules = [
    // ---------- 分校区特指（避免误落校本部同名建筑）----------
    _PoiAliasRule(
      'htb_continuing_edu',
      RegExp(r'继续教育学院|黄田坝.{0,4}(教学|办公)|成教院?'),
    ),
    _PoiAliasRule(
      'htb_dorm_12',
      RegExp(r'黄田坝.{0,3}(12|十二)栋'),
    ),
    _PoiAliasRule(
      'htb_dorm_10',
      RegExp(r'黄田坝.{0,3}(10|十)[栋号]'),
    ),
    _PoiAliasRule(
      'htb_dorm_9',
      RegExp(r'黄田坝.{0,3}(9|九)栋'),
    ),
    _PoiAliasRule(
      'htb_dorm_6',
      RegExp(r'黄田坝.{0,3}(6|六)栋'),
    ),
    _PoiAliasRule(
      'huangtianba_campus',
      RegExp(r'黄田坝|惠民北路64号'),
    ),
    _PoiAliasRule(
      'hanjiashan_campus',
      RegExp(r'韩家山|大学路26号'),
    ),
    _PoiAliasRule(
      'shiliting_campus',
      RegExp(r'十里亭|十里坪|前进路48号'),
    ),

    // ---------- 专项实验楼优先于泛称「实验楼」----------
    _PoiAliasRule(
      'yingdong_building',
      RegExp(r'英东|生物实验楼|农业实验楼|食品学院|生物与农业'),
    ),
    _PoiAliasRule(
      'shensi_building',
      RegExp(r'慎思|化环实验楼|化学实验楼|化学与环境|化环院?'),
    ),
    _PoiAliasRule(
      'xingzhi_building',
      RegExp(r'行知|知行楼|西区实验|体育学院'),
    ),
    _PoiAliasRule(
      'hongde_building',
      RegExp(r'弘德|化土院?|化学与土木|土木学院'),
    ),

    // ---------- 高频主力教学楼（含新旧楼名与教务简称）----------
    _PoiAliasRule(
      'tech_building',
      RegExp(r'立德|科技楼|理工实验楼|科技实验楼|信息实验楼|计算中心|计算机中心|实验楼'),
    ),
    _PoiAliasRule(
      'south_teaching_1',
      RegExp(
        r'善德|南区?[1一]号教学楼|南区?[1一]号楼|南区?教?[1一]楼|南教1(?!\d)|南教一|南1(?!\d)|南一|教一|教1(?!\d)|一教|第一教学楼|1号教学楼',
      ),
    ),
    _PoiAliasRule(
      'south_teaching_2',
      RegExp(
        r'树德|南区?[2二]号教学楼|南区?[2二]号楼|南区?教?[2二]楼|南教2(?!\d)|南教二|南2(?!\d)|南二|教二|教2(?!\d)|二教|第二教学楼|2号教学楼',
      ),
    ),
    _PoiAliasRule(
      'caide_building',
      RegExp(r'才德|才博|信息楼|信息工程学院|信工楼|信工院|外语楼|外国语|语音室|语音楼|政法学院'),
    ),

    // ---------- 明德区 & 善美区其他德字系与专楼 ----------
    _PoiAliasRule(
      'music_college',
      RegExp(r'厚德|音乐与舞蹈|音乐学院|舞蹈学院|琴房'),
    ),
    _PoiAliasRule(
      'yude_building',
      RegExp(r'育德|创新创业学院|双创学院'),
    ),
    _PoiAliasRule(
      'xiude_building',
      RegExp(r'修德|数统院?|数学与统计|旅游与地理|文传院?|文学与传媒|马院|马克思主义'),
    ),
    _PoiAliasRule(
      'meide_building',
      RegExp(r'美德|商学院'),
    ),
    _PoiAliasRule(
      'wende_building',
      RegExp(r'文德'),
    ),
    _PoiAliasRule(
      'caijiazan_building',
      RegExp(r'蔡加赞|教科院|教育科学学院'),
    ),
    _PoiAliasRule(
      'caizhiming_building',
      RegExp(r'蔡志明|教师发展中心'),
    ),
    _PoiAliasRule(
      'xingde_building',
      RegExp(r'行德'),
    ),
    _PoiAliasRule(
      'dexin_building',
      RegExp(r'德馨'),
    ),
    _PoiAliasRule(
      'lican_building',
      RegExp(r'黎灿'),
    ),
    _PoiAliasRule(
      'heyun_art_base',
      RegExp(r'和韵|文化艺术孵化|艺术孵化基地'),
    ),

    // ---------- 知行区知字系 ----------
    _PoiAliasRule('zhishu_building', RegExp(r'知书')),
    _PoiAliasRule('zhili_building', RegExp(r'知礼')),
    _PoiAliasRule('zhiyu_building', RegExp(r'知遇')),

    // ---------- 思源区（北区）思字系 ----------
    _PoiAliasRule('shansi_building', RegExp(r'善思')),
    _PoiAliasRule('minsi_building', RegExp(r'敏思|健思')),
    _PoiAliasRule('sichuang_building', RegExp(r'思创')),
    _PoiAliasRule('siyuan_building', RegExp(r'思源楼')),
    _PoiAliasRule('sicheng_building', RegExp(r'思诚')),
    _PoiAliasRule('qinsi_building', RegExp(r'勤思')),
    _PoiAliasRule('jingsi_building', RegExp(r'静思|医学书库')),
    _PoiAliasRule('rensi_building', RegExp(r'仁思')),
    _PoiAliasRule('sixian_building', RegExp(r'思贤')),
    _PoiAliasRule('zhensi_building', RegExp(r'真思')),
    _PoiAliasRule('xuesi_building', RegExp(r'学思')),
    _PoiAliasRule('siqi_building', RegExp(r'思齐')),
    _PoiAliasRule('medical_college', RegExp(r'医学院')),
    _PoiAliasRule('art_building', RegExp(r'卢道和|美术楼|美术馆')),

    // ---------- 地标与体育场馆（体育课常用场地）----------
    _PoiAliasRule('library', RegExp(r'明德楼|图书馆')),
    _PoiAliasRule('admin_building', RegExp(r'崇德楼|行政楼|教务处')),
    _PoiAliasRule('concert_hall', RegExp(r'音乐厅')),
    _PoiAliasRule('daoping_square', RegExp(r'道平广场')),
    _PoiAliasRule('shaole_square', RegExp(r'韶乐广场')),
    _PoiAliasRule('west_small_ball_hall', RegExp(r'小球馆|羽毛球馆|乒乓球馆')),
    _PoiAliasRule('west_indoor_tennis', RegExp(r'室内网球')),
    _PoiAliasRule('huatai_tennis', RegExp(r'华泰苑?网球')),
    _PoiAliasRule('leiweiyou_tennis', RegExp(r'雷为有')),
    _PoiAliasRule('west_lake_tennis', RegExp(r'西湖南?网球|明德网球')),
    _PoiAliasRule('north_volleyball_hall', RegExp(r'排球馆|体操馆')),
    _PoiAliasRule('west_swimming_pool', RegExp(r'西区?游泳馆|室内游泳')),
    _PoiAliasRule('north_swimming_pool', RegExp(r'北区?游泳池?|露天泳池')),
    _PoiAliasRule('west_gym', RegExp(r'西区?体育馆')),
    _PoiAliasRule('gym_north', RegExp(r'北区?体育馆|韶关大学体育馆|主?体育馆')),
    _PoiAliasRule('west_outward_bound', RegExp(r'素拓|素质拓展')),
    _PoiAliasRule('west_basketball', RegExp(r'西区?篮球|西操篮球')),
    _PoiAliasRule('north_basketball_volleyball', RegExp(r'北区?(篮球|排球)')),
    _PoiAliasRule('south_basketball_volleyball', RegExp(r'南区?(篮球|排球)')),
    _PoiAliasRule('west_track', RegExp(r'西区?(足球|田径|操场)|西操场?')),
    _PoiAliasRule('north_football', RegExp(r'北区?(足球|田径|操场)|北操场?')),
    _PoiAliasRule('south_sports', RegExp(r'南区?(足球|田径|操场)|南操场?')),
  ];

  /// 按 POI ID 精确查找校园地标
  static CampusPoi? findById(String? poiId) {
    if (poiId == null || poiId.isEmpty) return null;
    return _byId[poiId];
  }

  /// 将课表教室 / 考场地点文本匹配到最精确的校园地图 POI
  static CampusPoi? match(String? rawLocation) {
    if (rawLocation == null) return null;
    final cleaned = _normalize(rawLocation);
    if (cleaned.isEmpty || _nonPhysicalRegex.hasMatch(cleaned)) {
      return null;
    }

    // 1. 优先命中高置信规则表
    for (final rule in _rules) {
      if (rule.pattern.hasMatch(cleaned)) {
        final poi = _byId[rule.poiId];
        if (poi != null) return poi;
      }
    }

    // 2. 兜底匹配 SguCampusPois.all 的主名与高区分度别名（跳过泛词与按需设施）
    CampusPoi? bestPoi;
    var bestScore = 0;

    for (final poi in SguCampusPois.all) {
      if (poi.onDemandOnly) continue;
      final baseName = _normalize(shortName(poi));
      if (baseName.length >= 2 && _containsWithDigitBoundary(cleaned, baseName)) {
        final score = baseName.length * 10 + _categoryBonus(poi.category);
        if (score > bestScore) {
          bestScore = score;
          bestPoi = poi;
        }
      }
      for (final alias in poi.aliases) {
        final normAlias = _normalize(alias);
        if (normAlias.length < 2 ||
            _genericStopAliases.contains(normAlias) ||
            _bareBuildingNumberRegex.hasMatch(normAlias)) {
          continue;
        }
        if (_containsWithDigitBoundary(cleaned, normAlias)) {
          final score = normAlias.length * 8 + _categoryBonus(poi.category);
          if (score > bestScore) {
            bestScore = score;
            bestPoi = poi;
          }
        }
      }
    }

    return bestPoi;
  }

  /// 返回适合按钮与胶囊展示的精简建筑名（去除括号说明）
  static String shortName(CampusPoi poi) {
    return poi.name.split('（').first.split(' / ').first.trim();
  }

  /// 按校园正常步行速度（约 75 米/分钟）估算步行分钟数
  static int estimateWalkingMinutes(double meters) {
    if (!meters.isFinite || meters <= 0) return 1;
    return (meters / 75.0).ceil().clamp(1, 999);
  }

  /// 格式化步行距离与时间摘要（如 `距您 360m · 步行约 5 分钟`）
  static String formatWalkingSummary(double meters) {
    if (!meters.isFinite || meters < 0) return '距您 --';
    final distText = meters < 999.5
        ? '${meters.round().clamp(1, 999)}m'
        : '${(meters / 100.0).round() ~/ 10}.${(meters / 100.0).round() % 10}km';
    final mins = estimateWalkingMinutes(meters);
    return '距您 $distText · 步行约 $mins 分钟';
  }

  static int _categoryBonus(CampusPoiCategory category) {
    return switch (category) {
      CampusPoiCategory.teaching => 6,
      CampusPoiCategory.landmark => 4,
      CampusPoiCategory.dining => 2,
      CampusPoiCategory.dorm => 2,
      CampusPoiCategory.service => 1,
      CampusPoiCategory.printing => 1,
      CampusPoiCategory.facility => 0,
    };
  }

  /// 排除仅凭裸楼栋编号（如 `6栋`、`10栋`、`10号楼`）在未提校区时误落到分校区
  static final RegExp _bareBuildingNumberRegex = RegExp(
    r'^(?:\d{1,2}|[一二三四五六七八九十]{1,3})(?:栋|号楼?)$',
  );

  static const Set<String> _genericStopAliases = {
    '饭堂',
    '食堂',
    '湖',
    '广场',
    '园林',
    '公园',
    '快递',
    '快递点',
    '超市',
    '银行',
    '打印',
    '打印机',
    '复印',
    '校门',
    '出入口',
    '北区教学楼',
    '西区教学楼',
    '西区食堂',
    '北区食堂',
    '南区食堂',
    '计算机',
    '操场',
    '跑道',
    '田径场',
    '足球场',
    '篮球场',
    '排球场',
    '网球场',
    '体育馆',
    '游泳池',
    '游泳馆',
    '机房',
    '分校区',
    '老校区',
    '黄田坝宿舍',
  };

  static bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

  static bool _containsWithDigitBoundary(String text, String needle) {
    final startsDigit = _isAsciiDigit(needle.codeUnitAt(0));
    final endsDigit = _isAsciiDigit(needle.codeUnitAt(needle.length - 1));
    var start = 0;
    while (true) {
      final idx = text.indexOf(needle, start);
      if (idx < 0) return false;
      final beforeOk =
          !startsDigit || idx == 0 || !_isAsciiDigit(text.codeUnitAt(idx - 1));
      final afterIdx = idx + needle.length;
      final afterOk = !endsDigit ||
          afterIdx >= text.length ||
          !_isAsciiDigit(text.codeUnitAt(afterIdx));
      if (beforeOk && afterOk) return true;
      start = idx + 1;
    }
  }

  static String _normalize(String raw) {
    var text = raw.trim().toLowerCase();
    // 保留分隔符为单个空格，防止 `教1-108` 被拼成 `教1108` 破坏数字边界判断
    text = text.replaceAll(RegExp(r'[\s\-_—·•、,，;；:：()（）\[\]【】]+'), ' ').trim();
    // 去掉多余的前置「韶关学院 / 校本部 / 本部」前缀（保留后续真实建筑名）
    text = text.replaceFirst(RegExp(r'^(韶关学院|韶大)?\s*(校本部|本部)\s*'), '');
    // 合并中文字符之间的孤立空格（如 `立 德 楼` -> `立德楼`），同时保留数字与房间号间的空格
    text = text.replaceAll(
      RegExp(r'(?<=[\u4e00-\u9fa5])\s+(?=[\u4e00-\u9fa5])'),
      '',
    );
    return text.trim();
  }
}

class _PoiAliasRule {
  const _PoiAliasRule(this.poiId, this.pattern);

  final String poiId;
  final RegExp pattern;
}
