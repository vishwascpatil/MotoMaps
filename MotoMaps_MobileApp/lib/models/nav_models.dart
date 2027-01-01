import 'dart:math' as math;

enum TrafficLevel { free, slow, heavy, inactive }

enum TurnKind {
  straight,
  slightLeft,
  left,
  slightRight,
  right,
  uturn,
  arrive,
}

class GeoPoint {
  final double lat;
  final double lon;

  const GeoPoint(this.lat, this.lon);

  double distanceToMeters(GeoPoint other) {
    const double r = 6371000.0;
    final double dLat = (other.lat - lat) * math.pi / 180.0;
    final double dLon = (other.lon - lon) * math.pi / 180.0;
    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat * math.pi / 180.0) *
            math.cos(other.lat * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final double c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return r * c;
  }

  double bearingToDeg(GeoPoint other) {
    final double lat1 = lat * math.pi / 180.0;
    final double lat2 = other.lat * math.pi / 180.0;
    final double dLon = (other.lon - lon) * math.pi / 180.0;
    final double y = math.sin(dLon) * math.cos(lat2);
    final double x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    final double deg = math.atan2(y, x) * 180.0 / math.pi;
    return (deg + 360.0) % 360.0;
  }
}

class PlaceResult {
  final String title;
  final String subtitle;
  final GeoPoint? location;
  final String? placeId;

  const PlaceResult({
    required this.title,
    required this.subtitle,
    this.location,
    this.placeId,
  });
}

class RoadPolyline {
  final List<GeoPoint> points;
  final bool major;

  const RoadPolyline({required this.points, required this.major});
}

class RouteStep {
  final GeoPoint location;
  final TurnKind turn;
  final String streetName;
  final double distanceMeters;
  final double durationSeconds;

  const RouteStep({
    required this.location,
    required this.turn,
    required this.streetName,
    required this.distanceMeters,
    required this.durationSeconds,
  });
}

class ActiveRoute {
  final String destinationName;
  final GeoPoint origin;
  final GeoPoint destination;
  final List<GeoPoint> points;
  final List<TrafficLevel> segmentTraffic;
  final List<RouteStep> steps;
  final List<RoadPolyline> surroundingRoads;
  final double totalDistanceMeters;
  final double totalDurationSeconds;
  final bool hasLiveTraffic;

  const ActiveRoute({
    required this.destinationName,
    required this.origin,
    required this.destination,
    required this.points,
    required this.segmentTraffic,
    required this.steps,
    required this.surroundingRoads,
    required this.totalDistanceMeters,
    required this.totalDurationSeconds,
    this.hasLiveTraffic = false,
  });

  ActiveRoute copyWith({
    List<TrafficLevel>? segmentTraffic,
    List<RoadPolyline>? surroundingRoads,
    bool? hasLiveTraffic,
  }) {
    return ActiveRoute(
      destinationName: destinationName,
      origin: origin,
      destination: destination,
      points: points,
      segmentTraffic: segmentTraffic ?? this.segmentTraffic,
      steps: steps,
      surroundingRoads: surroundingRoads ?? this.surroundingRoads,
      totalDistanceMeters: totalDistanceMeters,
      totalDurationSeconds: totalDurationSeconds,
      hasLiveTraffic: hasLiveTraffic ?? this.hasLiveTraffic,
    );
  }
}

class RouteProgress {
  final int closestSegmentIndex;
  final double offRouteMeters;
  final double remainingMeters;
  final double remainingSeconds;
  final double progress;
  final TurnKind nextTurn;
  final double nextTurnMeters;
  final String nextStreetName;
  final bool inHeavyTraffic;
  final bool arrived;

  const RouteProgress({
    required this.closestSegmentIndex,
    required this.offRouteMeters,
    required this.remainingMeters,
    required this.remainingSeconds,
    required this.progress,
    required this.nextTurn,
    required this.nextTurnMeters,
    required this.nextStreetName,
    required this.inHeavyTraffic,
    required this.arrived,
  });
}

class TftFrameState {
  final GeoPoint riderPosition;
  final double headingDeg;
  final double pxPerMeter;
  final ActiveRoute? route;
  final TurnKind nextTurn;
  final double nextTurnMeters;
  final String streetName;
  final double remainingMeters;
  final double remainingSeconds;
  final double speedKmh;
  final double progress;
  final bool inHeavyTraffic;
  final bool rerouting;
  final bool arrived;
  final bool simulated;
  final bool showTripSummary;
  final bool darkMode;
  final bool buildings3d;
  final int animTick;
  final String? arrivalTimeText; // e.g. '7:49' (12-hour clock ETA)

  const TftFrameState({
    required this.riderPosition,
    required this.headingDeg,
    required this.pxPerMeter,
    required this.route,
    required this.nextTurn,
    required this.nextTurnMeters,
    required this.streetName,
    required this.remainingMeters,
    required this.remainingSeconds,
    required this.speedKmh,
    required this.progress,
    required this.inHeavyTraffic,
    required this.rerouting,
    required this.arrived,
    required this.simulated,
    this.showTripSummary = true,
    this.darkMode = false,
    this.buildings3d = false,
    required this.animTick,
    this.arrivalTimeText,
  });
}
