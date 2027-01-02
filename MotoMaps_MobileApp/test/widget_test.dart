import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:motomaps_mobile/main.dart';
import 'package:motomaps_mobile/models/nav_models.dart';
import 'package:motomaps_mobile/services/map_frame_encoder.dart';
import 'package:motomaps_mobile/services/map_link_parser.dart';
import 'package:motomaps_mobile/services/mvt_road_decoder.dart';
import 'package:motomaps_mobile/services/road_tile_service.dart';
import 'package:motomaps_mobile/services/routing_service.dart';
import 'package:motomaps_mobile/services/usage_tracker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Google polyline decoder and traffic interval parser work accurately', () {
    // Standard Google sample polyline: (38.5,-120.2), (40.7,-120.95), (43.252,-126.453)
    final pts = RoutingService.decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    expect(pts.length, 3);
    expect(pts[0].lat, closeTo(38.5, 0.001));
    expect(pts[0].lon, closeTo(-120.2, 0.001));
    expect(pts[2].lat, closeTo(43.252, 0.001));
    expect(pts[2].lon, closeTo(-126.453, 0.001));

    final levels = RoutingService.parseSpeedReadingIntervals([
      {'startPolylinePointIndex': 0, 'endPolylinePointIndex': 2, 'speed': 'NORMAL'},
      {'startPolylinePointIndex': 2, 'endPolylinePointIndex': 4, 'speed': 'SLOW'},
      {'startPolylinePointIndex': 4, 'endPolylinePointIndex': 6, 'speed': 'TRAFFIC_JAM'},
    ], 6);
    expect(levels, [
      TrafficLevel.free,
      TrafficLevel.free,
      TrafficLevel.slow,
      TrafficLevel.slow,
      TrafficLevel.heavy,
      TrafficLevel.heavy,
    ]);

    // Omitted endPolylinePointIndex must NOT paint the entire rest of the route red.
    final safeLevels = RoutingService.parseSpeedReadingIntervals([
      {'startPolylinePointIndex': 2, 'speed': 'TRAFFIC_JAM'},
    ], 5);
    expect(safeLevels, List<TrafficLevel>.filled(5, TrafficLevel.free));
  });

  test('RLE16 encoder round-trips 240x240 frame with exact pixel count', () {
    const state = TftFrameState(
      riderPosition: GeoPoint(12.9784, 77.6408),
      headingDeg: 0,
      pxPerMeter: 0.72,
      route: null,
      nextTurn: TurnKind.straight,
      nextTurnMeters: 0,
      streetName: 'READY',
      remainingMeters: 0,
      remainingSeconds: 0,
      speedKmh: 0,
      progress: 0,
      inHeavyTraffic: false,
      rerouting: false,
      arrived: false,
      simulated: false,
      animTick: 0,
    );

    final encoded = MapFrameEncoder.renderAndEncode(state);
    expect(encoded.indices.length, MapFrameEncoder.pixelCount);
    expect(encoded.rleBytes.length, lessThan(10000));

    // Decode using exact same logic as ESP32 ble_nav_decode_rle16()
    final decoded = <int>[];
    int i = 0;
    while (i < encoded.rleBytes.length) {
      final b = encoded.rleBytes[i++];
      final cnt = b >> 4;
      final col = b & 0x0F;
      final run = cnt == 0 ? 16 + encoded.rleBytes[i++] : cnt;
      for (int k = 0; k < run; k++) {
        decoded.add(col);
      }
    }

    expect(decoded.length, MapFrameEncoder.pixelCount);
    expect(decoded, orderedEquals(encoded.indices));
  });

  test('Road tile overlay renders surrounding streets and compresses cleanly', () {
    const pos = GeoPoint(12.9784, 77.6408);
    const ppm = 0.72;
    final z = RoadTileService.pickZoom(pos.lat, ppm);
    final (wx, wy) = RoadTileService.latLonToWorldPx(pos.lat, pos.lon, z);
    final tx = wx.floor() >> 8;
    final ty = wy.floor() >> 8;

    // Synthetic tile with bright major road crosshairs passing directly through rider
    final lum = Uint8List(256 * 256)..fillRange(0, 256 * 256, 36);
    final rx = wx.floor() & 0xFF;
    final ry = wy.floor() & 0xFF;
    for (int i = 0; i < 256; i++) {
      lum[ry * 256 + i] = 170;
      lum[i * 256 + rx] = 170;
    }

    final snapshot = RoadTileSnapshot(
      zoom: z,
      tiles: {
        RoadTileService.tileKey(z, tx, ty):
            DecodedRoadTile(z: z, x: tx, y: ty, lum: lum),
      },
    );

    const state = TftFrameState(
      riderPosition: pos,
      headingDeg: 0,
      pxPerMeter: ppm,
      route: null,
      nextTurn: TurnKind.straight,
      nextTurnMeters: 0,
      streetName: 'READY',
      remainingMeters: 0,
      remainingSeconds: 0,
      speedKmh: 0,
      progress: 0,
      inHeavyTraffic: false,
      rerouting: false,
      arrived: false,
      simulated: false,
      animTick: 0,
    );

    final encoded = MapFrameEncoder.renderAndEncode(state, roadTiles: snapshot);
    expect(encoded.indices.contains(MapFrameEncoder.cMuted), isTrue);
    expect(encoded.indices.contains(MapFrameEncoder.cWhite), isTrue);
    expect(encoded.rleBytes.length, lessThan(12000));
  });

  test('MVT vector road decoder & renderer draw straight roads cleanly', () {
    // Build a minimal valid MVT protobuf containing one primary LineString in "transportation".
    List<int> varint(int v) {
      final out = <int>[];
      var x = v;
      while (x >= 0x80) {
        out.add((x & 0x7F) | 0x80);
        x >>= 7;
      }
      out.add(x);
      return out;
    }

    int zz(int v) => (v << 1) ^ (v >> 31);
    List<int> fieldBytes(int field, List<int> data) =>
        [...varint((field << 3) | 2), ...varint(data.length), ...data];
    List<int> fieldVarint(int field, int v) =>
        [...varint((field << 3) | 0), ...varint(v)];

    final tags = [...varint(0), ...varint(0)]; // class="primary"
    final geom = [
      ...varint((1 << 3) | 1), ...varint(zz(1024)), ...varint(zz(1024)), // MoveTo(1024,1024)
      ...varint((1 << 3) | 2), ...varint(zz(2048)), ...varint(zz(0)),    // LineTo(+2048, 0)
    ];
    final feat = [
      ...fieldBytes(2, tags),
      ...fieldVarint(3, 2), // LineString
      ...fieldBytes(4, geom),
    ];
    final layer = [
      ...fieldBytes(1, 'transportation'.codeUnits),
      ...fieldBytes(2, feat),
      ...fieldBytes(3, 'class'.codeUnits),
      ...fieldBytes(4, fieldBytes(1, 'primary'.codeUnits)),
      ...fieldVarint(5, 4096),
    ];
    final pbf = Uint8List.fromList(fieldBytes(3, layer));

    final decoded = MvtRoadDecoder.decodeTransportation(pbf);
    expect(decoded, isNotNull);
    expect(decoded!.extent, 4096);
    expect(decoded.roads.length, 1);
    expect(decoded.roads.first.rank, 3);

    const pos = GeoPoint(12.9784, 77.6408);
    const z = 14;
    final (wx, wy) = RoadTileService.latLonToWorldPx(pos.lat, pos.lon, z);
    final tx = wx.floor() >> 8;
    final ty = wy.floor() >> 8;
    final snapshot = RoadTileSnapshot(
      zoom: z,
      tiles: {
        RoadTileService.tileKey(z, tx, ty):
            DecodedRoadTile(z: z, x: tx, y: ty, vectorRoads: decoded),
      },
    );
    const state = TftFrameState(
      riderPosition: pos,
      headingDeg: 0,
      pxPerMeter: 0.72,
      route: null,
      nextTurn: TurnKind.straight,
      nextTurnMeters: 0,
      streetName: 'READY',
      remainingMeters: 0,
      remainingSeconds: 0,
      speedKmh: 0,
      progress: 0,
      inHeavyTraffic: false,
      rerouting: false,
      arrived: false,
      simulated: false,
      animTick: 0,
    );
    final encoded = MapFrameEncoder.renderAndEncode(state, roadTiles: snapshot);
    expect(encoded.indices.contains(MapFrameEncoder.cMuted), isTrue);
    expect(encoded.rleBytes.length, lessThan(10000));
  });

  test('White junction turn arrows render only on true turns', () {
    const start = GeoPoint(12.9780, 77.6400);
    const turnPt = GeoPoint(12.9785, 77.6400); // ~55m north
    const end = GeoPoint(12.9785, 77.6393); // ~76m west (sharp left turn)

    ActiveRoute buildRoute(TurnKind turn) => ActiveRoute(
          destinationName: 'Test Dest',
          origin: start,
          destination: end,
          points: const [start, turnPt, end],
          segmentTraffic: const [TrafficLevel.free, TrafficLevel.free],
          steps: [
            RouteStep(
              location: start,
              turn: TurnKind.straight,
              streetName: 'START',
              distanceMeters: 55,
              durationSeconds: 10,
            ),
            RouteStep(
              location: turnPt,
              turn: turn,
              streetName: 'LEFT RD',
              distanceMeters: 76,
              durationSeconds: 15,
            ),
          ],
          surroundingRoads: const [],
          totalDistanceMeters: 131,
          totalDurationSeconds: 25,
        );

    TftFrameState frameFor(ActiveRoute route) => TftFrameState(
          riderPosition: start,
          headingDeg: 0,
          pxPerMeter: 0.72,
          route: route,
          nextTurn: TurnKind.left,
          nextTurnMeters: 55,
          streetName: 'LEFT RD',
          remainingMeters: 131,
          remainingSeconds: 25,
          speedKmh: 20,
          progress: 0.1,
          inHeavyTraffic: false,
          rerouting: false,
          arrived: false,
          simulated: false,
          animTick: 0,
        );

    int countTurnArrowOutlineInMapArea(Uint8List indices) {
      int count = 0;
      // Check black rim around the white turn dot at the junction on white day-mode background
      for (int y = 80; y <= 130; y++) {
        for (int x = 60; x <= 140; x++) {
          if (indices[y * 240 + x] == MapFrameEncoder.cBlack) count++;
        }
      }
      return count;
    }

    final withTurn = MapFrameEncoder.renderAndEncode(frameFor(buildRoute(TurnKind.left)));
    final straightOnly = MapFrameEncoder.renderAndEncode(frameFor(buildRoute(TurnKind.straight)));
    final slightOnly = MapFrameEncoder.renderAndEncode(frameFor(buildRoute(TurnKind.slightLeft)));
    expect(
      countTurnArrowOutlineInMapArea(withTurn.indices),
      greaterThan(countTurnArrowOutlineInMapArea(straightOnly.indices) + 15),
    );
    // Gentle / slight turns never show a white junction arrow.
    expect(
      countTurnArrowOutlineInMapArea(slightOnly.indices),
      equals(countTurnArrowOutlineInMapArea(straightOnly.indices)),
    );

    // Rerouting hides white turn arrows so stale guidance is never shown.
    final reroutingFrame = TftFrameState(
      riderPosition: start,
      headingDeg: 0,
      pxPerMeter: 0.72,
      route: buildRoute(TurnKind.left),
      nextTurn: TurnKind.left,
      nextTurnMeters: 55,
      streetName: 'LEFT RD',
      remainingMeters: 131,
      remainingSeconds: 25,
      speedKmh: 20,
      progress: 0.1,
      inHeavyTraffic: false,
      rerouting: true,
      arrived: false,
      simulated: false,
      animTick: 0,
    );
    final whileRerouting = MapFrameEncoder.renderAndEncode(reroutingFrame);
    expect(
      countTurnArrowOutlineInMapArea(whileRerouting.indices),
      equals(countTurnArrowOutlineInMapArea(straightOnly.indices)),
    );

    // Gentle bend (~25 deg) even if tagged LEFT must NOT get a white arrow.
    const gentleEnd = GeoPoint(12.9790, 77.6398); // ~55m N, ~22m W (~22 deg bend)
    final gentleRoute = ActiveRoute(
      destinationName: 'Gentle Bend',
      origin: start,
      destination: gentleEnd,
      points: const [start, turnPt, gentleEnd],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free],
      steps: const [
        RouteStep(location: start, turn: TurnKind.straight, streetName: 'START', distanceMeters: 55, durationSeconds: 10),
        RouteStep(location: turnPt, turn: TurnKind.left, streetName: 'CURVE', distanceMeters: 60, durationSeconds: 10),
      ],
      surroundingRoads: const [],
      totalDistanceMeters: 115,
      totalDurationSeconds: 20,
    );
    final gentleStraight = ActiveRoute(
      destinationName: 'Gentle Bend',
      origin: start,
      destination: gentleEnd,
      points: const [start, turnPt, gentleEnd],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free],
      steps: const [
        RouteStep(location: start, turn: TurnKind.straight, streetName: 'START', distanceMeters: 55, durationSeconds: 10),
        RouteStep(location: turnPt, turn: TurnKind.straight, streetName: 'CURVE', distanceMeters: 60, durationSeconds: 10),
      ],
      surroundingRoads: const [],
      totalDistanceMeters: 115,
      totalDurationSeconds: 20,
    );
    final gentleEnc = MapFrameEncoder.renderAndEncode(frameFor(gentleRoute));
    final gentleStraightEnc = MapFrameEncoder.renderAndEncode(frameFor(gentleStraight));
    expect(
      countTurnArrowOutlineInMapArea(gentleEnc.indices),
      equals(countTurnArrowOutlineInMapArea(gentleStraightEnc.indices)),
    );

    // Serious-turn predicate & cleaner maneuver parsing
    expect(MapFrameEncoder.isSeriousTurn(TurnKind.left, 49), isFalse);
    expect(MapFrameEncoder.isSeriousTurn(TurnKind.left, 50), isTrue);
    expect(MapFrameEncoder.isSeriousTurn(TurnKind.slightRight, 90), isFalse);
    expect(MapFrameEncoder.isSeriousTurn(TurnKind.uturn, 90), isFalse);
    expect(MapFrameEncoder.isSeriousTurn(TurnKind.uturn, 140), isTrue);
    expect(RoutingService.parseGoogleTurn('KEEP_LEFT'), TurnKind.slightLeft);
    expect(RoutingService.parseGoogleTurn('RAMP_RIGHT'), TurnKind.slightRight);
    expect(RoutingService.parseGoogleTurn('MERGE'), TurnKind.straight);
    expect(RoutingService.parseGoogleTurn('TURN_LEFT'), TurnKind.left);
    expect(RoutingService.parseOsrmTurn('continue', 'left'), TurnKind.slightLeft);
    expect(RoutingService.parseOsrmTurn('fork', 'right'), TurnKind.slightRight);
    expect(RoutingService.parseOsrmTurn('turn', 'left'), TurnKind.left);
  });

  test('MapLinkParser extracts destinations from geo, navigation, Google Maps & shared text', () {
    final geo = MapLinkParser.parse('geo:0,0?q=12.9756,77.6066(MG+Road)');
    expect(geo?.location?.lat, closeTo(12.9756, 0.0001));
    expect(geo?.location?.lon, closeTo(77.6066, 0.0001));
    expect(geo?.label, 'MG Road');

    final nav = MapLinkParser.parse('google.navigation:q=12.9352,77.6245&mode=d');
    expect(nav?.location?.lat, closeTo(12.9352, 0.0001));
    expect(nav?.location?.lon, closeTo(77.6245, 0.0001));

    final dir = MapLinkParser.parse(
      'https://www.google.com/maps/dir/?api=1&destination=12.9784,77.6408',
    );
    expect(dir?.location?.lat, closeTo(12.9784, 0.0001));
    expect(dir?.location?.lon, closeTo(77.6408, 0.0001));

    final placePin = MapLinkParser.parse(
      'https://www.google.com/maps/place/Cubbon+Park/@12.9700,77.5900,15z/data=!3d12.9764!4d77.5929',
    );
    expect(placePin?.location?.lat, closeTo(12.9764, 0.0001)); // prefers exact !3d!4d pin
    expect(placePin?.location?.lon, closeTo(77.5929, 0.0001));
    expect(placePin?.label, 'Cubbon Park');

    final shared = MapLinkParser.parse('Customer Drop\nhttps://maps.google.com/?q=Indiranagar+Bangalore');
    expect(shared?.query, 'Indiranagar Bangalore');
    expect(shared?.location, isNull);

    final custom = MapLinkParser.parse('motomaps://route?lat=12.9698&lng=77.7499&name=Whitefield');
    expect(custom?.location?.lat, closeTo(12.9698, 0.0001));
    expect(custom?.label, 'Whitefield');

    final searchPath = MapLinkParser.parse('https://www.google.com/maps/search/Koramangala+Bangalore');
    expect(searchPath?.query, 'Koramangala Bangalore');

    final dirPath = MapLinkParser.parse('https://www.google.com/maps/dir/Current+Location/12.9352,77.6245');
    expect(dirPath?.location?.lat, closeTo(12.9352, 0.0001));
    expect(dirPath?.location?.lon, closeTo(77.6245, 0.0001));

    final consentWrapped = MapLinkParser.parse(
      'https://consent.google.com/m?continue=https%3A%2F%2Fwww.google.com%2Fmaps%2Fplace%2FHSR%2BLayout%2F%4012.9121%2C77.6446%2C15z',
    );
    expect(consentWrapped?.location?.lat, closeTo(12.9121, 0.0001));
    expect(consentWrapped?.location?.lon, closeTo(77.6446, 0.0001));

    final dms = MapLinkParser.parse(
      '''https://www.google.com/maps/place/12%C2%B058'42.2%22N+77%C2%B038'26.9%22E''',
    );
    expect(dms?.location?.lat, closeTo(12.9784, 0.001));
    expect(dms?.location?.lon, closeTo(77.6408, 0.001));

    final trailingPunct = MapLinkParser.parse('Drop here: (https://maps.google.com/?q=12.9716,77.5946).');
    expect(trailingPunct?.location?.lat, closeTo(12.9716, 0.0001));

    final rawMalformedGeo = MapLinkParser.parse('geo:12.9716,77.5946?q=100%25+Pure+Shop');
    expect(rawMalformedGeo?.location?.lat, closeTo(12.9716, 0.0001));
  });

  testWidgets('MotoMapsApp shows splash logo then opens HomeScreen', (WidgetTester tester) async {
    await tester.pumpWidget(const MotoMapsApp());
    expect(find.text('MotoMaps'), findsOneWidget);
    expect(find.text('Handlebar Navigation'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1750));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('MotoMaps'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });

  test('Route snaps onto offset grey MVT road, puck snaps onto route, and puck is oversized', () {
    const pos = GeoPoint(12.9784, 77.6408);
    const z = 14;
    const ppm = 1.5;
    final (rwx, rwy) = RoadTileService.latLonToWorldPx(pos.lat, pos.lon, z);
    final mpp = RoadTileService.metersPerTilePx(pos.lat, z);
    final tx = rwx.floor() >> 8;
    final ty = rwy.floor() >> 8;

    // Build a straight north-south primary road passing directly through `pos` in tile coords.
    final rxUnit = ((rwx - tx * 256.0) / 256.0 * 4096.0).round();
    final ryUnit = ((rwy - ty * 256.0) / 256.0 * 4096.0).round();
    final road = DecodedVectorRoads(
      extent: 4096,
      roads: [
        VectorRoad(
          rank: 3,
          xy: Int16List.fromList([
            rxUnit, ryUnit + 600,
            rxUnit, ryUnit - 600,
          ]),
        ),
        // Cross street 100m north (sharp left turn target)
        VectorRoad(
          rank: 2,
          xy: Int16List.fromList([
            rxUnit + 500, ryUnit - (100.0 / (mpp * 256.0 / 4096.0)).round(),
            rxUnit - 500, ryUnit - (100.0 / (mpp * 256.0 / 4096.0)).round(),
          ]),
        ),
      ],
    );
    final snapshot = RoadTileSnapshot(
      zoom: z,
      tiles: {
        RoadTileService.tileKey(z, tx, ty):
            DecodedRoadTile(z: z, x: tx, y: ty, vectorRoads: road),
      },
    );

    // Simulate a Google-vs-OSM offset route (+8m east of the grey road) AND rider +12m west!
    final mPerDegLon = 111320.0 * 0.9744;
    const mPerDegLat = 111320.0;
    final routeStart = GeoPoint(pos.lat - 120.0 / mPerDegLat, pos.lon + 8.0 / mPerDegLon);
    final routeTurn = GeoPoint(pos.lat + 100.0 / mPerDegLat, pos.lon + 8.0 / mPerDegLon);
    final routeEnd = GeoPoint(pos.lat + 100.0 / mPerDegLat, pos.lon - 120.0 / mPerDegLon);
    final offGpsRider = GeoPoint(pos.lat, pos.lon - 12.0 / mPerDegLon);

    final route = ActiveRoute(
      destinationName: 'Snap Test',
      origin: routeStart,
      destination: routeEnd,
      points: [routeStart, routeTurn, routeEnd],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free],
      steps: [
        RouteStep(
          location: routeStart,
          turn: TurnKind.straight,
          streetName: 'START',
          distanceMeters: 220,
          durationSeconds: 30,
        ),
        RouteStep(
          location: routeTurn,
          turn: TurnKind.left,
          streetName: 'LEFT',
          distanceMeters: 128,
          durationSeconds: 20,
        ),
      ],
      surroundingRoads: const [],
      totalDistanceMeters: 348,
      totalDurationSeconds: 50,
    );

    final state = TftFrameState(
      riderPosition: offGpsRider,
      headingDeg: 14, // slight compass wobble while stationary
      pxPerMeter: ppm,
      route: route,
      nextTurn: TurnKind.left,
      nextTurnMeters: 100,
      streetName: 'LEFT',
      remainingMeters: 348,
      remainingSeconds: 50,
      speedKmh: 0,
      progress: 0.25,
      inHeavyTraffic: false,
      rerouting: false,
      arrived: false,
      simulated: false,
      animTick: 0,
    );

    final encoded = MapFrameEncoder.renderAndEncode(state, roadTiles: snapshot);
    final fb = encoded.indices;

    // 1. Just ahead of the big puck (y=90, excluding outer progress ring), the blue route
    // centerline must sit dead-center at x≈119..120.
    final blueXs = <int>[];
    for (int x = 30; x <= 210; x++) {
      if (fb[90 * 240 + x] == MapFrameEncoder.cBlue) blueXs.add(x);
    }
    expect(blueXs, isNotEmpty);
    final blueCenterX = (blueXs.first + blueXs.last) / 2.0;
    expect(blueCenterX, closeTo(119.5, 1.0));

    // 2. No stray parallel grey road line should be visible alongside the blue route at y=90!
    for (int x = 90; x <= 150; x++) {
      if ((x - blueCenterX).abs() > 7.5) {
        expect(
          fb[90 * 240 + x],
          isNot(MapFrameEncoder.cMuted),
          reason: 'Stray parallel grey road detected at x=$x next to blue center $blueCenterX',
        );
      }
    }

    // 3. No blue route tail should extend behind the puck (y=185, x=50..190),
    // and the already-covered track directly behind the puck IS drawn in muted GREY (cMuted).
    final behindGreyXs = <int>[];
    for (int x = 50; x <= 190; x++) {
      final px = fb[185 * 240 + x];
      expect(
        px,
        isNot(MapFrameEncoder.cBlue),
        reason: 'Unexpected blue route tail behind puck at x=$x',
      );
      if (px == MapFrameEncoder.cMuted) behindGreyXs.add(x);
    }
    expect(behindGreyXs, isNotEmpty, reason: 'Covered track behind puck should render in grey');
    final avgGreyX = behindGreyXs.reduce((a, b) => a + b) / behindGreyXs.length;
    expect(avgGreyX, closeTo(119.5, 2.0));

    // 4. Oversized navigation arrow inside puck ring (y=120..150, x=104..136) has >175 blue pixels.
    int arrowBluePx = 0;
    for (int y = 120; y <= 150; y++) {
      for (int x = 104; x <= 136; x++) {
        if (fb[y * 240 + x] == MapFrameEncoder.cBlue) arrowBluePx++;
      }
    }
    expect(arrowBluePx, greaterThan(175));
  });

  test('After a 90-degree left turn, lagged GPS heading immediately aligns straight ahead', () {
    const start = GeoPoint(12.9780, 77.6400);
    const turn = GeoPoint(12.9788, 77.6400); // ~89m north
    const west = GeoPoint(12.9788, 77.6382); // ~195m west (left turn = 270 deg)
    // Rider already turned left onto the westbound segment (~50m west of corner),
    // moving at 14 km/h, while phone GPS heading is STILL stale North (0 deg)!
    const afterLeftPos = GeoPoint(12.97884, 77.63954);

    final route = ActiveRoute(
      destinationName: 'Turn Lock',
      origin: start,
      destination: west,
      points: const [start, turn, west],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free],
      steps: const [
        RouteStep(location: start, turn: TurnKind.straight, streetName: 'S', distanceMeters: 89, durationSeconds: 15),
        RouteStep(location: turn, turn: TurnKind.left, streetName: 'W', distanceMeters: 195, durationSeconds: 25),
      ],
      surroundingRoads: const [],
      totalDistanceMeters: 284,
      totalDurationSeconds: 40,
    );

    final enc = MapFrameEncoder.renderAndEncode(
      TftFrameState(
        riderPosition: afterLeftPos,
        headingDeg: 0, // stale pre-turn North heading!
        pxPerMeter: 1.0,
        route: route,
        nextTurn: TurnKind.arrive,
        nextTurnMeters: 140,
        streetName: 'W',
        remainingMeters: 140,
        remainingSeconds: 20,
        speedKmh: 14, // moving!
        progress: 0.5,
        inHeavyTraffic: false,
        rerouting: false,
        arrived: false,
        simulated: false,
        animTick: 0,
      ),
    );

    // Westbound route MUST immediately rotate straight UP (x≈119.5 at y=85), NOT shoot off to the left!
    final blueXs = <int>[];
    for (int x = 30; x <= 210; x++) {
      if (enc.indices[85 * 240 + x] == MapFrameEncoder.cBlue) blueXs.add(x);
    }
    expect(blueXs, isNotEmpty);
    final center = (blueXs.first + blueXs.last) / 2.0;
    expect(center, closeTo(119.5, 1.0));
  });

  test('Dynamic auto-zoom zooms tightly on straights and frames turns within 300 m', () {
    // 1. No turn within 300 m at slow city speed -> tight ~25 m radius (~4.72 px/m).
    final cruiseSlow = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.left,
      nextTurnMeters: 600,
      remainingMeters: 1500,
      speedKmh: 18,
      arrived: false,
    );
    expect(118.0 / cruiseSlow, closeTo(25.0, 0.5));

    // 2. Fast cruising (55+ km/h) relaxes smoothly to ~35 m radius.
    final cruiseFast = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.straight,
      nextTurnMeters: 800,
      remainingMeters: 2200,
      speedKmh: 60,
      arrived: false,
    );
    expect(118.0 / cruiseFast, closeTo(35.0, 0.5));

    // 3. Turn exactly 300 m away -> placed ~62 px ahead of puck (clear below taller top turn badge).
    final turn300 = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.left,
      nextTurnMeters: 300,
      remainingMeters: 900,
      speedKmh: 35,
      arrived: false,
    );
    expect(300.0 * turn300, closeTo(62.0, 1.0));

    // 4. Turn 60 m away -> tight junction view (~1.03 px/m).
    final turn60 = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.right,
      nextTurnMeters: 60,
      remainingMeters: 400,
      speedKmh: 20,
      arrived: false,
    );
    expect(turn60, closeTo(62.0 / 60.0, 0.05));

    // 5. Turn 15 m away (with destination still > 80 m away) -> frames junction cleanly (~4.13 px/m).
    final turn15 = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.left,
      nextTurnMeters: 15,
      remainingMeters: 200,
      speedKmh: 12,
      arrived: false,
    );
    expect(turn15, closeTo(62.0 / 15.0, 0.05));
    expect(turn15, lessThanOrEqualTo(MapFrameEncoder.maxZoomPpm));

    // 6. Final house-drop approach (<= 80 m) ramps tightly up to exact 10 m radius (11.8 px/m).
    final house50 = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.arrive,
      nextTurnMeters: 50,
      remainingMeters: 50,
      speedKmh: 10,
      arrived: false,
    );
    final house15 = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.arrive,
      nextTurnMeters: 15,
      remainingMeters: 15,
      speedKmh: 6,
      arrived: false,
    );
    final arrivedZoom = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: TurnKind.arrive,
      nextTurnMeters: 0,
      remainingMeters: 0,
      speedKmh: 0,
      arrived: true,
    );
    expect(house50, greaterThan(62.0 / 50.0));
    expect(house15, closeTo(MapFrameEncoder.maxZoomPpm, 0.01));
    expect(118.0 / house15, closeTo(10.0, 0.1));
    expect(arrivedZoom, closeTo(11.0, 0.1));
  });

  test('Arrival triggers at <= 18 m so final house approach stays active until doorstep', () {
    const start = GeoPoint(12.9780, 77.6400);
    const dest = GeoPoint(12.9789, 77.6400); // ~100 m north
    final route = ActiveRoute(
      destinationName: 'House 42',
      origin: start,
      destination: dest,
      points: const [start, dest],
      segmentTraffic: const [TrafficLevel.free],
      steps: const [],
      surroundingRoads: const [],
      totalDistanceMeters: 100,
      totalDurationSeconds: 20,
    );
    final routing = RoutingService();
    // ~25 m south of dest -> not arrived yet (still in house-level zoom window).
    final prog25 = routing.computeProgress(route, const GeoPoint(12.978675, 77.6400));
    expect(prog25.arrived, isFalse);
    // ~11 m south of dest -> arrived!
    final prog11 = routing.computeProgress(route, const GeoPoint(12.9788, 77.6400));
    expect(prog11.arrived, isTrue);
  });

  test('Clock arrival time formats cleanly and renders inside the compact TFT pill', () {
    final now = DateTime(2026, 12, 25, 19, 37);
    expect(MapFrameEncoder.formatClockEta(12 * 60, now: now), '7:49 PM');
    expect(MapFrameEncoder.formatClockEta(12 * 60, now: now, short: true), '7:49');
    expect(MapFrameEncoder.formatClockEta(5 * 3600, now: now), '12:37 AM');
    expect(MapFrameEncoder.formatClockEta(0, now: now), '7:37 PM');

    const start = GeoPoint(12.9780, 77.6400);
    const end = GeoPoint(12.9850, 77.6400);
    final route = ActiveRoute(
      destinationName: 'ETA Test',
      origin: start,
      destination: end,
      points: const [start, end],
      segmentTraffic: const [TrafficLevel.free],
      steps: const [],
      surroundingRoads: const [],
      totalDistanceMeters: 1200,
      totalDurationSeconds: 720,
    );
    final enc = MapFrameEncoder.renderAndEncode(
      TftFrameState(
        riderPosition: start,
        headingDeg: 0,
        pxPerMeter: 1.0,
        route: route,
        nextTurn: TurnKind.arrive,
        nextTurnMeters: 1200,
        streetName: 'ETA',
        remainingMeters: 1200,
        remainingSeconds: 720,
        speedKmh: 20,
        progress: 0.2,
        inHeavyTraffic: false,
        rerouting: false,
        arrived: false,
        simulated: false,
        showTripSummary: true,
        arrivalTimeText: '7:49',
        animTick: 0,
      ),
    );
    // Centered ETA-only text in blue sits inside the scale-2 bottom pill (x=92..148, y=196..212)
    // and remains visible even when showTripSummary is false.
    int etaBluePx = 0;
    for (int y = 196; y <= 212; y++) {
      for (int x = 92; x <= 148; x++) {
        if (enc.indices[y * 240 + x] == MapFrameEncoder.cBlue) etaBluePx++;
      }
    }
    expect(etaBluePx, greaterThan(60));

    final alwaysOnEnc = MapFrameEncoder.renderAndEncode(
      TftFrameState(
        riderPosition: start,
        headingDeg: 0,
        pxPerMeter: 1.0,
        route: route,
        nextTurn: TurnKind.arrive,
        nextTurnMeters: 1200,
        streetName: 'ETA',
        remainingMeters: 1200,
        remainingSeconds: 720,
        speedKmh: 20,
        progress: 0.2,
        inHeavyTraffic: false,
        rerouting: false,
        arrived: false,
        simulated: false,
        showTripSummary: false,
        arrivalTimeText: '7:49',
        animTick: 0,
      ),
    );
    int alwaysEtaBluePx = 0;
    for (int y = 196; y <= 212; y++) {
      for (int x = 92; x <= 148; x++) {
        if (alwaysOnEnc.indices[y * 240 + x] == MapFrameEncoder.cBlue) alwaysEtaBluePx++;
      }
    }
    expect(alwaysEtaBluePx, equals(etaBluePx));
  });

  test('UsageTracker logs per-trip estimated mAh and monthly Google API remaining calls', () async {
    SharedPreferences.setMockInitialValues({});
    final tracker = UsageTracker();
    await tracker.load();

    // Default India free-tier caps (70k / 70k / 35k)
    expect(tracker.remainingCount(GoogleApiSku.autocomplete), 70000);
    expect(tracker.remainingCount(GoogleApiSku.placeDetails), 70000);
    expect(tracker.remainingCount(GoogleApiSku.computeRoutesPro), 35000);

    await tracker.recordApiCall(GoogleApiSku.autocomplete, now: DateTime(2026, 12, 25));
    await tracker.recordApiCall(GoogleApiSku.placeDetails, now: DateTime(2026, 12, 25));
    await tracker.recordApiCall(GoogleApiSku.computeRoutesPro, now: DateTime(2026, 12, 25));
    await tracker.recordApiCall(GoogleApiSku.computeRoutesPro, now: DateTime(2026, 12, 25));

    expect(tracker.remainingCount(GoogleApiSku.autocomplete), 69999);
    expect(tracker.remainingCount(GoogleApiSku.placeDetails), 69999);
    expect(tracker.remainingCount(GoogleApiSku.computeRoutesPro), 34998);

    // Switching to Global updates remaining limits against 10k / 10k / 5k
    await tracker.setIndiaBilling(false);
    expect(tracker.remainingCount(GoogleApiSku.autocomplete), 9999);
    expect(tracker.remainingCount(GoogleApiSku.computeRoutesPro), 4998);

    // Month rollover resets usage automatically
    await tracker.recordApiCall(GoogleApiSku.autocomplete, now: DateTime(2027, 1, 1));
    expect(tracker.usedCount(GoogleApiSku.autocomplete), 1);
    expect(tracker.usedCount(GoogleApiSku.computeRoutesPro), 0);

    // 30-minute ride at default 165 mA (+ BLE burst allowance) ≈ 83–90 mAh
    final t0 = DateTime(2026, 12, 25, 19, 0);
    tracker.startTrip('Indiranagar', startedAt: t0);
    for (int i = 0; i < 3600; i++) {
      tracker.recordBleFrame(4200); // ~2 FPS
    }
    final log = await tracker.endTrip(
      distanceMeters: 12400,
      endedAt: t0.add(const Duration(minutes: 30)),
    );
    expect(log, isNotNull);
    expect(log!.durationSeconds, 1800);
    expect(log.distanceKm, closeTo(12.4, 0.01));
    expect(log.estimatedMah, closeTo(83.7, 0.5));
    expect(tracker.trips.length, 1);
  });

  test('Passed turn is not shown again: next sign is the upcoming turn', () {
    // North ~500 m, left (west) ~540 m, right (north) ~500 m.
    const a = GeoPoint(12.9780, 77.6400);
    const b = GeoPoint(12.9825, 77.6400);
    const c = GeoPoint(12.9825, 77.6350);
    const d = GeoPoint(12.9870, 77.6350);
    final route = ActiveRoute(
      destinationName: 'Dest',
      origin: a,
      destination: d,
      points: const [a, b, c, d],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free, TrafficLevel.free],
      steps: const [
        RouteStep(location: a, turn: TurnKind.straight, streetName: 'START', distanceMeters: 500, durationSeconds: 60),
        RouteStep(location: b, turn: TurnKind.left, streetName: 'WEST RD', distanceMeters: 540, durationSeconds: 60),
        RouteStep(location: c, turn: TurnKind.right, streetName: 'NORTH RD', distanceMeters: 500, durationSeconds: 60),
      ],
      surroundingRoads: const [],
      totalDistanceMeters: 1540,
      totalDurationSeconds: 180,
    );
    final routing = RoutingService();
    // Approaching the left turn: sign is left, ~110 m to go.
    final before = routing.computeProgress(route, const GeoPoint(12.9815, 77.6400));
    expect(before.nextTurn, TurnKind.left);
    expect(before.nextTurnMeters, closeTo(111, 15));
    // ~110 m PAST the left turn, heading west: sign must advance to the
    // upcoming right turn (old code showed left again, distance counting up).
    final after = routing.computeProgress(route, const GeoPoint(12.9825, 77.6390));
    expect(after.nextTurn, TurnKind.right);
    expect(after.nextTurnMeters, closeTo(433, 25));
    expect(after.remainingMeters, closeTo(933, 40));
  });

  test('Near destination: straight-line closeness does not trigger early arrival', () {
    // Destination is ~110 m from the start as the crow flies, but the road
    // loops ~1.1 km around to reach it.
    const a = GeoPoint(12.9780, 77.6400);
    const b = GeoPoint(12.9830, 77.6400);
    const c = GeoPoint(12.9830, 77.6410);
    const dest = GeoPoint(12.97809, 77.6410);
    final route = ActiveRoute(
      destinationName: 'Loop House',
      origin: a,
      destination: dest,
      points: const [a, b, c, dest],
      segmentTraffic: const [TrafficLevel.free, TrafficLevel.free, TrafficLevel.free],
      steps: const [],
      surroundingRoads: const [],
      totalDistanceMeters: 1200,
      totalDurationSeconds: 240,
    );
    final routing = RoutingService();
    final prog = routing.computeProgress(route, a);
    expect(prog.arrived, isFalse);
    expect(prog.remainingMeters, greaterThan(1000));
  });

  test('Freemium routing: Google only for subscribers, OSRM for free riders', () {
    // Free rider with a Google key set for search: still OSRM (zero cost).
    expect(
      RoutingService.useGoogleRouting(
        subscriptionActive: false,
        googleApiKey: 'some-key',
      ),
      isFalse,
    );
    // Subscriber with key: Google routing + traffic.
    expect(
      RoutingService.useGoogleRouting(
        subscriptionActive: true,
        googleApiKey: 'some-key',
      ),
      isTrue,
    );
    // Subscriber without key: falls back to OSRM, never crashes.
    expect(
      RoutingService.useGoogleRouting(
        subscriptionActive: true,
        googleApiKey: '',
      ),
      isFalse,
    );
    expect(
      RoutingService.useGoogleRouting(
        subscriptionActive: true,
        googleApiKey: null,
      ),
      isFalse,
    );
  });

  testWidgets('Apple Maps sheets support swipe up/down detents and swipe-down dismiss', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MotoMapsApp());
    // Wait past splash screen to land on Explore HomeScreen.
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pump(const Duration(milliseconds: 600));

    // Medium detent by default: Places & Recents visible, Display Zoom hidden.
    expect(find.text('Places'), findsOneWidget);
    expect(find.text('Recents'), findsOneWidget);
    expect(find.text('Display Zoom'), findsNothing);

    // Swipe UP on Explore sheet -> expands to detent 2 showing Display Zoom controls.
    await tester.drag(find.text('Places'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(find.text('Display Zoom'), findsOneWidget);

    // Swipe DOWN -> collapses back to detent 1 (medium).
    await tester.drag(find.text('Places'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(find.text('Display Zoom'), findsNothing);
    expect(find.text('Places'), findsOneWidget);

    // Swipe DOWN again -> collapses to detent 0 (search bar only, ~85% map).
    await tester.drag(find.text('Places'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(find.text('Places'), findsNothing);

    // Swipe UP from collapsed -> restores detent 1 (medium).
    await tester.drag(find.text('MotoMaps'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(find.text('Places'), findsOneWidget);

    // Tap search bar -> opens Search sheet with Find Nearby.
    await tester.tap(find.text('MotoMaps'));
    await tester.pumpAndSettle();
    expect(find.text('Find Nearby'), findsOneWidget);

    // Swipe DOWN on Search sheet -> dismisses cleanly back to Explore.
    await tester.drag(find.text('Find Nearby'), const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(find.text('Find Nearby'), findsNothing);
    expect(find.text('Places'), findsOneWidget);
  });
}
