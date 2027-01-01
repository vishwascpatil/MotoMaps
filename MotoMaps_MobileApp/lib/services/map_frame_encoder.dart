import 'dart:math' as math;
import 'dart:typed_data';
import '../models/nav_models.dart';
import 'road_tile_service.dart';

class EncodedTftFrame {
  final Uint8List indices; // 240*240 palette indices
  final Uint8List rleBytes; // Extended 16-color RLE payload
  final int crc16;

  const EncodedTftFrame({
    required this.indices,
    required this.rleBytes,
    required this.crc16,
  });
}

class MapFrameEncoder {
  static const int width = 240;
  static const int height = 240;
  static const int pixelCount = width * height;
  static const int _cx = 120;
  static const double _geoCx = 119.5; // true geometric center of pixel indices 0..239
  static const double _geoCy = 119.5;
  static const double _mapCx = 119.5;
  static const double _mapCy = 136.5;
  static const double _ringInnerR = 113.5;
  static const double _ringOuterR = 117.5;
  static const double _mapClipR2 = _ringInnerR * _ringInnerR; // keep roads/routes cleanly inside outer ring

  /* Shared 16-color RGB888 palette (must match components/ble_nav/ble_nav.c) */
  static const int cBg = 0;
  static const int cHudBg = 1;
  static const int cTrack = 2;
  static const int cRoadMinor = 3;
  static const int cMuted = 4;
  static const int cRoadMajor = 5;
  static const int cOffWhite = 6;
  static const int cWhite = 7;
  static const int cBlue = 8;
  static const int cBlueDark = 9;
  static const int cRed = 10;
  static const int cRedDark = 11;
  static const int cAmber = 12;
  static const int cGreen = 13;
  static const int cBlack = 14;
  static const int cCyan = 15;

  static const List<int> paletteRgb = [
    0x080A0E, // 0  void bg
    0x12161E, // 1  hud dark
    0x222832, // 2  track / dim casing
    0x424A56, // 3  minor road
    0x687280, // 4  muted / alt route
    0xACB4C0, // 5  major road
    0xE1E8F0, // 6  off-white
    0xFFFFFF, // 7  pure white
    0x2484FF, // 8  google blue (free)
    0x103062, // 9  dark blue casing
    0xFF3030, // 10 traffic red
    0x6E1418, // 11 dark red casing
    0xFFBA00, // 12 amber (reroute / slow)
    0x22C55E, // 13 green (pin / arrived)
    0x000000, // 14 pure black outline
    0x30D2F5, // 15 cyan accent
  ];

  /* 5x7 ASCII font (0x20..0x7E), column-major, LSB = top row */
  static const List<List<int>> _font5x7 = [
    [0x00, 0x00, 0x00, 0x00, 0x00], // ' '
    [0x00, 0x00, 0x5F, 0x00, 0x00], // '!'
    [0x00, 0x07, 0x00, 0x07, 0x00], // '"'
    [0x14, 0x7F, 0x14, 0x7F, 0x14], // '#'
    [0x24, 0x2A, 0x7F, 0x2A, 0x12], // '$'
    [0x23, 0x13, 0x08, 0x64, 0x62], // '%'
    [0x36, 0x49, 0x55, 0x22, 0x50], // '&'
    [0x00, 0x05, 0x03, 0x00, 0x00], // '''
    [0x00, 0x1C, 0x22, 0x41, 0x00], // '('
    [0x00, 0x41, 0x22, 0x1C, 0x00], // ')'
    [0x14, 0x08, 0x3E, 0x08, 0x14], // '*'
    [0x08, 0x08, 0x3E, 0x08, 0x08], // '+'
    [0x00, 0x50, 0x30, 0x00, 0x00], // ','
    [0x08, 0x08, 0x08, 0x08, 0x08], // '-'
    [0x00, 0x60, 0x60, 0x00, 0x00], // '.'
    [0x20, 0x10, 0x08, 0x04, 0x02], // '/'
    [0x3E, 0x51, 0x49, 0x45, 0x3E], // '0'
    [0x00, 0x42, 0x7F, 0x40, 0x00], // '1'
    [0x42, 0x61, 0x51, 0x49, 0x46], // '2'
    [0x21, 0x41, 0x45, 0x4B, 0x31], // '3'
    [0x18, 0x14, 0x12, 0x7F, 0x10], // '4'
    [0x27, 0x45, 0x45, 0x45, 0x39], // '5'
    [0x3C, 0x4A, 0x49, 0x49, 0x30], // '6'
    [0x01, 0x71, 0x09, 0x05, 0x03], // '7'
    [0x36, 0x49, 0x49, 0x49, 0x36], // '8'
    [0x06, 0x49, 0x49, 0x29, 0x1E], // '9'
    [0x00, 0x36, 0x36, 0x00, 0x00], // ':'
    [0x00, 0x56, 0x36, 0x00, 0x00], // ';'
    [0x08, 0x14, 0x22, 0x41, 0x00], // '<'
    [0x14, 0x14, 0x14, 0x14, 0x14], // '='
    [0x00, 0x41, 0x22, 0x14, 0x08], // '>'
    [0x02, 0x01, 0x51, 0x09, 0x06], // '?'
    [0x32, 0x49, 0x79, 0x41, 0x3E], // '@'
    [0x7E, 0x11, 0x11, 0x11, 0x7E], // 'A'
    [0x7F, 0x49, 0x49, 0x49, 0x36], // 'B'
    [0x3E, 0x41, 0x41, 0x41, 0x22], // 'C'
    [0x7F, 0x41, 0x41, 0x22, 0x1C], // 'D'
    [0x7F, 0x49, 0x49, 0x49, 0x41], // 'E'
    [0x7F, 0x09, 0x09, 0x09, 0x01], // 'F'
    [0x3E, 0x41, 0x49, 0x49, 0x7A], // 'G'
    [0x7F, 0x08, 0x08, 0x08, 0x7F], // 'H'
    [0x00, 0x41, 0x7F, 0x41, 0x00], // 'I'
    [0x20, 0x40, 0x41, 0x3F, 0x01], // 'J'
    [0x7F, 0x08, 0x14, 0x22, 0x41], // 'K'
    [0x7F, 0x40, 0x40, 0x40, 0x40], // 'L'
    [0x7F, 0x02, 0x0C, 0x02, 0x7F], // 'M'
    [0x7F, 0x04, 0x08, 0x10, 0x7F], // 'N'
    [0x3E, 0x41, 0x41, 0x41, 0x3E], // 'O'
    [0x7F, 0x09, 0x09, 0x09, 0x06], // 'P'
    [0x3E, 0x41, 0x51, 0x21, 0x5E], // 'Q'
    [0x7F, 0x09, 0x19, 0x29, 0x46], // 'R'
    [0x46, 0x49, 0x49, 0x49, 0x31], // 'S'
    [0x01, 0x01, 0x7F, 0x01, 0x01], // 'T'
    [0x3F, 0x40, 0x40, 0x40, 0x3F], // 'U'
    [0x1F, 0x20, 0x40, 0x20, 0x1F], // 'V'
    [0x3F, 0x40, 0x38, 0x40, 0x3F], // 'W'
    [0x63, 0x14, 0x08, 0x14, 0x63], // 'X'
    [0x07, 0x08, 0x70, 0x08, 0x07], // 'Y'
    [0x61, 0x51, 0x49, 0x45, 0x43], // 'Z'
    [0x00, 0x7F, 0x41, 0x41, 0x00], // '['
    [0x02, 0x04, 0x08, 0x10, 0x20], // '\'
    [0x00, 0x41, 0x41, 0x7F, 0x00], // ']'
    [0x04, 0x02, 0x01, 0x02, 0x04], // '^'
    [0x40, 0x40, 0x40, 0x40, 0x40], // '_'
    [0x00, 0x01, 0x02, 0x04, 0x00], // '`'
    [0x20, 0x54, 0x54, 0x54, 0x78], // 'a'
    [0x7F, 0x48, 0x44, 0x44, 0x38], // 'b'
    [0x38, 0x44, 0x44, 0x44, 0x20], // 'c'
    [0x38, 0x44, 0x44, 0x48, 0x7F], // 'd'
    [0x38, 0x54, 0x54, 0x54, 0x18], // 'e'
    [0x08, 0x7E, 0x09, 0x01, 0x02], // 'f'
    [0x0C, 0x52, 0x52, 0x52, 0x3E], // 'g'
    [0x7F, 0x08, 0x04, 0x04, 0x78], // 'h'
    [0x00, 0x44, 0x7D, 0x40, 0x00], // 'i'
    [0x20, 0x40, 0x44, 0x3D, 0x00], // 'j'
    [0x7F, 0x10, 0x28, 0x44, 0x00], // 'k'
    [0x00, 0x41, 0x7F, 0x40, 0x00], // 'l'
    [0x7C, 0x04, 0x18, 0x04, 0x78], // 'm'
    [0x7C, 0x08, 0x04, 0x04, 0x78], // 'n'
    [0x38, 0x44, 0x44, 0x44, 0x38], // 'o'
    [0x7C, 0x14, 0x14, 0x14, 0x08], // 'p'
    [0x08, 0x14, 0x14, 0x18, 0x7C], // 'q'
    [0x7C, 0x08, 0x04, 0x04, 0x08], // 'r'
    [0x48, 0x54, 0x54, 0x54, 0x20], // 's'
    [0x04, 0x3F, 0x44, 0x40, 0x20], // 't'
    [0x3C, 0x40, 0x40, 0x20, 0x7C], // 'u'
    [0x1C, 0x20, 0x40, 0x20, 0x1C], // 'v'
    [0x3C, 0x40, 0x30, 0x40, 0x3C], // 'w'
    [0x44, 0x28, 0x10, 0x28, 0x44], // 'x'
    [0x0C, 0x50, 0x50, 0x50, 0x3C], // 'y'
    [0x44, 0x64, 0x54, 0x4C, 0x44], // 'z'
    [0x00, 0x08, 0x36, 0x41, 0x00], // '{'
    [0x00, 0x00, 0x7F, 0x00, 0x00], // '|'
    [0x00, 0x41, 0x36, 0x08, 0x00], // '}'
    [0x10, 0x08, 0x08, 0x10, 0x08], // '~'
  ];

  static const double _maxRouteSnapMeters = 22.0;
  static const double _maxPuckSnapMeters = 30.0;
  static const double minZoomPpm = 0.05; // ~2.4 km radius
  static const double maxZoomPpm = 11.80; // exact 10 m radius (house-level delivery drop zoom!)
  static const double autoZoomTurnWindowMeters = 300.0;
  static const double houseZoomWindowMeters = 80.0;

  /// Compute Google-Maps-style dynamic zoom for the compact 1.28" round TFT:
  /// - Within 80 m of the destination (or arrived): zooms all the way in (up to ~12 m radius)
  ///   so delivery riders can clearly locate the exact house/gate.
  /// - When a turn is within 300 m: frames the upcoming junction ~62 px ahead of the puck
  ///   (comfortably below the top turn badge) and zooms in smoothly as you approach.
  /// - Straight cruising (> 300 m to next turn): tight ~25 m radius (easing to ~35 m at speed).
  static double computeAutoZoomPpm({
    required TurnKind nextTurn,
    required double nextTurnMeters,
    required double remainingMeters,
    required double speedKmh,
    required bool arrived,
  }) {
    if (arrived) return 11.00; // ~10.7 m house-level radius around destination pin

    // Final house-drop approach: zoom straight into house-by-house scale (<= 80 m).
    if (remainingMeters > 0 && remainingMeters <= houseZoomWindowMeters) {
      if (remainingMeters <= 18.0) return maxZoomPpm;
      // Smoothly ramp up as rider closes from 80 m -> 18 m.
      final t = (houseZoomWindowMeters - remainingMeters) / (houseZoomWindowMeters - 18.0);
      final baseTurnPpm = (62.0 / math.max(remainingMeters, 12.0)).clamp(0.75, 5.20);
      return (baseTurnPpm + (maxZoomPpm - baseTurnPpm) * (t * t)).clamp(0.75, maxZoomPpm);
    }

    // Consider a real upcoming turn or approaching destination within 300 m.
    final bool hasTurnSoon =
        nextTurn != TurnKind.straight && nextTurnMeters > 0 && nextTurnMeters <= autoZoomTurnWindowMeters;
    final bool hasDestSoon = remainingMeters > 0 && remainingMeters <= autoZoomTurnWindowMeters;

    if (hasTurnSoon || hasDestSoon) {
      final double focusDistM = hasTurnSoon
          ? (hasDestSoon ? math.min(nextTurnMeters, remainingMeters) : nextTurnMeters)
          : remainingMeters;
      return (62.0 / math.max(focusDistM, 12.0)).clamp(0.20, 5.40);
    }

    // No turns within 300 m: zoom in tightly, relaxing slightly at higher road speeds.
    final double speedT = ((speedKmh - 20.0) / 35.0).clamp(0.0, 1.0);
    final double cruiseRadiusM = 25.0 + speedT * 10.0; // 25 m (<=20 km/h) -> 35 m (55+ km/h)
    return (118.0 / cruiseRadiusM).clamp(minZoomPpm, maxZoomPpm);
  }

  /// Render a complete round Google-Maps-style frame and compress it to BLE RLE.
  static EncodedTftFrame renderAndEncode(
    TftFrameState state, {
    RoadTileSnapshot? roadTiles,
  }) {
    final bool dark = state.darkMode;
    final fb = Uint8List(pixelCount);
    // Crisp white day mode (default) or dark night mode inside true centered circle
    _fillCircleF(fb, _geoCx, _geoCy, 119.5, dark ? cBg : cWhite);

    final int refZoom =
        roadTiles?.zoom ?? RoadTileService.pickZoom(state.riderPosition.lat, state.pxPerMeter);
    final double mpp = RoadTileService.metersPerTilePx(state.riderPosition.lat, refZoom);
    final (double riderWx, double riderWy) = RoadTileService.latLonToWorldPx(
      state.riderPosition.lat,
      state.riderPosition.lon,
      refZoom,
    );

    // Local north-up meter space (east = +X, north = +Y) centered on raw rider GPS.
    // Using the exact same Web Mercator coordinates for both vector roads and route points
    // eliminates projection drift before road-matching and puck-snapping.
    final double searchRadiusM = (160.0 / state.pxPerMeter.clamp(minZoomPpm, maxZoomPpm)) + 70.0;
    final List<_RoadSegM> roadSegs = (roadTiles != null && roadTiles.tiles.isNotEmpty)
        ? _collectVisibleRoadSegs(roadTiles, refZoom, mpp, riderWx, riderWy, searchRadiusM)
        : const [];

    final route = state.route;
    List<_PtM> coveredRoutePts = const [];
    List<_PtM> snappedRoutePts = const [];
    List<TrafficLevel> snappedTraffic = const [];
    double camOriginX = 0.0;
    double camOriginY = 0.0;
    double effectiveHeadingDeg = state.headingDeg;

    if (route != null && route.points.length >= 2) {
      // Convert route points into local meters relative to raw rider GPS.
      final rawRouteM = <_PtM>[];
      for (final p in route.points) {
        final (pwx, pwy) = RoadTileService.latLonToWorldPx(p.lat, p.lon, refZoom);
        rawRouteM.add(_PtM((pwx - riderWx) * mpp, -(pwy - riderWy) * mpp));
      }

      // Split long route edges crossing the visible window so even straight highway spans
      // snap right beneath the rider, preserving each segment's traffic color.
      final expanded = _expandVisibleRoute(rawRouteM, route.segmentTraffic, searchRadiusM);

      // Snap visible route polyline directly onto OpenFreeMap grey road centerlines so
      // Google-vs-OSM offset never produces parallel double lines on the round TFT.
      snappedRoutePts = roadSegs.isNotEmpty
          ? _snapRouteToRoads(expanded.points, roadSegs, searchRadiusM)
          : expanded.points;
      snappedTraffic = expanded.traffic;

      // Snap puck dead-center onto the matched route centerline when on-route (<= 30 m),
      // guaranteeing Grey Road == Blue Route == Navigation Puck on one shared centerline.
      final snap = _closestPointOnPolyline(snappedRoutePts, 0.0, 0.0);
      if (snap != null && snap.dist <= _maxPuckSnapMeters) {
        camOriginX = snap.x;
        camOriginY = snap.y;
        // Blend slightly ahead (4.5 m) so heading leads naturally through sharp turns,
        // and immediately lock to the route bearing on any forward turn (<= 135 deg)
        // instead of waiting ~10s for Android's lagged fused GPS heading to catch up.
        final (tx, ty) = _lookAheadTangent(snappedRoutePts, snap, 4.5);
        final routeBearing = (math.atan2(tx, ty) * 180.0 / math.pi + 360.0) % 360.0;
        final diff = _headingDeltaDeg(state.headingDeg, routeBearing);
        if (state.speedKmh < 6.0 || diff <= 135.0) {
          effectiveHeadingDeg = routeBearing;
        }

        // Google-Maps style: split the route at the rider puck —
        // covered track behind is drawn in muted GREY, future track ahead in BLUE/traffic colors.
        final pastPts = <_PtM>[
          ...snappedRoutePts.sublist(0, snap.segIndex + 1),
          _PtM(snap.x, snap.y),
        ];
        final fwdPts = <_PtM>[_PtM(snap.x, snap.y)];
        final fwdTraffic = <TrafficLevel>[];
        for (int i = snap.segIndex + 1; i < snappedRoutePts.length; i++) {
          fwdPts.add(snappedRoutePts[i]);
          final tIdx = i - 1;
          fwdTraffic.add(tIdx < snappedTraffic.length ? snappedTraffic[tIdx] : TrafficLevel.free);
        }
        if (pastPts.length >= 2) {
          coveredRoutePts = pastPts;
        }
        if (fwdPts.length >= 2) {
          snappedRoutePts = fwdPts;
          snappedTraffic = fwdTraffic;
        }
      }
    }

    final double rad = effectiveHeadingDeg * math.pi / 180.0;
    final double sinH = math.sin(rad);
    final double cosH = math.cos(rad);

    double metersToScreenX(double mx, double my) {
      final dx = mx - camOriginX;
      final dy = my - camOriginY;
      return _mapCx + (dx * cosH - dy * sinH) * state.pxPerMeter;
    }

    double metersToScreenY(double mx, double my) {
      final dx = mx - camOriginX;
      final dy = my - camOriginY;
      return _mapCy - (dx * sinH + dy * cosH) * state.pxPerMeter;
    }

    double toScreenX(GeoPoint p) {
      final (pwx, pwy) = RoadTileService.latLonToWorldPx(p.lat, p.lon, refZoom);
      return metersToScreenX((pwx - riderWx) * mpp, -(pwy - riderWy) * mpp);
    }

    double toScreenY(GeoPoint p) {
      final (pwx, pwy) = RoadTileService.latLonToWorldPx(p.lat, p.lon, refZoom);
      return metersToScreenY((pwx - riderWx) * mpp, -(pwy - riderWy) * mpp);
    }

    // Layer -1 (optional 3D toggle): painter-sorted faux-3D extruded buildings
    if (state.buildings3d &&
        state.pxPerMeter >= 0.40 &&
        roadTiles != null &&
        roadTiles.tiles.isNotEmpty) {
      _drawVectorBuildings3d(
        fb,
        state,
        sinH,
        cosH,
        roadTiles,
        camOriginX: camOriginX,
        camOriginY: camOriginY,
      );
    }

    // Layer 0: crisp straight vector road centerlines (OpenFreeMap MVT),
    // shifted by the exact same camera origin & effective heading as the route!
    final bool drewTiles = roadTiles != null &&
        roadTiles.tiles.isNotEmpty &&
        (_drawVectorRoadTiles(
              fb,
              state,
              sinH,
              cosH,
              roadTiles,
              camOriginX: camOriginX,
              camOriginY: camOriginY,
            ) ||
            _drawRoadTiles(fb, state, sinH, cosH, roadTiles));

    if (route != null) {
      // Layer 1 (fallback only if tiles aren't loaded yet): Overpass vector streets
      if (!drewTiles && state.pxPerMeter >= 0.12) {
        for (final road in route.surroundingRoads) {
          if (road.major) continue;
          for (int i = 0; i < road.points.length - 1; i++) {
            _drawCapsuleLine(
              fb,
              toScreenX(road.points[i]),
              toScreenY(road.points[i]),
              toScreenX(road.points[i + 1]),
              toScreenY(road.points[i + 1]),
              1.6,
              cOffWhite,
              false,
            );
          }
        }
        for (final road in route.surroundingRoads) {
          if (!road.major) continue;
          for (int i = 0; i < road.points.length - 1; i++) {
            final x0 = toScreenX(road.points[i]);
            final y0 = toScreenY(road.points[i]);
            final x1 = toScreenX(road.points[i + 1]);
            final y1 = toScreenY(road.points[i + 1]);
            _drawCapsuleLine(fb, x0, y0, x1, y1, 3.2, cRoadMajor, false);
            _drawCapsuleLine(fb, x0, y0, x1, y1, 2.0, cOffWhite, false);
          }
        }
      }

      // Layer 1b: already-covered track behind the rider puck rendered in muted GREY
      // (Google-Maps style), cleanly below the vivid forward blue route.
      if (coveredRoutePts.length >= 2) {
        final cx = Float32List(coveredRoutePts.length);
        final cy = Float32List(coveredRoutePts.length);
        for (int i = 0; i < coveredRoutePts.length; i++) {
          cx[i] = metersToScreenX(coveredRoutePts[i].x, coveredRoutePts[i].y);
          cy[i] = metersToScreenY(coveredRoutePts[i].x, coveredRoutePts[i].y);
        }
        for (int i = 0; i < coveredRoutePts.length - 1; i++) {
          if (dark) {
            _drawCapsuleLine(fb, cx[i], cy[i], cx[i + 1], cy[i + 1], 5.2, cHudBg, false);
          } else {
            _drawCapsuleLine(fb, cx[i], cy[i], cx[i + 1], cy[i + 1], 5.2, cWhite, false);
          }
        }
        for (int i = 0; i < coveredRoutePts.length - 1; i++) {
          _drawCapsuleLineAA(
            fb,
            cx[i],
            cy[i],
            cx[i + 1],
            cy[i + 1],
            3.8,
            cMuted,
            dark: dark,
          );
        }
      }

      // Pre-project snapped route points (always dead-center on grey road & puck!)
      final drawPts = snappedRoutePts.isNotEmpty ? snappedRoutePts : const <_PtM>[];
      final sx = Float32List(drawPts.length);
      final sy = Float32List(drawPts.length);
      for (int i = 0; i < drawPts.length; i++) {
        sx[i] = metersToScreenX(drawPts[i].x, drawPts[i].y);
        sy[i] = metersToScreenY(drawPts[i].x, drawPts[i].y);
      }

      // Layer 2: smooth casing under active route (no harsh jagged 1-2px dark border in day mode)
      for (int i = 0; i < drawPts.length - 1; i++) {
        final t = i < snappedTraffic.length ? snappedTraffic[i] : TrafficLevel.free;
        if (t == TrafficLevel.inactive) continue;
        if (dark) {
          _drawCapsuleLineAA(
            fb,
            sx[i],
            sy[i],
            sx[i + 1],
            sy[i + 1],
            6.0,
            t == TrafficLevel.heavy ? cRedDark : cBlueDark,
            dark: true,
          );
        } else {
          // Day mode Google-Maps style: clean white halo lifts route off crossing grey streets.
          _drawCapsuleLine(fb, sx[i], sy[i], sx[i + 1], sy[i + 1], 6.0, cWhite, false);
        }
      }

      // Layer 3: active route colored by traffic (Blue free / Amber slow / Red heavy).
      // Keep the route crisp & solid during rerouting (amber top pill shows status) just like Google Maps.
      for (int i = 0; i < drawPts.length - 1; i++) {
        final t = i < snappedTraffic.length ? snappedTraffic[i] : TrafficLevel.free;
        int col = cBlue;
        bool dashed = false;
        double r = 4.6;
        if (t == TrafficLevel.heavy) {
          col = cRed;
        } else if (t == TrafficLevel.slow) {
          col = cAmber;
        } else if (t == TrafficLevel.inactive) {
          col = cMuted;
          dashed = true;
          r = 2.8;
        }
        _drawCapsuleLineAA(fb, sx[i], sy[i], sx[i + 1], sy[i + 1], r, col, dashed: dashed, dark: dark);
      }

      // Layer 3b: clean Google-Maps-style white turn dots at every upcoming serious turn
      // (hidden while rerouting so stale dots never mark an abandoned road).
      if (!state.rerouting) {
        _drawRouteTurnDots(fb, route, sx, sy, refZoom, mpp, riderWx, riderWy, drawPts);
      }

      // Layer 4: unmistakable green destination house pin (anchored to snapped endpoint)
      final destX = drawPts.isNotEmpty
          ? sx.last
          : toScreenX(route.destination);
      final destY = drawPts.isNotEmpty
          ? sy.last
          : toScreenY(route.destination);
      if (destX >= -18 && destX <= width + 18 && destY >= -18 && destY <= height + 18) {
        final ix = destX.round();
        final iy = destY.round();
        final bool closeDrop = state.arrived || state.remainingMeters <= houseZoomWindowMeters;
        _fillCircle(fb, ix, iy, closeDrop ? 11 : 9, cBlack);
        _fillCircle(fb, ix, iy, closeDrop ? 9 : 7, cGreen);
        _fillCircle(fb, ix, iy, closeDrop ? 4 : 3, cWhite);
      }
    } else if (!drewTiles) {
      // Idle map waiting for tiles/destination: clean subtle radar rings
      final ringCol = dark ? cTrack : cOffWhite;
      _drawRing(fb, _mapCx.round(), _mapCy.round(), 34, 35, ringCol);
      _drawRing(fb, _mapCx.round(), _mapCy.round(), 68, 69, ringCol);
      _drawCapsuleLine(fb, _mapCx, 74, _mapCx, 180, 0.7, ringCol, false);
      _drawLine(fb, 30, _mapCy.round(), 210, _mapCy.round(), ringCol);
    }

    // Layer 5: rider navigation puck (pointing straight up)
    _drawRiderPuck(fb, dark: dark);

    // Layer 6: Bold Google-Maps-style top maneuver badge with large turn arrow (bezel-safe!)
    final pillFill = dark ? cBlack : cWhite;
    final pillText = dark ? cWhite : cBlack;
    if (route == null) {
      _drawRoundRectOutline(fb, 74, 22, 92, 26, 13, cBlue, fillCol: pillFill, borderPx: 1);
      _drawTextTightCentered(fb, _cx, 32, 'MOTOMAPS', 1, pillText);
    } else if (state.rerouting) {
      _drawRoundRectOutline(fb, 70, 22, 100, 26, 13, cAmber, fillCol: pillFill, borderPx: 1);
      _drawSpinnerArc(fb, 85, 35, 5, state.animTick, cAmber);
      _drawTextTight(fb, 97, 32, 'REROUTE', 1, pillText);
    } else if (state.arrived) {
      _drawRoundRectOutline(fb, 70, 22, 100, 26, 13, cGreen, fillCol: pillFill, borderPx: 1);
      _fillCircle(fb, 85, 35, 5, cGreen);
      _fillCircle(fb, 85, 35, 2, cWhite);
      _drawTextTight(fb, 97, 32, 'ARRIVED', 1, pillText);
    } else {
      final accent = state.inHeavyTraffic ? cRed : cBlue;
      final distText = _formatTurnDist(state.nextTurnMeters);
      _drawRoundRectOutline(fb, 60, 18, 120, 34, 17, accent, fillCol: pillFill, borderPx: 1);
      // High-contrast circular badge holding one bold white turn arrow (optically centered).
      _fillCircleF(fb, 80.0, 35.0, 14.5, accent);
      _drawTurnIconLarge(fb, 80.0, 35.0, state.nextTurn, cWhite);
      // Make the distance fill the right half of the pill cleanly (scale 3 for <=4 chars like "80m").
      final int distScale = distText.length <= 4 ? 3 : 2;
      final int distY = 35 - (7 * distScale) ~/ 2;
      _drawTextTightCentered(fb, 136, distY, distText, distScale, pillText);
    }

    // Layer 7: Always-on bottom pill showing ONLY the estimated arrival time (ETA) at scale 2.
    if (route != null) {
      final arrStr = state.arrivalTimeText ?? formatClockEta(state.remainingSeconds, short: true);
      final pillW = math.max(72, _textWidthTight(arrStr, 2) + 22);
      final pillX = _cx - pillW ~/ 2;
      _drawRoundRectOutline(fb, pillX, 191, pillW, 26, 13, cMuted, fillCol: pillFill, borderPx: 1);
      _drawTextTightCentered(fb, _cx, 197, arrStr, 2, state.arrived ? cGreen : cBlue);
    }

    // Layer 8: outer bezel progress ring
    final ringCol = route == null
        ? cBlue
        : state.arrived
            ? cGreen
            : state.rerouting
                ? cAmber
                : state.inHeavyTraffic
                    ? cRed
                    : cBlue;
    _drawProgressArc(fb, route == null ? 0.0 : state.progress, ringCol, dark: dark);

    final rle = encodeRle16(fb);
    final crc = crc16Ccitt(rle);
    return EncodedTftFrame(indices: fb, rleBytes: rle, crc16: crc);
  }

  /// Format estimated clock arrival time (e.g. '7:49' compact for TFT, '7:49 PM' for phone card).
  static String formatClockEta(double remainingSeconds, {DateTime? now, bool short = false}) {
    final base = now ?? DateTime.now();
    final sec = remainingSeconds.isFinite && remainingSeconds > 0 ? remainingSeconds.round() : 0;
    final eta = base.add(Duration(seconds: sec));
    final h12 = eta.hour % 12 == 0 ? 12 : eta.hour % 12;
    final mm = eta.minute.toString().padLeft(2, '0');
    if (short) return '$h12:$mm';
    final ampm = eta.hour >= 12 ? 'PM' : 'AM';
    return '$h12:$mm $ampm';
  }

  /// Convert palette index buffer to RGBA8888 for Flutter live preview.
  static Uint8List indexBufferToRgba(Uint8List indices) {
    final rgba = Uint8List(pixelCount * 4);
    for (int i = 0; i < pixelCount; i++) {
      final rgb = paletteRgb[indices[i] & 0x0F];
      final o = i * 4;
      rgba[o] = (rgb >> 16) & 0xFF;
      rgba[o + 1] = (rgb >> 8) & 0xFF;
      rgba[o + 2] = rgb & 0xFF;
      rgba[o + 3] = 255;
    }
    return rgba;
  }

  /// Extended 16-color RLE matching components/ble_nav/ble_nav.c exactly.
  static Uint8List encodeRle16(Uint8List indices) {
    final out = BytesBuilder(copy: false);
    int i = 0;
    while (i < indices.length) {
      final int col = indices[i] & 0x0F;
      int run = 1;
      while (i + run < indices.length && run < 271 && (indices[i + run] & 0x0F) == col) {
        run++;
      }
      if (run <= 15) {
        out.addByte((run << 4) | col);
      } else {
        out.addByte(col); // high nibble = 0 signals extended run
        out.addByte(run - 16);
      }
      i += run;
    }
    return out.takeBytes();
  }

  /// CRC-16/CCITT-FALSE matching ble_nav_crc16().
  static int crc16Ccitt(Uint8List data) {
    int crc = 0xFFFF;
    for (int i = 0; i < data.length; i++) {
      crc ^= (data[i] << 8);
      for (int b = 0; b < 8; b++) {
        if ((crc & 0x8000) != 0) {
          crc = ((crc << 1) ^ 0x1021) & 0xFFFF;
        } else {
          crc = (crc << 1) & 0xFFFF;
        }
      }
    }
    return crc;
  }

  /// Minimum geometric bend angle (degrees) for a road turn to qualify for a
  /// Google-Maps-style white junction arrow on the route line.
  static const double minSeriousTurnBendDeg = 50.0;

  /// True only for serious maneuvers whose actual snapped road geometry bends sharply.
  static bool isSeriousTurn(TurnKind turn, double bendDeg) {
    if (turn == TurnKind.uturn) return bendDeg >= 100.0;
    if (turn != TurnKind.left && turn != TurnKind.right) return false;
    return bendDeg >= minSeriousTurnBendDeg;
  }

  /// Measure the actual bend angle (0..180 deg) at vertex [idx] along [pts]
  /// in local meters over ~[windowM] incoming and outgoing spans.
  static double _measureTurnBendDeg(List<_PtM> pts, int idx, {double windowM = 20.0}) {
    double backAcc = 0.0;
    double inDx = 0.0;
    double inDy = 0.0;
    for (int i = idx - 1; i >= 0 && backAcc < windowM; i--) {
      final dx = pts[idx].x - pts[i].x;
      final dy = pts[idx].y - pts[i].y;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d < 0.5) continue;
      inDx = dx;
      inDy = dy;
      backAcc = d;
    }

    double fwdAcc = 0.0;
    double outDx = 0.0;
    double outDy = 0.0;
    for (int i = idx + 1; i < pts.length && fwdAcc < windowM; i++) {
      final dx = pts[i].x - pts[idx].x;
      final dy = pts[i].y - pts[idx].y;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d < 0.5) continue;
      outDx = dx;
      outDy = dy;
      fwdAcc = d;
    }

    final inLen = math.sqrt(inDx * inDx + inDy * inDy);
    final outLen = math.sqrt(outDx * outDx + outDy * outDy);
    if (inLen < 3.0 || outLen < 3.0) return 0.0;
    final dot = ((inDx * outDx + inDy * outDy) / (inLen * outLen)).clamp(-1.0, 1.0);
    return math.acos(dot) * 180.0 / math.pi;
  }

  /// Draw clean Google-Maps-style white dots on the blue route at every upcoming
  /// serious turn junction (hard left/right >= 50 deg or U-turn >= 100 deg).
  static void _drawRouteTurnDots(
    Uint8List fb,
    ActiveRoute route,
    Float32List sx,
    Float32List sy,
    int refZoom,
    double mpp,
    double riderWx,
    double riderWy,
    List<_PtM> drawPts,
  ) {
    if (drawPts.length < 3 || route.steps.isEmpty) return;

    final drawn = <(double, double)>[];
    for (final step in route.steps) {
      if (step.turn != TurnKind.left &&
          step.turn != TurnKind.right &&
          step.turn != TurnKind.uturn) {
        continue;
      }

      // Find nearest snapped polyline vertex to the maneuver junction (in local meters)
      final (swx, swy) = RoadTileService.latLonToWorldPx(
        step.location.lat,
        step.location.lon,
        refZoom,
      );
      final stepX = (swx - riderWx) * mpp;
      final stepY = -(swy - riderWy) * mpp;
      int bestIdx = -1;
      double bestDist = double.infinity;
      for (int i = 1; i < drawPts.length - 1; i++) {
        final dx = stepX - drawPts[i].x;
        final dy = stepY - drawPts[i].y;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      if (bestIdx <= 0 || bestIdx >= drawPts.length - 1 || bestDist > 60.0) {
        continue;
      }

      // Require a genuine sharp geometric bend so gentle forks/curves never get turn dots.
      final bendDeg = _measureTurnBendDeg(drawPts, bestIdx);
      if (!isSeriousTurn(step.turn, bendDeg)) {
        continue;
      }

      final jx = sx[bestIdx];
      final jy = sy[bestIdx];
      // Skip junctions hidden behind bezel, top/bottom pills, or right under the rider puck
      final distFromPuck = math.sqrt((jx - _mapCx) * (jx - _mapCx) + (jy - _mapCy) * (jy - _mapCy));
      if (jx < 20 || jx > width - 20 || jy < 62 || jy > 186 || distFromPuck < 10.0) {
        continue;
      }

      // Avoid stacking two dots on top of each other at dense junctions.
      bool tooClose = false;
      for (final prev in drawn) {
        final dx = jx - prev.$1;
        final dy = jy - prev.$2;
        if (dx * dx + dy * dy < 144.0) {
          tooClose = true;
          break;
        }
      }
      if (tooClose) continue;
      drawn.add((jx, jy));

      // Crisp dark rim + pure white dot (high contrast on blue route in sunlight).
      _fillCircleF(fb, jx, jy, 5.2, cBlack);
      _fillCircleF(fb, jx, jy, 3.6, cWhite);
    }
  }

  /// Render stylized faux-3D extruded building blocks from MVT `building` polygons
  /// using the existing 16-color TFT palette (zero firmware changes needed).
  static void _drawVectorBuildings3d(
    Uint8List fb,
    TftFrameState state,
    double sinH,
    double cosH,
    RoadTileSnapshot snapshot, {
    double camOriginX = 0.0,
    double camOriginY = 0.0,
  }) {
    final z = snapshot.zoom;
    final mpp = RoadTileService.metersPerTilePx(state.riderPosition.lat, z);
    final (riderWx, riderWy) = RoadTileService.latLonToWorldPx(
      state.riderPosition.lat,
      state.riderPosition.lon,
      z,
    );
    final double camWx = riderWx + camOriginX / mpp;
    final double camWy = riderWy - camOriginY / mpp;
    final double screenScale = mpp * state.pxPerMeter;

    final bool dark = state.darkMode;
    final int wallLitCol = dark ? cTrack : cRoadMajor;
    final int wallShadeCol = dark ? cHudBg : cMuted;
    final int roofCol = dark ? cRoadMinor : cOffWhite;
    final int edgeCol = dark ? cMuted : cRoadMinor;

    // Collect visible projected building footprints
    final polys = <(double sortY, double hPx, Float32List xs, Float32List ys)>[];
    final double heightScale = (state.pxPerMeter / 1.15).clamp(0.45, 1.55);

    for (final tile in snapshot.tiles.values) {
      final vr = tile.vectorRoads;
      if (vr == null || vr.buildings.isEmpty) continue;
      final double extent = vr.extent.toDouble();
      final double tileScale = RoadTileService.tileSize / extent;
      final double tileOriginWx = tile.x * RoadTileService.tileSize - camWx;
      final double tileOriginWy = tile.y * RoadTileService.tileSize - camWy;
      final double sScale = tileScale * screenScale;
      final double ax = cosH * sScale;
      final double bx = sinH * sScale;
      final double ay = sinH * sScale;
      final double by = -cosH * sScale;
      final double ox = _mapCx + (tileOriginWx * cosH + tileOriginWy * sinH) * screenScale;
      final double oy = _mapCy + (tileOriginWx * sinH - tileOriginWy * cosH) * screenScale;

      for (final b in vr.buildings) {
        final xy = b.xy;
        final n = xy.length ~/ 2;
        if (n < 3) continue;
        double minX = 9999, maxX = -9999, minY = 9999, maxY = -9999;
        final xs = Float32List(n);
        final ys = Float32List(n);
        for (int i = 0; i < n; i++) {
          final lx = xy[i * 2].toDouble();
          final ly = xy[i * 2 + 1].toDouble();
          final sx = ox + ax * lx + bx * ly;
          final sy = oy + ay * lx + by * ly;
          xs[i] = sx;
          ys[i] = sy;
          if (sx < minX) minX = sx;
          if (sx > maxX) maxX = sx;
          if (sy < minY) minY = sy;
          if (sy > maxY) maxY = sy;
        }
        // Cull off-screen or tiny sub-pixel footprints
        if (maxX < -24 || minX > width + 24 || maxY < -24 || minY > height + 24) {
          continue;
        }
        if ((maxX - minX) < 3.5 && (maxY - minY) < 3.5) continue;
        // Deterministic skyline variation for untagged buildings (10..24 m) while
        // preserving real taller OSM tower heights.
        final int hash = ((xy[0] * 73 + xy[1] * 179 + tile.x * 31) & 0x7FFF);
        final double effHeight =
            b.heightM <= 12 ? (10.0 + (hash % 15)) : b.heightM.toDouble();
        final hPx = (effHeight * 0.56 * heightScale).clamp(5.5, 22.0);
        polys.add((maxY, hPx, xs, ys));
      }
    }

    if (polys.isEmpty) return;
    // Painter sort back-to-front so closer roofs overlap taller walls behind them
    polys.sort((a, b) => a.$1.compareTo(b.$1));

    final wallXs = Float32List(4);
    final wallYs = Float32List(4);
    // Light from top-left creates bright roofs, lit side walls, and deep shaded front walls.
    const double sunX = -0.78;
    const double sunY = 0.62;

    for (final p in polys) {
      final hPx = p.$2;
      final xs = p.$3;
      final ys = p.$4;
      final n = xs.length;
      final dx = hPx * 0.52;
      final dy = -hPx * 0.84; // Strong isometric lift upward & right

      // Compute polygon winding so edge normals always point outward.
      double area2 = 0.0;
      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        area2 += xs[i] * ys[j] - xs[j] * ys[i];
      }
      final double sign = area2 >= 0 ? 1.0 : -1.0;

      // Ground base footprint (shaded side so zero gaps appear between base and walls).
      _fillPolyClipped(fb, xs, ys, n, wallShadeCol);

      // Draw crisp 3-tone extruded side & front walls with corner pillar creases.
      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        final x0 = xs[i];
        final y0 = ys[i];
        final x1 = xs[j];
        final y1 = ys[j];
        final ex = x1 - x0;
        final ey = y1 - y0;
        final eLen = math.sqrt(ex * ex + ey * ey);
        if (eLen < 0.8) continue;

        // Outward normal in screen space (y-down)
        final nx = (ey / eLen) * sign;
        final ny = (-ex / eLen) * sign;
        // Skip walls facing away from our camera extrusion view (-dx, -dy)
        if ((nx * -dx + ny * -dy) < -0.15) continue;

        final bool litFace = (nx * sunX + ny * sunY) < 0.15;
        final int faceCol = litFace ? wallLitCol : wallShadeCol;

        wallXs[0] = x0;
        wallYs[0] = y0;
        wallXs[1] = x1;
        wallYs[1] = y1;
        wallXs[2] = x1 + dx;
        wallYs[2] = y1 + dy;
        wallXs[3] = x0 + dx;
        wallYs[3] = y0 + dy;
        _fillPolyClipped(fb, wallXs, wallYs, 4, faceCol);
      }

      // Crisp dark vertical corner creases & base edge anchor the block to the ground.
      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        final ex = xs[j] - xs[i];
        final ey = ys[j] - ys[i];
        if (ex * ex + ey * ey < 2.0) continue;
        _drawLineClipped(fb, xs[i], ys[i], xs[i] + dx, ys[i] + dy, edgeCol);
      }

      // Elevated sunlit roof shifted by (dx, dy)
      final rx = Float32List(n);
      final ry = Float32List(n);
      for (int i = 0; i < n; i++) {
        rx[i] = xs[i] + dx;
        ry[i] = ys[i] + dy;
      }
      _fillPolyClipped(fb, rx, ry, n, roofCol);
      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        _drawLineClipped(fb, rx[i], ry[i], rx[j], ry[j], edgeCol);
      }
    }
  }

  /// Fast scanline polygon fill clipped cleanly to the round TFT display circle.
  static void _fillPolyClipped(
    Uint8List fb,
    Float32List xs,
    Float32List ys,
    int n,
    int color,
  ) {
    if (n < 3) return;
    double minY = ys[0], maxY = ys[0];
    for (int i = 1; i < n; i++) {
      final y = ys[i];
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    final yStart = math.max(0, minY.floor());
    final yEnd = math.min(height - 1, maxY.ceil());
    if (yStart > yEnd) return;

    final hits = <double>[];
    for (int y = yStart; y <= yEnd; y++) {
      final fy = y + 0.5;
      hits.clear();
      for (int i = 0, j = n - 1; i < n; j = i++) {
        final yi = ys[i], yj = ys[j];
        if ((yi <= fy && yj > fy) || (yj <= fy && yi > fy)) {
          final t = (fy - yi) / (yj - yi);
          hits.add(xs[i] + t * (xs[j] - xs[i]));
        }
      }
      if (hits.length < 2) continue;
      hits.sort();
      final dy = y - _geoCy;
      final dy2 = dy * dy;
      if (dy2 > _mapClipR2) continue;
      final maxDx = math.sqrt(_mapClipR2 - dy2);
      final clipMinX = math.max(0, (_geoCx - maxDx).ceil());
      final clipMaxX = math.min(width - 1, (_geoCx + maxDx).floor());
      final rowOff = y * width;

      for (int k = 0; k + 1 < hits.length; k += 2) {
        final x0 = math.max(clipMinX, hits[k].ceil());
        final x1 = math.min(clipMaxX, hits[k + 1].floor());
        for (int x = x0; x <= x1; x++) {
          fb[rowOff + x] = color;
        }
      }
    }
  }

  static void _drawLineClipped(
    Uint8List fb,
    double x0,
    double y0,
    double x1,
    double y1,
    int color,
  ) {
    final dx = x1 - x0;
    final dy = y1 - y0;
    final steps = math.max(dx.abs(), dy.abs()).ceil();
    if (steps <= 0 || steps > 260) return;
    final sx = dx / steps;
    final sy = dy / steps;
    double x = x0, y = y0;
    for (int i = 0; i <= steps; i++) {
      final ix = x.round();
      final iy = y.round();
      if (ix >= 0 && ix < width && iy >= 0 && iy < height) {
        final cx = ix - _geoCx;
        final cy = iy - _geoCy;
        if (cx * cx + cy * cy <= _mapClipR2) {
          fb[iy * width + ix] = color;
        }
      }
      x += sx;
      y += sy;
    }
  }

  /// Render crisp, straight, label-free vector road centerlines from MVT tiles.
  static bool _drawVectorRoadTiles(
    Uint8List fb,
    TftFrameState state,
    double sinH,
    double cosH,
    RoadTileSnapshot snapshot, {
    double camOriginX = 0.0,
    double camOriginY = 0.0,
  }) {
    final z = snapshot.zoom;
    final mpp = RoadTileService.metersPerTilePx(state.riderPosition.lat, z);
    final (riderWx, riderWy) = RoadTileService.latLonToWorldPx(
      state.riderPosition.lat,
      state.riderPosition.lon,
      z,
    );
    // Apply exact same snapped camera origin offset as the active route!
    final double camWx = riderWx + camOriginX / mpp;
    final double camWy = riderWy - camOriginY / mpp;

    final bool dark = state.darkMode;
    final bool showMinor = state.pxPerMeter >= 0.22;
    // Scale road stroke subtly with zoom so lines stay crisp & balanced at 40m..2km.
    final double zoomFactor = (state.pxPerMeter / 0.72).clamp(0.65, 1.55);
    final double r1 = (0.72 * zoomFactor).clamp(0.62, 1.15);
    final double r2 = (1.15 * zoomFactor).clamp(0.95, 1.75);
    final double r3 = (1.85 * zoomFactor).clamp(1.45, 2.65);

    final int col1 = dark ? cRoadMinor : cRoadMajor;
    final int col2 = dark ? cMuted : cRoadMajor;
    final int col3 = dark ? cRoadMajor : cMuted;

    bool hasVector = false;
    final tiles = <DecodedRoadTile>[];
    for (final tile in snapshot.tiles.values) {
      if (tile.vectorRoads != null) {
        hasVector = true;
        tiles.add(tile);
      }
    }
    if (!hasVector) return false;

    final double screenScale = mpp * state.pxPerMeter;
    // Draw in strict hierarchy order: minor -> secondary/tertiary -> primary/motorway.
    for (int targetRank = 1; targetRank <= 3; targetRank++) {
      if (targetRank == 1 && !showMinor) continue;
      final radius = targetRank == 1 ? r1 : (targetRank == 2 ? r2 : r3);
      final col = targetRank == 1 ? col1 : (targetRank == 2 ? col2 : col3);
      final pad = radius + 2.5;
      final minBound = -pad;
      final maxBoundX = width + pad;
      final maxBoundY = height + pad;

      for (final tile in tiles) {
        final vr = tile.vectorRoads!;
        final double extent = vr.extent.toDouble();
        final double tileScale = RoadTileService.tileSize / extent;
        final double tileOriginWx = tile.x * RoadTileService.tileSize - camWx;
        final double tileOriginWy = tile.y * RoadTileService.tileSize - camWy;

        final double sScale = tileScale * screenScale;
        final double ax = cosH * sScale;
        final double bx = sinH * sScale;
        final double ay = -sinH * sScale;
        final double by = cosH * sScale;
        final double ox = _mapCx + (tileOriginWx * cosH + tileOriginWy * sinH) * screenScale;
        final double oy = _mapCy + (-tileOriginWx * sinH + tileOriginWy * cosH) * screenScale;

        for (final road in vr.roads) {
          if (road.rank != targetRank) continue;
          final xy = road.xy;
          double px0 = ox + xy[0] * ax + xy[1] * bx;
          double py0 = oy + xy[0] * ay + xy[1] * by;
          for (int i = 2; i < xy.length; i += 2) {
            final px1 = ox + xy[i] * ax + xy[i + 1] * bx;
            final py1 = oy + xy[i] * ay + xy[i + 1] * by;
            if (!((px0 < minBound && px1 < minBound) ||
                (px0 > maxBoundX && px1 > maxBoundX) ||
                (py0 < minBound && py1 < minBound) ||
                (py0 > maxBoundY && py1 > maxBoundY))) {
              _drawCapsuleLineAA(fb, px0, py0, px1, py1, radius, col, dark: dark);
            }
            px0 = px1;
            py0 = py1;
          }
        }
      }
    }
    return true;
  }

  static bool _drawRoadTiles(
    Uint8List fb,
    TftFrameState state,
    double sinH,
    double cosH,
    RoadTileSnapshot snapshot,
  ) {
    final z = snapshot.zoom;
    final mpp = RoadTileService.metersPerTilePx(state.riderPosition.lat, z);
    final invScale = 1.0 / (state.pxPerMeter * mpp); // tile px per screen px
    final (riderWx, riderWy) = RoadTileService.latLonToWorldPx(
      state.riderPosition.lat,
      state.riderPosition.lon,
      z,
    );

    final duX = cosH * invScale;
    final duY = sinH * invScale; // world Y grows south (opposite north)
    final dvX = -sinH * invScale;
    final dvY = cosH * invScale;

    final bool upscaled = invScale < 0.7;
    bool drewAny = false;
    final maxTile = (1 << z) - 1;
    int lastTx = -1;
    int lastTy = -1;
    Uint8List? lastLum;

    int sampleLum(int wx, int wy) {
      final tx = wx >> 8;
      final ty = wy >> 8;
      if (tx < 0 || ty < 0 || tx > maxTile || ty > maxTile) return -1;
      if (tx != lastTx || ty != lastTy) {
        lastTx = tx;
        lastTy = ty;
        lastLum = snapshot.tiles[RoadTileService.tileKey(z, tx, ty)]?.lum;
      }
      final buf = lastLum;
      if (buf == null) return -1;
      return buf[((wy & 0xFF) << 8) | (wx & 0xFF)];
    }

    for (int py = 0; py < height; py++) {
      final dyc = py - _geoCy;
      final dyc2 = dyc * dyc;
      if (dyc2 > _mapClipR2) continue;
      final sy = py - _mapCy;
      final rowBase = py * width;
      final baseWx = riderWx + sy * dvX;
      final baseWy = riderWy + sy * dvY;

      for (int px = 0; px < width; px++) {
        final dxc = px - _geoCx;
        if (dxc * dxc + dyc2 > _mapClipR2) continue;
        final sx = px - _mapCx;
        final fx = baseWx + sx * duX;
        final fy = baseWy + sx * duY;

        double lum;
        if (upscaled) {
          // Bilinear interpolation removes chunky pixel blocks when zooming past z=16 (e.g. 40m).
          final x0 = fx.floor();
          final y0 = fy.floor();
          final l00 = sampleLum(x0, y0);
          if (l00 < 0) continue;
          final fxFrac = fx - x0;
          final fyFrac = fy - y0;
          final l10 = sampleLum(x0 + 1, y0);
          final l01 = sampleLum(x0, y0 + 1);
          final l11 = sampleLum(x0 + 1, y0 + 1);
          final s10 = l10 < 0 ? l00 : l10;
          final s01 = l01 < 0 ? l00 : l01;
          final s11 = l11 < 0 ? l00 : l11;
          final top = l00 + (s10 - l00) * fxFrac;
          final bot = s01 + (s11 - s01) * fxFrac;
          lum = top + (bot - top) * fyFrac;
        } else {
          final s = sampleLum(fx.floor(), fy.floor());
          if (s < 0) continue;
          lum = s.toDouble();
        }

        if (lum >= 122) {
          fb[rowBase + px] = state.darkMode ? cRoadMajor : cMuted;
          drewAny = true;
        } else if (lum >= (upscaled ? 95.0 : 92.0)) {
          fb[rowBase + px] = state.darkMode ? cMuted : cRoadMajor;
          drewAny = true;
        } else if (!upscaled && lum >= 82) {
          fb[rowBase + px] = state.darkMode ? cRoadMinor : cOffWhite;
          drewAny = true;
        }
      }
    }
    return drewAny;
  }

  static String _formatTurnDist(double meters) {
    if (meters >= 10000) {
      return '${(meters / 1000.0).round()}km';
    }
    if (meters >= 1000) {
      return '${(meters / 1000.0).toStringAsFixed(1)}km';
    }
    final rounded = ((meters + 5) ~/ 10) * 10;
    return '${rounded == 0 ? meters.round() : rounded}m';
  }

  static void _putPxCircle(Uint8List fb, int x, int y, int col) {
    if (x < 0 || x >= width || y < 0 || y >= height) return;
    final dx = x - _geoCx;
    final dy = y - _geoCy;
    if (dx * dx + dy * dy <= _mapClipR2) {
      fb[y * width + x] = col;
    }
  }

  static void _fillRect(Uint8List fb, int x, int y, int w, int h, int col) {
    final x0 = x < 0 ? 0 : x;
    final y0 = y < 0 ? 0 : y;
    final x1 = x + w > width ? width : x + w;
    final y1 = y + h > height ? height : y + h;
    for (int py = y0; py < y1; py++) {
      final row = py * width;
      for (int px = x0; px < x1; px++) {
        fb[row + px] = col;
      }
    }
  }

  static void _fillCircle(Uint8List fb, int cx, int cy, int r, int col) {
    final r2 = r * r;
    final y0 = (cy - r) < 0 ? 0 : (cy - r);
    final y1 = (cy + r) >= height ? height - 1 : (cy + r);
    final x0 = (cx - r) < 0 ? 0 : (cx - r);
    final x1 = (cx + r) >= width ? width - 1 : (cx + r);
    for (int y = y0; y <= y1; y++) {
      final dy = y - cy;
      for (int x = x0; x <= x1; x++) {
        final dx = x - cx;
        if (dx * dx + dy * dy <= r2) {
          fb[y * width + x] = col;
        }
      }
    }
  }

  static void _drawRing(Uint8List fb, int cx, int cy, int rInner, int rOuter, int col) {
    final ri2 = rInner * rInner;
    final ro2 = rOuter * rOuter;
    final y0 = (cy - rOuter) < 0 ? 0 : (cy - rOuter);
    final y1 = (cy + rOuter) >= height ? height - 1 : (cy + rOuter);
    final x0 = (cx - rOuter) < 0 ? 0 : (cx - rOuter);
    final x1 = (cx + rOuter) >= width ? width - 1 : (cx + rOuter);
    for (int y = y0; y <= y1; y++) {
      final dy = y - cy;
      for (int x = x0; x <= x1; x++) {
        final dx = x - cx;
        final d2 = dx * dx + dy * dy;
        if (d2 >= ri2 && d2 <= ro2) {
          fb[y * width + x] = col;
        }
      }
    }
  }

  static void _drawLine(Uint8List fb, int x0, int y0, int x1, int y1, int col) {
    _drawCapsuleLine(fb, x0.toDouble(), y0.toDouble(), x1.toDouble(), y1.toDouble(), 0.7, col, false);
  }

  static void _drawCapsuleLine(
    Uint8List fb,
    double x0,
    double y0,
    double x1,
    double y1,
    double radius,
    int col,
    bool dashed,
  ) {
    final minX = math.min(x0, x1) - radius - 1;
    final maxX = math.max(x0, x1) + radius + 1;
    final minY = math.min(y0, y1) - radius - 1;
    final maxY = math.max(y0, y1) + radius + 1;
    if (maxX < 0 || minX >= width || maxY < 0 || minY >= height) return;

    final ix0 = minX < 0 ? 0 : minX.floor();
    final ix1 = maxX >= width ? width - 1 : maxX.ceil();
    final iy0 = minY < 0 ? 0 : minY.floor();
    final iy1 = maxY >= height ? height - 1 : maxY.ceil();

    final vx = x1 - x0;
    final vy = y1 - y0;
    final len2 = vx * vx + vy * vy;
    final invLen2 = len2 > 0.0001 ? 1.0 / len2 : 0.0;
    final segLen = math.sqrt(len2);
    final r2 = radius * radius;

    for (int py = iy0; py <= iy1; py++) {
      final dyc = py - _geoCy;
      final dyc2 = dyc * dyc;
      if (dyc2 > _mapClipR2) continue;
      final fy = py.toDouble();
      final row = py * width;
      for (int px = ix0; px <= ix1; px++) {
        final dxc = px - _geoCx;
        if (dxc * dxc + dyc2 > _mapClipR2) continue;
        final fx = px.toDouble();
        double t = len2 > 0.0001 ? ((fx - x0) * vx + (fy - y0) * vy) * invLen2 : 0.0;
        if (t < 0) t = 0;
        if (t > 1) t = 1;
        if (dashed && segLen > 1.0 && (((t * segLen) ~/ 8) & 1) == 1) continue;
        final cx = x0 + t * vx;
        final cy = y0 + t * vy;
        final ddx = fx - cx;
        final ddy = fy - cy;
        if (ddx * ddx + ddy * ddy <= r2) {
          fb[row + px] = col;
        }
      }
    }
  }

  static void _fillTriangle(Uint8List fb, int x0, int y0, int x1, int y1, int x2, int y2, int col) {
    final minX = math.max(0, math.min(x0, math.min(x1, x2)));
    final maxX = math.min(width - 1, math.max(x0, math.max(x1, x2)));
    final minY = math.max(0, math.min(y0, math.min(y1, y2)));
    final maxY = math.min(height - 1, math.max(y0, math.max(y1, y2)));
    final area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (area == 0) return;

    for (int y = minY; y <= maxY; y++) {
      for (int x = minX; x <= maxX; x++) {
        final w0 = (x1 - x0) * (y - y0) - (y1 - y0) * (x - x0);
        final w1 = (x2 - x1) * (y - y1) - (y2 - y1) * (x - x1);
        final w2 = (x0 - x2) * (y - y2) - (y0 - y2) * (x - x2);
        if ((area > 0 && w0 >= 0 && w1 >= 0 && w2 >= 0) ||
            (area < 0 && w0 <= 0 && w1 <= 0 && w2 <= 0)) {
          _putPxCircle(fb, x, y, col);
        }
      }
    }
  }

  /// Signed-distance-field anti-aliased capsule line using the existing 16-color palette
  /// (indices 0..7 are a strictly ordered 8-level luminance ramp from #080A0E to #FFFFFF,
  /// requiring zero ESP32-S3 re-flash).
  static void _drawCapsuleLineAA(
    Uint8List fb,
    double x0,
    double y0,
    double x1,
    double y1,
    double radius,
    int col, {
    bool dashed = false,
    bool dark = false,
  }) {
    final outerR = radius + 0.65;
    final minX = math.min(x0, x1) - outerR - 1;
    final maxX = math.max(x0, x1) + outerR + 1;
    final minY = math.min(y0, y1) - outerR - 1;
    final maxY = math.max(y0, y1) + outerR + 1;
    if (maxX < 0 || minX >= width || maxY < 0 || minY >= height) return;

    final ix0 = minX < 0 ? 0 : minX.floor();
    final ix1 = maxX >= width ? width - 1 : maxX.ceil();
    final iy0 = minY < 0 ? 0 : minY.floor();
    final iy1 = maxY >= height ? height - 1 : maxY.ceil();

    final vx = x1 - x0;
    final vy = y1 - y0;
    final len2 = vx * vx + vy * vy;
    final invLen2 = len2 > 0.0001 ? 1.0 / len2 : 0.0;
    final segLen = math.sqrt(len2);
    final outerR2 = outerR * outerR;
    final bool isGreySrc = col <= 7;

    for (int py = iy0; py <= iy1; py++) {
      final dyc = py - _geoCy;
      final dyc2 = dyc * dyc;
      if (dyc2 > _mapClipR2) continue;
      final fy = py.toDouble();
      final row = py * width;
      for (int px = ix0; px <= ix1; px++) {
        final dxc = px - _geoCx;
        if (dxc * dxc + dyc2 > _mapClipR2) continue;
        final fx = px.toDouble();
        double t = len2 > 0.0001 ? ((fx - x0) * vx + (fy - y0) * vy) * invLen2 : 0.0;
        if (t < 0) t = 0;
        if (t > 1) t = 1;
        if (dashed && segLen > 1.0 && (((t * segLen) ~/ 8) & 1) == 1) continue;
        final cx = x0 + t * vx;
        final cy = y0 + t * vy;
        final ddx = fx - cx;
        final ddy = fy - cy;
        final d2 = ddx * ddx + ddy * ddy;
        if (d2 > outerR2) continue;

        final dist = math.sqrt(d2);
        // Smooth 1.2px coverage ramp around the true geometric edge.
        final cov = ((radius + 0.55 - dist) / 1.15).clamp(0.0, 1.0);
        if (cov <= 0.04) continue;

        final pIdx = row + px;
        if (cov >= 0.72) {
          fb[pIdx] = col;
          continue;
        }

        final dst = fb[pIdx];
        if (isGreySrc && dst <= 7) {
          // Never paint a fainter grey over a stronger road already drawn.
          if (dark && col <= dst) continue;
          if (!dark && col >= dst) continue;
          final blended = (dst + (col - dst) * cov).round().clamp(0, 7);
          fb[pIdx] = blended;
        } else if (col == cBlue) {
          // Soft optical edge: cyan (#30D2F5) blends blue toward white in day mode,
          // cBlueDark blends blue toward dark bg in night mode.
          if (dark) {
            if (cov >= 0.40 && dst <= 7) fb[pIdx] = cBlueDark;
          } else {
            if (cov >= 0.34 && dst >= 4 && dst <= 7) {
              fb[pIdx] = cCyan;
            } else if (cov >= 0.14 && dst == cWhite) {
              fb[pIdx] = cOffWhite;
            }
          }
        } else if (col == cRed) {
          if (dark) {
            if (cov >= 0.40 && dst <= 7) fb[pIdx] = cRedDark;
          } else if (cov >= 0.42 && dst >= 4 && dst <= 7) {
            fb[pIdx] = cMuted;
          } else if (cov >= 0.16 && dst == cWhite) {
            fb[pIdx] = cOffWhite;
          }
        } else if (cov >= 0.50) {
          fb[pIdx] = col;
        }
      }
    }
  }

  static void _drawRoundRectFilled(Uint8List fb, int x, int y, int w, int h, int r, int col) {
    _drawRoundRectFilledF(fb, x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble(), r.toDouble(), col);
  }

  static void _drawRoundRectFilledF(
    Uint8List fb,
    double x,
    double y,
    double w,
    double h,
    double r,
    int col,
  ) {
    final cx = x + (w - 1.0) * 0.5;
    final cy = y + (h - 1.0) * 0.5;
    final hw = (w - 1.0) * 0.5;
    final hh = (h - 1.0) * 0.5;
    final rr = math.min(r, math.min(hw, hh));
    final bx = hw - rr;
    final by = hh - rr;
    final x0 = x.floor().clamp(0, width - 1);
    final x1 = (x + w).ceil().clamp(0, width - 1);
    final y0 = y.floor().clamp(0, height - 1);
    final y1 = (y + h).ceil().clamp(0, height - 1);

    for (int py = y0; py <= y1; py++) {
      final qy = (py - cy).abs() - by;
      final oy = qy > 0 ? qy : 0.0;
      final row = py * width;
      for (int px = x0; px <= x1; px++) {
        final qx = (px - cx).abs() - bx;
        final ox = qx > 0 ? qx : 0.0;
        final outDist = math.sqrt(ox * ox + oy * oy);
        final inDist = math.min(math.max(qx, qy), 0.0);
        if (outDist + inDist <= rr) {
          fb[row + px] = col;
        }
      }
    }
  }

  static void _drawRoundRectOutline(
    Uint8List fb,
    int x,
    int y,
    int w,
    int h,
    int r,
    int borderCol, {
    int fillCol = cHudBg,
    int borderPx = 1,
  }) {
    _drawRoundRectFilled(fb, x, y, w, h, r, borderCol);
    _drawRoundRectFilled(
      fb,
      x + borderPx,
      y + borderPx,
      w - borderPx * 2,
      h - borderPx * 2,
      r > borderPx ? r - borderPx : 0,
      fillCol,
    );
  }

  static void _drawChar(Uint8List fb, int x, int y, int code, int scale, int col) {
    final idx = (code >= 0x20 && code <= 0x7E) ? code - 0x20 : 0x3F - 0x20;
    final glyph = _font5x7[idx];
    for (int c = 0; c < 5; c++) {
      final bits = glyph[c];
      for (int r = 0; r < 7; r++) {
        if ((bits & (1 << r)) != 0) {
          _fillRect(fb, x + c * scale, y + r * scale, scale, scale, col);
        }
      }
    }
  }

  static int _textWidthTight(String s, int scale) {
    if (s.isEmpty) return 0;
    final step = 5 * scale + 1; // crisp 1px gap (tighter & easier to read inside round bezel)
    return s.length * step - 1;
  }

  static void _drawTextTight(Uint8List fb, int x, int y, String s, int scale, int col) {
    final step = 5 * scale + 1;
    int cx = x;
    for (int i = 0; i < s.length; i++) {
      _drawChar(fb, cx, y, s.codeUnitAt(i), scale, col);
      cx += step;
    }
  }

  static void _drawTextTightCentered(Uint8List fb, int cx, int y, String s, int scale, int col) {
    _drawTextTight(fb, cx - _textWidthTight(s, scale) ~/ 2, y, s, scale, col);
  }

  static void _fillCircleF(Uint8List fb, double cx, double cy, double r, int col) {
    final r2 = r * r;
    final y0 = (cy - r - 1).floor().clamp(0, height - 1);
    final y1 = (cy + r + 1).ceil().clamp(0, height - 1);
    final x0 = (cx - r - 1).floor().clamp(0, width - 1);
    final x1 = (cx + r + 1).ceil().clamp(0, width - 1);
    for (int y = y0; y <= y1; y++) {
      final dy = y - cy;
      final dy2 = dy * dy;
      final row = y * width;
      for (int x = x0; x <= x1; x++) {
        final dx = x - cx;
        if (dx * dx + dy2 <= r2) {
          fb[row + x] = col;
        }
      }
    }
  }

  static void _drawProgressArc(Uint8List fb, double progress, int activeCol, {bool dark = false}) {
    // Smooth, uniform 4px ring centered at true geometric center (119.5, 119.5)
    // staying 2px clear of the physical round bezel edge.
    const double rIn2 = _ringInnerR * _ringInnerR;
    const double rOut2 = _ringOuterR * _ringOuterR;
    final outerBg = dark ? cBg : cWhite;
    final trackCol = dark ? cTrack : cRoadMajor;
    final p = progress.clamp(0.0, 1.0);
    final sweepRad = p * 2.0 * math.pi;

    for (int y = 0; y < height; y++) {
      final dy = y - _geoCy;
      final dy2 = dy * dy;
      final row = y * width;
      for (int x = 0; x < width; x++) {
        final dx = x - _geoCx;
        final d2 = dx * dx + dy2;
        if (d2 < rIn2) continue;
        if (d2 > rOut2) {
          fb[row + x] = outerBg;
          continue;
        }

        if (p <= 0.001) {
          fb[row + x] = trackCol;
        } else {
          // Angle clockwise from 12 o'clock (0..2pi)
          double ang = math.atan2(dy, dx) + math.pi * 0.5;
          if (ang < 0) ang += 2.0 * math.pi;
          fb[row + x] = ang <= sweepRad ? activeCol : trackCol;
        }
      }
    }
  }

  static void _drawSpinnerArc(Uint8List fb, int cx, int cy, int r, int tick, int col) {
    final startDeg = (tick * 28) % 360;
    for (int i = 0; i < 18; i++) {
      final ang = (startDeg + i * 9) * math.pi / 180.0;
      _fillCircle(fb, (cx + math.cos(ang) * r).round(), (cy + math.sin(ang) * r).round(), 2, col);
    }
  }

  static void _drawRiderPuck(Uint8List fb, {bool dark = false}) {
    // Large, unmistakable Google-Maps-grade navigation puck centered strictly at (_mapCx, _mapCy),
    // sitting dead-center on top of the matched blue route line & grey road centerline.
    const double cx = _mapCx;
    const double cy = _mapCy;
    if (dark) {
      _fillCircleF(fb, cx, cy, 23.0, cBlack);
      _fillCircleF(fb, cx, cy, 20.6, cWhite);
      _fillCircleF(fb, cx, cy, 16.8, cHudBg);
      _fillChevronF(fb, cx, cy - 0.8, 11.4, 12.8, 9.0, 3.6, cWhite);
      _fillChevronF(fb, cx, cy - 1.0, 6.6, 8.2, 4.8, 1.4, cBlue);
      return;
    }
    // Day mode: big crisp white halo, bold AA charcoal ring, oversized vivid blue navigation arrow.
    _fillCircleF(fb, cx, cy, 22.8, cWhite);
    _fillRingAAOnWhite(fb, cx, cy, 16.8, 20.6);
    _fillChevronF(fb, cx, cy - 0.8, 11.4, 12.8, 9.0, 3.6, cBlue);
  }

  /// Collect visible OpenFreeMap MVT road segments in local north-up meters (east=+X, north=+Y).
  static List<_RoadSegM> _collectVisibleRoadSegs(
    RoadTileSnapshot snapshot,
    int refZoom,
    double mpp,
    double riderWx,
    double riderWy,
    double maxDistM,
  ) {
    final segs = <_RoadSegM>[];
    final double padM = maxDistM + 35.0;
    int roadId = 0;

    for (final tile in snapshot.tiles.values) {
      final vr = tile.vectorRoads;
      if (vr == null) continue;
      final double tileScale = RoadTileService.tileSize / vr.extent.toDouble();
      final double tileOriginWx = tile.x * RoadTileService.tileSize - riderWx;
      final double tileOriginWy = tile.y * RoadTileService.tileSize - riderWy;

      for (final road in vr.roads) {
        final rid = ++roadId;
        final xy = road.xy;
        double ax = (tileOriginWx + xy[0] * tileScale) * mpp;
        double ay = -(tileOriginWy + xy[1] * tileScale) * mpp;
        for (int i = 2; i < xy.length; i += 2) {
          final bx = (tileOriginWx + xy[i] * tileScale) * mpp;
          final by = -(tileOriginWy + xy[i + 1] * tileScale) * mpp;
          if (!(math.max(ax, bx) < -padM ||
              math.min(ax, bx) > padM ||
              math.max(ay, by) < -padM ||
              math.min(ay, by) > padM)) {
            final vx = bx - ax;
            final vy = by - ay;
            final len = math.sqrt(vx * vx + vy * vy);
            if (len >= 0.4) {
              segs.add(_RoadSegM(
                ax: ax,
                ay: ay,
                bx: bx,
                by: by,
                ux: vx / len,
                uy: vy / len,
                len: len,
                rank: road.rank,
                roadId: rid,
              ));
            }
          }
          ax = bx;
          ay = by;
        }
      }
    }
    return segs;
  }

  /// Insert local intermediate samples along long route segments crossing the visible screen
  /// so even a straight highway run snaps directly under the rider.
  static _ExpandedRoute _expandVisibleRoute(
    List<_PtM> pts,
    List<TrafficLevel> traffic,
    double maxDistM,
  ) {
    final outPts = <_PtM>[pts.first];
    final outTraffic = <TrafficLevel>[];
    final double bound = maxDistM + 25.0;

    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final tLevel = i < traffic.length ? traffic[i] : TrafficLevel.free;
      final vx = b.x - a.x;
      final vy = b.y - a.y;
      final len = math.sqrt(vx * vx + vy * vy);

      final bool near = !(math.max(a.x, b.x) < -bound ||
          math.min(a.x, b.x) > bound ||
          math.max(a.y, b.y) < -bound ||
          math.min(a.y, b.y) > bound);
      if (near && len > 22.0) {
        // Sample roughly every ~18m strictly within the visible bounding window.
        final int steps = (len / 18.0).ceil().clamp(2, 64);
        for (int s = 1; s < steps; s++) {
          final frac = s / steps;
          final px = a.x + vx * frac;
          final py = a.y + vy * frac;
          if (px.abs() <= bound && py.abs() <= bound) {
            outPts.add(_PtM(px, py));
            outTraffic.add(tLevel);
          }
        }
      }
      outPts.add(b);
      outTraffic.add(tLevel);
    }
    return _ExpandedRoute(outPts, outTraffic);
  }

  /// Snap visible route vertices onto aligned OpenFreeMap grey road centerlines.
  /// Preserves sharp 90-degree corners by intersecting the incoming & outgoing roads.
  static List<_PtM> _snapRouteToRoads(
    List<_PtM> pts,
    List<_RoadSegM> segs,
    double maxDistM,
  ) {
    final n = pts.length;
    final out = List<_PtM>.from(pts);
    final double snapBound = maxDistM + 40.0;
    int prevRoadId = -1;
    _RoadSegM? prevSeg;
    _PtM? prevPt;

    _PtM? segDir(_PtM a, _PtM b) {
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final l = math.sqrt(dx * dx + dy * dy);
      if (l < 0.5) return null;
      return _PtM(dx / l, dy / l);
    }

    _SnapMatch? bestMatch(_PtM p, _PtM dir, {double minDot = 0.72, bool useContinuity = true}) {
      _RoadSegM? best;
      double bestScore = double.infinity;
      double bestX = p.x;
      double bestY = p.y;
      double bestDist = double.infinity;

      for (final s in segs) {
        // Fast bounding-box rejection before projection math.
        if (p.x < math.min(s.ax, s.bx) - _maxRouteSnapMeters ||
            p.x > math.max(s.ax, s.bx) + _maxRouteSnapMeters ||
            p.y < math.min(s.ay, s.by) - _maxRouteSnapMeters ||
            p.y > math.max(s.ay, s.by) + _maxRouteSnapMeters) {
          continue;
        }
        final dot = (s.ux * dir.x + s.uy * dir.y).abs();
        if (dot < minDot) continue;

        final t = (((p.x - s.ax) * s.ux + (p.y - s.ay) * s.uy) / s.len).clamp(0.0, 1.0);
        final cx = s.ax + s.ux * (t * s.len);
        final cy = s.ay + s.uy * (t * s.len);
        final d = math.sqrt((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy));
        if (d > _maxRouteSnapMeters) continue;

        final rankBonus = s.rank == 3 ? 2.0 : (s.rank == 2 ? 1.2 : 0.0);
        double contBonus = 0.0;
        if (useContinuity) {
          if (s.roadId == prevRoadId) {
            contBonus = 12.0;
          } else if (prevSeg != null && prevPt != null) {
            final colDot = (s.ux * prevSeg.ux + s.uy * prevSeg.uy).abs();
            if (colDot >= 0.94) {
              final lineDist = ((prevPt.x - s.ax) * -s.uy + (prevPt.y - s.ay) * s.ux).abs();
              if (lineDist < 2.5) contBonus = 10.0;
            }
          }
        }
        final score = d - rankBonus - contBonus;
        if (score < bestScore) {
          bestScore = score;
          best = s;
          bestX = cx;
          bestY = cy;
          bestDist = d;
        }
      }
      if (best == null) return null;
      return _SnapMatch(best, bestX, bestY, bestDist);
    }

    for (int i = 0; i < n; i++) {
      final p = pts[i];
      if (p.x.abs() > snapBound || p.y.abs() > snapBound) {
        prevRoadId = -1;
        prevSeg = null;
        prevPt = null;
        continue;
      }

      final inDir = i > 0 ? segDir(pts[i - 1], p) : null;
      final outDir = i < n - 1 ? segDir(p, pts[i + 1]) : null;
      if (inDir == null && outDir == null) continue;

      // True corner / turn junction: intersect the incoming & outgoing grey roads cleanly.
      if (inDir != null && outDir != null && (inDir.x * outDir.x + inDir.y * outDir.y) < 0.70) {
        final mIn = bestMatch(p, inDir, useContinuity: true);
        final mOut = bestMatch(p, outDir, useContinuity: false);
        if (mIn != null && mOut != null) {
          final s1 = mIn.seg;
          final s2 = mOut.seg;
          final det = s1.ux * s2.uy - s1.uy * s2.ux;
          if (det.abs() > 0.2) {
            final dx = s2.ax - s1.ax;
            final dy = s2.ay - s1.ay;
            final u = (dx * s2.uy - dy * s2.ux) / det;
            final ix = s1.ax + s1.ux * u;
            final iy = s1.ay + s1.uy * u;
            final dInt = math.sqrt((ix - p.x) * (ix - p.x) + (iy - p.y) * (iy - p.y));
            if (dInt <= _maxRouteSnapMeters) {
              out[i] = _PtM(ix, iy);
              prevRoadId = s2.roadId;
              prevSeg = s2;
              prevPt = out[i];
              continue;
            }
          }
          out[i] = _PtM(mOut.x, mOut.y);
          prevRoadId = mOut.seg.roadId;
          prevSeg = mOut.seg;
          prevPt = out[i];
          continue;
        }
        final fallback = mOut ?? mIn;
        if (fallback != null) {
          out[i] = _PtM(fallback.x, fallback.y);
          prevRoadId = fallback.seg.roadId;
          prevSeg = fallback.seg;
          prevPt = out[i];
        }
        continue;
      }

      // Straight or gentle curve: project cleanly onto the best aligned road segment.
      final avgX = (inDir?.x ?? 0.0) + (outDir?.x ?? 0.0);
      final avgY = (inDir?.y ?? 0.0) + (outDir?.y ?? 0.0);
      final avgLen = math.sqrt(avgX * avgX + avgY * avgY);
      final dir = avgLen > 0.1 ? _PtM(avgX / avgLen, avgY / avgLen) : (outDir ?? inDir!);

      final match = bestMatch(p, dir);
      if (match != null) {
        out[i] = _PtM(match.x, match.y);
        prevRoadId = match.seg.roadId;
        prevSeg = match.seg;
        prevPt = out[i];
      } else {
        prevRoadId = -1;
        prevSeg = null;
        prevPt = null;
      }
    }
    return out;
  }

  static _ClosestRouteSnap? _closestPointOnPolyline(List<_PtM> pts, double px, double py) {
    if (pts.length < 2) return null;
    double bestDist = double.infinity;
    double bestX = px;
    double bestY = py;
    double bestTx = 0.0;
    double bestTy = 1.0;
    int bestSeg = 0;

    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final vx = b.x - a.x;
      final vy = b.y - a.y;
      final len2 = vx * vx + vy * vy;
      if (len2 < 0.001) continue;
      final t = (((px - a.x) * vx + (py - a.y) * vy) / len2).clamp(0.0, 1.0);
      final cx = a.x + t * vx;
      final cy = a.y + t * vy;
      final d = math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
      if (d < bestDist) {
        bestDist = d;
        bestX = cx;
        bestY = cy;
        final len = math.sqrt(len2);
        bestTx = vx / len;
        bestTy = vy / len;
        bestSeg = i;
      }
    }
    if (!bestDist.isFinite) return null;
    return _ClosestRouteSnap(bestX, bestY, bestTx, bestTy, bestDist, bestSeg);
  }

  /// Sample a gently smoothed forward tangent [lookAheadM] meters ahead along the route
  /// so sharp 90° turns rotate straight ahead seamlessly just like Google Maps.
  static (double, double) _lookAheadTangent(
    List<_PtM> pts,
    _ClosestRouteSnap snap,
    double lookAheadM,
  ) {
    if (snap.segIndex >= pts.length - 1) return (snap.tx, snap.ty);
    double remain = lookAheadM;
    double cx = snap.x;
    double cy = snap.y;
    for (int i = snap.segIndex + 1; i < pts.length && remain > 0.0; i++) {
      final dx = pts[i].x - cx;
      final dy = pts[i].y - cy;
      final segLen = math.sqrt(dx * dx + dy * dy);
      if (segLen < 0.1) continue;
      if (segLen >= remain) {
        cx += dx * (remain / segLen);
        cy += dy * (remain / segLen);
        remain = 0.0;
        break;
      }
      cx = pts[i].x;
      cy = pts[i].y;
      remain -= segLen;
    }
    final lx = cx - snap.x;
    final ly = cy - snap.y;
    final l = math.sqrt(lx * lx + ly * ly);
    if (l < 0.5) return (snap.tx, snap.ty);
    return (lx / l, ly / l);
  }

  static double _headingDeltaDeg(double a, double b) {
    final d = ((a - b) % 360.0 + 360.0) % 360.0;
    return d > 180.0 ? 360.0 - d : d;
  }

  /// Anti-aliased black ring on white using the 0..7 greyscale ramp (zero firmware flash needed).
  static void _fillRingAAOnWhite(Uint8List fb, double cx, double cy, double rIn, double rOut) {
    final y0 = (cy - rOut - 1.5).floor().clamp(0, height - 1);
    final y1 = (cy + rOut + 1.5).ceil().clamp(0, height - 1);
    final x0 = (cx - rOut - 1.5).floor().clamp(0, width - 1);
    final x1 = (cx + rOut + 1.5).ceil().clamp(0, width - 1);
    for (int y = y0; y <= y1; y++) {
      final dy = y - cy;
      final dy2 = dy * dy;
      final row = y * width;
      for (int x = x0; x <= x1; x++) {
        final dx = x - cx;
        final d = math.sqrt(dx * dx + dy2);
        final outCov = ((rOut + 0.5 - d)).clamp(0.0, 1.0);
        final inCov = ((d - rIn + 0.5)).clamp(0.0, 1.0);
        final cov = math.min(outCov, inCov);
        if (cov <= 0.05) continue;
        final idx = row + x;
        if (cov >= 0.78) {
          fb[idx] = cBlack;
        } else if (cov >= 0.52) {
          fb[idx] = cRoadMinor;
        } else if (cov >= 0.30) {
          fb[idx] = cMuted;
        } else if (cov >= 0.14) {
          fb[idx] = cRoadMajor;
        } else {
          fb[idx] = cOffWhite;
        }
      }
    }
  }

  /// Symmetric upward navigation chevron defined in floating-point coords around (cx, cy).
  static void _fillChevronF(
    Uint8List fb,
    double cx,
    double cy,
    double halfW,
    double topH,
    double botH,
    double notchYOffset,
    int col,
  ) {
    final y0 = (cy - topH - 1).floor().clamp(0, height - 1);
    final y1 = (cy + botH + 1).ceil().clamp(0, height - 1);
    final x0 = (cx - halfW - 1).floor().clamp(0, width - 1);
    final x1 = (cx + halfW + 1).ceil().clamp(0, width - 1);

    final tipY = cy - topH;
    final wingY = cy + botH;
    final notchY = cy + notchYOffset;

    for (int y = y0; y <= y1; y++) {
      final fy = y.toDouble();
      if (fy < tipY || fy > wingY) continue;
      final tOuter = (fy - tipY) / (wingY - tipY);
      final maxAbsX = tOuter * halfW;
      double minAbsX = -1.0;
      if (fy > notchY) {
        final tInner = (fy - notchY) / (wingY - notchY);
        minAbsX = tInner * halfW;
      }
      final row = y * width;
      for (int x = x0; x <= x1; x++) {
        final absX = (x - cx).abs();
        if (absX <= maxAbsX && absX >= minAbsX) {
          fb[row + x] = col;
        }
      }
    }
  }

  /// Bold maneuver arrow optically centered inside the circular top turn badge (r=14.5).
  static void _drawTurnIconLarge(Uint8List fb, double cx, double cy, TurnKind turn, int col) {
    final icx = cx.round();
    final icy = cy.round();
    switch (turn) {
      case TurnKind.straight:
        _drawCapsuleLine(fb, cx, cy + 7.5, cx, cy - 2.5, 2.2, col, false);
        _fillTriangle(fb, icx, (cy - 9.0).round(), (cx - 6.5).round(), (cy - 1.5).round(),
            (cx + 6.5).round(), (cy - 1.5).round(), col);
        break;
      case TurnKind.left:
        _drawCapsuleLine(fb, cx + 3.5, cy + 6.5, cx + 3.5, cy - 2.5, 2.0, col, false);
        _drawCapsuleLine(fb, cx + 3.5, cy - 2.5, cx - 2.5, cy - 2.5, 2.0, col, false);
        _fillTriangle(fb, (cx - 8.5).round(), (cy - 2.5).round(), (cx - 1.5).round(),
            (cy - 8.5).round(), (cx - 1.5).round(), (cy + 3.5).round(), col);
        break;
      case TurnKind.right:
        _drawCapsuleLine(fb, cx - 3.5, cy + 6.5, cx - 3.5, cy - 2.5, 2.0, col, false);
        _drawCapsuleLine(fb, cx - 3.5, cy - 2.5, cx + 2.5, cy - 2.5, 2.0, col, false);
        _fillTriangle(fb, (cx + 8.5).round(), (cy - 2.5).round(), (cx + 1.5).round(),
            (cy - 8.5).round(), (cx + 1.5).round(), (cy + 3.5).round(), col);
        break;
      case TurnKind.slightLeft:
        _drawCapsuleLine(fb, cx + 2.5, cy + 7.0, cx + 2.5, cy + 1.0, 2.0, col, false);
        _drawCapsuleLine(fb, cx + 2.5, cy + 1.0, cx - 3.0, cy - 4.5, 2.0, col, false);
        _fillTriangle(fb, (cx - 7.5).round(), (cy - 8.5).round(), (cx - 7.5).round(),
            (cy + 0.5).round(), (cx + 1.5).round(), (cy - 7.5).round(), col);
        break;
      case TurnKind.slightRight:
        _drawCapsuleLine(fb, cx - 2.5, cy + 7.0, cx - 2.5, cy + 1.0, 2.0, col, false);
        _drawCapsuleLine(fb, cx - 2.5, cy + 1.0, cx + 3.0, cy - 4.5, 2.0, col, false);
        _fillTriangle(fb, (cx + 7.5).round(), (cy - 8.5).round(), (cx + 7.5).round(),
            (cy + 0.5).round(), (cx - 1.5).round(), (cy - 7.5).round(), col);
        break;
      case TurnKind.uturn:
        _drawCapsuleLine(fb, cx + 4.0, cy + 6.5, cx + 4.0, cy - 3.5, 1.9, col, false);
        _drawCapsuleLine(fb, cx + 4.0, cy - 3.5, cx - 3.0, cy - 3.5, 1.9, col, false);
        _drawCapsuleLine(fb, cx - 3.0, cy - 3.5, cx - 3.0, cy + 2.5, 1.9, col, false);
        _fillTriangle(fb, (cx - 3.0).round(), (cy + 8.0).round(), (cx - 8.5).round(),
            (cy + 1.0).round(), (cx + 2.5).round(), (cy + 1.0).round(), col);
        break;
      case TurnKind.arrive:
        _fillCircle(fb, icx, icy, 7, cWhite);
        _fillCircle(fb, icx, icy, 3, cGreen);
        break;
    }
  }
}

class _PtM {
  final double x;
  final double y;

  const _PtM(this.x, this.y);
}

class _RoadSegM {
  final double ax;
  final double ay;
  final double bx;
  final double by;
  final double ux;
  final double uy;
  final double len;
  final int rank;
  final int roadId;

  const _RoadSegM({
    required this.ax,
    required this.ay,
    required this.bx,
    required this.by,
    required this.ux,
    required this.uy,
    required this.len,
    required this.rank,
    required this.roadId,
  });
}

class _ExpandedRoute {
  final List<_PtM> points;
  final List<TrafficLevel> traffic;

  const _ExpandedRoute(this.points, this.traffic);
}

class _SnapMatch {
  final _RoadSegM seg;
  final double x;
  final double y;
  final double dist;

  const _SnapMatch(this.seg, this.x, this.y, this.dist);
}

class _ClosestRouteSnap {
  final double x;
  final double y;
  final double tx;
  final double ty;
  final double dist;
  final int segIndex;

  const _ClosestRouteSnap(this.x, this.y, this.tx, this.ty, this.dist, this.segIndex);
}
