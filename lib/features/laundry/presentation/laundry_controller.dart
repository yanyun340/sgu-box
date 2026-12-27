import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/laundry_repository.dart';
import '../domain/laundry_machine.dart';

typedef LaundryCounts = ({
  int totalWashers,
  int idleWashers,
  int totalDryers,
  int idleDryers,
  int totalShoeWashers,
  int idleShoeWashers,
});

@immutable
class LaundryState {
  const LaundryState({
    this.campus = LaundryCampus.main,
    this.machines = const [],
    this.selectedBuilding = '全部',
    this.selectedRoom = '全部',
    this.selectedKind,
    this.idleOnly = false,
    this.isLoading = false,
    this.error,
    this.partialWarning,
    this.lastUpdated,
  });

  final LaundryCampus campus;
  final List<LaundryMachine> machines;
  final String selectedBuilding;
  final String selectedRoom;
  final LaundryMachineKind? selectedKind;
  final bool idleOnly;
  final bool isLoading;
  final String? error;
  final String? partialWarning;
  final DateTime? lastUpdated;

  /// 所有宿舍区名称（首项固定为「全部」）
  List<String> get buildings {
    final set = <String>{};
    for (final m in machines) {
      if (m.buildingName.isNotEmpty) {
        set.add(m.buildingName);
      }
    }
    final sorted = set.toList()..sort();
    return ['全部', ...sorted];
  }

  /// 当前选定苑区内的机器
  List<LaundryMachine> get buildingMachines {
    if (selectedBuilding == '全部') return machines;
    return machines
        .where((m) => m.buildingName == selectedBuilding)
        .toList(growable: false);
  }

  /// 当前选定苑区下的具体楼栋/楼层洗衣房列表（仅选中具体苑区后展示）
  List<String> get roomsInBuilding {
    if (selectedBuilding == '全部') return const ['全部'];
    final set = <String>{};
    for (final m in buildingMachines) {
      final room = m.roomGroupTitle;
      if (room.isNotEmpty) set.add(room);
    }
    final sorted = set.toList()..sort();
    return ['全部', ...sorted];
  }

  /// 作用域内的机器（若指定了具体楼栋/楼层则精确到该洗衣房，否则为整个苑区/校区）
  List<LaundryMachine> get scopedMachines {
    final base = buildingMachines;
    if (selectedRoom == '全部') return base;
    return base
        .where((m) => m.roomGroupTitle == selectedRoom)
        .toList(growable: false);
  }

  /// 当前筛选条件下（苑区 + 楼栋/楼层 + 机型 + 仅空闲）的机器列表
  List<LaundryMachine> get filteredMachines {
    return scopedMachines.where((m) {
      if (selectedKind != null && m.kind != selectedKind) return false;
      if (idleOnly && !m.isIdle) return false;
      return true;
    }).toList(growable: false);
  }

  /// 总览和机型筛选共用同一组统计，不受机型和「只看空闲」影响。
  LaundryCounts get counts {
    var washers = 0, idleWashers = 0;
    var dryers = 0, idleDryers = 0;
    var shoeWashers = 0, idleShoeWashers = 0;
    for (final machine in scopedMachines) {
      switch (machine.kind) {
        case LaundryMachineKind.washer:
          washers++;
          if (machine.isIdle) idleWashers++;
        case LaundryMachineKind.dryer:
          dryers++;
          if (machine.isIdle) idleDryers++;
        case LaundryMachineKind.shoeWasher:
          shoeWashers++;
          if (machine.isIdle) idleShoeWashers++;
      }
    }
    return (
      totalWashers: washers,
      idleWashers: idleWashers,
      totalDryers: dryers,
      idleDryers: idleDryers,
      totalShoeWashers: shoeWashers,
      idleShoeWashers: idleShoeWashers,
    );
  }

  /// 将完整洗衣房名压缩为简短楼栋/楼层标签（去掉重复苑区名和「洗衣房」后缀）
  String shortRoomLabel(String room) {
    if (room == '全部') return '全部楼层';
    var s = room;
    if (selectedBuilding != '全部' && s.startsWith(selectedBuilding)) {
      s = s.substring(selectedBuilding.length).trim();
    }
    s = s.replaceAll('洗衣房', '').trim();
    return s.isEmpty ? room : s;
  }

  /// 首页快捷入口主标题（精确显示已选楼栋/楼层或常用苑区）
  String get homeTitleText {
    if (selectedRoom != '全部') {
      final compact = selectedRoom.replaceAll('洗衣房', '').trim();
      return compact.isEmpty ? selectedRoom : compact;
    }
    if (selectedBuilding != '全部') {
      return '$selectedBuilding · 洗衣';
    }
    return '洗衣 / 烘干';
  }

  /// 首页快捷入口的实时摘要文案（不带重复苑区前缀，避免被截断）
  String get homeSummaryText {
    if (machines.isEmpty) {
      if (isLoading) return '正在查询实时状态…';
      return '查看宿舍实时状态';
    }
    final stats = counts;
    final parts = <String>[
      if (stats.totalWashers > 0) '${stats.idleWashers}洗',
      if (stats.totalDryers > 0) '${stats.idleDryers}烘',
      if (stats.totalShoeWashers > 0) '${stats.idleShoeWashers}鞋',
    ];
    if (parts.isEmpty) return '暂无在线设备';
    return '空 ${parts.join(' ')}';
  }

  LaundryState copyWith({
    LaundryCampus? campus,
    List<LaundryMachine>? machines,
    String? selectedBuilding,
    String? selectedRoom,
    LaundryMachineKind? selectedKind,
    bool clearKind = false,
    bool? idleOnly,
    bool? isLoading,
    String? error,
    bool clearError = false,
    String? partialWarning,
    bool clearPartialWarning = false,
    DateTime? lastUpdated,
  }) {
    return LaundryState(
      campus: campus ?? this.campus,
      machines: machines ?? this.machines,
      selectedBuilding: selectedBuilding ?? this.selectedBuilding,
      selectedRoom: selectedRoom ?? this.selectedRoom,
      selectedKind: clearKind ? null : (selectedKind ?? this.selectedKind),
      idleOnly: idleOnly ?? this.idleOnly,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      partialWarning: clearPartialWarning
          ? null
          : (partialWarning ?? this.partialWarning),
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

class LaundryController extends StateNotifier<LaundryState> {
  LaundryController(this._repo, {bool autoInit = true})
      : super(const LaundryState()) {
    if (autoInit) {
      _init();
    }
  }

  final LaundryRepository _repo;
  int _requestSeq = 0;
  bool _userChangedCampus = false;

  Future<void> _init() async {
    final savedCampus = await _repo.loadPreferredCampus();
    final savedBuilding = await _repo.loadPreferredBuilding();
    final savedRoom = await _repo.loadPreferredRoom();
    if (!mounted || _userChangedCampus) return;
    state = state.copyWith(
      campus: savedCampus,
      selectedBuilding: savedBuilding,
      selectedRoom: savedBuilding == '全部' ? '全部' : savedRoom,
    );
    await refresh();
  }

  Future<void> refresh({bool force = false}) async {
    if (state.isLoading && !force) return;
    final reqId = ++_requestSeq;
    final targetCampus = state.campus;
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearPartialWarning: true,
    );
    try {
      final list = await _repo.fetchCampusMachines(targetCampus);
      if (!mounted || reqId != _requestSeq || state.campus != targetCampus) {
        return;
      }
      final failedKinds = _repo.failedKindsFor(targetCampus);
      final isPartial = failedKinds.isNotEmpty;
      final building = state.selectedBuilding;
      final room = state.selectedRoom;
      // 接口部分失败或偶发返回空列表时，保留用户当前苑区/楼层选择，避免误重置为「全部」
      final String nextBuilding;
      final String nextRoom;
      if (isPartial || list.isEmpty) {
        nextBuilding = building.isNotEmpty ? building : '全部';
        nextRoom = nextBuilding == '全部' ? '全部' : room;
      } else {
        nextBuilding = building.isNotEmpty &&
                building != '全部' &&
                list.any((m) => m.buildingName == building)
            ? building
            : '全部';
        nextRoom = nextBuilding != '全部' &&
                room != '全部' &&
                list.any((m) =>
                    m.buildingName == nextBuilding && m.roomGroupTitle == room)
            ? room
            : '全部';
      }
      final warning = isPartial
          ? '部分机型（${failedKinds.map((k) => k.label).join('、')}）暂时拉取失败，已展示其余设备'
          : null;
      state = state.copyWith(
        machines: list,
        selectedBuilding: nextBuilding,
        selectedRoom: nextRoom,
        isLoading: false,
        lastUpdated: DateTime.now(),
        clearError: true,
        partialWarning: warning,
        clearPartialWarning: warning == null,
      );
    } catch (_) {
      if (!mounted || reqId != _requestSeq || state.campus != targetCampus) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        error: '实时状态拉取失败，请检查网络连接后下拉重试',
      );
    }
  }

  Future<void> selectCampus(LaundryCampus campus) async {
    if (state.campus == campus && state.machines.isNotEmpty) return;
    _userChangedCampus = true;
    final switchSeq = ++_requestSeq;
    state = state.copyWith(
      campus: campus,
      selectedBuilding: '全部',
      selectedRoom: '全部',
      machines: const [],
      isLoading: false,
      clearError: true,
      clearPartialWarning: true,
    );
    await _repo.savePreferredCampus(campus);
    await _repo.savePreferredBuilding('全部');
    await _repo.savePreferredRoom('全部');
    if (!mounted || switchSeq != _requestSeq || state.campus != campus) return;
    await refresh(force: true);
  }

  Future<void> selectBuilding(String building) async {
    state = state.copyWith(
      selectedBuilding: building,
      selectedRoom: '全部',
    );
    await _repo.savePreferredBuilding(building);
    await _repo.savePreferredRoom('全部');
  }

  Future<void> selectRoom(String room) async {
    state = state.copyWith(selectedRoom: room);
    await _repo.savePreferredRoom(room);
  }

  void selectKind(LaundryMachineKind? kind) {
    state = state.copyWith(
      selectedKind: kind,
      clearKind: kind == null,
    );
  }

  void toggleIdleOnly() {
    state = state.copyWith(idleOnly: !state.idleOnly);
  }

  /// 临时调整内存筛选以展示通知高亮机器，不覆写用户持久化的常用苑区/洗衣房。
  void focusMachineTemporarily(LaundryMachine target) {
    final needBuilding = state.selectedBuilding != '全部' &&
        state.selectedBuilding != target.buildingName;
    final needRoomReset = state.selectedRoom != '全部' &&
        state.selectedRoom != target.roomGroupTitle;
    state = state.copyWith(
      selectedBuilding: needBuilding ? target.buildingName : null,
      selectedRoom: (needBuilding || needRoomReset) ? '全部' : null,
      clearKind: state.selectedKind != null && state.selectedKind != target.kind,
      idleOnly: false,
    );
  }
}

final laundryRepositoryProvider = Provider<LaundryRepository>(
  (ref) => LaundryRepository(),
);

final laundryProvider = StateNotifierProvider<LaundryController, LaundryState>(
  (ref) => LaundryController(ref.watch(laundryRepositoryProvider)),
);
