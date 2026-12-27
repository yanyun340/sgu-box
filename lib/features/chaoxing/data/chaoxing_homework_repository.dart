import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/chaoxing_homework_models.dart';
import 'chaoxing_homework_api.dart';
import 'chaoxing_homework_session.dart';
import 'chaoxing_repository.dart';

/// 学习通原生只读作业仓储（负责双通道拉取、串行防风控、6h 本地缓存与详情自愈）
class ChaoxingHomeworkRepository {
  ChaoxingHomeworkRepository({
    ChaoxingHomeworkSession? session,
    ChaoxingHomeworkApi? api,
    Future<void> Function(Duration)? delayFn,
  })  : session = session ?? ChaoxingHomeworkSession(),
        _delay = delayFn ?? Future<void>.delayed {
    this.api = api ?? ChaoxingHomeworkApi(session: this.session);
  }

  static const String _snapshotKey = 'sgu_box_chaoxing_hw_snapshot_v1';

  /// 列表快照默认缓存 6 小时（作业状态变化频率低，避免重复拉取触发风控）
  static const int cacheTtlMs = 6 * 60 * 60 * 1000;

  /// 课程列表内存缓存 10 分钟
  static const int courseCacheTtlMs = 10 * 60 * 1000;

  static const int _pageFullSize = 15;
  static const int _maxPagesPerCourse = 5;

  final ChaoxingHomeworkSession session;
  late final ChaoxingHomeworkApi api;
  final Future<void> Function(Duration) _delay;

  List<ChaoxingHomeworkCourse> _courseCache = const [];
  int _courseCacheAtMs = 0;
  static const int _maxImageCacheEntries = 40;
  final Map<String, Uint8List> _imageCache = <String, Uint8List>{};

  /// 读取本地持久化缓存快照
  Future<ChaoxingHomeworkSnapshot?> loadCachedSnapshot({
    int? maxAgeMs = cacheTtlMs,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_snapshotKey);
    if (raw == null || raw.isEmpty) return null;
    return ChaoxingHomeworkSnapshot.tryDecodeJson(raw, maxAgeMs: maxAgeMs);
  }

  Future<void> _saveSnapshot(ChaoxingHomeworkSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_snapshotKey, snapshot.encodeJson());
  }

  Future<void> clearCache() async {
    _courseCache = const [];
    _courseCacheAtMs = 0;
    _imageCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_snapshotKey);
  }

  /// 获取在修课程列表（带 10 分钟内存缓存）
  Future<List<ChaoxingHomeworkCourse>> getCourses({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _courseCache.isNotEmpty &&
        now - _courseCacheAtMs < courseCacheTtlMs) {
      return _courseCache;
    }
    final list = await api.fetchCourses();
    _courseCache = list;
    _courseCacheAtMs = DateTime.now().millisecondsSinceEpoch;
    return list;
  }

  /// 刷新全课程作业列表：
  /// 1. 非强制且 6h 缓存有效时直接返回缓存；
  /// 2. 同步 WebView Cookie 后优先走 `stu-work` 聚合页（1 次请求，只含进行中课程）；
  /// 3. 聚合页失败且非登录失效时，回退到按课程串行（400ms 间隔）翻页拉取；
  /// 4. 失败时若本地存在旧缓存，保留旧数据并附带错误提示，绝不白屏。
  Future<ChaoxingHomeworkSnapshot> refresh({bool force = false}) async {
    if (!force) {
      final cached = await loadCachedSnapshot();
      if (cached != null && cached.hasItems) return cached;
    }

    await session.cookieStore.syncFromWebView();
    if (!session.cookieStore.hasAuthCookies) {
      return _fallbackWithError(
        kind: ChaoxingHomeworkError.needLogin,
        message: '尚未检测到学习通登录态，请先前往内置学习通登录',
      );
    }

    var firstError = ChaoxingHomeworkError.none;
    var firstMessage = '';
    var firstDetail = '';
    final collected = <ChaoxingHomeworkItem>[];

    // ① 优先走 stu-work 聚合页
    var aggregateOk = false;
    try {
      final items = await api.fetchAllHomework();
      aggregateOk = true;
      collected.addAll(items);
    } on ChaoxingHomeworkException catch (e) {
      firstError = e.kind;
      firstMessage = e.message;
      firstDetail = e.detail;
    } catch (e) {
      firstError = ChaoxingHomeworkError.offline;
      firstMessage = '网络请求失败，请检查网络连接';
      firstDetail = '$e';
    }

    if (aggregateOk) {
      final snapshot = ChaoxingHomeworkSnapshot(
        items: collected,
        summary: ChaoxingHomeworkSummary.fromItems(collected),
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        fromCache: false,
      );
      await _saveSnapshot(snapshot);
      return snapshot;
    }

    if (firstError == ChaoxingHomeworkError.needLogin ||
        firstError == ChaoxingHomeworkError.offline) {
      if (firstError == ChaoxingHomeworkError.needLogin) {
        session.cookieStore.clear();
      }
      return _fallbackWithError(
        kind: firstError,
        message: firstMessage,
        detail: firstDetail,
      );
    }

    // ② 兜底：按课程串行拉取（间隔 400ms 防风控）
    List<ChaoxingHomeworkCourse> courses;
    try {
      courses = await getCourses();
    } on ChaoxingHomeworkException catch (e) {
      return _fallbackWithError(
        kind: e.kind,
        message: e.message,
        detail: e.detail,
      );
    } catch (e) {
      return _fallbackWithError(
        kind: firstError != ChaoxingHomeworkError.none
            ? firstError
            : ChaoxingHomeworkError.offline,
        message: firstMessage.isNotEmpty ? firstMessage : '课程列表拉取失败',
        detail: '$e',
      );
    }

    firstError = ChaoxingHomeworkError.none;
    firstMessage = '';
    firstDetail = '';
    final dedup = <String, ChaoxingHomeworkItem>{};

    for (var i = 0; i < courses.length; i++) {
      final course = courses[i];
      if (i > 0) {
        await _delay(const Duration(milliseconds: 400));
      }
      try {
        final cred = await api.fetchCourseCredential(
          course.courseId,
          course.classId,
          cpiFromUrl: course.cpi,
        );
        final courseItems = await _fetchAllPagesForCourse(cred);
        for (final item in courseItems) {
          final merged = item.copyWith(
            courseName: item.courseName.isNotEmpty ? item.courseName : course.name,
            cpi: item.cpi.isNotEmpty ? item.cpi : cred.cpi,
          );
          final prev = dedup[merged.key];
          if (prev == null || (prev.encTask.isEmpty && merged.encTask.isNotEmpty)) {
            dedup[merged.key] = merged;
          }
        }
      } on ChaoxingHomeworkException catch (e) {
        if (firstError == ChaoxingHomeworkError.none) {
          firstError = e.kind;
          firstMessage = e.message;
          firstDetail = '${course.name}: ${e.detail}';
        }
        if (e.kind == ChaoxingHomeworkError.needLogin ||
            e.kind == ChaoxingHomeworkError.captcha) {
          break;
        }
      } catch (e) {
        if (firstError == ChaoxingHomeworkError.none) {
          firstError = ChaoxingHomeworkError.offline;
          firstMessage = '部分课程拉取失败';
          firstDetail = '${course.name}: $e';
        }
      }
    }

    final mergedList = dedup.values.toList(growable: false);
    if (mergedList.isEmpty && firstError != ChaoxingHomeworkError.none) {
      if (firstError == ChaoxingHomeworkError.needLogin) {
        session.cookieStore.clear();
      }
      return _fallbackWithError(
        kind: firstError,
        message: firstMessage,
        detail: firstDetail,
      );
    }

    final snapshot = ChaoxingHomeworkSnapshot(
      items: mergedList,
      summary: ChaoxingHomeworkSummary.fromItems(mergedList),
      error: firstError,
      message: firstMessage,
      detail: firstDetail,
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      fromCache: false,
    );
    if (mergedList.isNotEmpty || firstError == ChaoxingHomeworkError.none) {
      await _saveSnapshot(snapshot);
    }
    return snapshot;
  }

  /// 只读打开作业详情页：
  /// 1. 若缺少 `cpi`（`stu-work` 聚合页常见），从在修课程列表自动补齐；
  /// 2. 直开失败时回退至单课 `work/list` 换取最新 `encTask` 重试一次。
  Future<ChaoxingHomeworkDetail> loadDetail(ChaoxingHomeworkItem item) async {
    await session.cookieStore.syncFromWebView();
    if (!session.cookieStore.hasAuthCookies) {
      throw const ChaoxingHomeworkException(
        '尚未检测到学习通登录态，请先前往内置学习通登录',
        kind: ChaoxingHomeworkError.needLogin,
      );
    }

    var cpi = item.cpi;
    if (cpi.isEmpty && item.courseId.isNotEmpty) {
      try {
        final courses = await getCourses();
        for (final c in courses) {
          if (c.courseId == item.courseId &&
              (item.classId.isEmpty || c.classId == item.classId)) {
            cpi = c.cpi;
            break;
          }
        }
      } catch (_) {}
    }

    try {
      return await api.fetchHomeworkDetail(
        item.copyWith(cpi: cpi),
        cpiFallback: cpi,
      );
    } catch (_) {
      // 仅在具备 courseId + classId 时尝试通过单课清单自愈换取有效 encTask
      if (item.courseId.isEmpty || item.classId.isEmpty) rethrow;
      try {
        final cred = await api.fetchCourseCredential(
          item.courseId,
          item.classId,
          cpiFromUrl: cpi,
        );
        final list = await api.fetchCourseHomeworkList(cred);
        ChaoxingHomeworkItem? hit;
        for (final candidate in list) {
          if (candidate.workId.isNotEmpty &&
              candidate.workId == item.workId &&
              candidate.encTask.isNotEmpty) {
            hit = candidate;
            break;
          }
        }
        hit ??= list.cast<ChaoxingHomeworkItem?>().firstWhere(
              (c) =>
                  c != null &&
                  c.encTask.isNotEmpty &&
                  c.name.trim() == item.name.trim(),
              orElse: () => null,
            );
        if (hit != null) {
          final resolvedCpi =
              cpi.isNotEmpty ? cpi : (hit.cpi.isNotEmpty ? hit.cpi : cred.cpi);
          return await api.fetchHomeworkDetail(
            item.copyWith(
              cpi: resolvedCpi,
              encTask: hit.encTask,
              answerId: item.answerId.isNotEmpty ? item.answerId : hit.answerId,
              classId: item.classId.isNotEmpty ? item.classId : hit.classId,
            ),
            cpiFallback: resolvedCpi,
          );
        }
      } catch (_) {
        // 忽略自愈失败，由下方外层 rethrow 抛出原始错误
      }
      rethrow;
    }
  }

  /// 带会话拉取配图字节（带内存 LRU 缓存，避免详情页重建重复下载）
  Future<Uint8List> fetchImageBytes(String url) async {
    final cached = _imageCache.remove(url);
    if (cached != null) {
      _imageCache[url] = cached;
      return cached;
    }
    final bytes = await api.fetchImageBytes(url);
    if (bytes.isNotEmpty) {
      if (_imageCache.length >= _maxImageCacheEntries) {
        _imageCache.remove(_imageCache.keys.first);
      }
      _imageCache[url] = bytes;
    }
    return bytes;
  }

  Future<List<ChaoxingHomeworkItem>> _fetchAllPagesForCourse(
    ChaoxingHomeworkCredential cred,
  ) async {
    final first = await api.fetchCourseHomeworkList(cred, page: 1);
    if (first.length < _pageFullSize) return first;
    final all = <ChaoxingHomeworkItem>[...first];
    for (var page = 2; page <= _maxPagesPerCourse; page++) {
      await _delay(const Duration(milliseconds: 300));
      final next = await api.fetchCourseHomeworkList(cred, page: page);
      if (next.isEmpty) break;
      all.addAll(next);
      if (next.length < _pageFullSize) break;
    }
    return all;
  }

  Future<ChaoxingHomeworkSnapshot> _fallbackWithError({
    required ChaoxingHomeworkError kind,
    required String message,
    String detail = '',
  }) async {
    // 即使超过 6h 也优先保底展示旧数据（最多宽限到 24h）
    final cached = await loadCachedSnapshot(maxAgeMs: cacheTtlMs * 4);
    if (cached != null && cached.hasItems) {
      return cached.copyWith(
        error: kind,
        message: message,
        detail: detail,
        fromCache: true,
      );
    }
    return ChaoxingHomeworkSnapshot(
      error: kind,
      message: message,
      detail: detail,
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

/// 原生作业中心 UI 状态
class ChaoxingHomeworkState {
  const ChaoxingHomeworkState({
    this.snapshot = const ChaoxingHomeworkSnapshot(),
    this.isLoading = false,
    this.initialized = false,
  });

  final ChaoxingHomeworkSnapshot snapshot;
  final bool isLoading;
  final bool initialized;

  ChaoxingHomeworkState copyWith({
    ChaoxingHomeworkSnapshot? snapshot,
    bool? isLoading,
    bool? initialized,
  }) {
    return ChaoxingHomeworkState(
      snapshot: snapshot ?? this.snapshot,
      isLoading: isLoading ?? this.isLoading,
      initialized: initialized ?? this.initialized,
    );
  }
}

class ChaoxingHomeworkNotifier extends Notifier<ChaoxingHomeworkState> {
  late final ChaoxingHomeworkRepository _repo;
  bool _inFlight = false;
  bool _hasFreshRefresh = false;
  bool _disposed = false;

  ChaoxingHomeworkRepository get repository => _repo;

  @override
  ChaoxingHomeworkState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    _repo = ref.read(chaoxingHomeworkRepositoryProvider);
    _hydrateFromCache();
    return const ChaoxingHomeworkState();
  }

  Future<void> _hydrateFromCache() async {
    final cached = await _repo.loadCachedSnapshot(
      maxAgeMs: ChaoxingHomeworkRepository.cacheTtlMs * 4,
    );
    if (_disposed || _hasFreshRefresh) return;
    if (cached != null) {
      state = state.copyWith(snapshot: cached, initialized: true);
    } else {
      state = state.copyWith(initialized: true);
    }
  }

  /// 刷新作业列表并自动同步至首页 DDL 看板
  Future<ChaoxingHomeworkSnapshot> refresh({bool force = false}) async {
    if (_inFlight) return state.snapshot;
    _inFlight = true;
    state = state.copyWith(isLoading: true);
    try {
      final snap = await _repo.refresh(force: force);
      if (_disposed) return snap;
      _hasFreshRefresh = true;
      state = state.copyWith(
        snapshot: snap,
        isLoading: false,
        initialized: true,
      );
      if (snap.error != ChaoxingHomeworkError.needLogin &&
          (snap.hasItems ||
              (snap.error == ChaoxingHomeworkError.none && !snap.fromCache))) {
        await ref
            .read(chaoxingDashboardProvider.notifier)
            .syncFromNativeHomework(snap.items);
      }
      return snap;
    } finally {
      _inFlight = false;
      if (!_disposed && state.isLoading) {
        state = state.copyWith(isLoading: false);
      }
    }
  }

  Future<ChaoxingHomeworkDetail> loadDetail(ChaoxingHomeworkItem item) =>
      _repo.loadDetail(item);

  Future<Uint8List> fetchImageBytes(String url) => _repo.fetchImageBytes(url);
}

final chaoxingHomeworkRepositoryProvider = Provider<ChaoxingHomeworkRepository>(
  (ref) => ChaoxingHomeworkRepository(),
);

final chaoxingHomeworkProvider =
    NotifierProvider<ChaoxingHomeworkNotifier, ChaoxingHomeworkState>(
  ChaoxingHomeworkNotifier.new,
);
