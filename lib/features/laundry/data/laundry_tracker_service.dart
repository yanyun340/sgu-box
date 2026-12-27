import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../automation/data/class_automation_service.dart';
import '../domain/laundry_machine.dart';
import '../presentation/laundry_controller.dart';

enum LaundryTrackStartResult {
  started,
  limitReached,
  permissionDenied,
  unsupportedPlatform,
  failed,
}

@immutable
class TrackedLaundryItem {
  const TrackedLaundryItem({
    required this.id,
    required this.machineSn,
    required this.kind,
    required this.location,
    required this.startMs,
    required this.endMs,
    this.readyUntilMs = 0,
    this.isReady = false,
  });

  final String id;
  final int machineSn;
  final LaundryMachineKind kind;
  final String location;
  final int startMs;
  final int endMs;
  final int readyUntilMs;
  final bool isReady;

  bool isReadyAt(DateTime now) =>
      isReady || now.millisecondsSinceEpoch >= endMs;

  int remainingMinutes(DateTime now) {
    final diff = endMs - now.millisecondsSinceEpoch;
    if (diff <= 0) return 0;
    return (diff / 60000).ceil();
  }

  double progressAt(DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    if (nowMs >= endMs || endMs <= startMs) return 1.0;
    if (nowMs <= startMs) return 0.05;
    return ((nowMs - startMs) / (endMs - startMs)).clamp(0.05, 0.99);
  }

  String get headline =>
      machineSn > 0 ? '${kind.label} #$machineSn' : kind.label;

  factory TrackedLaundryItem.fromMap(Map<dynamic, dynamic> map) {
    final kindStr = (map['kind'] ?? 'washer').toString();
    final kind = switch (kindStr) {
      'dryer' => LaundryMachineKind.dryer,
      'shoeWasher' => LaundryMachineKind.shoeWasher,
      _ => LaundryMachineKind.washer,
    };
    return TrackedLaundryItem(
      id: (map['id'] ?? '').toString(),
      machineSn: (map['machineSn'] as num?)?.toInt() ?? 0,
      kind: kind,
      location: (map['location'] ?? '').toString(),
      startMs: (map['startMs'] as num?)?.toInt() ?? 0,
      endMs: (map['endMs'] as num?)?.toInt() ?? 0,
      readyUntilMs: (map['readyUntilMs'] as num?)?.toInt() ?? 0,
      isReady: map['isReady'] == true,
    );
  }
}

class LaundryTrackerController extends StateNotifier<List<TrackedLaundryItem>> {
  LaundryTrackerController(
    this._ref, {
    bool autoInit = true,
  }) : super(const []) {
    if (autoInit) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'tasksChanged' && mounted) {
          _applyRawTasks(call.arguments);
        }
      });
      _lifecycle = AppLifecycleListener(onResume: refresh);
      refresh();
    }
  }

  static const _channel = MethodChannel('sgu_box/laundry_tracker');
  static const maxTrackers = 3;

  final Ref _ref;
  AppLifecycleListener? _lifecycle;

  @override
  void dispose() {
    _lifecycle?.dispose();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  static int defaultTotalMinutes(LaundryMachineKind kind) {
    return switch (kind) {
      LaundryMachineKind.dryer => 60,
      LaundryMachineKind.shoeWasher => 35,
      LaundryMachineKind.washer => 40,
    };
  }

  static String kindKey(LaundryMachineKind kind) {
    return switch (kind) {
      LaundryMachineKind.dryer => 'dryer',
      LaundryMachineKind.shoeWasher => 'shoeWasher',
      LaundryMachineKind.washer => 'washer',
    };
  }

  void _applyRawTasks(dynamic raw) {
    if (raw is! List) return;
    final list = <TrackedLaundryItem>[];
    for (final item in raw) {
      if (item is Map) {
        final parsed = TrackedLaundryItem.fromMap(item);
        if (parsed.id.isNotEmpty) list.add(parsed);
      }
    }
    list.sort((a, b) => a.endMs.compareTo(b.endMs));
    if (mounted) state = list;
  }

  Future<void> refresh() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getActive');
      _applyRawTasks(raw);
    } catch (_) {
      // 忽略非原生或测试环境异常
    }
  }

  Future<LaundryTrackStartResult> startMachine(LaundryMachine machine) async {
    if (machine.machineSn <= 0) {
      return LaundryTrackStartResult.failed;
    }
    final mins = machine.remainderMins > 0 ? machine.remainderMins : 1;
    final total = defaultTotalMinutes(machine.kind);
    return _startInternal(
      id: 'sn_${kindKey(machine.kind)}_${machine.machineSn}',
      machineSn: machine.machineSn,
      kind: machine.kind,
      location: machine.roomGroupTitle,
      durationMins: mins.clamp(1, 240),
      totalMins: total < mins ? mins : total,
    );
  }

  Future<LaundryTrackStartResult> startCustom({
    required LaundryMachineKind kind,
    required int durationMins,
    String location = '手动倒计时',
  }) {
    final safeMins = durationMins.clamp(1, 240);
    return _startInternal(
      machineSn: 0,
      kind: kind,
      location: location,
      durationMins: safeMins,
      totalMins: safeMins,
    );
  }

  Future<LaundryTrackStartResult> _startInternal({
    String? id,
    required int machineSn,
    required LaundryMachineKind kind,
    required String location,
    required int durationMins,
    required int totalMins,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      return LaundryTrackStartResult.unsupportedPlatform;
    }

    final hasPerm = await _ref
        .read(classAutomationProvider.notifier)
        .ensureNotificationPermission();
    if (!hasPerm || !mounted) {
      return LaundryTrackStartResult.permissionDenied;
    }

    try {
      final raw = await _channel.invokeMethod<dynamic>('start', {
        if (id != null) 'id': id,
        'machineSn': machineSn,
        'kind': kindKey(kind),
        'kindLabel': kind.label,
        'location': location,
        'durationMins': durationMins,
        'totalMins': totalMins,
      });
      _applyRawTasks(raw);
      return LaundryTrackStartResult.started;
    } on PlatformException catch (e) {
      if (e.code == 'LIMIT_REACHED') {
        return LaundryTrackStartResult.limitReached;
      }
      if (e.code == 'NOTIFICATION_DISABLED') {
        return LaundryTrackStartResult.permissionDenied;
      }
      return LaundryTrackStartResult.failed;
    } catch (_) {
      return LaundryTrackStartResult.failed;
    }
  }

  Future<void> calibrateWithMachines(List<LaundryMachine> machines) async {
    if (kIsWeb || !Platform.isAndroid || machines.isEmpty) return;
    final trackedKeys = state
        .where((t) => t.machineSn > 0)
        .map((t) => (t.kind, t.machineSn))
        .toSet();
    if (trackedKeys.isEmpty) return;

    final payload = machines
        .where((m) =>
            m.machineSn > 0 &&
            trackedKeys.contains((m.kind, m.machineSn)) &&
            m.status != LaundryStatus.offline)
        .map((m) => {
              'machineSn': m.machineSn,
              'kind': kindKey(m.kind),
              'isRunning': m.isRunning,
              'isIdle': m.isIdle,
              'remainderMins': m.remainderMins,
            })
        .toList(growable: false);
    if (payload.isEmpty) return;

    try {
      final raw = await _channel.invokeMethod<dynamic>('calibrate', {
        'machines': payload,
      });
      _applyRawTasks(raw);
    } catch (_) {
      // 校准失败不影响已有本地倒计时
    }
  }

  Future<void> extend(String id, {int addMins = 5}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMethod<dynamic>('extend', {
        'id': id,
        'addMins': addMins,
      });
      _applyRawTasks(raw);
    } catch (_) {}
  }

  Future<void> stop(String id) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMethod<dynamic>('stop', {'id': id});
      _applyRawTasks(raw);
    } catch (_) {}
  }

  TrackedLaundryItem? findByMachineSn(
    int sn, {
    LaundryMachineKind? kind,
  }) {
    if (sn <= 0) return null;
    for (final item in state) {
      if (item.machineSn == sn && (kind == null || item.kind == kind)) {
        return item;
      }
    }
    return null;
  }
}

final laundryTrackerProvider =
    StateNotifierProvider<LaundryTrackerController, List<TrackedLaundryItem>>(
  (ref) {
    final ctrl = LaundryTrackerController(ref);
    ref.listen(
      laundryProvider.select((s) => (s.machines, s.lastUpdated)),
      (_, next) {
        if (next.$1.isNotEmpty) {
          ctrl.calibrateWithMachines(next.$1);
        }
      },
    );
    return ctrl;
  },
);
