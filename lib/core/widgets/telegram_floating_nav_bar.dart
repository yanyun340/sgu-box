import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

class TelegramNavItem {
  const TelegramNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// Telegram 新版悬浮液态毛玻璃胶囊底部导航栏（完整支持亮/暗双模式玻璃质感）
class TelegramFloatingNavBar extends StatefulWidget {
  const TelegramFloatingNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelected,
  });

  final List<TelegramNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelected;

  @override
  State<TelegramFloatingNavBar> createState() => _TelegramFloatingNavBarState();
}

class _TelegramFloatingNavBarState extends State<TelegramFloatingNavBar>
    with SingleTickerProviderStateMixin {
  static const Curve _easeOutCurve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const double _barHeight = 64;
  static const double _innerPadding = 5;

  late final AnimationController _controller;
  Animation<double>? _slideAnimation;

  double _currentPosition = 0;
  bool _isDragging = false;
  int _lastHapticIndex = 0;

  @override
  void initState() {
    super.initState();
    _currentPosition = widget.currentIndex.toDouble();
    _lastHapticIndex = widget.currentIndex;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        if (_slideAnimation != null) {
          setState(() => _currentPosition = _slideAnimation!.value);
        }
      });
  }

  @override
  void didUpdateWidget(covariant TelegramFloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex && !_isDragging) {
      _animateTo(widget.currentIndex.toDouble());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _controller.stop();
      setState(() => _currentPosition = target);
      return;
    }
    _controller.stop();
    _slideAnimation = Tween<double>(
      begin: _currentPosition,
      end: target,
    ).animate(CurvedAnimation(parent: _controller, curve: _easeOutCurve));
    _controller
      ..reset()
      ..forward();
  }

  void _handleTap(int index) {
    if (index != widget.currentIndex) {
      HapticFeedback.selectionClick();
    }
    _lastHapticIndex = index;
    _animateTo(index.toDouble());
    widget.onSelected(index);
  }

  void _updateDrag(double localDx, double innerWidth) {
    final count = widget.items.length;
    if (count <= 1 || innerWidth <= 0) return;
    final slotWidth = innerWidth / count;
    final raw = ((localDx - _innerPadding) / slotWidth - 0.5)
        .clamp(0.0, (count - 1).toDouble());
    final nearest = raw.round();
    if (nearest != _lastHapticIndex) {
      _lastHapticIndex = nearest;
      HapticFeedback.selectionClick();
      widget.onSelected(nearest);
    }
    setState(() => _currentPosition = raw);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final p = context.palette;
    final isDark = context.isDark;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
        child: Container(
          height: _barHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: [
              BoxShadow(
                color: p.glassShadow,
                blurRadius: isDark ? 28 : 24,
                offset: const Offset(0, 10),
                spreadRadius: -4,
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final totalWidth = constraints.maxWidth;
                  final innerWidth = totalWidth - _innerPadding * 2;
                  final slotWidth = innerWidth / count;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (details) {
                      _controller.stop();
                      setState(() => _isDragging = true);
                      _updateDrag(details.localPosition.dx, innerWidth);
                    },
                    onHorizontalDragUpdate: (details) {
                      _updateDrag(details.localPosition.dx, innerWidth);
                    },
                    onHorizontalDragEnd: (_) {
                      final target = _currentPosition.round();
                      setState(() => _isDragging = false);
                      _animateTo(target.toDouble());
                      widget.onSelected(target);
                    },
                    onHorizontalDragCancel: () {
                      final target = _currentPosition.round();
                      setState(() => _isDragging = false);
                      _animateTo(target.toDouble());
                    },
                    child: Container(
                      padding: const EdgeInsets.all(_innerPadding),
                      decoration: BoxDecoration(
                        color: p.glassFill,
                        borderRadius: BorderRadius.circular(32),
                        border: Border.all(
                          color: p.glassBorder,
                          width: 1.1,
                        ),
                      ),
                      child: Stack(
                        children: [
                          // 液态玻璃滑动高亮胶囊（GPU Transform 合成）
                          Transform.translate(
                            offset: Offset(_currentPosition * slotWidth, 0),
                            child: AnimatedScale(
                              scale: (_isDragging && !reduceMotion) ? 1.04 : 1.0,
                              duration: const Duration(milliseconds: 140),
                              curve: _easeOutCurve,
                              child: Container(
                                width: slotWidth,
                                height: _barHeight - _innerPadding * 2,
                                decoration: BoxDecoration(
                                  color: p.primary.withValues(
                                    alpha: isDark
                                        ? (_isDragging ? 0.24 : 0.18)
                                        : (_isDragging ? 0.14 : 0.11),
                                  ),
                                  borderRadius: BorderRadius.circular(27),
                                  border: Border.all(
                                    color: p.primary.withValues(
                                      alpha: isDark ? 0.28 : 0.14,
                                    ),
                                    width: 0.8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Tab 图标与标签层
                          Row(
                            children: List.generate(count, (index) {
                              final item = widget.items[index];
                              final distance =
                                  (_currentPosition - index).abs().clamp(0.0, 1.0);
                              final activeFactor = 1.0 - distance;
                              final isSelected = activeFactor > 0.5;
                              final color = Color.lerp(
                                p.textSecondary,
                                p.primary,
                                activeFactor,
                              )!;

                              return Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _handleTap(index),
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Transform.scale(
                                          scale: reduceMotion
                                              ? 1.0
                                              : 0.92 + 0.08 * activeFactor,
                                          child: Icon(
                                            isSelected
                                                ? item.selectedIcon
                                                : item.icon,
                                            size: 22,
                                            color: color,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.label,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            height: 1.1,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: color,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
