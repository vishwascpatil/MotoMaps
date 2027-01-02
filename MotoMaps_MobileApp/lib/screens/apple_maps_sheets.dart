import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../core/utils/app_haptics.dart';
import '../models/nav_models.dart';
import '../services/map_frame_encoder.dart';

/// Authentic iOS 26/27 Liquid Glass frosted surface (light or dark).
class AppleGlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final bool dark;
  final EdgeInsetsGeometry padding;
  final double blur;

  const AppleGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 32,
    this.dark = false,
    this.padding = EdgeInsets.zero,
    this.blur = 28,
  });

  @override
  Widget build(BuildContext context) {
    final shadowColor = dark
        ? const Color.fromRGBO(0, 0, 0, 0.34)
        : const Color.fromRGBO(15, 23, 42, 0.14);
    final gradColors = dark
        ? const [
            Color.fromRGBO(48, 59, 75, 0.78),
            Color.fromRGBO(33, 42, 56, 0.74),
          ]
        : const [
            Color.fromRGBO(255, 255, 255, 0.80),
            Color.fromRGBO(245, 247, 250, 0.72),
          ];
    final rimColor = dark
        ? const Color.fromRGBO(255, 255, 255, 0.22)
        : const Color.fromRGBO(255, 255, 255, 0.94);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: dark ? 28 : 30,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: gradColors,
              ),
              border: Border.all(color: rimColor, width: 0.9),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Circular iOS Liquid Glass icon button (matches X, Share, Binoculars, near_me).
class AppleCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final bool dark;
  final Color? iconColor;
  final Color? fillOverride;
  final String? tooltip;

  const AppleCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 42,
    this.dark = false,
    this.iconColor,
    this.fillOverride,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final color = iconColor ?? (dark ? Colors.white : const Color(0xFF1C1C1E));
    final btn = fillOverride != null
        ? Material(
            color: fillOverride,
            shape: const CircleBorder(),
            elevation: 3,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                AppHaptics.tick();
                onTap();
              },
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(icon, size: size * 0.48, color: color),
              ),
            ),
          )
        : AppleGlassSurface(
            borderRadius: size / 2,
            dark: dark,
            blur: 24,
            child: InkWell(
              borderRadius: BorderRadius.circular(size / 2),
              onTap: () {
                AppHaptics.tick();
                onTap();
              },
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(icon, size: size * 0.48, color: color),
              ),
            ),
          );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}

/// Small centered iOS sheet grabber handle.
class AppleGrabber extends StatelessWidget {
  final bool dark;
  final EdgeInsetsGeometry margin;

  const AppleGrabber({
    super.key,
    this.dark = false,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4.5,
        margin: margin,
        decoration: BoxDecoration(
          color: dark
              ? const Color.fromRGBO(255, 255, 255, 0.34)
              : const Color.fromRGBO(60, 60, 67, 0.24),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

IconData iconForTurnKind(TurnKind kind) => switch (kind) {
      TurnKind.straight => Icons.straight_rounded,
      TurnKind.slightLeft => Icons.turn_slight_left_rounded,
      TurnKind.left => Icons.turn_left_rounded,
      TurnKind.slightRight => Icons.turn_slight_right_rounded,
      TurnKind.right => Icons.turn_right_rounded,
      TurnKind.uturn => Icons.u_turn_left_rounded,
      TurnKind.arrive => Icons.flag_rounded,
    };

String formatTurnMetersApple(double meters) {
  if (meters >= 1000) return '${(meters / 1000.0).toStringAsFixed(1)} km';
  final rounded = ((meters + 5) ~/ 10) * 10;
  return '${rounded == 0 ? meters.round() : rounded} m';
}

/// Exact Apple Maps active-navigation top Liquid Glass maneuver banner (screenshot #1 & #7).
class AppleNavTopBanner extends StatelessWidget {
  final RouteProgress prog;
  final ActiveRoute route;
  final bool rerouting;
  final String? thenStreet;
  final TurnKind? thenTurn;

  const AppleNavTopBanner({
    super.key,
    required this.prog,
    required this.route,
    required this.rerouting,
    this.thenStreet,
    this.thenTurn,
  });

  @override
  Widget build(BuildContext context) {
    final bool hasThen = !rerouting &&
        !prog.arrived &&
        thenStreet != null &&
        thenStreet!.trim().isNotEmpty;

    return AppleGlassSurface(
      borderRadius: 30,
      dark: true,
      blur: 30,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Row(
              children: [
                if (rerouting)
                  const SizedBox(
                    width: 46,
                    height: 46,
                    child: Padding(
                      padding: EdgeInsets.all(6),
                      child: CircularProgressIndicator(
                        strokeWidth: 3.5,
                        color: Color(0xFFFFD60A),
                      ),
                    ),
                  )
                else
                  Icon(
                    prog.arrived ? Icons.check_circle_rounded : iconForTurnKind(prog.nextTurn),
                    color: prog.arrived ? const Color(0xFF34C759) : Colors.white,
                    size: 46,
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rerouting
                            ? 'Rerouting...'
                            : prog.arrived
                                ? 'Arrived'
                                : formatTurnMetersApple(prog.nextTurnMeters),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: Colors.white,
                          height: 1.05,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        prog.arrived ? route.destinationName : prog.nextStreetName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w500,
                          color: Color.fromRGBO(255, 255, 255, 0.80),
                          letterSpacing: -0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (hasThen) ...[
            Container(
              height: 0.7,
              color: const Color.fromRGBO(255, 255, 255, 0.14),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 18, 6),
              child: Row(
                children: [
                  Icon(
                    iconForTurnKind(thenTurn ?? TurnKind.straight),
                    color: const Color.fromRGBO(255, 255, 255, 0.72),
                    size: 20,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      thenStreet!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: Color.fromRGBO(255, 255, 255, 0.74),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const AppleGrabber(dark: true, margin: EdgeInsets.only(top: 2, bottom: 7)),
        ],
      ),
    );
  }
}

/// Exact Apple Maps active-navigation bottom Liquid Glass sheet (screenshots #1 & #8).
/// Supports live 1:1 vertical drag tracking, iOS velocity snap, and smooth AnimatedSize.
class AppleNavBottomSheet extends StatefulWidget {
  final RouteProgress prog;
  final ActiveRoute route;
  final bool expanded;
  final bool is3d;
  final bool trafficOn;
  final String podStatus;
  final VoidCallback onToggleExpand;
  final VoidCallback onReroute;
  final VoidCallback onToggleTraffic;
  final ValueChanged<bool> on3dChanged;
  final VoidCallback onEndRoute;
  final Widget zoomControls;
  final bool showZoom;
  final VoidCallback onToggleZoom;

  const AppleNavBottomSheet({
    super.key,
    required this.prog,
    required this.route,
    required this.expanded,
    required this.is3d,
    required this.trafficOn,
    required this.podStatus,
    required this.onToggleExpand,
    required this.onReroute,
    required this.onToggleTraffic,
    required this.on3dChanged,
    required this.onEndRoute,
    required this.zoomControls,
    required this.showZoom,
    required this.onToggleZoom,
  });

  @override
  State<AppleNavBottomSheet> createState() => _AppleNavBottomSheetState();
}

class _AppleNavBottomSheetState extends State<AppleNavBottomSheet> {
  double _dragDy = 0.0;

  void _onDragUpdate(DragUpdateDetails d) {
    setState(() {
      final raw = _dragDy + d.delta.dy;
      // Soft iOS rubber-band damping past the open/closed limits.
      if ((!widget.expanded && raw > 0) || (widget.expanded && raw < 0)) {
        _dragDy = raw * 0.25;
      } else {
        _dragDy = raw.clamp(-90.0, 90.0);
      }
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final shouldExpand = !widget.expanded && (v < -220 || _dragDy < -36);
    final shouldCollapse = widget.expanded && (v > 220 || _dragDy > 36);
    setState(() => _dragDy = 0.0);
    if (shouldExpand || shouldCollapse) {
      AppHaptics.tick();
      widget.onToggleExpand();
    }
  }

  Widget _metricCol(String value, String label) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: Colors.white,
              height: 1.05,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Color.fromRGBO(255, 255, 255, 0.65),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sheetRow({
    required IconData icon,
    required Color iconColor,
    required String label,
    String? trailingText,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: () {
        AppHaptics.tick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
            if (trailingText != null)
              Text(
                trailingText,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: Color.fromRGBO(255, 255, 255, 0.65),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prog = widget.prog;
    final route = widget.route;
    final expanded = widget.expanded;
    final is3d = widget.is3d;
    final trafficOn = widget.trafficOn;
    final podStatus = widget.podStatus;
    final showZoom = widget.showZoom;
    final etaRaw = MapFrameEncoder.formatClockEta(prog.remainingSeconds, short: true);
    final mins = prog.arrived ? '0' : '${(prog.remainingSeconds / 60).ceil()}';
    final km = prog.arrived ? '0.0' : (prog.remainingMeters / 1000).toStringAsFixed(1);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        AppHaptics.tick();
        widget.onToggleExpand();
      },
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: () => setState(() => _dragDy = 0.0),
      child: AnimatedContainer(
        duration: _dragDy == 0 ? const Duration(milliseconds: 260) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _dragDy * 0.45, 0),
        child: AppleGlassSurface(
          borderRadius: 34,
          dark: true,
          blur: 30,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
            const AppleGrabber(dark: true, margin: EdgeInsets.only(bottom: 12)),
            Row(
              children: [
                _metricCol(etaRaw, 'arrival'),
                _metricCol(mins, 'min'),
                _metricCol(km, 'km'),
              ],
            ),
            if (!expanded) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.watch_rounded, size: 15, color: Color(0xFF4CC9F0)),
                  const SizedBox(width: 6),
                  Text(
                    podStatus,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF4CC9F0),
                    ),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 14),
              // Destination row (matches screenshot #8)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(255, 255, 255, 0.10),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFF9F0A),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.place_rounded, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        route.destinationName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    Text(
                      podStatus,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color.fromRGBO(255, 255, 255, 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Action card (matches screenshot #8 Share ETA / Voice Controls group)
              Container(
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(255, 255, 255, 0.10),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    _sheetRow(
                      icon: Icons.alt_route_rounded,
                      iconColor: const Color(0xFF30D158),
                      label: 'Reroute',
                      onTap: widget.onReroute,
                    ),
                    Container(height: 0.6, margin: const EdgeInsets.only(left: 48), color: const Color.fromRGBO(255, 255, 255, 0.12)),
                    _sheetRow(
                      icon: Icons.traffic_rounded,
                      iconColor: trafficOn ? const Color(0xFF0A84FF) : Colors.white70,
                      label: 'Live Traffic',
                      trailingText: trafficOn ? 'On' : 'Off',
                      onTap: widget.onToggleTraffic,
                    ),
                    Container(height: 0.6, margin: const EdgeInsets.only(left: 48), color: const Color.fromRGBO(255, 255, 255, 0.12)),
                    _sheetRow(
                      icon: is3d ? Icons.view_in_ar_rounded : Icons.map_outlined,
                      iconColor: const Color(0xFF4CC9F0),
                      label: 'Display Mode',
                      trailingText: is3d ? '3D' : '2D',
                      onTap: () => widget.on3dChanged(!is3d),
                    ),
                    Container(height: 0.6, margin: const EdgeInsets.only(left: 48), color: const Color.fromRGBO(255, 255, 255, 0.12)),
                    _sheetRow(
                      icon: Icons.zoom_in_rounded,
                      iconColor: Colors.white70,
                      label: 'Display Zoom',
                      trailingText: showZoom ? 'Hide' : 'Adjust',
                      onTap: widget.onToggleZoom,
                    ),
                  ],
                ),
              ),
              if (showZoom) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(255, 255, 255, 0.94),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: widget.zoomControls,
                ),
              ],
              const SizedBox(height: 14),
              // Exact Apple Maps coral-red "End Route" pill button
              GestureDetector(
                onTap: () {
                  AppHaptics.medium();
                  widget.onEndRoute();
                },
                child: Container(
                  width: double.infinity,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF6961),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Center(
                    child: Text(
                      'End Route',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Exact Apple Maps route-preview Directions sheet (screenshots #5 & #6) with green GO square
/// and swipe-up (expand zoom) / swipe-down (collapse or dismiss route) physics.
class AppleDirectionsSheet extends StatefulWidget {
  final ActiveRoute route;
  final RouteProgress prog;
  final bool rerouting;
  final bool is3d;
  final bool trafficOn;
  final String podStatus;
  final bool showZoom;
  final Widget zoomControls;
  final VoidCallback onClose;
  final VoidCallback onGo;
  final VoidCallback onReroute;
  final VoidCallback onToggleTraffic;
  final ValueChanged<bool> on3dChanged;
  final VoidCallback onToggleZoom;

  const AppleDirectionsSheet({
    super.key,
    required this.route,
    required this.prog,
    required this.rerouting,
    required this.is3d,
    required this.trafficOn,
    required this.podStatus,
    required this.showZoom,
    required this.zoomControls,
    required this.onClose,
    required this.onGo,
    required this.onReroute,
    required this.onToggleTraffic,
    required this.on3dChanged,
    required this.onToggleZoom,
  });

  @override
  State<AppleDirectionsSheet> createState() => _AppleDirectionsSheetState();
}

class _AppleDirectionsSheetState extends State<AppleDirectionsSheet> {
  double _dragDy = 0.0;

  void _onDragUpdate(DragUpdateDetails d) {
    setState(() {
      _dragDy = (_dragDy + d.delta.dy).clamp(-60.0, 180.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final dy = _dragDy;
    setState(() => _dragDy = 0.0);
    if ((v < -220 || dy < -32) && !widget.showZoom) {
      AppHaptics.tick();
      widget.onToggleZoom();
    } else if ((v > 320 || dy > 80)) {
      AppHaptics.tick();
      if (widget.showZoom) {
        widget.onToggleZoom();
      } else {
        widget.onClose();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final prog = widget.prog;
    final rerouting = widget.rerouting;
    final is3d = widget.is3d;
    final trafficOn = widget.trafficOn;
    final podStatus = widget.podStatus;
    final showZoom = widget.showZoom;
    final zoomControls = widget.zoomControls;
    final onClose = widget.onClose;
    final onGo = widget.onGo;
    final onReroute = widget.onReroute;
    final onToggleTraffic = widget.onToggleTraffic;
    final on3dChanged = widget.on3dChanged;
    final onToggleZoom = widget.onToggleZoom;
    final eta = MapFrameEncoder.formatClockEta(prog.remainingSeconds, short: true);
    final mins = '${(prog.remainingSeconds / 60).ceil()} min';
    final km = '${(prog.remainingMeters / 1000).toStringAsFixed(1)} km';

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: () => setState(() => _dragDy = 0.0),
      child: AnimatedContainer(
        duration: _dragDy == 0 ? const Duration(milliseconds: 240) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _dragDy > 0 ? _dragDy * 0.55 : _dragDy * 0.25, 0),
        child: AppleGlassSurface(
          borderRadius: 34,
          blur: 30,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppleGrabber(margin: EdgeInsets.only(bottom: 8)),
          // Header: Pod/Reroute | Directions + chip | Close X
          Row(
            children: [
              AppleCircleButton(
                icon: Icons.alt_route_rounded,
                size: 38,
                tooltip: 'Reroute',
                onTap: onReroute,
              ),
              Expanded(
                child: Column(
                  children: [
                    const Text(
                      'Directions',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: Color(0xFF1C1C1E),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCEBFF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        podStatus,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF007AFF),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              AppleCircleButton(
                icon: Icons.close_rounded,
                size: 38,
                tooltip: 'Clear route',
                onTap: onClose,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Segmented control mimicking Apple Maps travel/display pills
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(118, 118, 128, 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                _modeSeg(
                  icon: Icons.two_wheeler_rounded,
                  selected: true,
                  onTap: () {},
                ),
                _modeSeg(
                  icon: Icons.traffic_rounded,
                  selected: trafficOn,
                  activeColor: const Color(0xFF007AFF),
                  onTap: onToggleTraffic,
                ),
                _modeSeg(
                  label: '2D',
                  selected: !is3d,
                  onTap: () => on3dChanged(false),
                ),
                _modeSeg(
                  label: '3D',
                  selected: is3d,
                  onTap: () => on3dChanged(true),
                ),
                _modeSeg(
                  icon: Icons.zoom_in_rounded,
                  selected: showZoom,
                  onTap: onToggleZoom,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Stacked Your Location -> Destination card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(118, 118, 128, 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: Color(0xFF007AFF),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.near_me_rounded, color: Colors.white, size: 13),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Your Location',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: Color(0xFF1C1C1E)),
                      ),
                    ),
                    const Icon(Icons.drag_handle_rounded, color: Color(0xFFC7C7CC), size: 20),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      const SizedBox(width: 11),
                      Container(width: 2, height: 10, color: const Color(0xFFC7C7CC)),
                      const SizedBox(width: 21),
                      Expanded(child: Container(height: 0.6, color: const Color(0xFFD1D1D6))),
                    ],
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFF9F0A),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.place_rounded, color: Colors.white, size: 14),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        route.destinationName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF1C1C1E)),
                      ),
                    ),
                    const Icon(Icons.drag_handle_rounded, color: Color(0xFFC7C7CC), size: 20),
                  ],
                ),
              ],
            ),
          ),

          if (showZoom) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(18),
              ),
              child: zoomControls,
            ),
          ],
          const SizedBox(height: 12),

          // Summary + iconic Apple Maps EMERALD GREEN GO button
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(118, 118, 128, 0.08),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rerouting ? 'Rerouting...' : mins,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                          color: Color(0xFF1C1C1E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$eta ETA • $km',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF636366),
                        ),
                      ),
                      const Text(
                        'Fastest',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF8E8E93),
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    AppHaptics.medium();
                    onGo();
                  },
                  child: Container(
                    width: 68,
                    height: 54,
                    decoration: BoxDecoration(
                      color: const Color(0xFF34C759),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF34C759).withValues(alpha: 0.34),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Text(
                        'GO',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
        ),
      ),
      ),
    );
  }

  Widget _modeSeg({
    IconData? icon,
    String? label,
    required bool selected,
    Color? activeColor,
    required VoidCallback onTap,
  }) {
    final fg = selected ? (activeColor ?? const Color(0xFF1C1C1E)) : const Color(0xFF3A3A3C);
    return Expanded(
      child: GestureDetector(
        onTap: () {
          AppHaptics.tick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 32,
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color.fromRGBO(0, 0, 0, 0.08),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: icon != null
                ? Icon(icon, size: 17, color: fg)
                : Text(
                    label ?? '',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Exact Apple Maps Profile Liquid Glass sheet (screenshot #3) — replaces the Settings tab!
class AppleProfileSheet extends StatelessWidget {
  final bool bleConnected;
  final bool bleScanning;
  final String podSubtitle;
  final int tripCount;
  final double estHours;
  final bool is3d;
  final String zoomLabel;
  final VoidCallback onToggleBle;
  final VoidCallback onToggle3d;
  final VoidCallback onOpenZoom;
  final VoidCallback onOpenPreferences;
  final VoidCallback onClose;

  const AppleProfileSheet({
    super.key,
    required this.bleConnected,
    required this.bleScanning,
    required this.podSubtitle,
    required this.tripCount,
    required this.estHours,
    required this.is3d,
    required this.zoomLabel,
    required this.onToggleBle,
    required this.onToggle3d,
    required this.onOpenZoom,
    required this.onOpenPreferences,
    required this.onClose,
  });

  Widget _row({
    required IconData icon,
    required Color bg,
    required String title,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: () {
        AppHaptics.tick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 17),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF1C1C1E),
                ),
              ),
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  trailing,
                  style: const TextStyle(fontSize: 15, color: Color(0xFF8E8E93)),
                ),
              ),
            const Icon(Icons.chevron_right_rounded, color: Color(0xFFC7C7CC), size: 20),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: AppleGlassSurface(
          borderRadius: 34,
          blur: 32,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Spacer(),
                  AppleCircleButton(icon: Icons.close_rounded, size: 36, onTap: onClose),
                ],
              ),
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF007AFF).withValues(alpha: 0.25),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(
                  'assets/images/motomaps_logo.png',
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    color: const Color(0xFF007AFF),
                    child: const Icon(Icons.navigation_rounded, color: Colors.white, size: 34),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'MotoMaps',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: Color(0xFF1C1C1E),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                podSubtitle,
                style: const TextStyle(fontSize: 13.5, color: Color(0xFF636366)),
              ),
              const SizedBox(height: 18),
              Container(
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(255, 255, 255, 0.72),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  children: [
                    _row(
                      icon: bleConnected ? Icons.bluetooth_connected_rounded : Icons.bluetooth_rounded,
                      bg: bleConnected ? const Color(0xFF34C759) : const Color(0xFF5E5CE6),
                      title: 'Handlebar Pod',
                      trailing: bleConnected
                          ? 'Connected'
                          : bleScanning
                              ? 'Scanning'
                              : 'Connect',
                      onTap: onToggleBle,
                    ),
                    const Divider(height: 0.6, indent: 56),
                    _row(
                      icon: is3d ? Icons.view_in_ar_rounded : Icons.map_outlined,
                      bg: const Color(0xFFFF6961),
                      title: 'Display View',
                      trailing: is3d ? '3D' : '2D',
                      onTap: onToggle3d,
                    ),
                    const Divider(height: 0.6, indent: 56),
                    _row(
                      icon: Icons.battery_charging_full_rounded,
                      bg: const Color(0xFF8E8E93),
                      title: 'Battery & Trips',
                      trailing: '$tripCount • ${estHours.toStringAsFixed(1)}h',
                      onTap: onOpenPreferences,
                    ),
                    const Divider(height: 0.6, indent: 56),
                    _row(
                      icon: Icons.tune_rounded,
                      bg: const Color(0xFF8E8E93),
                      title: 'Preferences',
                      trailing: zoomLabel,
                      onTap: onOpenPreferences,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Exact Apple Maps Preferences sheet (screenshot #4) hosting the full SettingsTab.
class ApplePreferencesSheet extends StatelessWidget {
  final Widget child;

  const ApplePreferencesSheet({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.90,
      decoration: const BoxDecoration(
        color: Color(0xFFF2F2F7),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        children: [
          const AppleGrabber(margin: EdgeInsets.only(top: 10, bottom: 2)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 16, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Preferences',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: Color(0xFF1C1C1E),
                    ),
                  ),
                ),
                AppleCircleButton(
                  icon: Icons.close_rounded,
                  size: 36,
                  fillOverride: Colors.white,
                  onTap: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 36),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
