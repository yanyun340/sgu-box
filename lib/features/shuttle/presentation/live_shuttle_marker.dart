import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/shuttle_live_service.dart';

/// 校园地图 / 学院小白页共用的实时小白车紧凑标记（`#32` 绿标 + 车头方向箭头）
class LiveShuttleMarker extends StatelessWidget {
  const LiveShuttleMarker({
    super.key,
    required this.bus,
    this.selected = false,
    this.onTap,
  });

  final LiveShuttleBus bus;
  final bool selected;
  final VoidCallback? onTap;

  static const Color shuttleAccent = Color(0xFF059669);

  /// 将车牌名压缩为紧凑地图编号（如 `32号车` -> `#32`，`01号小白` -> `#01`）
  static String compactBusLabel(String rawCode) {
    final trimmed = rawCode.trim();
    final match = RegExp(r'^(\d{1,3})\s*(?:号车|号小白|号|车)?').firstMatch(trimmed);
    if (match != null) {
      return '#${match.group(1)}';
    }
    if (trimmed.length <= 4) return trimmed;
    return trimmed.substring(0, 4);
  }

  @override
  Widget build(BuildContext context) {
    final radians = bus.directionDeg * math.pi / 180.0;
    final label = compactBusLabel(bus.busCode);

    return RepaintBoundary(
      child: Semantics(
        label: '学院小白 ${bus.busCode}',
        button: onTap != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: selected ? 8 : 6.5,
                vertical: selected ? 4 : 3,
              ),
              decoration: BoxDecoration(
                color: selected ? shuttleAccent : const Color(0xFF047857),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: Colors.white,
                  width: selected ? 1.8 : 1.3,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: selected ? 0.28 : 0.18),
                    blurRadius: selected ? 8 : 3,
                    offset: Offset(0, selected ? 2 : 1),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.rotate(
                    angle: radians,
                    child: Icon(
                      Icons.navigation_rounded,
                      size: selected ? 13 : 11.5,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: selected ? 11.5 : 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.05,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
