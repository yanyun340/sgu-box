import 'dart:convert';

/// 严格校验 URI 是否属于超星学习通官方域名（防止 evilchaoxing.com 与 userInfo 绕过）
bool isChaoxingHost(Uri uri) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  final host = uri.host.toLowerCase();
  return host == 'chaoxing.com' || host.endsWith('.chaoxing.com');
}

/// 学习通作业条目类型
enum ChaoxingHomeworkKind {
  homework,
  exam,
  other,
}

/// 题目类型（映射自作答页 `answertype{N}`）
enum ChaoxingQuestionKind {
  single,
  multi,
  judge,
  fill,
  essay,
  group,
  unknown;

  String get label => switch (this) {
        ChaoxingQuestionKind.single => '单选题',
        ChaoxingQuestionKind.multi => '多选题',
        ChaoxingQuestionKind.judge => '判断题',
        ChaoxingQuestionKind.fill => '填空题',
        ChaoxingQuestionKind.essay => '简答题',
        ChaoxingQuestionKind.group => '综合题',
        ChaoxingQuestionKind.unknown => '题目',
      };
}

/// 刷新或加载失败原因分类
enum ChaoxingHomeworkError {
  none,
  needLogin,
  forbidden,
  captcha,
  freq,
  offline,
  structure,
  face,
  readOnly,
}

/// 作业列表项，对应 `stu-work` 或 `mooc2/work/list` 中的单条 `<li ... goTask ...>`
class ChaoxingHomeworkItem {
  const ChaoxingHomeworkItem({
    this.key = '',
    this.name = '',
    this.courseName = '',
    this.courseId = '',
    this.classId = '',
    this.workId = '',
    this.encTask = '',
    this.cpi = '',
    this.answerId = '',
    this.statusText = '',
    this.leftText = '',
    this.isDone = false,
    this.isClosed = false,
    this.leftMinutes = maxLeftMinutes,
    this.kind = ChaoxingHomeworkKind.homework,
    this.href = '',
  });

  static const int maxLeftMinutes = 1 << 30;

  final String key;
  final String name;
  final String courseName;
  final String courseId;
  final String classId;
  final String workId;
  final String encTask;
  final String cpi;
  final String answerId;
  final String statusText;
  final String leftText;
  final bool isDone;
  final bool isClosed;
  final int leftMinutes;
  final ChaoxingHomeworkKind kind;
  final String href;

  /// 未交且未截止
  bool get isTodo => !isDone && !isClosed && leftMinutes > 0;

  /// 24 小时内到期（未交）
  bool get isDueToday => isTodo && leftMinutes <= 24 * 60;

  /// 未交但已截止
  bool get isExpired => !isDone && (isClosed || leftMinutes == 0);

  /// 进入详情/作答页需要的核心参数是否齐全
  bool get canOpen =>
      workId.isNotEmpty && courseId.isNotEmpty && classId.isNotEmpty;

  /// 估算截止时间（用于同步回首页 DDL 倒计时看板）
  DateTime estimatedDeadline({DateTime? now}) {
    final ref = now ?? DateTime.now();
    if (isExpired) {
      return ref.subtract(const Duration(minutes: 1));
    }
    if (leftMinutes > 0 && leftMinutes < maxLeftMinutes) {
      return ref.add(Duration(minutes: leftMinutes));
    }
    return ref.add(const Duration(days: 90));
  }

  /// 构造协议解析层使用的 PC 端作业详情/作答页 URL（用于稳定解析题目与只读答案）
  String buildWebUrl({String cpiFallback = ''}) {
    final effectiveCpi = cpi.isNotEmpty ? cpi : cpiFallback;
    if (workId.isNotEmpty && courseId.isNotEmpty && classId.isNotEmpty) {
      return 'https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task'
          '?courseId=${Uri.encodeQueryComponent(courseId)}'
          '&classId=${Uri.encodeQueryComponent(classId)}'
          '&cpi=${Uri.encodeQueryComponent(effectiveCpi)}'
          '&workId=${Uri.encodeQueryComponent(workId)}'
          '&answerId=${Uri.encodeQueryComponent(answerId)}'
          '&ut=s'
          '&enc=${Uri.encodeQueryComponent(encTask)}';
    }
    if (href.startsWith('http')) {
      final uri = Uri.tryParse(href);
      if (uri != null && isChaoxingHost(uri)) return href;
    }
    if (href.startsWith('/') && !href.startsWith('//')) {
      return 'https://mooc1.chaoxing.com$href';
    }
    return 'https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work';
  }

  /// 构造适合手机触屏操作的移动端 H5 作答/查看 URL：
  /// 1. 优先复用 `stu-work` 返回的原生移动端链接（非 PC `/mooc2/work/task`），并补齐缺失的 `cpi`；
  /// 2. 否则构造超星手机版 `/mooc-ans/work/phone/doHomeWork` 自适应页面。
  String buildMobileWebUrl({String cpiFallback = ''}) {
    final effectiveCpi = cpi.isNotEmpty ? cpi : cpiFallback;
    final rawHref = href.trim();
    if (rawHref.isNotEmpty && !rawHref.contains('/mooc2/work/task')) {
      final resolved = rawHref.startsWith('http')
          ? rawHref
          : (rawHref.startsWith('//')
              ? 'https:$rawHref'
              : (rawHref.startsWith('/')
                  ? 'https://mooc1-api.chaoxing.com$rawHref'
                  : ''));
      final uri = Uri.tryParse(resolved);
      if (uri != null && isChaoxingHost(uri)) {
        if (effectiveCpi.isNotEmpty &&
            !uri.queryParameters.containsKey('cpi')) {
          return uri.replace(
            queryParameters: {
              ...uri.queryParameters,
              'cpi': effectiveCpi,
            },
          ).toString();
        }
        return resolved;
      }
    }

    if (workId.isNotEmpty && courseId.isNotEmpty && classId.isNotEmpty) {
      return 'https://mooc1-api.chaoxing.com/mooc-ans/work/phone/doHomeWork'
          '?courseId=${Uri.encodeQueryComponent(courseId)}'
          '&classId=${Uri.encodeQueryComponent(classId)}'
          '&cpi=${Uri.encodeQueryComponent(effectiveCpi)}'
          '&workId=${Uri.encodeQueryComponent(workId)}'
          '&workAnswerId=${Uri.encodeQueryComponent(answerId)}'
          '&enc=${Uri.encodeQueryComponent(encTask)}'
          '&mooc=1';
    }
    return 'https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work';
  }

  ChaoxingHomeworkItem copyWith({
    String? key,
    String? name,
    String? courseName,
    String? courseId,
    String? classId,
    String? workId,
    String? encTask,
    String? cpi,
    String? answerId,
    String? statusText,
    String? leftText,
    bool? isDone,
    bool? isClosed,
    int? leftMinutes,
    ChaoxingHomeworkKind? kind,
    String? href,
  }) {
    return ChaoxingHomeworkItem(
      key: key ?? this.key,
      name: name ?? this.name,
      courseName: courseName ?? this.courseName,
      courseId: courseId ?? this.courseId,
      classId: classId ?? this.classId,
      workId: workId ?? this.workId,
      encTask: encTask ?? this.encTask,
      cpi: cpi ?? this.cpi,
      answerId: answerId ?? this.answerId,
      statusText: statusText ?? this.statusText,
      leftText: leftText ?? this.leftText,
      isDone: isDone ?? this.isDone,
      isClosed: isClosed ?? this.isClosed,
      leftMinutes: leftMinutes ?? this.leftMinutes,
      kind: kind ?? this.kind,
      href: href ?? this.href,
    );
  }

  Map<String, dynamic> toMap() => {
        'key': key,
        'name': name,
        'courseName': courseName,
        'courseId': courseId,
        'classId': classId,
        'workId': workId,
        'encTask': encTask,
        'cpi': cpi,
        'answerId': answerId,
        'statusText': statusText,
        'leftText': leftText,
        'isDone': isDone,
        'isClosed': isClosed,
        'leftMinutes': leftMinutes,
        'kind': kind.name,
        'href': href,
      };

  factory ChaoxingHomeworkItem.fromMap(Map<String, dynamic> map) {
    final kindRaw = (map['kind'] ?? 'homework').toString();
    final kind = ChaoxingHomeworkKind.values.firstWhere(
      (e) => e.name == kindRaw,
      orElse: () => ChaoxingHomeworkKind.homework,
    );
    final rawLeft = map['leftMinutes'];
    final leftMinutes =
        rawLeft is int ? rawLeft : int.tryParse('$rawLeft') ?? maxLeftMinutes;
    return ChaoxingHomeworkItem(
      key: (map['key'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      courseName: (map['courseName'] ?? '').toString(),
      courseId: (map['courseId'] ?? '').toString(),
      classId: (map['classId'] ?? '').toString(),
      workId: (map['workId'] ?? '').toString(),
      encTask: (map['encTask'] ?? '').toString(),
      cpi: (map['cpi'] ?? '').toString(),
      answerId: (map['answerId'] ?? '').toString(),
      statusText: (map['statusText'] ?? '').toString(),
      leftText: (map['leftText'] ?? '').toString(),
      isDone: map['isDone'] == true,
      isClosed: map['isClosed'] == true,
      leftMinutes: leftMinutes,
      kind: kind,
      href: (map['href'] ?? '').toString(),
    );
  }
}

/// 学习通在修课程元数据（用于补全 `cpi` 与兜底分课拉取）
class ChaoxingHomeworkCourse {
  const ChaoxingHomeworkCourse({
    this.courseId = '',
    this.classId = '',
    this.cpi = '',
    this.name = '',
    this.teacher = '',
  });

  final String courseId;
  final String classId;
  final String cpi;
  final String name;
  final String teacher;
}

/// 课程作业列表访问凭证（从 `stucoursemiddle` 提取）
class ChaoxingHomeworkCredential {
  const ChaoxingHomeworkCredential({
    this.courseId = '',
    this.classId = '',
    this.cpi = '',
    this.stuenc = '',
    this.t = '',
    this.workEnc = '',
  });

  final String courseId;
  final String classId;
  final String cpi;
  final String stuenc;
  final String t;
  final String workEnc;

  bool get usable =>
      courseId.isNotEmpty &&
      classId.isNotEmpty &&
      cpi.isNotEmpty &&
      workEnc.isNotEmpty;
}

/// 客观题选项
class ChaoxingQuestionOption {
  const ChaoxingQuestionOption({
    this.key = '',
    this.label = '',
    this.text = '',
  });

  final String key;
  final String label;
  final String text;
}

/// 只读题目模型
class ChaoxingHomeworkQuestion {
  const ChaoxingHomeworkQuestion({
    this.index = 0,
    this.questionId = '',
    this.kind = ChaoxingQuestionKind.unknown,
    this.typeValue = '',
    this.stem = '',
    this.stemImages = const [],
    this.options = const [],
    this.existingAnswer = '',
    this.score,
    this.blanks = 0,
    this.groupId = '',
    this.groupStem = '',
    this.myAnswerImages = const [],
  });

  final int index;
  final String questionId;
  final ChaoxingQuestionKind kind;
  final String typeValue;
  final String stem;
  final List<String> stemImages;
  final List<ChaoxingQuestionOption> options;
  final String existingAnswer;
  final double? score;
  final int blanks;
  final String groupId;
  final String groupStem;
  final List<String> myAnswerImages;
}

/// 作业附件
class ChaoxingHomeworkAttachment {
  const ChaoxingHomeworkAttachment({
    this.name = '',
    this.href = '',
    this.type = '',
    this.size = '',
  });

  final String name;
  final String href;
  final String type;
  final String size;
}

/// 作业只读详情页解析结果
class ChaoxingHomeworkDetail {
  const ChaoxingHomeworkDetail({
    this.pageUrl = '',
    this.title = '',
    this.courseName = '',
    this.courseId = '',
    this.classId = '',
    this.cpi = '',
    this.workId = '',
    this.answerId = '',
    this.questions = const [],
    this.deadlineText = '',
    this.fullScore,
    this.myTotalScore,
    this.submitted = false,
    this.readOnly = true,
    this.attachments = const [],
    this.faceRequired = false,
    this.fallbackText = '',
  });

  final String pageUrl;
  final String title;
  final String courseName;
  final String courseId;
  final String classId;
  final String cpi;
  final String workId;
  final String answerId;
  final List<ChaoxingHomeworkQuestion> questions;
  final String deadlineText;
  final double? fullScore;
  final double? myTotalScore;
  final bool submitted;
  final bool readOnly;
  final List<ChaoxingHomeworkAttachment> attachments;
  final bool faceRequired;
  final String fallbackText;

  bool get hasStructure => questions.isNotEmpty;
}

/// 顶部四态汇总
class ChaoxingHomeworkSummary {
  const ChaoxingHomeworkSummary({
    this.courseCount = 0,
    this.todoCount = 0,
    this.todayCount = 0,
    this.doneCount = 0,
    this.expiredCount = 0,
    this.nearestMinutes = ChaoxingHomeworkItem.maxLeftMinutes,
  });

  final int courseCount;
  final int todoCount;
  final int todayCount;
  final int doneCount;
  final int expiredCount;
  final int nearestMinutes;

  String nearestText() {
    if (nearestMinutes >= ChaoxingHomeworkItem.maxLeftMinutes) return '';
    if (nearestMinutes <= 0) return '已截止';
    if (nearestMinutes < 60) return '最近剩 $nearestMinutes 分钟';
    if (nearestMinutes < 24 * 60) {
      return '最近剩 ${nearestMinutes ~/ 60} 小时';
    }
    return '最近剩 ${nearestMinutes ~/ (24 * 60)} 天';
  }

  static ChaoxingHomeworkSummary fromItems(List<ChaoxingHomeworkItem> items) {
    final expired = items.where((it) => it.isExpired).toList();
    final todo = items.where((it) => it.isTodo).toList();
    final today = todo.where((it) => it.isDueToday).toList();
    var nearest = ChaoxingHomeworkItem.maxLeftMinutes;
    for (final it in todo) {
      if (it.leftMinutes < nearest) nearest = it.leftMinutes;
    }
    final courses = items
        .map((it) => it.courseName.trim())
        .where((c) => c.isNotEmpty)
        .toSet();
    return ChaoxingHomeworkSummary(
      courseCount: courses.length,
      todoCount: todo.length,
      todayCount: today.length,
      doneCount: items.where((it) => it.isDone).length,
      expiredCount: expired.length,
      nearestMinutes: nearest,
    );
  }

  Map<String, dynamic> toMap() => {
        'courseCount': courseCount,
        'todoCount': todoCount,
        'todayCount': todayCount,
        'doneCount': doneCount,
        'expiredCount': expiredCount,
        'nearestMinutes': nearestMinutes,
      };

  factory ChaoxingHomeworkSummary.fromMap(Map<String, dynamic> map) =>
      ChaoxingHomeworkSummary(
        courseCount: (map['courseCount'] as num?)?.toInt() ?? 0,
        todoCount: (map['todoCount'] as num?)?.toInt() ?? 0,
        todayCount: (map['todayCount'] as num?)?.toInt() ?? 0,
        doneCount: (map['doneCount'] as num?)?.toInt() ?? 0,
        expiredCount: (map['expiredCount'] as num?)?.toInt() ?? 0,
        nearestMinutes: (map['nearestMinutes'] as num?)?.toInt() ??
            ChaoxingHomeworkItem.maxLeftMinutes,
      );
}

/// 一次原生作业列表快照（支持本地缓存与错误保底）
class ChaoxingHomeworkSnapshot {
  const ChaoxingHomeworkSnapshot({
    this.items = const [],
    this.summary = const ChaoxingHomeworkSummary(),
    this.error = ChaoxingHomeworkError.none,
    this.message = '',
    this.detail = '',
    this.fetchedAtMs = 0,
    this.fromCache = false,
  });

  final List<ChaoxingHomeworkItem> items;
  final ChaoxingHomeworkSummary summary;
  final ChaoxingHomeworkError error;
  final String message;
  final String detail;
  final int fetchedAtMs;
  final bool fromCache;

  bool get hasItems => items.isNotEmpty;

  DateTime? get fetchedAt => fetchedAtMs > 0
      ? DateTime.fromMillisecondsSinceEpoch(fetchedAtMs)
      : null;

  ChaoxingHomeworkSnapshot copyWith({
    List<ChaoxingHomeworkItem>? items,
    ChaoxingHomeworkSummary? summary,
    ChaoxingHomeworkError? error,
    String? message,
    String? detail,
    int? fetchedAtMs,
    bool? fromCache,
  }) {
    return ChaoxingHomeworkSnapshot(
      items: items ?? this.items,
      summary: summary ?? this.summary,
      error: error ?? this.error,
      message: message ?? this.message,
      detail: detail ?? this.detail,
      fetchedAtMs: fetchedAtMs ?? this.fetchedAtMs,
      fromCache: fromCache ?? this.fromCache,
    );
  }

  String encodeJson() => jsonEncode({
        'fetchedAt': fetchedAtMs,
        'summary': summary.toMap(),
        'items': items.map((e) => e.toMap()).toList(),
      });

  static ChaoxingHomeworkSnapshot? tryDecodeJson(
    String raw, {
    int? maxAgeMs,
    int? nowMs,
  }) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final fetchedAt = (decoded['fetchedAt'] as num?)?.toInt() ?? 0;
      if (fetchedAt <= 0) return null;
      if (maxAgeMs != null) {
        final ref = nowMs ?? DateTime.now().millisecondsSinceEpoch;
        if (ref - fetchedAt > maxAgeMs) return null;
      }
      final rawItems = decoded['items'];
      final items = <ChaoxingHomeworkItem>[];
      if (rawItems is List) {
        for (final entry in rawItems.whereType<Map<String, dynamic>>()) {
          items.add(ChaoxingHomeworkItem.fromMap(entry));
        }
      }
      final rawSummary = decoded['summary'];
      final summary = rawSummary is Map<String, dynamic>
          ? ChaoxingHomeworkSummary.fromMap(rawSummary)
          : ChaoxingHomeworkSummary.fromItems(items);
      return ChaoxingHomeworkSnapshot(
        items: items,
        summary: summary,
        fetchedAtMs: fetchedAt,
        fromCache: true,
      );
    } catch (_) {
      return null;
    }
  }
}
