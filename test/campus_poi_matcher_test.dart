import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/campus_map/data/campus_poi_matcher.dart';

void main() {
  group('CampusPoiMatcher 课表教室与考场地点匹配测试', () {
    test('精准匹配韶院核心教学楼新旧楼名与简称（含房间号后缀）', () {
      final cases = <String, String>{
        '科技楼-A102': 'tech_building',
        '科技楼B305': 'tech_building',
        '立德楼 C401': 'tech_building',
        '实验楼-201': 'tech_building',
        '理工实验楼302': 'tech_building',
        '南1-302': 'south_teaching_1',
        '南一 205': 'south_teaching_1',
        '南区1号教学楼401': 'south_teaching_1',
        '善德楼302': 'south_teaching_1',
        '教一 302': 'south_teaching_1',
        '教1-108': 'south_teaching_1',
        '南2-204': 'south_teaching_2',
        '南二305': 'south_teaching_2',
        '树德楼105': 'south_teaching_2',
        '教二 202': 'south_teaching_2',
        '英东楼201': 'yingdong_building',
        '英东 305': 'yingdong_building',
        '生物实验楼102': 'yingdong_building',
        '才德楼302': 'caide_building',
        '信息楼201': 'caide_building',
        '信息工程学院机房301': 'caide_building',
        '外语楼405': 'caide_building',
        '外国语学院语音室201': 'caide_building',
        '弘德楼301': 'hongde_building',
        '厚德楼琴房5': 'music_college',
        '慎思楼401': 'shensi_building',
        '化环实验楼203': 'shensi_building',
        '行知楼105': 'xingzhi_building',
        '知行楼202': 'xingzhi_building',
        '西区实验楼301': 'xingzhi_building',
        '黎灿楼205': 'lican_building',
        '敏思楼102': 'minsi_building',
        '明德楼自习室': 'library',
        '崇德楼402': 'admin_building',
        '西区体育馆': 'west_gym',
        '西操场': 'west_track',
        '北区足球场': 'north_football',
      };

      for (final entry in cases.entries) {
        final matched = CampusPoiMatcher.match(entry.key);
        expect(
          matched?.id,
          entry.value,
          reason: '教室 "${entry.key}" 应匹配到 ${entry.value}，实际为 ${matched?.id}',
        );
      }
    });

    test('正确区分分校区地址（避免十里亭医学院误匹配校本部医学院）', () {
      expect(CampusPoiMatcher.match('十里亭医学院旧址')?.id, 'shiliting_campus');
      expect(CampusPoiMatcher.match('十里坪校区')?.id, 'shiliting_campus');
      expect(CampusPoiMatcher.match('黄田坝继续教育学院201')?.id, 'htb_continuing_edu');
      expect(CampusPoiMatcher.match('黄田坝10栋')?.id, 'htb_dorm_10');
      expect(CampusPoiMatcher.match('韩家山校区教学楼')?.id, 'hanjiashan_campus');
      expect(CampusPoiMatcher.match('校本部医学院302')?.id, 'medical_college');
    });

    test('过滤线上课程、待定占位与无意义纯数字教室，不产生误匹配', () {
      for (final invalid in [
        '',
        '   ',
        '待定',
        '暂定教室',
        '线上教学',
        '腾讯会议',
        '学习通',
        'MOOC',
        '302',
        'A101',
        '南10栋',
        '教12',
      ]) {
        expect(
          CampusPoiMatcher.match(invalid),
          isNull,
          reason: '非实体或无楼名文本 "$invalid" 不应误匹配到校园地标',
        );
      }
    });

    test('findById、步行分钟估算与文案格式化边界正确', () {
      final tech = CampusPoiMatcher.findById('tech_building');
      expect(tech, isNotNull);
      expect(CampusPoiMatcher.shortName(tech!), '立德楼');
      expect(CampusPoiMatcher.findById('non_existent'), isNull);

      expect(CampusPoiMatcher.estimateWalkingMinutes(0), 1);
      expect(CampusPoiMatcher.estimateWalkingMinutes(75), 1);
      expect(CampusPoiMatcher.estimateWalkingMinutes(360), 5);
      expect(CampusPoiMatcher.formatWalkingSummary(420), '距您 420m · 步行约 6 分钟');
      expect(CampusPoiMatcher.formatWalkingSummary(1200), '距您 1.2km · 步行约 16 分钟');
      expect(CampusPoiMatcher.formatWalkingSummary(-10), '距您 --');
    });
  });
}
