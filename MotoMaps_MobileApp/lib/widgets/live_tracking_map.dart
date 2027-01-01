import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_haptics.dart';
import '../models/nav_models.dart';

class LiveTrackingMap extends StatefulWidget {
  final ActiveRoute? route;
  final GeoPoint riderPosition;
  final double headingDeg;
  final double height;
  final bool rerouting;
  final bool arrived;
  final bool navigating;
  final double remainingMeters;

  const LiveTrackingMap({
    super.key,
    required this.route,
    required this.riderPosition,
    required this.headingDeg,
    this.height = 310,
    this.rerouting = false,
    this.arrived = false,
    this.navigating = false,
    this.remainingMeters = double.infinity,
  });

  @override
  State<LiveTrackingMap> createState() => _LiveTrackingMapState();
}

class _LiveTrackingMapState extends State<LiveTrackingMap> {
  GoogleMapController? _ctrl;
  BitmapDescriptor? _riderIcon;
  BitmapDescriptor? _turnDotIcon;
  bool _followRider = true;
  bool _darkStyle = false;
  bool _trafficLayer = true;
  String? _lastFittedRouteKey;
  GeoPoint? _lastCamPos;
  double? _lastCamHeading;

  static const String _darkMapStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#181d26"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#181d26"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#8a96a8"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#2d3645"}]},
  {"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#404b5f"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#56657f"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0c1a2e"}]},
  {"featureType":"poi","elementType":"labels","stylers":[{"visibility":"off"}]}
]
''';

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      _buildCustomMarkers();
    }
  }

  Future<void> _buildCustomMarkers() async {
    final rider = await _createRiderArrowIcon();
    final dot = await _createTurnDotIcon();
    if (!mounted) return;
    setState(() {
      _riderIcon = rider;
      _turnDotIcon = dot;
    });
  }

  Future<BitmapDescriptor> _createRiderArrowIcon() async {
    const size = 96.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);

    // Outer translucent halo
    canvas.drawCircle(
      center,
      44,
      Paint()..color = const Color(0xFF2484FF).withValues(alpha: 0.24),
    );
    // White ring
    canvas.drawCircle(center, 28, Paint()..color = Colors.white);
    // Blue core
    canvas.drawCircle(center, 23, Paint()..color = const Color(0xFF2484FF));

    // White forward navigation chevron (rotated by GoogleMap Marker.rotation)
    final arrow = Path()
      ..moveTo(size / 2, 29)
      ..lineTo(62, 60)
      ..lineTo(size / 2, 52)
      ..lineTo(34, 60)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), width: 52, height: 52);
  }

  Future<BitmapDescriptor> _createTurnDotIcon() async {
    const size = 28.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);
    canvas.drawCircle(center, 11, Paint()..color = Colors.black87);
    canvas.drawCircle(center, 7, Paint()..color = Colors.white);
    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), width: 12, height: 12);
  }

  LatLng _toLatLng(GeoPoint p) => LatLng(p.lat, p.lon);

  String _routeKey(ActiveRoute r) =>
      '${r.destinationName}:${r.points.length}:${r.totalDistanceMeters.round()}';

  @override
  void didUpdateWidget(covariant LiveTrackingMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final route = widget.route;
    if (route != null) {
      final key = _routeKey(route);
      if (key != _lastFittedRouteKey) {
        _lastFittedRouteKey = key;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fitRoute(route);
        });
        return;
      }
    }

    if (_followRider && _ctrl != null) {
      final lastP = _lastCamPos;
      final movedM = lastP == null ? double.infinity : lastP.distanceToMeters(widget.riderPosition);
      final lastH = _lastCamHeading ?? widget.headingDeg;
      final dH = (((widget.headingDeg - lastH + 540.0) % 360.0) - 180.0).abs();
      final navChanged = oldWidget.navigating != widget.navigating;
      // Avoid thrashing Google Maps' internal 60 FPS camera animation with sub-meter micro-updates.
      if (movedM >= 1.5 || dH >= 2.5 || navChanged) {
        _lastCamPos = widget.riderPosition;
        _lastCamHeading = widget.headingDeg;
        if (widget.navigating) {
          // Zoom right into building/house-number level within the final 80 m for deliveries.
          final targetZoom = (widget.arrived || widget.remainingMeters <= 80.0) ? 19.5 : 17.2;
          _ctrl!.animateCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(
                target: _toLatLng(widget.riderPosition),
                zoom: targetZoom,
                bearing: widget.headingDeg,
                tilt: (widget.arrived || widget.remainingMeters <= 80.0) ? 0.0 : 30.0,
              ),
            ),
          );
        } else {
          _ctrl!.animateCamera(CameraUpdate.newLatLng(_toLatLng(widget.riderPosition)));
        }
      }
    }
  }

  void _fitRoute(ActiveRoute route) {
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

    final bounds = LatLngBounds(
      southwest: LatLng(minLat, minLon),
      northeast: LatLng(maxLat, maxLon),
    );
    ctrl.animateCamera(CameraUpdate.newLatLngBounds(bounds, 48));
    setState(() => _followRider = false);
  }

  void _centerOnRider() {
    setState(() => _followRider = true);
    _ctrl?.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: _toLatLng(widget.riderPosition),
          zoom: widget.navigating ? 17.2 : 16.0,
          bearing: widget.navigating ? widget.headingDeg : 0.0,
          tilt: widget.navigating ? 30.0 : 0.0,
        ),
      ),
    );
  }

  Set<Polyline> _buildPolylines(ActiveRoute route) {
    var pts = route.points;
    var segTraffic = route.segmentTraffic;
    List<GeoPoint> pastPts = const [];
    if (pts.length < 2) return const {};

    // Split at the rider marker: covered track behind in GREY, future route ahead in BLUE/traffic colors.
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
    if (pts.length < 2 && pastPts.length < 2) return const {};

    final out = <Polyline>{};
    if (pastPts.length >= 2) {
      out.add(
        Polyline(
          polylineId: const PolylineId('covered_grey'),
          points: pastPts.map(_toLatLng).toList(),
          width: 6,
          color: _darkStyle ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          zIndex: 1,
        ),
      );
    }
    if (pts.length >= 2) {
      out.add(
        Polyline(
          polylineId: const PolylineId('casing'),
          points: pts.map(_toLatLng).toList(),
          width: 9,
          color: _darkStyle ? Colors.black.withValues(alpha: 0.8) : const Color(0xFF0F2544),
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          zIndex: 2,
        ),
      );
    }

    int runStart = 0;
    int part = 0;
    while (runStart < pts.length - 1) {
      final level = runStart < segTraffic.length
          ? segTraffic[runStart]
          : TrafficLevel.free;
      int runEnd = runStart + 1;
      while (runEnd < pts.length - 1) {
        final next = runEnd < segTraffic.length
            ? segTraffic[runEnd]
            : TrafficLevel.free;
        if (next != level) break;
        runEnd++;
      }

      final Color col;
      if (widget.rerouting) {
        col = const Color(0xFFFFBA00);
      } else if (level == TrafficLevel.heavy) {
        col = const Color(0xFFFF3030);
      } else if (level == TrafficLevel.slow) {
        col = const Color(0xFFFFBA00);
      } else if (level == TrafficLevel.inactive) {
        col = const Color(0xFF687280);
      } else {
        col = const Color(0xFF2484FF);
      }

      out.add(
        Polyline(
          polylineId: PolylineId('seg_${part++}'),
          points: pts.sublist(runStart, runEnd + 1).map(_toLatLng).toList(),
          width: 6,
          color: col,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          zIndex: 3,
        ),
      );
      runStart = runEnd;
    }

    return out;
  }

  Set<Marker> _buildMarkers(ActiveRoute? route) {
    final markers = <Marker>{
      Marker(
        markerId: const MarkerId('rider'),
        position: _toLatLng(widget.riderPosition),
        rotation: widget.headingDeg,
        flat: true,
        anchor: const Offset(0.5, 0.5),
        zIndexInt: 10,
        icon: _riderIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      ),
    };

    if (route != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('origin'),
          position: _toLatLng(route.origin),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueCyan),
          infoWindow: const InfoWindow(title: 'Start'),
        ),
      );

      markers.add(
        Marker(
          markerId: const MarkerId('dest'),
          position: _toLatLng(route.destination),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
          infoWindow: InfoWindow(title: route.destinationName),
          zIndexInt: 5,
        ),
      );

      // True-turn white dots matching the TFT white turn arrows
      int idx = 0;
      for (final s in route.steps) {
        if (s.turn == TurnKind.straight || s.turn == TurnKind.arrive) continue;
        markers.add(
          Marker(
            markerId: MarkerId('turn_${idx++}'),
            position: _toLatLng(s.location),
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 4,
            icon: _turnDotIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet),
          ),
        );
      }
    }

    return markers;
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;

    if (kIsWeb) {
      return GlassmorphicCard(
        padding: const EdgeInsets.all(20),
        borderRadius: 24,
        child: SizedBox(
          height: widget.height - 40,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: AppColors.liquidGradient,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryBlue.withValues(alpha: 0.25),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(Icons.map_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 14),
              const Text(
                'Google Maps Live View',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                route != null
                    ? '${route.destinationName} • ${(route.totalDistanceMeters / 1000).toStringAsFixed(1)} km'
                    : 'Native tiles render on Android & iOS.\nPreview keeps your API key off web.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.45),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: Colors.white,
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
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: _toLatLng(widget.riderPosition),
                zoom: 15.2,
              ),
              style: _darkStyle ? _darkMapStyle : null,
              trafficEnabled: _trafficLayer,
              compassEnabled: true,
              zoomControlsEnabled: false,
              mapToolbarEnabled: false,
              myLocationButtonEnabled: false,
              polylines: route != null ? _buildPolylines(route) : const {},
              markers: _buildMarkers(route),
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
              onMapCreated: (c) {
                _ctrl = c;
                if (route != null) {
                  _lastFittedRouteKey = _routeKey(route);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fitRoute(route);
                  });
                }
              },
            ),
          ),

          // Top-left live status pill
          Positioned(
            top: 12,
            left: 12,
            child: Container(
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
                    Icons.two_wheeler_rounded,
                    color: widget.rerouting
                        ? const Color(0xFFFF9500)
                        : widget.arrived
                            ? const Color(0xFF34C759)
                            : const Color(0xFF007AFF),
                    size: 14,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    widget.rerouting
                        ? 'Rerouting...'
                        : widget.arrived
                            ? 'Arrived'
                            : 'Live Map',
                    style: const TextStyle(
                      color: Color(0xFF1C1C1E),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Top-right traffic & theme toggles
          Positioned(
            top: 12,
            right: 12,
            child: Row(
              children: [
                _MapIconButton(
                  icon: Icons.traffic_rounded,
                  iconColor: _trafficLayer ? const Color(0xFF34C759) : const Color(0xFF636366),
                  tooltip: 'Toggle live Google traffic layer',
                  onTap: () {
                    AppHaptics.tick();
                    setState(() => _trafficLayer = !_trafficLayer);
                  },
                ),
                const SizedBox(width: 6),
                _MapIconButton(
                  icon: _darkStyle ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                  iconColor: const Color(0xFF1C1C1E),
                  tooltip: _darkStyle ? 'Light Google Map' : 'Dark Google Map',
                  onTap: () {
                    AppHaptics.tick();
                    setState(() => _darkStyle = !_darkStyle);
                  },
                ),
              ],
            ),
          ),

          // Bottom-right Fit Route & Follow Bike
          Positioned(
            bottom: 18,
            right: 12,
            child: Column(
              children: [
                if (route != null) ...[
                  _MapIconButton(
                    icon: Icons.fit_screen_rounded,
                    iconColor: const Color(0xFF1C1C1E),
                    tooltip: 'Fit entire route',
                    onTap: () {
                      AppHaptics.light();
                      _fitRoute(route);
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                _MapIconButton(
                  icon: _followRider ? Icons.my_location_rounded : Icons.location_searching_rounded,
                  iconColor: _followRider ? const Color(0xFF007AFF) : const Color(0xFF1C1C1E),
                  tooltip: 'Follow bike',
                  onTap: () {
                    AppHaptics.tick();
                    _centerOnRider();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MapIconButton extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String tooltip;
  final VoidCallback onTap;

  const _MapIconButton({
    required this.icon,
    this.iconColor = Colors.white,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.95),
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFE5E5EA), width: 0.8)),
      elevation: 2,
      shadowColor: Colors.black26,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, size: 18, color: iconColor),
          ),
        ),
      ),
    );
  }
}
