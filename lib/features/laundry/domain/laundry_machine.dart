import 'package:flutter/foundation.dart';

/// 韶关学院校区坐标预设（用于 C+服务端 NearList 接口）
enum LaundryCampus {
  main('main', '本校区', 113.674, 24.777),
  huangtianba('huangtianba', '黄田坝', 113.61094665527344, 24.804460525512695);

  const LaundryCampus(this.id, this.label, this.lng, this.lat);

  final String id;
  final String label;
  final double lng;
  final double lat;

  static LaundryCampus fromId(String? id) {
    for (final c in values) {
      if (c.id == id) return c;
    }
    return LaundryCampus.main;
  }
}

/// 设备类型（对应 C+服务端 MachineClassId）
enum LaundryMachineKind {
  washer(1, '洗衣机'),
  dryer(2, '烘干机'),
  shoeWasher(3, '洗鞋机');

  const LaundryMachineKind(this.classId, this.label);

  final int classId;
  final String label;
}

/// 机器实时运行状态
enum LaundryStatus {
  idle,
  running,
  offline;

  static LaundryStatus fromDesc(String desc) {
    final normalized = desc.trim();
    if (normalized == '空闲' || normalized.contains('空闲')) {
      return LaundryStatus.idle;
    }
    if (normalized.contains('运行') ||
        normalized.contains('工作') ||
        normalized.contains('使用')) {
      return LaundryStatus.running;
    }
    return LaundryStatus.offline;
  }
}

/// 单台洗衣机 / 烘干机实时快照
@immutable
class LaundryMachine {
  const LaundryMachine({
    required this.machineSn,
    required this.placeId,
    required this.buildingName,
    required this.floorName,
    required this.roomName,
    required this.address,
    required this.kind,
    required this.status,
    required this.statusDesc,
    required this.remainderMins,
    required this.distance,
  });

  final int machineSn;
  final String placeId;
  final String buildingName;
  final String floorName;
  final String roomName;
  final String address;
  final LaundryMachineKind kind;
  final LaundryStatus status;
  final String statusDesc;
  final int remainderMins;
  final int distance;

  bool get isIdle => status == LaundryStatus.idle;
  bool get isRunning => status == LaundryStatus.running;

  /// 用于分组展示的洗衣房位置名称
  String get roomGroupTitle {
    final addr = address.trim();
    if (addr.isNotEmpty) return addr;
    final parts = [buildingName, floorName, roomName]
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? '未知洗衣房' : parts.join(' ');
  }

  /// 面向用户的简短状态文案
  String get displayStatusText {
    if (isIdle) return '空闲可用';
    if (isRunning) {
      return remainderMins > 0 ? '剩 $remainderMins 分钟' : '即将完成';
    }
    return statusDesc.trim().isEmpty ? '暂不可用' : statusDesc.trim();
  }

  /// 估算运行进度（0.0 ~ 1.0），用于可视化进度条
  double get estimatedProgress {
    if (!isRunning) return 0;
    final typicalTotal = switch (kind) {
      LaundryMachineKind.dryer => 60.0,
      LaundryMachineKind.shoeWasher => 35.0,
      LaundryMachineKind.washer => 40.0,
    };
    if (remainderMins <= 0) return 0.96;
    final done = 1.0 - (remainderMins / typicalTotal);
    return done.clamp(0.10, 0.95);
  }

  factory LaundryMachine.fromApiJson(
    Map<String, dynamic> json, {
    required LaundryMachineKind kind,
  }) {
    final desc = (json['RunningStatusDesc'] ?? '').toString().trim();
    final minsRaw = json['MachineWorkRemainderMins'];
    final mins = minsRaw is num ? minsRaw.toInt() : int.tryParse('$minsRaw') ?? 0;
    final snRaw = json['MachineSn'];
    final sn = snRaw is num ? snRaw.toInt() : int.tryParse('$snRaw') ?? 0;
    final distRaw = json['Distance'];
    final dist = distRaw is num ? distRaw.toInt() : int.tryParse('$distRaw') ?? 0;

    return LaundryMachine(
      machineSn: sn,
      placeId: (json['PlaceId'] ?? '').toString(),
      buildingName: (json['BuildingName'] ?? '').toString().trim(),
      floorName: (json['FloorName'] ?? '').toString().trim(),
      roomName: (json['RoomName'] ?? '').toString().trim(),
      address: (json['Address'] ?? '').toString().trim(),
      kind: kind,
      status: LaundryStatus.fromDesc(desc),
      statusDesc: desc,
      remainderMins: mins < 0 ? 0 : mins,
      distance: dist,
    );
  }
}
