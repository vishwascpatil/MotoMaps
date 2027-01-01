import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_haptics.dart';

/// Compact floating liquid-glass bottom navigation bar with minimal,
/// overshoot-free iOS 27 glide motion.
class LiquidNavBar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const LiquidNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  State<LiquidNavBar> createState() => _LiquidNavBarState();
}

class _LiquidNavBarState extends State<LiquidNavBar> {
  static const _tabs = [
    (label: 'Display', icon: Icons.watch_rounded),
    (label: 'Maps', icon: Icons.map_rounded),
    (label: 'Settings', icon: Icons.settings_rounded),
  ];

  double? _dragPos;
  int? _activePointerId;
  int _lastNotifiedTab = 0;

  @override
  void initState() {
    super.initState();
    _lastNotifiedTab = widget.selectedIndex;
  }

  @override
  void didUpdateWidget(covariant LiquidNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _lastNotifiedTab = widget.selectedIndex;
    }
  }

  void _notifyTab(int idx) {
    if (idx == _lastNotifiedTab) return;
    _lastNotifiedTab = idx;
    AppHaptics.tick();
    widget.onSelect(idx);
  }

  @override
  Widget build(BuildContext context) {
    final pos = _dragPos ?? widget.selectedIndex.toDouble();
    final activeIndex = pos.round().clamp(0, _tabs.length - 1);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Center(
          heightFactor: 1.0,
          child: Container(
            width: 268,
            height: 58,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(15, 23, 42, 0.11),
                  blurRadius: 28,
                  offset: Offset(0, 10),
                ),
                BoxShadow(
                  color: Color.fromRGBO(37, 99, 235, 0.06),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.fromRGBO(255, 255, 255, 0.92),
                        Color.fromRGBO(255, 255, 255, 0.84),
                      ],
                    ),
                    border: Border.all(
                      color: const Color.fromRGBO(255, 255, 255, 0.96),
                      width: 1.0,
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final tabW = constraints.maxWidth / _tabs.length;

                      return Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (e) {
                          if (_activePointerId != null) return;
                          _activePointerId = e.pointer;
                        },
                        onPointerMove: (e) {
                          if (e.pointer != _activePointerId) return;
                          final next =
                              ((e.localPosition.dx / tabW) - 0.5).clamp(0.0, _tabs.length - 1.0);
                          setState(() => _dragPos = next);
                          _notifyTab(next.round().clamp(0, _tabs.length - 1));
                        },
                        onPointerUp: (e) {
                          if (e.pointer != _activePointerId) return;
                          final tapped =
                              (e.localPosition.dx / tabW).floor().clamp(0, _tabs.length - 1);
                          _activePointerId = null;
                          setState(() => _dragPos = null);
                          _notifyTab(tapped);
                        },
                        onPointerCancel: (_) {
                          _activePointerId = null;
                          setState(() => _dragPos = null);
                        },
                        child: Stack(
                          children: [
                            // Smooth, minimal iOS-style glide pill (no bounce / overshoot)
                            AnimatedPositioned(
                              duration: _dragPos != null
                                  ? Duration.zero
                                  : const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              left: pos * tabW,
                              top: 0,
                              bottom: 0,
                              width: tabW,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Color.fromRGBO(239, 246, 255, 0.96),
                                      Color.fromRGBO(219, 234, 254, 0.80),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: const Color.fromRGBO(191, 219, 254, 0.92),
                                    width: 0.8,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.primaryBlue.withValues(alpha: 0.10),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Row(
                              children: List.generate(_tabs.length, (i) {
                                final item = _tabs[i];
                                final active = i == activeIndex;
                                final color = active
                                    ? AppColors.primaryBlue
                                    : AppColors.textPrimary.withValues(alpha: 0.72);
                                return Expanded(
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(item.icon, size: 20, color: color),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                            color: color,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
