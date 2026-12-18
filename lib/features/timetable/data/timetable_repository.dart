import 'package:shared_preferences/shared_preferences.dart';
import '../domain/course_model.dart';

class TimetableRepository {
  static const _coursesKey = 'sgu_box_courses_v1';
  static const _semesterStartKey = 'sgu_box_semester_start_v1';
  static const _jwUrlKey = 'sgu_box_jw_url_v1';

  static const String defaultJwUrl = 'http://jwc.sgu.edu.cn/jsxsd/';

  Future<List<Course>> loadCourses() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_coursesKey);
    if (raw == null || raw.isEmpty) {
      return _sampleCourses();
    }
    try {
      return Course.decodeList(raw);
    } catch (_) {
      return _sampleCourses();
    }
  }

  Future<void> saveCourses(List<Course> courses) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_coursesKey, Course.encodeList(courses));
  }

  Future<DateTime> loadSemesterStart() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_semesterStartKey);
    if (raw != null) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed;
    }
    return SemesterCalendar.defaultSemesterStart(DateTime.now());
  }

  Future<void> saveSemesterStart(DateTime date) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_semesterStartKey, date.toIso8601String());
  }

  Future<String> loadJwUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_jwUrlKey);
    if (saved == null ||
        saved.isEmpty ||
        saved.contains('jwxt.sgu.edu.cn') ||
        saved.contains('webvpn.sgu.edu.cn') ||
        saved == 'https://jwc.sgu.edu.cn/jsxsd/') {
      return defaultJwUrl;
    }
    return saved;
  }

  Future<void> saveJwUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_jwUrlKey, url.trim());
  }

  /// 首次打开时的示例课表，方便直观体验并随时替换
  static bool isSample(Course course) =>
      course.id.startsWith('sample_') &&
      _sampleCourses().any((sample) =>
          sample.id == course.id &&
          Course.encodeList([sample]) == Course.encodeList([course]));

  static List<Course> _sampleCourses() {
    return const [
      Course(
        id: 'sample_1',
        name: '数据结构与算法',
        teacher: '林老师',
        location: '教一 302',
        weekday: 1,
        startSection: 1,
        endSection: 2,
        startWeek: 1,
        endWeek: 16,
        colorIndex: 0,
      ),
      Course(
        id: 'sample_2',
        name: '大学英语（四）',
        teacher: '陈老师',
        location: '外语楼 205',
        weekday: 2,
        startSection: 3,
        endSection: 4,
        startWeek: 1,
        endWeek: 16,
        colorIndex: 1,
      ),
      Course(
        id: 'sample_3',
        name: '操作系统原理',
        teacher: '黄老师',
        location: '英东信息楼 401',
        weekday: 3,
        startSection: 5,
        endSection: 6,
        startWeek: 1,
        endWeek: 16,
        colorIndex: 2,
      ),
      Course(
        id: 'sample_4',
        name: '形势与政策',
        teacher: '张老师',
        location: '大礼堂 101',
        weekday: 4,
        startSection: 7,
        endSection: 8,
        startWeek: 1,
        endWeek: 16,
        parity: WeekParity.odd,
        colorIndex: 3,
      ),
      Course(
        id: 'sample_5',
        name: '计算机网络实验',
        teacher: '周老师',
        location: '实验楼 B208',
        weekday: 5,
        startSection: 1,
        endSection: 2,
        startWeek: 1,
        endWeek: 16,
        colorIndex: 4,
      ),
    ];
  }
}
