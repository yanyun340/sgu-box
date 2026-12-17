import 'dart:convert';
import 'dart:typed_data';
import '../domain/chaoxing_homework_models.dart';
import 'chaoxing_homework_parser.dart';
import 'chaoxing_homework_session.dart';

/// 学习通只读作业协议客户端
///
/// 只负责单次请求与结果分类（不做缓存与多课编排，由 Repository 负责）：
/// 1. [fetchAllHomework]：`mooc1-api/mooc-ans/work/stu-work` 全课程进行中作业聚合页；
/// 2. [fetchCourses]：`backclazzdata` 获取在修课程列表（含 `cpi`）；
/// 3. [fetchCourseCredential]：依次试探 `stucoursemiddle` 提取 `cpi/workEnc/stuenc/t`；
/// 4. [fetchCourseHomeworkList]：单课 `mooc2/work/list` 翻页；
/// 5. [fetchHomeworkDetail]：只读详情/作答页拉取与 403 Referer 重试；
/// 6. [fetchImageBytes]：带会话 Cookie 与 Referer 拉取题目/答案配图。
class ChaoxingHomeworkApi {
  ChaoxingHomeworkApi({required this.session});

  static const String base = 'https://mooc1.chaoxing.com';
  static const String stuWorkUrl =
      'https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work';
  static const String stuWorkLegacyUrl =
      'https://mooc1-api.chaoxing.com/work/stu-work';
  static const String mooc2AnsBase = 'https://mooc2-ans.chaoxing.com/mooc2-ans';
  static const String interactionUrl = '$mooc2AnsBase/visit/interaction';
  static const String courseListUrl =
      'https://mooc1-api.chaoxing.com/mycourse/backclazzdata'
      '?view=json&getTchClazzType=1&mcode=';

  final ChaoxingHomeworkSession session;

  /// 拉取学习通在修课程列表（过滤 `content.state == 0`）
  Future<List<ChaoxingHomeworkCourse>> fetchCourses() async {
    final raw = await session.getText(
      courseListUrl,
      referer: '$base/',
      accept: 'application/json, text/plain, */*',
    );
    final err = ChaoxingHomeworkParser.classifyResponse(
      raw.statusCode,
      raw.body,
    );
    if (err != ChaoxingHomeworkError.none) {
      throw ChaoxingHomeworkException(
        messageFor(err),
        kind: err,
        detail: 'courses code=${raw.statusCode} len=${raw.body.length}',
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(raw.body);
    } catch (_) {
      throw ChaoxingHomeworkException(
        '课程接口返回的不是有效 JSON，请重新登录学习通后重试',
        kind: ChaoxingHomeworkError.structure,
        detail: _snippet(raw.body),
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const ChaoxingHomeworkException(
        '课程接口格式异常，请稍后重试',
        kind: ChaoxingHomeworkError.structure,
      );
    }

    final resultCode = (decoded['result'] as num?)?.toInt() ?? 0;
    if (resultCode != 1) {
      final lockedIp = (decoded['locked_ip'] ?? '').toString().trim();
      if (lockedIp.isNotEmpty) {
        throw ChaoxingHomeworkException(
          '当前网络触发了超星安全验证，请在内置学习通网页打开一次完成验证后再回来刷新',
          kind: ChaoxingHomeworkError.captcha,
          detail: 'locked_ip=$lockedIp',
        );
      }
      final msg = (decoded['msg'] ?? '').toString();
      final isAuth = msg.contains('登录') || msg.contains('login');
      throw ChaoxingHomeworkException(
        isAuth ? messageFor(ChaoxingHomeworkError.needLogin) : '课程列表获取失败',
        kind: isAuth
            ? ChaoxingHomeworkError.needLogin
            : ChaoxingHomeworkError.structure,
        detail: 'result=$resultCode msg=$msg',
      );
    }

    final channels = decoded['channelList'];
    if (channels is! List) return const [];

    final out = <ChaoxingHomeworkCourse>[];
    for (final ch in channels.whereType<Map<String, dynamic>>()) {
      final content = ch['content'];
      if (content is! Map<String, dynamic>) continue;
      final state = (content['state'] as num?)?.toInt() ?? 1;
      if (state != 0) continue;
      final courseMap = content['course'];
      final dataList = courseMap is Map<String, dynamic> ? courseMap['data'] : null;
      if (dataList is! List || dataList.isEmpty) continue;
      final firstCourse = dataList.first;
      if (firstCourse is! Map<String, dynamic>) continue;

      final courseId = (firstCourse['id'] ?? '').toString().trim();
      final classId = (content['id'] ?? '').toString().trim();
      if (courseId.isEmpty || classId.isEmpty) continue;

      final rawName = (firstCourse['name'] ?? '').toString().trim();
      out.add(
        ChaoxingHomeworkCourse(
          courseId: courseId,
          classId: classId,
          cpi: (content['cpi'] ?? '').toString().trim(),
          name: rawName.isNotEmpty ? rawName : '未命名课程',
          teacher: (firstCourse['teacherfactor'] ?? '').toString().trim(),
        ),
      );
    }
    return out;
  }

  /// 主通道：学生「全部作业」聚合页（与小程序同源，仅返回进行中课程）
  Future<List<ChaoxingHomeworkItem>> fetchAllHomework() async {
    var raw = await session.getText(
      stuWorkUrl,
      referer: 'https://mobilelearn.chaoxing.com/',
    );
    if (raw.statusCode == 404 || raw.body.trim().length < 200) {
      raw = await session.getText(
        stuWorkLegacyUrl,
        referer: 'https://mobilelearn.chaoxing.com/',
      );
    }

    final looksLikeList =
        raw.body.contains('goTask') || raw.body.contains('enc_task');
    final err = ChaoxingHomeworkParser.classifyResponse(
      raw.statusCode,
      raw.body,
      looksLikeList: looksLikeList,
    );
    if (err != ChaoxingHomeworkError.none) {
      throw ChaoxingHomeworkException(
        messageFor(err),
        kind: err,
        detail:
            'stu-work code=${raw.statusCode} len=${raw.body.length} goTask=$looksLikeList',
      );
    }

    if (!looksLikeList &&
        RegExp(r'passport\d*\.chaoxing\.com|请先登录|请重新登录')
            .hasMatch(raw.body)) {
      throw ChaoxingHomeworkException(
        messageFor(ChaoxingHomeworkError.needLogin),
        kind: ChaoxingHomeworkError.needLogin,
        detail: 'stu-work redirected to login',
      );
    }

    final items = ChaoxingHomeworkParser.parseList(raw.body);
    if (items.isEmpty && !looksLikeList) {
      // 某些无作业账号会返回包含「暂无作业」的轻量页，不应视为结构出错
      if (raw.body.contains('暂无作业') || raw.body.contains('暂无数据')) {
        return const [];
      }
      throw ChaoxingHomeworkException(
        '聚合作业页结构异常，正在尝试按课程拉取',
        kind: ChaoxingHomeworkError.structure,
        detail: 'stu-work len=${raw.body.length} ${_digest(raw.body)}',
      );
    }
    return items;
  }

  /// 多域名顺序试探课程作业凭证（`cpi` / `workEnc` / `stuenc` / `t`）
  Future<ChaoxingHomeworkCredential> fetchCourseCredential(
    String courseId,
    String classId, {
    String cpiFromUrl = '',
  }) async {
    final query = '?courseid=${Uri.encodeQueryComponent(courseId)}'
        '&clazzid=${Uri.encodeQueryComponent(classId)}&ismooc2=1&v=2';
    final candidates = [
      'https://mooc1.chaoxing.com/visit/stucoursemiddle$query',
      '$mooc2AnsBase/visit/stucoursemiddle$query',
      'https://mooc1-1.chaoxing.com/visit/stucoursemiddle$query',
      '$interactionUrl$query',
    ];

    final diag = StringBuffer();
    for (final url in candidates) {
      final host = Uri.tryParse(url)?.host ?? url;
      ChaoxingRawResponse raw;
      try {
        raw = await session.getText(url, referer: interactionUrl);
      } catch (_) {
        diag.write('$host=err ');
        continue;
      }

      if (raw.statusCode == 404 || raw.body.length < 800) {
        diag.write('$host=${raw.statusCode}/${raw.body.length} ');
        continue;
      }

      final err = ChaoxingHomeworkParser.classifyResponse(
        raw.statusCode,
        raw.body,
      );
      if (err != ChaoxingHomeworkError.none) {
        throw ChaoxingHomeworkException(
          messageFor(err),
          kind: err,
          detail: '$host code=${raw.statusCode} len=${raw.body.length}',
        );
      }

      if (ChaoxingHomeworkParser.isFaceRequired(raw.body)) {
        throw ChaoxingHomeworkException(
          '该课程要求先完成人脸验证，请使用学习通官方 App 或网页打开一次后再重试',
          kind: ChaoxingHomeworkError.face,
          detail: '$host startface',
        );
      }

      final hidden = ChaoxingHomeworkParser.parseHiddenPairs(raw.body);
      final cpi = _firstNonEmpty([
        hidden['cpi'] ?? '',
        RegExp(r'[?&]cpi=(\d+)').firstMatch(raw.body)?.group(1) ?? '',
        cpiFromUrl,
      ]);
      final workEnc = _firstNonEmpty([
        hidden['workEnc'] ?? '',
        ChaoxingHomeworkParser.extractJsVar(raw.body, 'workEnc'),
        RegExp(r'''workEnc["'\s:=]+([A-Za-z0-9%_\-]{8,})''')
                .firstMatch(raw.body)
                ?.group(1) ??
            '',
      ]);
      final stuenc = _firstNonEmpty([
        hidden['enc'] ?? '',
        ChaoxingHomeworkParser.extractJsVar(raw.body, 'enc'),
      ]);
      final t = _firstNonEmpty([
        hidden['t'] ?? '',
        ChaoxingHomeworkParser.extractJsVar(raw.body, 't'),
      ]);

      final cred = ChaoxingHomeworkCredential(
        courseId: courseId,
        classId: classId,
        cpi: cpi,
        stuenc: stuenc,
        t: t,
        workEnc: workEnc,
      );
      if (cred.usable) return cred;
      diag.write('$host=${raw.statusCode}/${raw.body.length}/h${hidden.length} ');
    }

    throw ChaoxingHomeworkException(
      '未能提取该课程的作业凭证（cpi / workEnc 缺失）',
      kind: ChaoxingHomeworkError.structure,
      detail: diag.toString().trim(),
    );
  }

  /// 拉取单门课程的作业列表页
  Future<List<ChaoxingHomeworkItem>> fetchCourseHomeworkList(
    ChaoxingHomeworkCredential cred, {
    int page = 1,
  }) async {
    final url = '$base/mooc2/work/list'
        '?courseId=${Uri.encodeQueryComponent(cred.courseId)}'
        '&classId=${Uri.encodeQueryComponent(cred.classId)}'
        '&cpi=${Uri.encodeQueryComponent(cred.cpi)}'
        '&ut=s'
        '&t=${Uri.encodeQueryComponent(cred.t)}'
        '&stuenc=${Uri.encodeQueryComponent(cred.stuenc)}'
        '&enc=${Uri.encodeQueryComponent(cred.workEnc)}'
        '${page > 1 ? '&pageNum=$page' : ''}';

    final raw = await session.getText(url, referer: '$base/mooc2/work/list');
    final looksLikeList =
        raw.body.contains('goTask') || raw.body.contains('enc_task');
    final err = ChaoxingHomeworkParser.classifyResponse(
      raw.statusCode,
      raw.body,
      looksLikeList: looksLikeList,
    );
    if (err != ChaoxingHomeworkError.none) {
      throw ChaoxingHomeworkException(
        messageFor(err),
        kind: err,
        detail: 'list code=${raw.statusCode} len=${raw.body.length}',
      );
    }

    final items = ChaoxingHomeworkParser.parseList(
      raw.body,
      courseId: cred.courseId,
      classId: cred.classId,
    );
    if (items.isEmpty && !looksLikeList) {
      if (raw.body.contains('暂无作业') || raw.body.contains('暂无数据')) {
        return const [];
      }
      throw ChaoxingHomeworkException(
        '课程作业列表页结构异常',
        kind: ChaoxingHomeworkError.structure,
        detail: 'len=${raw.body.length} ${_digest(raw.body)}',
      );
    }
    if (items.isEmpty && looksLikeList && raw.body.length >= 12000) {
      throw ChaoxingHomeworkException(
        '找到列表骨架但未解析出作业条目',
        kind: ChaoxingHomeworkError.structure,
        detail: 'len=${raw.body.length} ${_digest(raw.body)}',
      );
    }
    return items;
  }

  /// 只读拉取单个作业详情页（题目、配图、附件与已交答案/得分）
  Future<ChaoxingHomeworkDetail> fetchHomeworkDetail(
    ChaoxingHomeworkItem item, {
    String cpiFallback = '',
  }) async {
    if (item.workId.isEmpty) {
      throw const ChaoxingHomeworkException(
        '该作业缺少 workId，暂无法原生预览，可直接去学习通网页查看',
        kind: ChaoxingHomeworkError.structure,
      );
    }
    final cpi = item.cpi.isNotEmpty ? item.cpi : cpiFallback;
    final url = item.buildWebUrl(cpiFallback: cpi);

    var raw = await session.getText(url, referer: '$base/mooc2/work/list');
    if (raw.statusCode == 403) {
      // 403 可能是 Referer 校验更严，仅换带课程参数的具体列表页重试 1 次
      try {
        final retry = await session.getText(
          url,
          referer: '$base/mooc2/work/list'
              '?courseId=${Uri.encodeQueryComponent(item.courseId)}'
              '&classId=${Uri.encodeQueryComponent(item.classId)}'
              '&cpi=${Uri.encodeQueryComponent(cpi)}',
        );
        if (retry.statusCode != 403) raw = retry;
      } catch (_) {}
    }

    final hasQuestionHint = raw.body.toLowerCase().contains('question');
    final err = ChaoxingHomeworkParser.classifyResponse(
      raw.statusCode,
      raw.body,
      looksLikeList: hasQuestionHint,
    );
    if (err != ChaoxingHomeworkError.none) {
      throw ChaoxingHomeworkException(
        messageFor(err),
        kind: err,
        detail: 'task code=${raw.statusCode} len=${raw.body.length}',
      );
    }

    final detail = ChaoxingHomeworkParser.parseDetail(
      raw.body,
      pageUrl: raw.finalUrl.isNotEmpty ? raw.finalUrl : url,
    );

    if (detail.faceRequired) {
      throw const ChaoxingHomeworkException(
        '该课程要求先过人脸验证，请点击右上角打开学习通网页或官方 App 完成验证',
        kind: ChaoxingHomeworkError.face,
        detail: 'startface',
      );
    }

    final blockedHint = RegExp(r'【\s*9010\s*】|操作异常|请输入图片中的验证码')
            .hasMatch(raw.body) &&
        !detail.hasStructure;
    if (blockedHint) {
      throw ChaoxingHomeworkException(
        '超星返回了 9010 安全验证提示，请点击右上角在内置网页打开一次完成验证',
        kind: ChaoxingHomeworkError.captcha,
        detail: 'len=${raw.body.length}',
      );
    }

    if (!detail.hasStructure && raw.body.length < 2500) {
      throw ChaoxingHomeworkException(
        '作业页面内容过短，可能无权限或链接已过期，可点击右上角在网页打开',
        kind: ChaoxingHomeworkError.structure,
        detail: 'len=${raw.body.length} ${_digest(raw.body)}',
      );
    }

    return detail;
  }

  /// 拉取带会话 Cookie 与 Referer 的题干/答案配图
  Future<Uint8List> fetchImageBytes(String url) {
    return session.getBytes(url, referer: '$base/mooc2/work/list');
  }

  static String messageFor(ChaoxingHomeworkError err) => switch (err) {
        ChaoxingHomeworkError.needLogin => '学习通登录态已失效，请前往内置学习通重新登录',
        ChaoxingHomeworkError.forbidden => '超星拒绝了访问（403），可先在内置网页打开一次作业列表后再回来刷新',
        ChaoxingHomeworkError.captcha => '超星要求完成安全验证码（9010），请在内置网页打开一次通过验证',
        ChaoxingHomeworkError.freq => '请求过于频繁，请稍等片刻后再刷新',
        ChaoxingHomeworkError.offline => '网络连接失败，请检查网络后重试',
        ChaoxingHomeworkError.face => '该课程要求先完成人脸验证，请使用学习通官方 App 验证',
        ChaoxingHomeworkError.readOnly => '当前为只读详情页',
        _ => '作业加载失败，请稍后重试或前往内置网页查看',
      };

  static String _firstNonEmpty(List<String> values) {
    for (final v in values) {
      final t = v.trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  static String _snippet(String text) =>
      text.length <= 140 ? text : text.substring(0, 140);

  static String _digest(String html) {
    final title = ChaoxingHomeworkParser.htmlToText(
      RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false)
              .firstMatch(html)
              ?.group(1) ??
          '',
    );
    final body = ChaoxingHomeworkParser.htmlToText(html);
    return 'title=${_snippet(title)} body=${_snippet(body)}';
  }
}
