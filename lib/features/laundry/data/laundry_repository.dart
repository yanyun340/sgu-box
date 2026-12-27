import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/laundry_machine.dart';

/// C+服务端（userapi.szyankyun.cn）公开设备状态拉取仓库
///
/// 该接口无需微信个人登录态，按校区坐标自动翻页拉取全部
/// 洗衣机（MachineClassId=1）与烘干机（MachineClassId=2）的空闲/运行中与剩余分钟数。
class LaundryRepository {
  LaundryRepository({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://userapi.szyankyun.cn',
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 12),
                headers: const {
                  'User-Agent': 'Mozilla/5.0 MicroMessenger',
                  'Accept': 'application/json',
                },
              ),
            );

  static const int _pageSize = 200;
  static const int _maxPages = 10;
  static const String _prefCampusKey = 'sgu_box_laundry_preferred_campus_v1';
  static const String _prefBuildingKey = 'sgu_box_laundry_preferred_building_v1';
  static const String _prefRoomKey = 'sgu_box_laundry_preferred_room_v1';

  final Dio _dio;
  final Map<LaundryCampus, List<LaundryMachineKind>> _lastFailedKindsByCampus =
      <LaundryCampus, List<LaundryMachineKind>>{};

  /// 最近一次 [fetchCampusMachines] 拉取该校区时失败的机型列表（为空表示三类均成功）
  List<LaundryMachineKind> failedKindsFor(LaundryCampus campus) =>
      _lastFailedKindsByCampus[campus] ?? const [];

  /// 拉取指定校区的全部洗衣机 + 烘干机 + 洗鞋机实时状态（自动翻页，单类异常降级并记录失败机型）
  Future<List<LaundryMachine>> fetchCampusMachines(LaundryCampus campus) async {
    Object? lastError;
    int successCount = 0;
    final failedKinds = <LaundryMachineKind>[];

    Future<List<LaundryMachine>> safeFetch(LaundryMachineKind kind) async {
      try {
        final list = await _fetchAllPagesByKind(campus, kind);
        successCount++;
        return list;
      } catch (e) {
        lastError = e;
        failedKinds.add(kind);
        return const [];
      }
    }

    final results = await Future.wait([
      safeFetch(LaundryMachineKind.washer),
      safeFetch(LaundryMachineKind.dryer),
      safeFetch(LaundryMachineKind.shoeWasher),
    ]);

    if (successCount == 0 && lastError != null) {
      _lastFailedKindsByCampus[campus] = List.unmodifiable(failedKinds);
      throw lastError!;
    }
    _lastFailedKindsByCampus[campus] = List.unmodifiable(failedKinds);

    final seen = <String>{};
    final merged = <LaundryMachine>[];
    for (final list in results) {
      for (final m in list) {
        final key = '${m.kind.classId}_${m.machineSn}';
        if (seen.add(key)) {
          merged.add(m);
        }
      }
    }

    merged.sort(_compareMachines);
    return merged;
  }

  Future<List<LaundryMachine>> _fetchAllPagesByKind(
    LaundryCampus campus,
    LaundryMachineKind kind,
  ) async {
    final first = await _fetchPage(campus, kind, page: 1);
    final totalPages = first.pageCount.clamp(1, _maxPages);
    if (totalPages <= 1) return first.machines;

    final restPages = await Future.wait([
      for (int p = 2; p <= totalPages; p++) _fetchPage(campus, kind, page: p),
    ]);

    return [
      ...first.machines,
      for (final pageResult in restPages) ...pageResult.machines,
    ];
  }

  Future<_PageResult> _fetchPage(
    LaundryCampus campus,
    LaundryMachineKind kind, {
    required int page,
  }) async {
    final resp = await _dio.get<Map<String, dynamic>>(
      '/api/Machine/NearList',
      queryParameters: {
        'Lng': campus.lng,
        'Lat': campus.lat,
        'MachineStatus': 0,
        'MachineClassId': kind.classId,
        'page': page,
        'length': _pageSize,
      },
    );

    final body = resp.data;
    if (body == null) {
      throw const FormatException('设备接口返回为空');
    }
    final code = body['code'];
    if (code != 0) {
      final msg = (body['message'] ?? '查询失败').toString();
      throw FormatException('设备接口异常($code): $msg');
    }

    final data = body['data'];
    if (data is! Map<String, dynamic>) {
      return const _PageResult(machines: [], pageCount: 1);
    }
    final rawList = data['List'];
    final pageCountRaw = data['PageCount'];
    final pageCount = pageCountRaw is num ? pageCountRaw.toInt() : 1;

    if (rawList is! List) {
      return _PageResult(machines: const [], pageCount: pageCount);
    }

    return _PageResult(
      machines: parseMachineList(rawList, kind: kind),
      pageCount: pageCount,
    );
  }

  /// 纯函数解析，便于单元测试覆盖
  static List<LaundryMachine> parseMachineList(
    List<dynamic> rawList, {
    required LaundryMachineKind kind,
  }) {
    final machines = <LaundryMachine>[];
    for (final item in rawList) {
      if (item is Map<String, dynamic>) {
        machines.add(LaundryMachine.fromApiJson(item, kind: kind));
      } else if (item is Map) {
        machines.add(
          LaundryMachine.fromApiJson(
            Map<String, dynamic>.from(item),
            kind: kind,
          ),
        );
      }
    }
    return machines;
  }

  static int _compareMachines(LaundryMachine a, LaundryMachine b) {
    final statusOrder = a.status.index.compareTo(b.status.index);
    if (statusOrder != 0) return statusOrder;
    if (a.isRunning && b.isRunning) {
      final remOrder = a.remainderMins.compareTo(b.remainderMins);
      if (remOrder != 0) return remOrder;
    }
    final kindOrder = a.kind.classId.compareTo(b.kind.classId);
    if (kindOrder != 0) return kindOrder;
    return a.machineSn.compareTo(b.machineSn);
  }

  Future<LaundryCampus> loadPreferredCampus() async {
    final prefs = await SharedPreferences.getInstance();
    return LaundryCampus.fromId(prefs.getString(_prefCampusKey));
  }

  Future<void> savePreferredCampus(LaundryCampus campus) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefCampusKey, campus.id);
  }

  Future<String> loadPreferredBuilding() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefBuildingKey) ?? '全部';
  }

  Future<void> savePreferredBuilding(String building) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefBuildingKey, building);
  }

  Future<String> loadPreferredRoom() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefRoomKey) ?? '全部';
  }

  Future<void> savePreferredRoom(String room) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefRoomKey, room);
  }
}

class _PageResult {
  const _PageResult({required this.machines, required this.pageCount});

  final List<LaundryMachine> machines;
  final int pageCount;
}
