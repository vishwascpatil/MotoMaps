import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import '../models/nav_models.dart';
import 'usage_tracker.dart';

class RoutingService {
  static const GeoPoint defaultBangaloreOrigin = GeoPoint(12.9784, 77.6408); // Indiranagar 100ft Rd
  static const Map<String, String> _osmHeaders = {
    'User-Agent': 'MotoMaps/1.0 (https://github.com/motomaps)',
    'Accept': 'application/json',
  };

  /// Optional telemetry hook fired right before each Google Maps Platform REST call.
  final void Function(GoogleApiSku sku)? onGoogleApiCall;

  RoutingService({this.onGoogleApiCall});

  // Persistent HTTP keep-alive client avoids cold TLS handshakes on every reroute (saves ~0.5-1.5s!).
  final http.Client _client = http.Client();
  // Remember if TWO_WHEELER is rejected by the API/region so reroutes never double-timeout.
  bool _twoWheelerSupported = true;

  // Last along-route progress (metres from route start) for the active route.
  // Used to stop progress snapping backwards onto an earlier/parallel segment
  // near the destination. Reset whenever a new route object arrives (reroute).
  ActiveRoute? _progressRoute;
  double? _lastProgressMeters;

  void dispose() {
    _client.close();
  }

  /// Search destinations via Google Places API (New) when [googleApiKey] is provided,
  /// otherwise falls back to free OpenStreetMap Nominatim.
  Future<List<PlaceResult>> searchPlaces(
    String query, {
    GeoPoint? near,
    String? googleApiKey,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    final key = googleApiKey?.trim() ?? '';
    if (key.isNotEmpty) {
      return _searchGooglePlaces(trimmed, key, near: near);
    }
    return _searchNominatim(trimmed, near: near);
  }

  Future<List<PlaceResult>> _searchGooglePlaces(
    String query,
    String apiKey, {
    GeoPoint? near,
  }) async {
    final bias = near ?? defaultBangaloreOrigin;
    final uri = Uri.https('places.googleapis.com', '/v1/places:autocomplete');
    onGoogleApiCall?.call(GoogleApiSku.autocomplete);
    final body = jsonEncode({
      'input': query,
      'includedRegionCodes': ['in'],
      'locationBias': {
        'circle': {
          'center': {'latitude': bias.lat, 'longitude': bias.lon},
          'radius': 25000.0,
        },
      },
    });

    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'X-Goog-Api-Key': apiKey,
            'X-Goog-FieldMask':
                'suggestions.placePrediction.placeId,'
                'suggestions.placePrediction.text,'
                'suggestions.placePrediction.structuredFormat',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 7));

    if (resp.statusCode != 200) {
      throw Exception(_extractGoogleError(resp.body, resp.statusCode));
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final suggestions = data['suggestions'] as List<dynamic>? ?? [];
    final results = <PlaceResult>[];

    for (final dynamic raw in suggestions) {
      final item = raw as Map<String, dynamic>;
      final pred = item['placePrediction'] as Map<String, dynamic>?;
      if (pred == null) continue;
      final placeId = (pred['placeId'] as String?)?.trim();
      if (placeId == null || placeId.isEmpty) continue;

      final structured = pred['structuredFormat'] as Map<String, dynamic>?;
      final mainText = (structured?['mainText'] as Map<String, dynamic>?)?['text'] as String?;
      final secondaryText =
          (structured?['secondaryText'] as Map<String, dynamic>?)?['text'] as String?;
      final fullText = (pred['text'] as Map<String, dynamic>?)?['text'] as String?;

      results.add(PlaceResult(
        title: (mainText != null && mainText.trim().isNotEmpty)
            ? mainText.trim()
            : (fullText ?? query),
        subtitle: secondaryText?.trim() ?? 'India',
        placeId: placeId,
      ));
    }
    return results;
  }

  /// Resolve exact lat/lng for a Google Place ID when the user taps a suggestion.
  Future<GeoPoint> resolvePlaceLocation(PlaceResult place, {String? googleApiKey}) async {
    if (place.location != null) return place.location!;
    final placeId = place.placeId;
    final key = googleApiKey?.trim() ?? '';
    if (placeId == null || placeId.isEmpty || key.isEmpty) {
      throw Exception('Missing place coordinates or Google API key.');
    }

    final uri = Uri.https('places.googleapis.com', '/v1/places/$placeId');
    onGoogleApiCall?.call(GoogleApiSku.placeDetails);
    final resp = await _client
        .get(
          uri,
          headers: {
            'X-Goog-Api-Key': key,
            // Request only Essentials fields ('id,location') instead of Pro ('displayName')
            // to double the free monthly quota (70k India / 10k Global).
            'X-Goog-FieldMask': 'id,location',
          },
        )
        .timeout(const Duration(seconds: 7));

    if (resp.statusCode != 200) {
      throw Exception(_extractGoogleError(resp.body, resp.statusCode));
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final loc = data['location'] as Map<String, dynamic>?;
    if (loc == null) {
      throw Exception('Selected place has no coordinates.');
    }
    return GeoPoint(
      (loc['latitude'] as num).toDouble(),
      (loc['longitude'] as num).toDouble(),
    );
  }

  Future<List<PlaceResult>> _searchNominatim(String query, {GeoPoint? near}) async {
    final bias = near ?? defaultBangaloreOrigin;
    final viewbox =
        '${(bias.lon - 0.5).toStringAsFixed(4)},${(bias.lat + 0.5).toStringAsFixed(4)},'
        '${(bias.lon + 0.5).toStringAsFixed(4)},${(bias.lat - 0.5).toStringAsFixed(4)}';

    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': query,
      'format': 'jsonv2',
      'limit': '6',
      'countrycodes': 'in',
      'viewbox': viewbox,
      'bounded': '0',
    });

    final resp = await _client.get(uri, headers: _osmHeaders).timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200) {
      throw Exception('Search failed (HTTP ${resp.statusCode})');
    }

    final List<dynamic> items = jsonDecode(resp.body) as List<dynamic>;
    return items.map((dynamic raw) {
      final map = raw as Map<String, dynamic>;
      final display = (map['display_name'] as String?) ?? query;
      final parts = display.split(',').map((s) => s.trim()).toList();
      final title = (map['name'] as String?)?.trim().isNotEmpty == true
          ? (map['name'] as String).trim()
          : parts.first;
      final subtitle = parts.length > 1 ? parts.skip(1).take(3).join(', ') : 'India';
      return PlaceResult(
        title: title,
        subtitle: subtitle,
        location: GeoPoint(
          double.parse(map['lat'].toString()),
          double.parse(map['lon'].toString()),
        ),
      );
    }).toList();
  }

  /// Decide the routing provider for the freemium model:
  /// Google Maps routing + live traffic only for paying subscribers
  /// (and only when a Google key is available); everyone else routes
  /// free on OpenStreetMap via OSRM. Pure function, unit-tested.
  static bool useGoogleRouting({
    required bool subscriptionActive,
    required String? googleApiKey,
  }) {
    return subscriptionActive && (googleApiKey?.trim().isNotEmpty ?? false);
  }

  /// Fetch a road route. Subscribers ([subscriptionActive] = true) get
  /// Google Routes API v2 with live traffic; free riders always route on
  /// OpenStreetMap via OSRM at zero API cost, even if a Google key is set
  /// for search. Pass [fastReroute] = true during live riding for tight
  /// timeouts + instant OSRM fallback so rerouting never stalls.
  Future<ActiveRoute> fetchRoute({
    required GeoPoint origin,
    required GeoPoint destination,
    required String destinationName,
    String? googleApiKey,
    bool subscriptionActive = false,
    bool fastReroute = false,
  }) async {
    final key = googleApiKey?.trim() ?? '';
    if (useGoogleRouting(
      subscriptionActive: subscriptionActive,
      googleApiKey: key,
    )) {
      try {
        return await _fetchGoogleRoute(
          origin: origin,
          destination: destination,
          destinationName: destinationName,
          apiKey: key,
          timeout: Duration(seconds: fastReroute ? 5 : 8),
        );
      } catch (e) {
        if (!fastReroute) rethrow;
        // Fast Google-Maps-style fallback so riders never wait 20s on a mobile blip.
        return _fetchOsrmRoute(
          origin: origin,
          destination: destination,
          destinationName: destinationName,
          timeout: const Duration(seconds: 4),
        );
      }
    }
    return _fetchOsrmRoute(
      origin: origin,
      destination: destination,
      destinationName: destinationName,
      timeout: Duration(seconds: fastReroute ? 4 : 8),
    );
  }

  Future<ActiveRoute> _fetchGoogleRoute({
    required GeoPoint origin,
    required GeoPoint destination,
    required String destinationName,
    required String apiKey,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (_twoWheelerSupported) {
      try {
        return await _callGoogleComputeRoutes(
          origin: origin,
          destination: destination,
          destinationName: destinationName,
          apiKey: apiKey,
          travelMode: 'TWO_WHEELER',
          timeout: timeout,
        );
      } catch (e) {
        // Only disable TWO_WHEELER if Google explicitly rejected the travel mode;
        // don't double-wait on a plain timeout!
        final msg = e.toString().toLowerCase();
        if (msg.contains('timeoutexception') || msg.contains('timed out')) {
          rethrow;
        }
        _twoWheelerSupported = false;
      }
    }
    return _callGoogleComputeRoutes(
      origin: origin,
      destination: destination,
      destinationName: destinationName,
      apiKey: apiKey,
      travelMode: 'DRIVE',
      timeout: timeout,
    );
  }

  Future<ActiveRoute> _callGoogleComputeRoutes({
    required GeoPoint origin,
    required GeoPoint destination,
    required String destinationName,
    required String apiKey,
    required String travelMode,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final uri = Uri.https('routes.googleapis.com', '/directions/v2:computeRoutes');
    onGoogleApiCall?.call(GoogleApiSku.computeRoutesPro);
    final body = jsonEncode({
      'origin': {
        'location': {
          'latLng': {'latitude': origin.lat, 'longitude': origin.lon},
        },
      },
      'destination': {
        'location': {
          'latLng': {'latitude': destination.lat, 'longitude': destination.lon},
        },
      },
      'travelMode': travelMode,
      'routingPreference': 'TRAFFIC_AWARE',
      'extraComputations': ['TRAFFIC_ON_POLYLINE'],
      'polylineQuality': 'HIGH_QUALITY',
      'languageCode': 'en-IN',
      'units': 'METRIC',
    });

    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'X-Goog-Api-Key': apiKey,
            'X-Goog-FieldMask':
                'routes.duration,'
                'routes.distanceMeters,'
                'routes.polyline.encodedPolyline,'
                'routes.travelAdvisory.speedReadingIntervals,'
                'routes.legs.steps.distanceMeters,'
                'routes.legs.steps.staticDuration,'
                'routes.legs.steps.startLocation,'
                'routes.legs.steps.navigationInstruction',
          },
          body: body,
        )
        .timeout(timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractGoogleError(resp.body, resp.statusCode));
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final routes = data['routes'] as List<dynamic>?;
    if (routes == null || routes.isEmpty) {
      throw Exception('No route found to $destinationName');
    }

    final route = routes.first as Map<String, dynamic>;
    final encodedPoly =
        ((route['polyline'] as Map<String, dynamic>?)?['encodedPolyline'] as String?) ?? '';
    final points = decodePolyline(encodedPoly);
    final segCount = math.max(0, points.length - 1);

    // Parse live traffic intervals (BLUE=NORMAL, AMBER=SLOW, RED=TRAFFIC_JAM)
    final advisory = route['travelAdvisory'] as Map<String, dynamic>?;
    final intervals = advisory?['speedReadingIntervals'] as List<dynamic>? ?? [];
    final segmentTraffic = parseSpeedReadingIntervals(intervals, segCount);

    // Parse turn-by-turn steps
    final steps = <RouteStep>[];
    final legs = route['legs'] as List<dynamic>? ?? [];
    for (final dynamic legRaw in legs) {
      final leg = legRaw as Map<String, dynamic>;
      final rawSteps = leg['steps'] as List<dynamic>? ?? [];
      for (final dynamic stepRaw in rawSteps) {
        final s = stepRaw as Map<String, dynamic>;
        final startLatLng =
            ((s['startLocation'] as Map<String, dynamic>?)?['latLng'] as Map<String, dynamic>?);
        final loc = startLatLng != null
            ? GeoPoint(
                (startLatLng['latitude'] as num).toDouble(),
                (startLatLng['longitude'] as num).toDouble(),
              )
            : origin;

        final navInstr = s['navigationInstruction'] as Map<String, dynamic>?;
        final maneuver = (navInstr?['maneuver'] as String?) ?? '';
        final rawText = (navInstr?['instructions'] as String?) ?? '';
        final cleanStreet = _shortGoogleInstruction(rawText);

        steps.add(RouteStep(
          location: loc,
          turn: _parseGoogleTurn(maneuver),
          streetName: cleanStreet,
          distanceMeters: ((s['distanceMeters'] as num?) ?? 0).toDouble(),
          durationSeconds: _parseGoogleDurationSec(s['staticDuration'] as String?),
        ));
      }
    }

    return ActiveRoute(
      destinationName: destinationName,
      origin: origin,
      destination: destination,
      points: points,
      segmentTraffic: segmentTraffic,
      steps: steps,
      surroundingRoads: const [],
      totalDistanceMeters: ((route['distanceMeters'] as num?) ?? 0).toDouble(),
      totalDurationSeconds: _parseGoogleDurationSec(route['duration'] as String?),
      hasLiveTraffic: intervals.isNotEmpty,
    );
  }

  Future<ActiveRoute> _fetchOsrmRoute({
    required GeoPoint origin,
    required GeoPoint destination,
    required String destinationName,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final path =
        '/route/v1/driving/${origin.lon.toStringAsFixed(6)},${origin.lat.toStringAsFixed(6)};'
        '${destination.lon.toStringAsFixed(6)},${destination.lat.toStringAsFixed(6)}';
    final uri = Uri.https('router.project-osrm.org', path, {
      'overview': 'full',
      'geometries': 'geojson',
      'steps': 'true',
      'alternatives': 'false',
    });

    final resp = await _client.get(uri, headers: _osmHeaders).timeout(timeout);
    if (resp.statusCode != 200) {
      throw Exception('Routing failed (HTTP ${resp.statusCode})');
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final routes = data['routes'] as List<dynamic>?;
    if (routes == null || routes.isEmpty) {
      throw Exception('No route found to $destinationName');
    }

    final route = routes.first as Map<String, dynamic>;
    final geom = route['geometry'] as Map<String, dynamic>;
    final coords = geom['coordinates'] as List<dynamic>;
    final points = coords
        .map((dynamic c) {
          final pair = c as List<dynamic>;
          return GeoPoint((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
        })
        .toList();

    final steps = <RouteStep>[];
    final legs = route['legs'] as List<dynamic>? ?? [];
    for (final dynamic legRaw in legs) {
      final leg = legRaw as Map<String, dynamic>;
      final rawSteps = leg['steps'] as List<dynamic>? ?? [];
      for (final dynamic stepRaw in rawSteps) {
        final s = stepRaw as Map<String, dynamic>;
        final maneuver = s['maneuver'] as Map<String, dynamic>? ?? {};
        final locList = maneuver['location'] as List<dynamic>? ?? [origin.lon, origin.lat];
        final loc = GeoPoint((locList[1] as num).toDouble(), (locList[0] as num).toDouble());
        final name = (s['name'] as String?)?.trim() ?? '';
        steps.add(RouteStep(
          location: loc,
          turn: _parseOsrmTurn(
            (maneuver['type'] as String?) ?? '',
            (maneuver['modifier'] as String?) ?? '',
          ),
          streetName: name.isEmpty ? 'CONTINUE' : name.toUpperCase(),
          distanceMeters: ((s['distance'] as num?) ?? 0).toDouble(),
          durationSeconds: ((s['duration'] as num?) ?? 0).toDouble(),
        ));
      }
    }

    final segCount = math.max(0, points.length - 1);
    return ActiveRoute(
      destinationName: destinationName,
      origin: origin,
      destination: destination,
      points: points,
      segmentTraffic: List<TrafficLevel>.filled(segCount, TrafficLevel.free),
      steps: steps,
      surroundingRoads: const [],
      totalDistanceMeters: ((route['distance'] as num?) ?? 0).toDouble(),
      totalDurationSeconds: ((route['duration'] as num?) ?? 0).toDouble(),
    );
  }

  /// Fetch real nearby OpenStreetMap streets (white/grey base layer) around a point.
  /// Returns empty list gracefully if Overpass is slow or unavailable.
  Future<List<RoadPolyline>> fetchNearbyRoads(GeoPoint center, {int radiusMeters = 750}) async {
    final query = '[out:json][timeout:6];'
        '(way["highway"~"^(motorway|trunk|primary|secondary|tertiary|residential|unclassified)\$"]'
        '(around:$radiusMeters,${center.lat.toStringAsFixed(5)},${center.lon.toStringAsFixed(5)}););'
        'out geom;';

    try {
      final uri = Uri.https('overpass-api.de', '/api/interpreter');
      final resp = await _client
          .post(uri, headers: _osmHeaders, body: {'data': query})
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode != 200) return const [];

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final elements = data['elements'] as List<dynamic>? ?? [];
      final roads = <RoadPolyline>[];

      for (final dynamic elRaw in elements) {
        final el = elRaw as Map<String, dynamic>;
        final tags = el['tags'] as Map<String, dynamic>? ?? {};
        final hw = (tags['highway'] as String?) ?? '';
        final major = hw == 'motorway' ||
            hw == 'trunk' ||
            hw == 'primary' ||
            hw == 'secondary' ||
            hw == 'tertiary';

        final geom = el['geometry'] as List<dynamic>? ?? [];
        if (geom.length < 2) continue;

        final pts = geom.map((dynamic g) {
          final gm = g as Map<String, dynamic>;
          return GeoPoint((gm['lat'] as num).toDouble(), (gm['lon'] as num).toDouble());
        }).toList();

        roads.add(RoadPolyline(points: pts, major: major));
        if (roads.length >= 160) break;
      }
      return roads;
    } catch (_) {
      return const [];
    }
  }

  /// Apply clear demo traffic jams (blue free + red heavy + amber slow) for desk testing.
  ActiveRoute toggleSimulatedTraffic(ActiveRoute route, bool enable) {
    final segCount = math.max(0, route.points.length - 1);
    if (!enable || segCount == 0) {
      return route.copyWith(
        segmentTraffic: List<TrafficLevel>.filled(segCount, TrafficLevel.free),
        hasLiveTraffic: false,
      );
    }

    final traffic = List<TrafficLevel>.filled(segCount, TrafficLevel.free);
    final int redStart = (segCount * 0.22).floor();
    final int redEnd = (segCount * 0.45).ceil().clamp(0, segCount);
    for (int i = redStart; i < redEnd; i++) {
      traffic[i] = TrafficLevel.heavy;
    }

    final int amberStart = (segCount * 0.62).floor();
    final int amberEnd = (segCount * 0.72).ceil().clamp(0, segCount);
    for (int i = amberStart; i < amberEnd; i++) {
      traffic[i] = TrafficLevel.slow;
    }

    final int red2Start = (segCount * 0.72).floor();
    final int red2End = (segCount * 0.84).ceil().clamp(0, segCount);
    for (int i = red2Start; i < red2End; i++) {
      traffic[i] = TrafficLevel.heavy;
    }

    return route.copyWith(segmentTraffic: traffic, hasLiveTraffic: false);
  }

  /// Compute closest point, off-route distance, next turn, and remaining ETA.
  ///
  /// Progress is measured as distance ALONG the route polyline ("s"), not
  /// straight-line distance. The previous implementation picked the first
  /// step more than 22 m away in a straight line, so a turn already passed
  /// became the "next" turn again (wrong left/right sign, distance counting
  /// up), and remaining metres jumped when the globally-closest segment was
  /// a parallel/return leg near the destination.
  RouteProgress computeProgress(ActiveRoute route, GeoPoint pos) {
    final pts = route.points;
    if (pts.length < 2) {
      return const RouteProgress(
        closestSegmentIndex: 0,
        offRouteMeters: 0,
        remainingMeters: 0,
        remainingSeconds: 0,
        progress: 1,
        nextTurn: TurnKind.arrive,
        nextTurnMeters: 0,
        nextStreetName: 'ARRIVED',
        inHeavyTraffic: false,
        arrived: true,
      );
    }

    if (!identical(_progressRoute, route)) {
      _progressRoute = route;
      _lastProgressMeters = null;
    }

    // Cumulative along-route distance at each polyline point.
    final cum = List<double>.filled(pts.length, 0.0);
    for (int i = 1; i < pts.length; i++) {
      cum[i] = cum[i - 1] + pts[i - 1].distanceToMeters(pts[i]);
    }
    final totalAlong = math.max(1.0, cum.last);

    // Project the rider onto every segment: (segment, off-route m, s m).
    var bestIdx = 0;
    var bestDist = double.infinity;
    var bestS = 0.0;
    // Same, but restricted to s not far behind the last known progress.
    var fwdIdx = -1;
    var fwdDist = double.infinity;
    var fwdS = 0.0;
    final lastS = _lastProgressMeters;
    for (int i = 0; i < pts.length - 1; i++) {
      final segLen = cum[i + 1] - cum[i];
      final (d, t) = _projectOnSegment(pos, pts[i], pts[i + 1]);
      final s = cum[i] + t * segLen;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
        bestS = s;
      }
      // Allow 30 m of GPS jitter backwards, but never snap back to an
      // earlier leg of the route once progress is established.
      if (lastS == null || s >= lastS - 30.0) {
        if (d < fwdDist) {
          fwdDist = d;
          fwdIdx = i;
          fwdS = s;
        }
      }
    }
    // Prefer the forward candidate unless it is implausibly far off-route
    // (e.g. rider genuinely took a shortcut back), then fall back to global.
    if (fwdIdx >= 0 && (lastS == null || fwdDist <= 60.0)) {
      bestIdx = fwdIdx;
      bestDist = fwdDist;
      bestS = fwdS;
    }
    _lastProgressMeters = bestS;

    final remaining = math.max(0.0, totalAlong - bestS);
    final destDist = pos.distanceToMeters(route.destination);
    // Arrive only when the road distance left is small. Straight-line
    // closeness alone (destination across the street, route still looping
    // 200 m around) must not trigger ARRIVED early.
    final arrived = remaining < 18.0 || (destDist < 18.0 && remaining < 40.0);
    final progress = arrived ? 1.0 : (bestS / totalAlong).clamp(0.0, 1.0);
    final remSec = arrived ? 0.0 : route.totalDurationSeconds * (remaining / totalAlong);

    // Map each step onto along-route distance, kept monotonic so a step can
    // never be matched to an earlier parallel leg than the previous step.
    final stepS = List<double>.filled(route.steps.length, totalAlong);
    var prevStepS = 0.0;
    for (int i = 0; i < route.steps.length; i++) {
      var sBestDist = double.infinity;
      var sBest = totalAlong;
      for (int j = 0; j < pts.length - 1; j++) {
        final (d, t) = _projectOnSegment(route.steps[i].location, pts[j], pts[j + 1]);
        final s = cum[j] + t * (cum[j + 1] - cum[j]);
        if (s < prevStepS - 1.0) continue;
        if (d < sBestDist) {
          sBestDist = d;
          sBest = s;
        }
      }
      stepS[i] = math.max(prevStepS, sBest);
      prevStepS = stepS[i];
    }

    // Next turn = first step still ahead of the rider (8 m grace so the
    // sign stays up until the junction is actually reached).
    RouteStep? nextStep;
    var nextTurnDist = remaining;
    if (!arrived) {
      final firstIdx = route.steps.length > 1 ? 1 : 0;
      for (int i = firstIdx; i < route.steps.length; i++) {
        if (stepS[i] >= bestS - 8.0) {
          nextStep = route.steps[i];
          nextTurnDist = math.max(0.0, stepS[i] - bestS);
          break;
        }
      }
    }
    nextStep ??= RouteStep(
      location: route.destination,
      turn: TurnKind.arrive,
      streetName: route.destinationName.toUpperCase(),
      distanceMeters: remaining,
      durationSeconds: remSec,
    );

    final segTraffic = bestIdx < route.segmentTraffic.length
        ? route.segmentTraffic[bestIdx]
        : TrafficLevel.free;

    return RouteProgress(
      closestSegmentIndex: bestIdx,
      offRouteMeters: bestDist,
      remainingMeters: arrived ? 0.0 : remaining,
      remainingSeconds: remSec,
      progress: progress,
      nextTurn: arrived ? TurnKind.arrive : nextStep.turn,
      nextTurnMeters: arrived ? 0.0 : nextTurnDist,
      nextStreetName: arrived ? route.destinationName.toUpperCase() : nextStep.streetName,
      inHeavyTraffic: segTraffic == TrafficLevel.heavy,
      arrived: arrived,
    );
  }

  /// Project [p] onto segment [a]-[b]; returns (distance m, t in 0..1).
  static (double, double) _projectOnSegment(GeoPoint p, GeoPoint a, GeoPoint b) {
    final double latRad = p.lat * math.pi / 180.0;
    const double mPerDegLat = 111320.0;
    final double mPerDegLon = 111320.0 * math.cos(latRad);
    final double ax = (a.lon - p.lon) * mPerDegLon;
    final double ay = (a.lat - p.lat) * mPerDegLat;
    final double bx = (b.lon - p.lon) * mPerDegLon;
    final double by = (b.lat - p.lat) * mPerDegLat;
    final double vx = bx - ax;
    final double vy = by - ay;
    final double len2 = vx * vx + vy * vy;
    if (len2 < 0.0001) return (math.sqrt(ax * ax + ay * ay), 0.0);
    final double t = (-(ax * vx + ay * vy) / len2).clamp(0.0, 1.0);
    final double cx = ax + t * vx;
    final double cy = ay + t * vy;
    return (math.sqrt(cx * cx + cy * cy), t);
  }

  /// Decode Google standard encoded polyline string (precision 1e-5).
  static List<GeoPoint> decodePolyline(String encoded) {
    final points = <GeoPoint>[];
    int index = 0;
    int lat = 0;
    int lng = 0;

    while (index < encoded.length) {
      int result = 0;
      int shift = 0;
      int b;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20 && index < encoded.length);
      final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dLat;

      result = 0;
      shift = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20 && index < encoded.length);
      final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dLng;

      points.add(GeoPoint(lat / 1e5, lng / 1e5));
    }
    return points;
  }

  /// Map Google Routes API speedReadingIntervals to segment TrafficLevels.
  static List<TrafficLevel> parseSpeedReadingIntervals(
    List<dynamic> intervals,
    int segCount,
  ) {
    final result = List<TrafficLevel>.filled(segCount, TrafficLevel.free);
    for (final dynamic raw in intervals) {
      final map = raw as Map<String, dynamic>;
      final start = ((map['startPolylinePointIndex'] as num?) ?? 0).toInt().clamp(0, segCount);
      final end = ((map['endPolylinePointIndex'] as num?) ?? start).toInt().clamp(start, segCount);
      final speed = (map['speed'] as String?) ?? 'NORMAL';
      final TrafficLevel level;
      if (speed == 'TRAFFIC_JAM') {
        level = TrafficLevel.heavy;
      } else if (speed == 'SLOW') {
        level = TrafficLevel.slow;
      } else {
        level = TrafficLevel.free;
      }
      for (int i = start; i < end; i++) {
        result[i] = level;
      }
    }
    return result;
  }

  static double _parseGoogleDurationSec(String? raw) {
    if (raw == null || raw.isEmpty) return 0.0;
    final clean = raw.endsWith('s') ? raw.substring(0, raw.length - 1) : raw;
    return double.tryParse(clean) ?? 0.0;
  }

  static TurnKind parseGoogleTurn(String maneuver) => _parseGoogleTurn(maneuver);

  static TurnKind _parseGoogleTurn(String maneuver) {
    if (maneuver.contains('UTURN')) return TurnKind.uturn;
    if (maneuver == 'MERGE' || maneuver.contains('DEPART') || maneuver == 'STRAIGHT') {
      return TurnKind.straight;
    }
    if (maneuver.contains('SLIGHT_LEFT') ||
        maneuver.contains('FORK_LEFT') ||
        maneuver.contains('KEEP_LEFT') ||
        maneuver.contains('RAMP_LEFT')) {
      return TurnKind.slightLeft;
    }
    if (maneuver.contains('SLIGHT_RIGHT') ||
        maneuver.contains('FORK_RIGHT') ||
        maneuver.contains('KEEP_RIGHT') ||
        maneuver.contains('RAMP_RIGHT')) {
      return TurnKind.slightRight;
    }
    if (maneuver.contains('LEFT')) return TurnKind.left;
    if (maneuver.contains('RIGHT')) return TurnKind.right;
    return TurnKind.straight;
  }

  static String _shortGoogleInstruction(String raw) {
    if (raw.trim().isEmpty) return 'CONTINUE';
    final firstLine = raw.split('\n').first.trim();
    final ontoIdx = firstLine.toLowerCase().indexOf(' onto ');
    if (ontoIdx != -1 && ontoIdx + 6 < firstLine.length) {
      return firstLine.substring(ontoIdx + 6).trim().toUpperCase();
    }
    final onIdx = firstLine.toLowerCase().indexOf(' on ');
    if (onIdx != -1 && onIdx + 4 < firstLine.length) {
      return firstLine.substring(onIdx + 4).trim().toUpperCase();
    }
    return firstLine.toUpperCase();
  }

  static TurnKind parseOsrmTurn(String type, String modifier) => _parseOsrmTurn(type, modifier);

  static TurnKind _parseOsrmTurn(String type, String modifier) {
    if (type == 'arrive') return TurnKind.arrive;
    if (modifier.contains('uturn')) return TurnKind.uturn;
    if (type == 'continue' || type == 'new name' || type == 'merge') {
      if (modifier.contains('left')) return TurnKind.slightLeft;
      if (modifier.contains('right')) return TurnKind.slightRight;
      return TurnKind.straight;
    }
    if (modifier.contains('slight left') || (type == 'fork' && modifier.contains('left'))) {
      return TurnKind.slightLeft;
    }
    if (modifier.contains('slight right') || (type == 'fork' && modifier.contains('right'))) {
      return TurnKind.slightRight;
    }
    if (modifier.contains('left')) return TurnKind.left;
    if (modifier.contains('right')) return TurnKind.right;
    return TurnKind.straight;
  }

  static String _extractGoogleError(String body, int statusCode) {
    try {
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final err = parsed['error'] as Map<String, dynamic>?;
      final msg = err?['message'] as String?;
      if (msg != null && msg.isNotEmpty) {
        return 'Google API ($statusCode): $msg';
      }
    } catch (_) {}
    return 'Google API error (HTTP $statusCode)';
  }
}
