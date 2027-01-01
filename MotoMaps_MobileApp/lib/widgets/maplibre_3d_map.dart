import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_haptics.dart';
import '../models/nav_models.dart';

/// Free, zero-API-key 3D vector map powered by MapLibre GL + OpenFreeMap.
/// Uses the `liberty` style (native 3D extruded buildings) in Day mode and
/// `dark` in Night mode, with smooth camera pitch/bearing tracking and an
/// instant switch to Google Maps.
class MapLibre3dMap extends StatefulWidget {
  final ActiveRoute? route;
  final GeoPoint riderPosition;
  final double headingDeg;
  final double height;
  final bool rerouting;
  final bool arrived;
  final bool navigating;
  final double remainingMeters;
  final bool is3d;
  final ValueChanged<bool>? on3dChanged;
  final Future<void> Function()? onRecenterGps;
  final VoidCallback? onSwitchToGoogle;

  const MapLibre3dMap({
    super.key,
    required this.route,
    required this.riderPosition,
    required this.headingDeg,
    this.height = 450,
    this.rerouting = false,
    this.arrived = false,
    this.navigating = false,
    this.remainingMeters = double.infinity,
    this.is3d = true,
    this.on3dChanged,
    this.onRecenterGps,
    this.onSwitchToGoogle,
  });

  @override
  State<MapLibre3dMap> createState() => _MapLibre3dMapState();
}

class _MapLibre3dMapState extends State<MapLibre3dMap> {
  static const String _dayStyle = 'https://tiles.openfreemap.org/styles/liberty';
  static const String _nightStyle = 'https://tiles.openfreemap.org/styles/dark';

  MapLibreMapController? _ctrl;
  bool _styleReady = false;
  bool _darkStyle = false;
  late bool _tilt3d;
  final ValueNotifier<double> _bearingDeg = ValueNotifier<double>(0.0);
  bool _followRider = true;

  @override
  void initState() {
    super.initState();
    _tilt3d = widget.is3d;
    _bearingDeg.value = _desiredBearing;
  }

  @override
  void dispose() {
    _bearingDeg.dispose();
    super.dispose();
  }
  bool _updatingOverlays = false;
  bool _overlaysDirty = false;
  String? _lastFittedRouteKey;
  GeoPoint? _lastCamPos;
  double? _lastCamHeading;
  double? _lastCamZoom;

  static LatLng _toLatLng(GeoPoint p) => LatLng(p.lat, p.lon);

  static String _routeKey(ActiveRoute r) =>
      '${r.destinationName}_${r.points.length}_${r.points.first.lat.toStringAsFixed(4)}';

  double get _desiredTilt {
    if (!_tilt3d) return 0.0;
    if (widget.navigating && (widget.arrived || widget.remainingMeters <= 80.0)) {
      return 0.0; // Flat top-down for final house drop
    }
    return 58.0;
  }

  double get _desiredZoom {
    if (widget.navigating) {
      if (widget.arrived || widget.remainingMeters <= 80.0) return 19.2;
      return 17.2;
    }
    return 16.5;
  }

  double get _desiredBearing => widget.navigating ? widget.headingDeg : (_tilt3d ? -18.0 : 0.0);

  @override
  void didUpdateWidget(covariant MapLibre3dMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final route = widget.route;
    final ctrl = _ctrl;
    if (ctrl == null || !_styleReady) return;

    final routeCleared = oldWidget.route != null && route == null;
    final routeChanged = route != null && _routeKey(route) != _lastFittedRouteKey;
    final modeChanged = oldWidget.is3d != widget.is3d;
    final posChanged = oldWidget.riderPosition.lat != widget.riderPosition.lat ||
        oldWidget.riderPosition.lon != widget.riderPosition.lon;
    final stateChanged = oldWidget.navigating != widget.navigating ||
        oldWidget.arrived != widget.arrived ||
        oldWidget.rerouting != widget.rerouting ||
        routeChanged ||
        routeCleared;

    if (modeChanged) {
      _tilt3d = widget.is3d;
      unawaited(_apply3dMode());
    }

    if (routeCleared) {
      _lastFittedRouteKey = null;
      _followRider = true;
      unawaited(_syncOverlays());
      unawaited(
        ctrl.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: _toLatLng(widget.riderPosition),
              zoom: _desiredZoom,
              bearing: _desiredBearing,
              tilt: _desiredTilt,
            ),
          ),
        ),
      );
      return;
    }

    if (routeChanged) {
      _lastFittedRouteKey = _routeKey(route);
      unawaited(_fitRoute(route));
      unawaited(_syncOverlays());
      return;
    }

    if (posChanged || stateChanged) {
      unawaited(_syncOverlays());
    }

    if (_followRider && (posChanged || oldWidget.navigating != widget.navigating)) {
      final targetZoom = _desiredZoom;
      final targetTilt = _desiredTilt;
      final prevPos = _lastCamPos;
      final movedM = prevPos == null ? 999.0 : prevPos.distanceToMeters(widget.riderPosition);
      final prevH = _lastCamHeading ?? widget.headingDeg;
      final dHead = ((widget.headingDeg - prevH + 540.0) % 360.0) - 180.0;
      final zoomChanged = _lastCamZoom == null || (_lastCamZoom! - targetZoom).abs() > 0.25;

      if (movedM >= 1.5 || dHead.abs() >= 2.5 || zoomChanged) {
        _lastCamPos = widget.riderPosition;
        _lastCamHeading = widget.headingDeg;
        _lastCamZoom = targetZoom;
        unawaited(
          ctrl.animateCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(
                target: _toLatLng(widget.riderPosition),
                zoom: targetZoom,
                bearing: _desiredBearing,
                tilt: targetTilt,
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _onStyleLoaded() async {
    _styleReady = true;
    final ctrl = _ctrl;
    if (ctrl != null) {
      // Remove OpenFreeMap's pale default 3D layer so our high-contrast extruded layer renders cleanly.
      try {
        await ctrl.removeLayer('building-3d');
      } catch (_) {}
      try {
        await ctrl.removeLayer('motomaps-3d-buildings');
      } catch (_) {}

      // Add dramatic height-graded 3D buildings for both Day and Night modes.
      // Many OSM footprints in India omit render_height, so enforce a 12 m baseline
      // while preserving real taller tower heights.
      try {
        await ctrl.addLayer(
          'openmaptiles',
          'motomaps-3d-buildings',
          FillExtrusionLayerProperties(
            fillExtrusionColor: _darkStyle
                ? [
                    'interpolate',
                    ['linear'],
                    ['max', ['coalesce', ['get', 'render_height'], 12], 12],
                    12, '#24364F',
                    35, '#2E4C75',
                    80, '#3D6AA8',
                  ]
                : [
                    'interpolate',
                    ['linear'],
                    ['max', ['coalesce', ['get', 'render_height'], 12], 12],
                    12, '#C8D9EC',
                    25, '#9EC0E6',
                    55, '#689CD4',
                    110, '#3F79BA',
                  ],
            fillExtrusionHeight: [
              'max',
              ['coalesce', ['get', 'render_height'], 12],
              12,
            ],
            fillExtrusionBase: [
              'coalesce',
              ['get', 'render_min_height'],
              0,
            ],
            fillExtrusionOpacity: _darkStyle ? 0.90 : 0.88,
            fillExtrusionVerticalGradient: true,
          ),
          sourceLayer: 'building',
          minzoom: 13.5,
        );
      } catch (_) {
        // Style may use a different source id on fallback.
      }

      // Apply initial 2D or 3D building visibility & camera tilt cleanly.
      try {
        await ctrl.setLayerVisibility('motomaps-3d-buildings', _tilt3d);
      } catch (_) {}
      await ctrl.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: _toLatLng(widget.riderPosition),
            zoom: _desiredZoom,
            bearing: _desiredBearing,
            tilt: _desiredTilt,
          ),
        ),
      );
    }
    await _syncOverlays();
    final route = widget.route;
    if (route != null && _lastFittedRouteKey != _routeKey(route)) {
      _lastFittedRouteKey = _routeKey(route);
      await _fitRoute(route);
    }
  }

  Future<void> _syncOverlays() async {
    final ctrl = _ctrl;
    if (ctrl == null || !_styleReady) return;
    if (_updatingOverlays) {
      _overlaysDirty = true;
      return;
    }
    _updatingOverlays = true;
    try {
      await ctrl.clearLines();
      await ctrl.clearCircles();

      final route = widget.route;
      if (route != null && route.points.length >= 2) {
        var pts = route.points;
        var segTraffic = route.segmentTraffic;
        List<GeoPoint> pastPts = const [];

        // Split the route at the rider marker: covered track behind in GREY,
        // remaining route ahead in vivid BLUE/traffic colors (Google-Maps style).
        if (widget.navigating) {
          final rp = widget.riderPosition;
          final latRad = rp.lat * math.pi / 180.0;
          const mPerDegLat = 111320.0;
          final mPerDegLon = 111320.0 * math.cos(latRad);
          int bestSeg = 0;
          double bestDist = double.infinity;
          double bestLat = rp.lat;
          double bestLon = rp.lon;
          for (int i = 0; i < pts.length - 1; i++) {
            final ax = (pts[i].lon - rp.lon) * mPerDegLon;
            final ay = (pts[i].lat - rp.lat) * mPerDegLat;
            final bx = (pts[i + 1].lon - rp.lon) * mPerDegLon;
            final by = (pts[i + 1].lat - rp.lat) * mPerDegLat;
            final vx = bx - ax;
            final vy = by - ay;
            final len2 = vx * vx + vy * vy;
            if (len2 < 0.001) continue;
            final t = (-(ax * vx + ay * vy) / len2).clamp(0.0, 1.0);
            final cx = ax + t * vx;
            final cy = ay + t * vy;
            final d = math.sqrt(cx * cx + cy * cy);
            if (d < bestDist) {
              bestDist = d;
              bestSeg = i;
              bestLat = rp.lat + cy / mPerDegLat;
              bestLon = rp.lon + cx / mPerDegLon;
            }
          }
          if (bestDist <= 30.0) {
            final splitPt = GeoPoint(bestLat, bestLon);
            pastPts = [...pts.sublist(0, bestSeg + 1), splitPt];
            pts = [splitPt, ...pts.sublist(bestSeg + 1)];
            segTraffic = segTraffic.length > bestSeg ? segTraffic.sublist(bestSeg) : const [];
          }
        }

        // Covered track behind rider in muted grey.
        if (pastPts.length >= 2) {
          await ctrl.addLine(
            LineOptions(
              geometry: pastPts.map(_toLatLng).toList(),
              lineColor: _darkStyle ? '#0f172a' : '#FFFFFF',
              lineWidth: 7.5,
              lineOpacity: 0.85,
              lineJoin: 'round',
            ),
          );
          await ctrl.addLine(
            LineOptions(
              geometry: pastPts.map(_toLatLng).toList(),
              lineColor: _darkStyle ? '#64748B' : '#94A3B8',
              lineWidth: 5.0,
              lineOpacity: 0.95,
              lineJoin: 'round',
            ),
          );
        }

        if (pts.length >= 2) {
          // Outer white/dark casing for crisp contrast against 3D buildings.
          await ctrl.addLine(
            LineOptions(
              geometry: pts.map(_toLatLng).toList(),
              lineColor: _darkStyle ? '#0f172a' : '#FFFFFF',
              lineWidth: 9.0,
              lineOpacity: 0.92,
              lineJoin: 'round',
            ),
          );

          // Colored route runs grouped by traffic level.
          int runStart = 0;
          TrafficLevel runLevel =
              segTraffic.isNotEmpty ? segTraffic.first : TrafficLevel.free;
          for (int i = 1; i < pts.length; i++) {
            final level = (i - 1) < segTraffic.length ? segTraffic[i - 1] : TrafficLevel.free;
            if (level != runLevel) {
              await ctrl.addLine(
                LineOptions(
                  geometry: pts.sublist(runStart, i + 1).map(_toLatLng).toList(),
                  lineColor: _trafficHex(runLevel),
                  lineWidth: 5.5,
                  lineOpacity: 1.0,
                  lineJoin: 'round',
                ),
              );
              runStart = i;
              runLevel = level;
            }
          }
          await ctrl.addLine(
            LineOptions(
              geometry: pts.sublist(runStart).map(_toLatLng).toList(),
              lineColor: _trafficHex(runLevel),
              lineWidth: 5.5,
              lineOpacity: 1.0,
              lineJoin: 'round',
            ),
          );
        }

        // Clean white dots at every upcoming serious turn junction (matches ESP32-S3 display).
        if (!widget.rerouting) {
          for (final step in route.steps) {
            if (step.turn != TurnKind.left &&
                step.turn != TurnKind.right &&
                step.turn != TurnKind.uturn) {
              continue;
            }
            if (step.location.distanceToMeters(widget.riderPosition) < 12.0) continue;
            if (step.location.distanceToMeters(route.destination) < 15.0) continue;
            await ctrl.addCircle(
              CircleOptions(
                geometry: _toLatLng(step.location),
                circleRadius: 5.0,
                circleColor: '#FFFFFF',
                circleStrokeColor: '#0B1E3D',
                circleStrokeWidth: 2.0,
              ),
            );
          }
        }

        // Green destination marker
        await ctrl.addCircle(
          CircleOptions(
            geometry: _toLatLng(route.destination),
            circleRadius: 8.5,
            circleColor: '#10B981',
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 3.0,
          ),
        );
      }

      // Rider puck (white halo + MotoMaps blue core)
      await ctrl.addCircle(
        CircleOptions(
          geometry: _toLatLng(widget.riderPosition),
          circleRadius: 11.0,
          circleColor: '#FFFFFF',
          circleStrokeColor: widget.rerouting ? '#F59E0B' : '#0B1E3D',
          circleStrokeWidth: 2.5,
        ),
      );
      await ctrl.addCircle(
        CircleOptions(
          geometry: _toLatLng(widget.riderPosition),
          circleRadius: 6.5,
          circleColor: widget.rerouting ? '#F59E0B' : '#007AFF',
        ),
      );
    } catch (_) {
      // Ignore transient style reloads while switching day/night.
    } finally {
      _updatingOverlays = false;
      if (_overlaysDirty && mounted) {
        _overlaysDirty = false;
        unawaited(_syncOverlays());
      }
    }
  }

  String _trafficHex(TrafficLevel level) => switch (level) {
        TrafficLevel.free => '#007AFF',
        TrafficLevel.slow => '#F59E0B',
        TrafficLevel.heavy => '#EF4444',
        TrafficLevel.inactive => '#94A3B8',
      };

  Future<void> _fitRoute(ActiveRoute route) async {
    final ctrl = _ctrl;
    if (ctrl == null || route.points.length < 2) return;
    double minLat = route.points.first.lat;
    double maxLat = route.points.first.lat;
    double minLon = route.points.first.lon;
    double maxLon = route.points.first.lon;
    for (final p in route.points) {
      minLat = math.min(minLat, p.lat);
      maxLat = math.max(maxLat, p.lat);
      minLon = math.min(minLon, p.lon);
      maxLon = math.max(maxLon, p.lon);
    }
    setState(() => _followRider = false);
    await ctrl.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLon),
          northeast: LatLng(maxLat, maxLon),
        ),
        left: 44,
        right: 44,
        top: 56,
        bottom: 56,
      ),
    );
  }

  Future<void> _apply3dMode() async {
    final ctrl = _ctrl;
    if (ctrl == null || !_styleReady) return;
    try {
      await ctrl.setLayerVisibility('motomaps-3d-buildings', _tilt3d);
    } catch (_) {}
    await ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: _toLatLng(widget.riderPosition),
          zoom: _desiredZoom,
          bearing: _desiredBearing,
          tilt: _desiredTilt,
        ),
      ),
    );
  }

  Future<void> _centerOnRider() async {
    AppHaptics.tick();
    setState(() => _followRider = true);
    if (widget.onRecenterGps != null) {
      await widget.onRecenterGps!();
    }
    if (!mounted) return;
    await _ctrl?.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: _toLatLng(widget.riderPosition),
          zoom: _desiredZoom,
          bearing: _desiredBearing,
          tilt: _desiredTilt,
        ),
      ),
    );
  }

  void _toggleTilt() {
    AppHaptics.tick();
    final next = !_tilt3d;
    setState(() => _tilt3d = next);
    if (widget.on3dChanged != null) {
      widget.on3dChanged!(next);
    }
    unawaited(_apply3dMode());
  }

  Future<void> _resetNorth() async {
    AppHaptics.tick();
    final ctrl = _ctrl;
    if (ctrl == null) return;
    final cam = ctrl.cameraPosition;
    await ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: cam?.target ?? _toLatLng(widget.riderPosition),
          zoom: cam?.zoom ?? _desiredZoom,
          bearing: 0.0,
          tilt: cam?.tilt ?? _desiredTilt,
        ),
      ),
    );
    _bearingDeg.value = 0.0;
  }

  Widget _buildCompassButton() {
    return ValueListenableBuilder<double>(
      valueListenable: _bearingDeg,
      builder: (_, bearing, _) {
        final northUp = (bearing % 360).abs() < 1.5 || (360 - (bearing % 360)).abs() < 1.5;
        return Tooltip(
          message: northUp ? 'North up' : 'Reset north',
          child: Material(
            color: Colors.white.withValues(alpha: 0.96),
            shape: const CircleBorder(),
            elevation: 2.5,
            child: InkWell(
              onTap: () => unawaited(_resetNorth()),
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 36,
                height: 36,
                child: Transform.rotate(
                  angle: -bearing * math.pi / 180.0,
                  child: const CustomPaint(painter: _CompassNeedlePainter()),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _overlayIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? AppColors.primaryBlue : Colors.white.withValues(alpha: 0.94),
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 18,
              color: active ? Colors.white : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFEAF2FA),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.glassBorder, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: AppColors.midnightNavy.withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
          BoxShadow(
            color: AppColors.primaryBlue.withValues(alpha: 0.05),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Listener(
            onPointerDown: (_) {
              if (_followRider) {
                setState(() => _followRider = false);
              }
            },
            child: MapLibreMap(
              key: ValueKey(_darkStyle ? 'ml_dark' : 'ml_liberty'),
              styleString: _darkStyle ? _nightStyle : _dayStyle,
              initialCameraPosition: CameraPosition(
                target: _toLatLng(widget.riderPosition),
                zoom: _desiredZoom,
                tilt: _desiredTilt,
                bearing: _desiredBearing,
              ),
              compassEnabled: false,
              trackCameraPosition: true,
              onCameraMove: (pos) => _bearingDeg.value = pos.bearing,
              onCameraIdle: () {
                final b = _ctrl?.cameraPosition?.bearing;
                if (b != null) _bearingDeg.value = b;
              },
              rotateGesturesEnabled: true,
              tiltGesturesEnabled: true,
              myLocationEnabled: false,
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
              onMapCreated: (c) {
                _ctrl = c;
                _styleReady = false;
              },
              onStyleLoadedCallback: _onStyleLoaded,
            ),
          ),

          // Top-left status + engine switch pill
          Positioned(
            top: 12,
            left: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE5E5EA), width: 0.8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.view_in_ar_rounded,
                        color: widget.rerouting
                            ? AppColors.amberWarning
                            : widget.arrived
                                ? AppColors.emeraldAccent
                                : AppColors.primaryBlue,
                        size: 14,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        widget.rerouting
                            ? 'Rerouting...'
                            : widget.arrived
                                ? 'Arrived'
                                : (_tilt3d ? '3D Map' : '2D Map'),
                        style: const TextStyle(
                          color: Color(0xFF1C1C1E),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onSwitchToGoogle != null && !kIsWeb) ...[
                  const SizedBox(width: 6),
                  Material(
                    color: Colors.white.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(20),
                    elevation: 1.5,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        AppHaptics.tick();
                        widget.onSwitchToGoogle!();
                      },
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Text(
                          'Google',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Top-right 3D tilt & Day/Night controls
          Positioned(
            top: 12,
            right: 12,
            child: Column(
              children: [
                _overlayIconButton(
                  icon: _tilt3d ? Icons.view_in_ar_rounded : Icons.map_outlined,
                  tooltip: _tilt3d ? 'Switch to 2D flat view' : 'Switch to 3D tilted view',
                  active: _tilt3d,
                  onTap: _toggleTilt,
                ),
                const SizedBox(height: 8),
                _overlayIconButton(
                  icon: _darkStyle ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                  tooltip: _darkStyle ? 'Day map' : 'Night map',
                  active: _darkStyle,
                  onTap: () {
                    AppHaptics.tick();
                    setState(() {
                      _darkStyle = !_darkStyle;
                      _styleReady = false;
                    });
                  },
                ),
                const SizedBox(height: 8),
                _buildCompassButton(),
              ],
            ),
          ),

          // Bottom-left Google-Maps-style floating Re-center pill (shows whenever panned away)
          if (!_followRider)
            Positioned(
              left: 12,
              bottom: 12,
              child: Material(
                color: Colors.white.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(999),
                elevation: 3,
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => unawaited(_centerOnRider()),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.my_location_rounded, size: 17, color: AppColors.primaryBlue),
                        SizedBox(width: 6),
                        Text(
                          'Re-center',
                          style: TextStyle(
                            color: AppColors.primaryBlue,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Bottom-right Fit Route & exact GPS crosshair buttons
          Positioned(
            right: 12,
            bottom: 12,
            child: Column(
              children: [
                if (route != null) ...[
                  _overlayIconButton(
                    icon: Icons.fit_screen_rounded,
                    tooltip: 'Fit route',
                    onTap: () {
                      AppHaptics.tick();
                      unawaited(_fitRoute(route));
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                _overlayIconButton(
                  icon: _followRider ? Icons.my_location_rounded : Icons.location_searching_rounded,
                  tooltip: 'Re-center to exact GPS',
                  active: _followRider,
                  onTap: () => unawaited(_centerOnRider()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Google-Maps-style circular compass needle (red north pointer, cool grey south pointer).
class _CompassNeedlePainter extends CustomPainter {
  const _CompassNeedlePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final tipLen = size.height * 0.34;
    final halfW = size.width * 0.125;

    final north = Path()
      ..moveTo(cx, cy - tipLen)
      ..lineTo(cx - halfW, cy)
      ..lineTo(cx + halfW, cy)
      ..close();
    final south = Path()
      ..moveTo(cx, cy + tipLen)
      ..lineTo(cx - halfW, cy)
      ..lineTo(cx + halfW, cy)
      ..close();

    canvas.drawPath(north, Paint()..color = const Color(0xFFEA4335)); // Google red
    canvas.drawPath(south, Paint()..color = const Color(0xFF94A3B8)); // Cool slate grey
    canvas.drawCircle(Offset(cx, cy), 2.1, Paint()..color = Colors.white);
    canvas.drawCircle(
      Offset(cx, cy),
      2.1,
      Paint()
        ..color = const Color(0xFF475569)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
