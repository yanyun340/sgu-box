import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class CampusContact {
  const CampusContact({
    required this.name,
    required this.phone,
    required this.category,
    this.note = '',
    this.isCustom = false,
  });

  final String name;
  final String phone;
  final String category;
  final String note;
  final bool isCustom;

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'category': category,
        'note': note,
      };

  factory CampusContact.fromJson(Map<String, dynamic> json) {
    return CampusContact(
      name: (json['name'] ?? '').toString().trim(),
      phone: (json['phone'] ?? '').toString().trim(),
      category: (json['category'] ?? '我的收藏').toString().trim(),
      note: (json['note'] ?? '').toString().trim(),
      isCustom: true,
    );
  }
}

@immutable
class CampusBuildingInfo {
  const CampusBuildingInfo({
    required this.name,
    required this.area,
    required this.desc,
  });

  final String name;
  final String area;
  final String desc;
}

/// 韶关学院离线速查数据（所有公开号码均核对自官方公开渠道）
class SguCampusGuideData {
  SguCampusGuideData._();

  static const String repairMiniProgramName = 'Dixiu';
  static const String repairOfficialAccount = '韶关学院智慧后勤服务';
  static const String campusAddress = '广东省韶关市浈江区大学路 288 号（校本部）';
  static const String _customContactsKey = 'sgu_box_custom_campus_contacts_v1';

  /// 官方作息节次总数（1–10 节常规课程 + 11–12 节晚间选修，与课表网格保持一致）
  static const int timetableSectionCount = 12;

  /// 根据节次号返回所属时段标签
  static String sectionPeriodLabel(int section) {
    if (section <= 4) return '上午';
    if (section <= 8) return '下午';
    if (section <= 10) return '晚上';
    return '晚间选修';
  }

  /// 宿舍报修与后勤服务电话
  static const List<CampusContact> repairContacts = [
    CampusContact(
      name: '总务后勤部水电管理中心',
      phone: '0751-8120182',
      category: '宿舍报修',
      note: '办公咨询 · 常规维修 8:00-18:00，紧急 24h',
    ),
    CampusContact(
      name: '善美区报修值班',
      phone: '664976',
      category: '宿舍报修',
      note: '校内报修值班短号',
    ),
    CampusContact(
      name: '思源区报修值班',
      phone: '664961',
      category: '宿舍报修',
      note: '校内报修值班短号',
    ),
    CampusContact(
      name: '明德区报修值班',
      phone: '664967',
      category: '宿舍报修',
      note: '校内报修值班短号',
    ),
    CampusContact(
      name: '知行区报修值班',
      phone: '664979',
      category: '宿舍报修',
      note: '校内报修值班短号',
    ),
    CampusContact(
      name: '黄田坝校区报修值班',
      phone: '669184',
      category: '宿舍报修',
      note: '黄田坝校区值班短号',
    ),
  ];

  /// 教务处与学校综合咨询电话
  static const List<CampusContact> academicContacts = [
    CampusContact(
      name: '教务处综合科',
      phone: '0751-8121373',
      category: '教务与咨询',
      note: '行政楼 4 楼',
    ),
    CampusContact(
      name: '教务科（排课/选课）',
      phone: '0751-8120029',
      category: '教务与咨询',
      note: '行政楼 401',
    ),
    CampusContact(
      name: '学籍科（成绩/证明）',
      phone: '0751-8121372',
      category: '教务与咨询',
      note: '行政楼 401',
    ),
    CampusContact(
      name: '考试科（补考/四六级）',
      phone: '0751-8120031',
      category: '教务与咨询',
      note: '行政楼 411',
    ),
    CampusContact(
      name: '学校综合 / 招生咨询',
      phone: '0751-8120066',
      category: '教务与咨询',
      note: '备用：0751-8120068',
    ),
  ];

  /// 紧急求助电话
  static const List<CampusContact> emergencyContacts = [
    CampusContact(
      name: '报警求助',
      phone: '110',
      category: '紧急求助',
      note: '治安与紧急安全事件',
    ),
    CampusContact(
      name: '医疗急救',
      phone: '120',
      category: '紧急求助',
      note: '突发伤病紧急救护',
    ),
    CampusContact(
      name: '反诈预警专线',
      phone: '96110',
      category: '紧急求助',
      note: '疑似电信诈骗核实求助',
    ),
  ];

  /// 教学楼与功能区速查
  static const List<CampusBuildingInfo> buildings = [
    CampusBuildingInfo(
      name: '科技楼（A/B/C 座）',
      area: '校本部',
      desc: '公共基础课、计算机与理工类主要教学与实验教室',
    ),
    CampusBuildingInfo(
      name: '厚德楼 / 求真楼 / 博文楼',
      area: '校本部',
      desc: '文理通识与专业课主要教学楼群',
    ),
    CampusBuildingInfo(
      name: '行政楼',
      area: '校本部',
      desc: '教务处（4楼）、学籍科、考试科及学校职能部门',
    ),
    CampusBuildingInfo(
      name: '图书馆',
      area: '校本部',
      desc: '自习室、馆藏借阅与电子阅览区',
    ),
    CampusBuildingInfo(
      name: '校本部 22 个学生苑区',
      area: '大学路 288 号',
      desc: '丁香苑、丹枫苑、丹桂苑、丹竹苑、文杏苑、梧桐苑、樱花苑、海棠苑、碧桂苑、碧桃苑、秋枫苑、紫竹苑、紫荆苑、紫薇苑、紫藤苑、红枫苑、红棉苑、芙蓉苑、蔷薇苑、金竹苑、银杏苑、香樟苑',
    ),
    CampusBuildingInfo(
      name: '黄田坝校区',
      area: '武江区黄田坝',
      desc: '含 6/9/10/12 栋学生公寓与独立洗衣房、报修值班点',
    ),
  ];

  static Future<List<CampusContact>> loadCustomContacts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_customContactsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => CampusContact.fromJson(Map<String, dynamic>.from(e)))
          .where((c) => c.name.isNotEmpty && c.phone.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveCustomContacts(List<CampusContact> contacts) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(contacts.map((e) => e.toJson()).toList());
    await prefs.setString(_customContactsKey, encoded);
  }
}
