import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pickup_collector_service.dart';

/// 快递取件码记录模型
class PickupRecord {
  const PickupRecord({
    required this.id,
    required this.station,
    required this.code,
    required this.rawSnippet,
    required this.createdAt,
    this.isPickedUp = false,
  });

  final String id;
  final String station;
  final String code;
  final String rawSnippet;
  final DateTime createdAt;
  final bool isPickedUp;

  (String, String) get parcelKey => (station.trim(), code.trim().toUpperCase());

  PickupRecord copyWith({
    String? id,
    String? station,
    String? code,
    String? rawSnippet,
    DateTime? createdAt,
    bool? isPickedUp,
  }) {
    return PickupRecord(
      id: id ?? this.id,
      station: station ?? this.station,
      code: code ?? this.code,
      rawSnippet: rawSnippet ?? this.rawSnippet,
      createdAt: createdAt ?? this.createdAt,
      isPickedUp: isPickedUp ?? this.isPickedUp,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'station': station,
      'code': code,
      'rawSnippet': rawSnippet,
      'createdAt': createdAt.toIso8601String(),
      'isPickedUp': isPickedUp,
    };
  }

  factory PickupRecord.fromMap(Map<String, dynamic> map) {
    return PickupRecord(
      id: map['id']?.toString() ??
          'pk_${DateTime.now().microsecondsSinceEpoch}',
      station: map['station']?.toString() ?? '快递驿站',
      code: map['code']?.toString() ?? '',
      rawSnippet: map['rawSnippet']?.toString() ?? '',
      createdAt: DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      isPickedUp: map['isPickedUp'] == true,
    );
  }

  static String encodeList(List<PickupRecord> list) =>
      jsonEncode(list.map((e) => e.toMap()).toList());

  static List<PickupRecord> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    final ids = <String>{};
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(PickupRecord.fromMap)
        .map((r) => r.withUniqueId(ids))
        .toList();
  }

  PickupRecord withUniqueId(Set<String> ids) {
    if (ids.add(id)) return this;
    var suffix = 1;
    while (!ids.add('${id}_$suffix')) {
      suffix++;
    }
    return copyWith(id: '${id}_$suffix');
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PickupRecord &&
        other.id == id &&
        other.station == station &&
        other.code == code &&
        other.rawSnippet == rawSnippet &&
        other.createdAt == createdAt &&
        other.isPickedUp == isPickedUp;
  }

  @override
  int get hashCode =>
      Object.hash(id, station, code, rawSnippet, createdAt, isPickedUp);
}

/// 纯 Dart 快递短信 / 剪贴板取件码智能提取器
class PickupCodeExtractor {
  PickupCodeExtractor._();

  static const _stationPatterns = <(String, String)>[
    ('菜鸟驿站', '菜鸟驿站'),
    ('菜鸟', '菜鸟驿站'),
    ('淘宝', '淘宝快递'),
    ('天猫', '淘宝快递'),
    ('多多买菜', '多多买菜'),
    ('拼多多驿站', '拼多多驿站'),
    ('拼多多', '拼多多驿站'),
    ('抖音电商', '抖音快递'),
    ('抖音', '抖音快递'),
    ('京东快递', '京东快递'),
    ('京东自提', '京东自提'),
    ('京东物流', '京东快递'),
    ('京东', '京东快递'),
    ('兔喜生活', '兔喜生活'),
    ('兔喜', '兔喜生活'),
    ('丰巢', '丰巢快递柜'),
    ('妈妈驿站', '妈妈驿站'),
    ('极兔', '极兔速递'),
    ('顺丰', '顺丰速运'),
    ('中通', '中通快递'),
    ('圆通', '圆通速递'),
    ('韵达', '韵达快递'),
    ('申通', '申通快递'),
  ];

  static final _expressContextRegex = RegExp(
    r'驿站|快递|包裹|代收|丰巢|菜鸟|淘宝|天猫|兔喜|多多买菜|拼多多|抖音|京东|妈妈驿站|极兔|顺丰|中通|圆通|韵达|申通|取件|提货|取货|开箱|货架|领件|自提',
  );

  static final _sensitiveExcludeRegex = RegExp(
    r'验证码|动态码|校验码|动态密码|登录密码|支付密码|交易密码|银行|余额|扣款|转账|信用卡|储蓄卡|借记卡|银行卡尾号|(?:信用卡|储蓄卡|借记卡|账户)尾号|尾号\s*\d{4}\s*的?(?:银行卡|信用卡|储蓄卡|借记卡|账户)',
  );

  /// 匹配关键词后的取件码段落（支持多个取件码用顿号/逗号/斜杠分隔）
  static final _keywordCodeRegex = RegExp(
    r'(?:凭?取件码|提货码|取货码|取件编号|开箱码|取件密码|开箱密码|货架号|凭码)\s*(?:为|是|:|：)?\s*[【\[《「]?\s*([A-Za-z0-9]{1,4}(?:-[A-Za-z0-9]{1,5}){1,3}|[A-Za-z]?\d{4,8})(?:\s*[、,，/和及]\s*([A-Za-z0-9]{1,4}(?:-[A-Za-z0-9]{1,5}){1,3}|[A-Za-z]?\d{4,8}))*',
  );

  /// 单个候选码提取（用于在关键词匹配段落内拆出多个连续取件码）
  static final _singleCodeRegex = RegExp(
    r'[A-Za-z0-9]{1,4}(?:-[A-Za-z0-9]{1,5}){1,3}|[A-Za-z]?\d{4,8}',
  );

  /// 兜底：存在明确快递上下文时，匹配典型货架格式（如 12-3-4056 / A-08-231）
  static final _shelfFallbackRegex = RegExp(
    r'(?<![A-Za-z0-9-])([A-Za-z]?\d{1,3}-\d{1,3}-\d{2,5}|[A-Za-z]-\d{1,3}-\d{2,5})(?![A-Za-z0-9-])',
  );

  /// 排除常见日期（如 2026-12-02）
  static final _dateLikeRegex = RegExp(r'^(?:19|20)\d{2}-\d{1,2}-\d{1,2}$');

  /// 排除中国大陆 11 位手机号
  static final _phoneLikeRegex = RegExp(r'^1[3-9]\d{9}$');

  /// 短信签名提取【xxx】
  static final _signatureRegex = RegExp(r'【([^】]{2,16})】');

  /// 从原始短信、通知或剪贴板文本中智能提取快递取件码列表
  static List<PickupRecord> extract(
    String rawText, {
    DateTime? now,
    String? fallbackStation,
  }) {
    final cleaned = rawText.trim();
    if (cleaned.isEmpty) return const [];

    final timestamp = now ?? DateTime.now();
    // 支持一次粘贴多条短信（按换行分段独立识别驿站）
    final segments = cleaned
        .split(RegExp(r'\r?\n+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final results = <PickupRecord>[];
    final seenCodes = <String>{};
    var seq = 0;

    for (final segment in segments) {
      if (_sensitiveExcludeRegex.hasMatch(segment)) {
        continue;
      }
      if (!_expressContextRegex.hasMatch(segment)) {
        continue;
      }

      final detected = _detectStation(segment);
      final station = (detected == '快递驿站' &&
              fallbackStation != null &&
              fallbackStation.trim().isNotEmpty &&
              fallbackStation != '短信')
          ? fallbackStation.trim()
          : detected;
      final extractedCodes = <String>[];

      for (final match in _keywordCodeRegex.allMatches(segment)) {
        final fullMatch = match.group(0) ?? '';
        // 去掉前缀关键词部分再拆分所有连续码
        final afterKeyword = fullMatch.replaceFirst(
          RegExp(
            r'^(?:凭?取件码|提货码|取货码|取件编号|开箱码|取件密码|开箱密码|货架号|凭码)\s*(?:为|是|:|：)?\s*',
          ),
          '',
        );
        for (final codeMatch in _singleCodeRegex.allMatches(afterKeyword)) {
          final candidate = codeMatch.group(0)!.toUpperCase();
          if (_isValidCode(candidate)) {
            extractedCodes.add(candidate);
          }
        }
      }

      // 若关键词正则未命中，尝试货架号兜底提取
      if (extractedCodes.isEmpty) {
        for (final match in _shelfFallbackRegex.allMatches(segment)) {
          final candidate = match.group(1)!.toUpperCase();
          if (_isValidCode(candidate)) {
            extractedCodes.add(candidate);
          }
        }
      }

      final snippet =
          segment.length > 120 ? '${segment.substring(0, 120)}…' : segment;

      for (final code in extractedCodes) {
        final dedupKey = '$station::$code';
        if (seenCodes.add(dedupKey)) {
          seq++;
          results.add(
            PickupRecord(
              id: 'pk_${timestamp.microsecondsSinceEpoch}_$seq',
              station: station,
              code: code,
              rawSnippet: snippet,
              createdAt: timestamp,
            ),
          );
        }
      }
    }

    return results;
  }

  static String _detectStation(String text) {
    for (final (keyword, label) in _stationPatterns) {
      if (text.contains(keyword)) return label;
    }
    final sigMatch = _signatureRegex.firstMatch(text);
    if (sigMatch != null) {
      final sig = sigMatch.group(1)!.trim();
      if (RegExp(r'驿站|快递|速递|物流|柜|买菜|自提').hasMatch(sig)) {
        return sig;
      }
    }
    return '快递驿站';
  }

  static bool _isValidCode(String code) {
    if (code.isEmpty) return false;
    if (_dateLikeRegex.hasMatch(code)) return false;
    if (_phoneLikeRegex.hasMatch(code)) return false;
    // 纯数字长度限制在 4~8 位，避免误匹配单号或手机号
    if (RegExp(r'^\d+$').hasMatch(code)) {
      return code.length >= 4 && code.length <= 8;
    }
    return true;
  }
}

/// 待取快递取件码持久化 Notifier
class PickupRecordsNotifier extends Notifier<List<PickupRecord>> {
  static const _storageKey = 'sgu_box_pickup_records_v1';

  Future<void>? _loadFuture;
  int _mutationEpoch = 0;
  bool _disposed = false;

  @override
  List<PickupRecord> build() {
    _disposed = false;
    _mutationEpoch = 0;
    ref.onDispose(() => _disposed = true);
    _loadFuture = _load();
    return const [];
  }

  Future<void> _ensureLoaded() async {
    await _loadFuture;
  }

  Future<void> _load() async {
    final startEpoch = _mutationEpoch;
    final prefs = await SharedPreferences.getInstance();
    if (_disposed || startEpoch != _mutationEpoch) return;
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = PickupRecord.decodeList(raw);
      if (_disposed || startEpoch != _mutationEpoch) return;
      state = decoded;
    } catch (_) {
      // 忽略损坏缓存
    }
  }

  Future<void> _persist(List<PickupRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, PickupRecord.encodeList(records));
  }

  /// 从短信或剪贴板文本批量识别并追加未重复的取件码，返回新增条数
  Future<int> importFromText(String rawText) async {
    await _ensureLoaded();
    if (_disposed) return 0;
    final extracted = PickupCodeExtractor.extract(rawText);
    if (extracted.isEmpty) return 0;

    final existingActiveCodes = state
        .where((r) => !r.isPickedUp)
        .map((r) => r.parcelKey)
        .toSet();

    final ids = state.map((r) => r.id).toSet();
    final toAdd = <PickupRecord>[];
    for (final record in extracted) {
      if (existingActiveCodes.add(record.parcelKey)) {
        toAdd.add(record.withUniqueId(ids));
      }
    }

    if (toAdd.isEmpty) return 0;

    _mutationEpoch++;
    final next = [...toAdd, ...state];
    state = next;
    await _persist(next);
    return toAdd.length;
  }

  /// 从 Android 通知栏监听队列同步新捕获的取件码
  Future<int> syncFromNotifications() async {
    final msgs = await PickupCollectorService.consumeCapturedNotifications();
    if (msgs.isEmpty) return 0;
    return importCapturedMessages(msgs);
  }

  /// 从 Android 最近 N 天短信回溯扫描取件码
  Future<int> syncFromRecentSms({int days = 7}) async {
    final msgs = await PickupCollectorService.readRecentSms(days: days);
    if (msgs.isEmpty) return 0;
    return importCapturedMessages(msgs);
  }

  /// 合并已捕获的短信/通知取件码：
  /// 按驿站和取件码去重，并跳过同一条历史已取短信（同站同码且时间差 <= 5 分钟），
  /// 允许后续新包裹复用已取走的历史货架号/柜格取件码。
  @visibleForTesting
  Future<int> importCapturedMessages(List<CapturedPickupMessage> msgs) async {
    await _ensureLoaded();
    if (_disposed) return 0;
    final activeCodes = state
        .where((r) => !r.isPickedUp)
        .map((r) => r.parcelKey)
        .toSet();
    final ids = state.map((r) => r.id).toSet();
    final pickedRecords = state.where((r) => r.isPickedUp).toList();
    final toAdd = <PickupRecord>[];
    for (final msg in msgs) {
      final extracted = PickupCodeExtractor.extract(
        msg.text,
        now: msg.timestamp,
        fallbackStation: msg.source,
      );
      for (final rec in extracted) {
        final key = rec.parcelKey;
        if (activeCodes.contains(key)) continue;
        final isSamePickedHistory = pickedRecords.any(
          (old) =>
              old.parcelKey == key &&
              old.createdAt.difference(rec.createdAt).abs() <=
                  const Duration(minutes: 5),
        );
        if (isSamePickedHistory) continue;
        activeCodes.add(key);
        toAdd.add(rec.withUniqueId(ids));
      }
    }
    if (toAdd.isEmpty) return 0;
    _mutationEpoch++;
    final next = [...toAdd, ...state]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    state = next;
    await _persist(next);
    return toAdd.length;
  }

  /// 手动添加一条取件码
  Future<void> addRecord(PickupRecord record) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final next = [record.withUniqueId(state.map((r) => r.id).toSet()), ...state];
    state = next;
    await _persist(next);
  }

  /// 切换已取件 / 待取件状态
  Future<void> togglePickedUp(String id) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final next = state
        .map((r) => r.id == id ? r.copyWith(isPickedUp: !r.isPickedUp) : r)
        .toList();
    state = next;
    await _persist(next);
  }

  /// 删除单条记录
  Future<void> removeRecord(String id) async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final next = state.where((r) => r.id != id).toList();
    state = next;
    await _persist(next);
  }

  /// 一键清空已取件记录
  Future<void> clearPickedUp() async {
    await _ensureLoaded();
    if (_disposed) return;
    _mutationEpoch++;
    final next = state.where((r) => !r.isPickedUp).toList();
    state = next;
    await _persist(next);
  }
}

final pickupRecordsProvider =
    NotifierProvider<PickupRecordsNotifier, List<PickupRecord>>(
  PickupRecordsNotifier.new,
);
