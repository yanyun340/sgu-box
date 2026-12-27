import '../domain/chaoxing_homework_models.dart';

/// 学习通作业页面纯函数 HTML 解析器
///
/// 不依赖网络或平台上下文，便于直接拿真实 HTML 样本做离线回归测试：
/// - [parseList]：解析 `stu-work` 聚合页及单课 `mooc2/work/list`
/// - [parseDetail]：解析 `mooc2/work/task` 只读详情页/作答页
class ChaoxingHomeworkParser {
  ChaoxingHomeworkParser._();

  static final RegExp _liGoTaskRe = RegExp(
    r'<li\b([^>]*\bgoTask\b[^>]*)>([\s\S]*?)</li>',
    caseSensitive: false,
  );
  static final RegExp _liGoTaskLooseRe = RegExp(
    r'<li\b([^>]*)>([\s\S]*?goTask[\s\S]*?)</li>',
    caseSensitive: false,
  );
  static final RegExp _questionBlockRe = RegExp(
    r'<div[^>]*\bid="question(\d+)"[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _faceRe = RegExp(
    r'knowledge/startface|人脸信息采集|请使用手机\s*APP\s*采集人脸',
    caseSensitive: false,
  );

  /// 常见 HTML 实体反转义
  static String unescapeHtml(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&ldquo;', '“')
        .replaceAll('&rdquo;', '”')
        .replaceAll('&hellip;', '…')
        .replaceAll('&mdash;', '—')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    });
  }

  /// 去除 HTML 标签并压缩多余空白
  static String htmlToText(String html) {
    if (html.isEmpty) return '';
    final stripped = html
        .replaceAll(
          RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false),
          ' ',
        )
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>|<p\b[^>]*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    return unescapeHtml(stripped)
        .replaceAll(RegExp(r'[ \t\u00A0]+'), ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  /// 从 URL 查询串中按候选名顺序提取参数值
  static String param(String url, List<String> names) {
    final qIdx = url.indexOf('?');
    if (qIdx < 0 || qIdx + 1 >= url.length) return '';
    final query = url.substring(qIdx + 1).split('#').first;
    final pairs = query.split('&');
    for (final name in names) {
      for (final p in pairs) {
        final eq = p.indexOf('=');
        if (eq <= 0) continue;
        if (p.substring(0, eq) == name) {
          final raw = p.substring(eq + 1);
          try {
            return Uri.decodeQueryComponent(raw);
          } catch (_) {
            return raw;
          }
        }
      }
    }
    return '';
  }

  /// 将相对链接补全为完整 HTTPS 链接
  static String absolutize(String url) {
    final u = url.trim();
    if (u.isEmpty) return '';
    if (u.startsWith('http://') || u.startsWith('https://')) return u;
    if (u.startsWith('//')) return 'https:$u';
    if (u.startsWith('/')) return 'https://mooc1.chaoxing.com$u';
    return u;
  }

  /// 判断单次 HTTP 响应是否命中登录失效 / 403 / 频率限制 / 9010
  static ChaoxingHomeworkError classifyResponse(
    int statusCode,
    String body, {
    bool looksLikeList = false,
  }) {
    if (statusCode == 403 ||
        body.contains('403 Forbidden') ||
        body.contains('<title>403')) {
      return ChaoxingHomeworkError.forbidden;
    }
    if (!looksLikeList) {
      if (RegExp(r'【\s*9010\s*】|请输入图片中的验证码|processVerifyPng')
          .hasMatch(body)) {
        return ChaoxingHomeworkError.captcha;
      }
      if (body.contains('访问过于频繁') ||
          body.contains('请求过于频繁') ||
          body.contains('操作太频繁') ||
          body.contains('系统繁忙') ||
          body.contains('安全验证') ||
          body.contains('访问异常')) {
        return ChaoxingHomeworkError.freq;
      }
      if (body.contains('passport2.chaoxing.com/login') ||
          body.contains('passport2.chaoxing.com') ||
          body.contains('请先登录') ||
          body.contains('请重新登录') ||
          body.contains('fanyalogin')) {
        return ChaoxingHomeworkError.needLogin;
      }
    }
    return ChaoxingHomeworkError.none;
  }

  /// 检测页面是否要求人脸识别
  static bool isFaceRequired(String html) => _faceRe.hasMatch(html);

  /// 映射题型编码与中文名
  static ChaoxingQuestionKind kindOf(String typeValue, [String typeName = '']) {
    switch (typeValue.trim()) {
      case '0':
        return ChaoxingQuestionKind.single;
      case '1':
        return ChaoxingQuestionKind.multi;
      case '2':
      case '9':
      case '10':
        return ChaoxingQuestionKind.fill;
      case '3':
        return ChaoxingQuestionKind.judge;
      case '4':
        return typeName.contains('填空')
            ? ChaoxingQuestionKind.fill
            : ChaoxingQuestionKind.essay;
      case '15':
      case '19':
        return ChaoxingQuestionKind.group;
      default:
        if (typeName.contains('多选')) return ChaoxingQuestionKind.multi;
        if (typeName.contains('单选')) return ChaoxingQuestionKind.single;
        if (typeName.contains('判断')) return ChaoxingQuestionKind.judge;
        if (typeName.contains('填空')) return ChaoxingQuestionKind.fill;
        if (typeName.contains('简答') ||
            typeName.contains('论述') ||
            typeName.contains('名词解释') ||
            typeName.contains('计算')) {
          return ChaoxingQuestionKind.essay;
        }
        return ChaoxingQuestionKind.unknown;
    }
  }

  /// 解析作业列表页（兼容 `stu-work` 与 `mooc2/work/list`）
  static List<ChaoxingHomeworkItem> parseList(
    String html, {
    String courseName = '',
    String courseId = '',
    String classId = '',
  }) {
    if (html.trim().isEmpty) return const [];
    var matches = _liGoTaskRe.allMatches(html).toList();
    if (matches.isEmpty) {
      matches = _liGoTaskLooseRe.allMatches(html).toList();
    }
    final dedup = <String, ChaoxingHomeworkItem>{};

    for (final m in matches) {
      final attrs = m.group(1) ?? '';
      final inner = m.group(2) ?? '';

      final dataUrl = unescapeHtml(
        RegExp(r'\bdata="([^"]+)"', caseSensitive: false)
                .firstMatch(attrs)
                ?.group(1) ??
            '',
      );
      final hrefUrl = unescapeHtml(
        RegExp(r'href="([^"]+)"', caseSensitive: false)
                .firstMatch(inner)
                ?.group(1) ??
            '',
      );

      String p2(List<String> names) {
        final v = param(dataUrl, names);
        return v.isNotEmpty ? v : param(hrefUrl, names);
      }

      final plain = htmlToText(inner);
      final status = _findStatus(plain);
      final left = _findLeft(plain);
      final courseMatch = RegExp(r'《([^》]*)》').firstMatch(plain);
      final course = courseMatch != null
          ? unescapeHtml(courseMatch.group(1) ?? '').trim()
          : courseName;
      final name = _findName(inner, plain);

      final workId = p2(const ['taskrefId', 'workId', 'workRelationId']);
      final encTask = p2(const ['enc_task', 'enc']);
      final cpi = p2(const ['cpi']);
      final answerId = p2(const ['answerId', 'workAnswerId']);
      final itemCourseId =
          param(dataUrl, const ['courseId', 'courseid']).isNotEmpty
              ? param(dataUrl, const ['courseId', 'courseid'])
              : courseId;
      final itemClassId =
          param(dataUrl, const ['clazzId', 'classId', 'clazzid']).isNotEmpty
              ? param(dataUrl, const ['clazzId', 'classId', 'clazzid'])
              : classId;

      final done = _isDoneStatus(status);
      // 未交 + 无剩余时间文案 + 灰色状态图标 → 判定已截止，避免历史实训长期挂在待交中
      final grayIcon = RegExp(
        r'''<img[^>]*\bsrc=["']?[^"'\s>]*-gray\.[a-z]+''',
        caseSensitive: false,
      ).hasMatch(inner);

      var leftMinutes = leftMinutesOf(left);
      var closed = _isClosedStatus(status) || (!done && left == '已截止');
      if (!done &&
          leftMinutes == ChaoxingHomeworkItem.maxLeftMinutes &&
          grayIcon) {
        leftMinutes = 0;
        closed = true;
      }

      final activeId = param(dataUrl, const ['activeId']);
      final key = workId.isNotEmpty
          ? workId
          : (activeId.isNotEmpty ? 'act_$activeId' : '');
      if (key.isEmpty) continue;

      final item = ChaoxingHomeworkItem(
        key: key,
        name: name.isNotEmpty ? name : '作业',
        courseName: course,
        courseId: itemCourseId,
        classId: itemClassId,
        workId: workId,
        encTask: encTask,
        cpi: cpi,
        answerId: answerId,
        statusText: status,
        leftText: left,
        isDone: done,
        isClosed: closed,
        leftMinutes: leftMinutes,
        kind: dataUrl.toLowerCase().contains('exam')
            ? ChaoxingHomeworkKind.exam
            : ChaoxingHomeworkKind.homework,
        href: dataUrl,
      );

      final prev = dedup[key];
      if (prev == null) {
        dedup[key] = item;
      } else if (prev.encTask.isEmpty && item.encTask.isNotEmpty) {
        // 同一条作业常出现两条记录，后一条才带签名：优先保留带签名的条目
        dedup[key] = item;
      }
    }

    return dedup.values.toList(growable: false);
  }

  /// 将「剩余 3 天 2 小时」转为分钟数；「已截止」返回 0；未知返回 [ChaoxingHomeworkItem.maxLeftMinutes]
  static int leftMinutesOf(String leftText) {
    if (leftText.trim().isEmpty) return ChaoxingHomeworkItem.maxLeftMinutes;
    if (RegExp(r'已截止|已过期|已结束|逾期').hasMatch(leftText)) return 0;
    var total = 0.0;
    var found = false;
    final re = RegExp(r'(\d+(?:\.\d+)?)\s*(天|日|小时|时|分钟|分)');
    for (final m in re.allMatches(leftText)) {
      final n = double.tryParse(m.group(1) ?? '');
      if (n == null) continue;
      switch (m.group(2)) {
        case '天':
        case '日':
          total += n * 24 * 60;
        case '小时':
        case '时':
          total += n * 60;
        default:
          total += n;
      }
      found = true;
    }
    return found ? total.toInt() : ChaoxingHomeworkItem.maxLeftMinutes;
  }

  /// 解析只读作业详情页 / 作答页
  static ChaoxingHomeworkDetail parseDetail(
    String html, {
    String pageUrl = '',
  }) {
    if (html.trim().isEmpty) {
      return ChaoxingHomeworkDetail(pageUrl: pageUrl);
    }

    final hidden = parseHiddenPairs(html);
    final formAction = unescapeHtml(
      RegExp(
            r'<form[^>]*\baction="([^"]*addStudentWorkNewWeb[^"]*)"',
            caseSensitive: false,
          ).firstMatch(html)?.group(1) ??
          '',
    );
    final encWork = hidden['enc_work'] ?? param(pageUrl, const ['enc']);

    final rawTitle = htmlToText(
      RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false)
              .firstMatch(html)
              ?.group(1) ??
          '',
    ).replaceAll(RegExp(r'-学习通$'), '').trim();

    final markTitle = htmlToText(
      RegExp(
            r'<h2[^>]*class="[^"]*mark_title[^"]*"[^>]*>([\s\S]*?)</h2>',
            caseSensitive: false,
          ).firstMatch(html)?.group(1) ??
          '',
    ).trim();

    final title = markTitle.isNotEmpty ? markTitle : rawTitle;
    final hasForm = formAction.isNotEmpty || encWork.isNotEmpty;
    final questions = parseQuestions(html);
    final looksDetail = rawTitle.contains('作业详情') ||
        rawTitle.contains('查看详情') ||
        html.contains('查看模式');
    final readOnly = looksDetail || !hasForm;

    final fullScore = double.tryParse(
      RegExp(r'满分[：:]\s*(\d+(?:\.\d+)?)').firstMatch(html)?.group(1) ?? '',
    );
    final myTotalScore = double.tryParse(
      RegExp(
            r'class="[^"]*(?:scoreNum|mark_score)[^"]*"[^>]*>[\s\S]*?(\d+(?:\.\d+)?)',
            caseSensitive: false,
          ).firstMatch(html)?.group(1) ??
          '',
    );
    final deadlineText = RegExp(r'(?:截止时间|作业截止)[：:]?\s*([^<\n]{6,40})')
            .firstMatch(htmlToText(html))
            ?.group(1)
            ?.trim() ??
        '';
    final courseName = unescapeHtml(
      RegExp(r'《([^》]*)》').firstMatch(html)?.group(1) ?? '',
    ).trim();

    final submitted = looksDetail ||
        (RegExp(r'已提交|已交|已批阅').hasMatch(rawTitle) &&
            !RegExp(r'重新提交|修改答案').hasMatch(html));

    return ChaoxingHomeworkDetail(
      pageUrl: pageUrl,
      title: title.isNotEmpty ? title : '作业详情',
      courseName: courseName,
      courseId: param(pageUrl, const ['courseId', 'courseid']),
      classId: param(pageUrl, const ['classId', 'clazzId', 'clazzid']),
      cpi: param(pageUrl, const ['cpi']),
      workId: param(pageUrl, const ['workId', 'taskrefId']),
      answerId: param(pageUrl, const ['answerId', 'workAnswerId']),
      questions: questions,
      deadlineText: deadlineText,
      fullScore: fullScore,
      myTotalScore: myTotalScore,
      submitted: submitted,
      readOnly: readOnly,
      attachments: parseAttachments(html),
      faceRequired: isFaceRequired(html),
      fallbackText:
          questions.isEmpty ? _truncate(htmlToText(html), 2000) : '',
    );
  }

  /// 提取页面所有非交互 `<input>` 的 `name -> value` 映射
  static Map<String, String> parseHiddenPairs(String html) {
    final out = <String, String>{};
    final inputRe = RegExp(r'<input\b([^>]*)>', caseSensitive: false);
    final nameRe = RegExp(r'\bname="([^"]*)"', caseSensitive: false);
    final valueRe = RegExp(r'\bvalue="([^"]*)"', caseSensitive: false);
    final skipTypeRe = RegExp(
      r'\btype\s*=\s*"?(submit|button|file|radio|checkbox|reset)',
      caseSensitive: false,
    );

    for (final m in inputRe.allMatches(html)) {
      final attrs = m.group(1) ?? '';
      final name = nameRe.firstMatch(attrs)?.group(1) ?? '';
      if (name.isEmpty || out.containsKey(name)) continue;
      if (skipTypeRe.hasMatch(attrs)) continue;
      final value = valueRe.firstMatch(attrs)?.group(1) ?? '';
      out[name] = unescapeHtml(value);
    }
    return out;
  }

  /// 逐题解析（优先 `id="question{N}"`，兜底 `class="questionLi"`）
  static List<ChaoxingHomeworkQuestion> parseQuestions(String html) {
    final marks = _questionBlockRe.allMatches(html).toList();
    if (marks.isEmpty) return _parseQuestionLi(html);

    final groups = _parseGroupContainers(html);
    final out = <ChaoxingHomeworkQuestion>[];
    for (var i = 0; i < marks.length; i++) {
      final m = marks[i];
      final qid = m.group(1) ?? '${i + 1}';
      final start = m.end;
      final end = i + 1 < marks.length ? marks[i + 1].start : html.length;
      final block = html.substring(start, end.clamp(start, html.length));

      _GroupContainer? owner;
      for (final g in groups) {
        if (m.start >= g.start && m.start <= g.end) {
          owner = g;
          break;
        }
      }

      out.add(
        _parseOneBlock(
          qid: qid,
          index: i + 1,
          block: block,
          groupId: owner?.id ?? '',
          groupStem: owner?.stem ?? '',
        ),
      );
    }
    return out;
  }

  /// 解析作业附件（兼容老版 `<p class="attach">` 与新版 `<iframe class="attach-iframe">`）
  static List<ChaoxingHomeworkAttachment> parseAttachments(String html) {
    if (html.isEmpty) return const [];
    final out = <ChaoxingHomeworkAttachment>[];

    final attachPRe = RegExp(
      r'<p[^>]*class="[^"]*\battach\b[^"]*"[^>]*>([\s\S]*?)</p>',
      caseSensitive: false,
    );
    final linkRe = RegExp(
      r'<a\b([^>]*)>([\s\S]*?)</a>',
      caseSensitive: false,
    );
    for (final m in attachPRe.allMatches(html)) {
      final a = linkRe.firstMatch(m.group(1) ?? '');
      if (a == null) continue;
      final attrs = a.group(1) ?? '';
      final href = unescapeHtml(
        RegExp(r'\bhref="([^"]*)"', caseSensitive: false)
                .firstMatch(attrs)
                ?.group(1) ??
            '',
      );
      if (href.isEmpty) continue;
      final type = RegExp(r'\btype="([^"]*)"', caseSensitive: false)
              .firstMatch(attrs)
              ?.group(1) ??
          '';
      final name = htmlToText(a.group(2) ?? '').trim();
      out.add(
        ChaoxingHomeworkAttachment(
          name: name.isNotEmpty ? name : '附件',
          href: absolutize(href),
          type: type,
        ),
      );
    }

    final iframeRe = RegExp(r'<iframe\b([^>]*)>', caseSensitive: false);
    for (final m in iframeRe.allMatches(html)) {
      final attrs = m.group(1) ?? '';
      if (!RegExp(r'attach-iframe', caseSensitive: false).hasMatch(attrs)) {
        continue;
      }
      final name = unescapeHtml(
        RegExp(r'\bfilename="([^"]*)"', caseSensitive: false)
                .firstMatch(attrs)
                ?.group(1) ??
            '',
      ).trim();
      if (name.isEmpty) continue;
      if (out.any((e) => e.name == name)) continue;
      final type = RegExp(r'\bfiletype="([^"]*)"', caseSensitive: false)
              .firstMatch(attrs)
              ?.group(1) ??
          '';
      final size = RegExp(r'\bfilesize="([^"]*)"', caseSensitive: false)
              .firstMatch(attrs)
              ?.group(1) ??
          '';
      out.add(
        ChaoxingHomeworkAttachment(
          name: name,
          type: type,
          size: size,
        ),
      );
    }
    return out;
  }

  /// 提取 JS 变量（`var name = "val"` 或 `"name":"val"`）
  static String extractJsVar(String html, String name) {
    final escaped = RegExp.escape(name);
    final patterns = [
      RegExp('''(?:var|let|const)?\\s*$escaped\\s*[:=]\\s*["']([^"']{1,200})["']'''),
      RegExp('"$escaped"\\s*:\\s*"([^"]{1,200})"'),
    ];
    for (final p in patterns) {
      final hit = p.firstMatch(html)?.group(1);
      if (hit != null && hit.isNotEmpty) return hit;
    }
    return '';
  }

  static List<_GroupContainer> _parseGroupContainers(String html) {
    final re = RegExp(
      r'<div[^>]*class="[^"]*\breading_answer\b[^"]*\breadingItem(\d+)\b[^"]*"[^>]*>',
      caseSensitive: false,
    );
    final divTagRe = RegExp(r'</?div\b[^>]*>', caseSensitive: false);
    final heads = re.allMatches(html).toList();
    if (heads.isEmpty) return const [];
    final out = <_GroupContainer>[];
    for (var i = 0; i < heads.length; i++) {
      final m = heads[i];
      final id = 'readingItem${m.group(1)}';
      final from = m.start;
      final limit =
          i + 1 < heads.length ? heads[i + 1].start : html.length;
      // 通过平衡 <div> 嵌套深度精确定位当前材料题容器结束边界，避免吞并后续独立题目
      var to = limit - 1;
      var depth = 1;
      for (final tagMatch in divTagRe.allMatches(html, m.end)) {
        if (tagMatch.start >= limit) break;
        final rawTag = tagMatch.group(0) ?? '';
        if (rawTag.startsWith('</')) {
          depth--;
          if (depth == 0) {
            to = tagMatch.start;
            break;
          }
        } else if (!rawTag.endsWith('/>')) {
          depth++;
        }
      }
      final headEnd = (m.end + 1200).clamp(m.end, limit);
      final head = html.substring(m.end, headEnd);
      final stemMatch = RegExp(
        r'<div[^>]*class="[^"]*reader_answer_tit[^"]*"[^>]*>([\s\S]*?)</div>',
        caseSensitive: false,
      ).firstMatch(head);
      final stem = stemMatch != null ? htmlToText(stemMatch.group(1) ?? '') : '';
      out.add(_GroupContainer(id: id, start: from, end: to, stem: stem));
    }
    return out;
  }

  static List<ChaoxingHomeworkQuestion> _parseQuestionLi(String html) {
    final re = RegExp(
      r'<div[^>]*class="[^"]*\bquestionLi\b[^"]*"[^>]*>',
      caseSensitive: false,
    );
    final marks = re.allMatches(html).toList();
    if (marks.isEmpty) return const [];
    final out = <ChaoxingHomeworkQuestion>[];
    for (var i = 0; i < marks.length; i++) {
      final start = marks[i].end;
      final end = i + 1 < marks.length ? marks[i + 1].start : html.length;
      final block = html.substring(start, end.clamp(start, html.length));
      final qid = RegExp(r'\bname="answer(\d+)"', caseSensitive: false)
              .firstMatch(block)
              ?.group(1) ??
          '${i + 1}';
      out.add(_parseOneBlock(qid: qid, index: i + 1, block: block));
    }
    return out;
  }

  static ChaoxingHomeworkQuestion _parseOneBlock({
    required String qid,
    required int index,
    required String block,
    String groupId = '',
    String groupStem = '',
  }) {
    final typeValue = RegExp(
          '<input[^>]*\\bname="answertype$qid"[^>]*\\bvalue="([^"]*)"',
          caseSensitive: false,
        ).firstMatch(block)?.group(1) ??
        RegExp(
          '<select[^>]*\\bname="answertype$qid"[^>]*>[\\s\\S]*?<option[^>]*\\bselected[^>]*\\bvalue="([^"]*)"',
          caseSensitive: false,
        ).firstMatch(block)?.group(1) ??
        '';

    final typeName = RegExp(
          r'(单选题|多选题|判断题|填空题|简答题|论述题|名词解释|计算题|其他题?)',
        ).firstMatch(htmlToText(_truncate(block, 600)))?.group(1) ??
        '';

    final kind = kindOf(typeValue, typeName);

    String? stemHtml;
    for (final p in const [
      r'<div[^>]*class="[^"]*mark_name[^"]*"[^>]*>([\s\S]*?)</div>',
      r'<h3[^>]*class="[^"]*colorDeep[^"]*"[^>]*>([\s\S]*?)</h3>',
      r'<div[^>]*class="[^"]*qtContent[^"]*"[^>]*>([\s\S]*?)</div>',
    ]) {
      final hit = RegExp(p, caseSensitive: false).firstMatch(block)?.group(1);
      if (hit != null && hit.isNotEmpty) {
        stemHtml = hit;
        break;
      }
    }

    final parsedStem = stemHtml != null ? htmlToText(stemHtml).trim() : '';
    final stem = parsedStem.isNotEmpty
        ? parsedStem
        : _truncate(htmlToText(block), 300);

    final stemImages = _extractImages(stemHtml ?? '');

    final options = (kind == ChaoxingQuestionKind.single ||
            kind == ChaoxingQuestionKind.multi ||
            kind == ChaoxingQuestionKind.judge)
        ? _parseOptions(block)
        : const <ChaoxingQuestionOption>[];

    final answerFieldId = 'answer$qid';
    final existingInput = RegExp(
          '<input[^>]*\\bid="$answerFieldId"[^>]*\\bvalue="([^"]*)"',
          caseSensitive: false,
        ).firstMatch(block)?.group(1) ??
        RegExp(
          '<textarea[^>]*\\bid="$answerFieldId"[^>]*>([\\s\\S]*?)</textarea>',
          caseSensitive: false,
        ).firstMatch(block)?.group(1) ??
        '';
    final existing = unescapeHtml(existingInput).trim();
    final checked = _parseChecked(block);

    // 已交只读页：「我的答案」在 <dd class="stuAnswerContent"> 或 <dd class="mark_answer">
    var myAnswerHtml = '';
    for (final p in const [
      r'<dd[^>]*class="[^"]*stuAnswerContent[^"]*"[^>]*>([\s\S]*?)</dd>',
      r'<div[^>]*class="[^"]*stuAnswerContent[^"]*"[^>]*>([\s\S]*?)</div>',
      r'<dd[^>]*class="[^"]*mark_answer[^"]*"[^>]*>([\s\S]*?)</dd>',
    ]) {
      final hit = RegExp(p, caseSensitive: false).firstMatch(block)?.group(1);
      if (hit != null && hit.trim().isNotEmpty) {
        myAnswerHtml = hit;
        break;
      }
    }

    final myAnswerText = htmlToText(myAnswerHtml)
        .replaceFirst(RegExp(r'^我的答案\s*[：:]?\s*'), '')
        .trim();
    final myAnswerImages = _extractImages(_truncate(myAnswerHtml, 6000));

    final score = double.tryParse(
      RegExp(
            r'totalScore[^>]*>\s*<i[^>]*>\s*(\d+(?:\.\d+)?)\s*</i>',
            caseSensitive: false,
          ).firstMatch(block)?.group(1) ??
          '',
    );

    final editorFieldMatches = RegExp(
      '<(?:textarea|input)[^>]*\\b(?:id|name)="(answerEditor$qid\\d*|answer$qid\\d*)"',
      caseSensitive: false,
    ).allMatches(block);
    final editorFields = <String>{
      for (final m in editorFieldMatches)
        if ((m.group(1) ?? '').isNotEmpty) m.group(1)!,
    };

    var blanks = 0;
    if (editorFields.length > 1) {
      blanks = editorFields.length;
    } else if (kind == ChaoxingQuestionKind.fill) {
      final count = RegExp(r'\[空\]|（\s*）|\(\s*\)').allMatches(stem).length;
      blanks = count > 0 ? count : 1;
    }

    final existingAnswer = checked.isNotEmpty
        ? checked
        : (existing.isNotEmpty ? htmlToText(existing) : myAnswerText);

    return ChaoxingHomeworkQuestion(
      index: index,
      questionId: qid,
      kind: kind,
      typeValue: typeValue,
      stem: stem,
      stemImages: stemImages,
      options: options,
      existingAnswer: existingAnswer,
      score: score,
      blanks: blanks,
      groupId: groupId,
      groupStem: groupStem,
      myAnswerImages: myAnswerImages,
    );
  }

  static List<String> _extractImages(String html) {
    if (html.isEmpty) return const [];
    final out = <String>[];
    final seen = <String>{};
    final imgRe = RegExp(
      r'''<img[^>]+src=["']([^"']+)''',
      caseSensitive: false,
    );
    for (final m in imgRe.allMatches(html)) {
      final raw = (m.group(1) ?? '').trim();
      if (raw.isEmpty || raw.contains('popClose') || raw.contains('/images/')) {
        continue;
      }
      final abs = absolutize(raw);
      if (abs.isNotEmpty && seen.add(abs)) {
        out.add(abs);
      }
    }
    return out;
  }

  static List<ChaoxingQuestionOption> _parseOptions(String block) {
    final out = <ChaoxingQuestionOption>[];
    final inputRe = RegExp(
      r'<input\b[^>]*\btype="(?:radio|checkbox)"[^>]*>',
      caseSensitive: false,
    );
    for (final m in inputRe.allMatches(block)) {
      final tag = m.group(0) ?? '';
      final value = RegExp(r'\bvalue="([^"]*)"', caseSensitive: false)
              .firstMatch(tag)
              ?.group(1) ??
          '';
      if (value.isEmpty) continue;
      final id = RegExp(r'\bid="([^"]*)"', caseSensitive: false)
              .firstMatch(tag)
              ?.group(1) ??
          '';
      String? labelHtml;
      if (id.isNotEmpty) {
        labelHtml = RegExp(
          '<label[^>]*\\bfor="${RegExp.escape(id)}"[^>]*>([\\s\\S]*?)</label>',
          caseSensitive: false,
        ).firstMatch(block)?.group(1);
      }
      final afterEnd = (m.end + 260).clamp(m.end, block.length);
      final fallbackAfter = block.substring(m.end, afterEnd);
      final optionText = htmlToText(labelHtml ?? fallbackAfter)
          .replaceFirst(RegExp(r'^[A-Za-z][\.、\s]+'), '')
          .trim();
      out.add(
        ChaoxingQuestionOption(
          key: value,
          label: value,
          text: optionText,
        ),
      );
    }
    if (out.isNotEmpty) return out;

    final liRe = RegExp(r'<li\b[^>]*>([\s\S]*?)</li>', caseSensitive: false);
    for (final m in liRe.allMatches(block)) {
      final t = htmlToText(m.group(1) ?? '').trim();
      if (t.isEmpty || t.length > 200) continue;
      final firstChar = t[0].toUpperCase();
      if (RegExp(r'^[A-Z]$').hasMatch(firstChar)) {
        out.add(
          ChaoxingQuestionOption(
            key: firstChar,
            label: firstChar,
            text: t.substring(1).replaceFirst(RegExp(r'^[\.、\s．]+'), ''),
          ),
        );
      }
    }
    return out;
  }

  static String _parseChecked(String block) {
    final letters = <String>[];
    final inputRe = RegExp(
      r'<input\b[^>]*\btype="(?:radio|checkbox)"[^>]*>',
      caseSensitive: false,
    );
    for (final m in inputRe.allMatches(block)) {
      final tag = m.group(0) ?? '';
      final lower = tag.toLowerCase();
      if (!lower.contains('checked') && !lower.contains('check_answer')) {
        continue;
      }
      final value = RegExp(r'\bvalue="([^"]*)"', caseSensitive: false)
              .firstMatch(tag)
              ?.group(1) ??
          '';
      if (value.isNotEmpty) letters.add(value);
    }
    letters.sort();
    return letters.join();
  }

  static String _findStatus(String plain) {
    final m = RegExp(
      r'(未提交|未交|待提交|未完成|未开始|已完成|已提交|已批阅|已批复|已通过|已评分|已打分|已交|待批阅|待评分)',
    ).firstMatch(plain);
    if (m != null) return m.group(1)!;
    final aria = RegExp(r'作业状态[：:]\s*([^\s，,。]{1,8})').firstMatch(plain);
    return aria?.group(1) ?? '';
  }

  static String _findLeft(String plain) {
    final m1 = RegExp(r'(剩余[^\n]{0,16}|已过期|已结束|逾期|已截止)').firstMatch(plain);
    if (m1 != null) return m1.group(0)!.trim();
    final m2 = RegExp(r'(\d{1,3}\s*(?:天|小时|分钟|日))').firstMatch(plain);
    return m2?.group(0)?.trim() ?? '';
  }

  static String _findName(String inner, String plain) {
    final pMatch =
        RegExp(r'<p[^>]*>([\s\S]*?)</p>', caseSensitive: false).firstMatch(inner);
    if (pMatch != null) {
      final t = htmlToText(pMatch.group(1) ?? '').trim();
      if (t.isNotEmpty && t.length < 120 && !t.startsWith('《')) {
        return t;
      }
    }
    final courseMatch = RegExp(r'《([^》]*)》').firstMatch(plain);
    if (courseMatch != null) {
      return unescapeHtml(courseMatch.group(1) ?? '').trim();
    }
    return _truncate(plain, 40).trim();
  }

  static bool _isDoneStatus(String status) => RegExp(
        r'已完成|已提交|已批阅|已批复|已通过|已评分|已打分|已交|待批阅|待评分',
      ).hasMatch(status);

  static bool _isClosedStatus(String status) =>
      status.contains('已过期') ||
      status.contains('已结束') ||
      status.contains('逾期');

  static String _truncate(String s, int maxLen) =>
      s.length <= maxLen ? s : s.substring(0, maxLen);
}

class _GroupContainer {
  const _GroupContainer({
    required this.id,
    required this.start,
    required this.end,
    required this.stem,
  });

  final String id;
  final int start;
  final int end;
  final String stem;
}
