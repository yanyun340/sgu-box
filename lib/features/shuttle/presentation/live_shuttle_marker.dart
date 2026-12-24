import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/shuttle_live_service.dart';

/// 校园地图 / 学院小白页共用的实时小白车标记组件（车号胶囊 + 车头朝向徽章）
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

  @override
  Widget build(BuildContext context) {
    final radians = bus.directionDeg * math.pi / 180.0;
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: selected ? 8 : 7,
                vertical: selected ? 3 : 2.5,
              ),
              decoration: BoxDecoration(
                color: selected ? shuttleAccent : const Color(0xFF065F46),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: Colors.white,
                  width: selected ? 1.6 : 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: selected ? 0.26 : 0.14),
                    blurRadius: selected ? 8 : 2.5,
                    offset: Offset(0, selected ? 2 : 1),
                  ),
                ],
              ),
              child: Text(
                bus.busCode,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: selected ? 11 : 10.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: selected ? 26 : 24,
              height: selected ? 26 : 24,
              decoration: BoxDecoration(
                color: shuttleAccent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.0),
                boxShadow: [
                  BoxShadow(
                    color: shuttleAccent.withValues(alpha: selected ? 0.42 : 0.28),
                    blurRadius: selected ? 8 : 3,
                    spreadRadius: selected ? 1 : 0,
                  ),
                ],
              ),
              child: Transform.rotate(
                angle: radians,
                child: const Icon(
                  Icons.navigation_rounded,
                  size: 14,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
