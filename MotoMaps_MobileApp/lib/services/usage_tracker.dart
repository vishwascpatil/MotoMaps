import 'dart:convert';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';

/// Google Maps Platform SKUs billed by MotoMaps' REST calls.
/// Note: Maps SDK for Android without a cloud Map ID is free & unlimited.
enum GoogleApiSku {
  autocomplete,
  placeDetails,
  computeRoutesPro,
}

class TripBatteryLog {
  final String destination;
  final int startedAtMs;
  final int durationSeconds;
  final double distanceKm;
  final double estimatedMah;
  final double avgBatteryMa;
  final int bleFramesSent;
  final double bleKbSent;

  const TripBatteryLog({
    required this.destination,
    required this.startedAtMs,
    required this.durationSeconds,
    required this.distanceKm,
    required this.estimatedMah,
    required this.avgBatteryMa,
    required this.bleFramesSent,
    required this.bleKbSent,
  });

  Map<String, dynamic> toJson() => {
        'destination': destination,
        'startedAtMs': startedAtMs,
        'durationSeconds': durationSeconds,
        'distanceKm': distanceKm,
        'estimatedMah': estimatedMah,
        'avgBatteryMa': avgBatteryMa,
        'bleFramesSent': bleFramesSent,
        'bleKbSent': bleKbSent,
      };

  static TripBatteryLog? fromJson(Map<String, dynamic> map) {
    try {
      return TripBatteryLog(
        destination: (map['destination'] as String?) ?? 'Trip',
        startedAtMs: (map['startedAtMs'] as num).toInt(),
        durationSeconds: (map['durationSeconds'] as num).toInt(),
        distanceKm: (map['distanceKm'] as num).toDouble(),
        estimatedMah: (map['estimatedMah'] as num).toDouble(),
        avgBatteryMa: (map['avgBatteryMa'] as num).toDouble(),
        bleFramesSent: ((map['bleFramesSent'] as num?) ?? 0).toInt(),
        bleKbSent: ((map['bleKbSent'] as num?) ?? 0).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists:
/// 1) Estimated per-trip LiPo battery consumption (mAh) at 3.7 V through the MT3608 5 V boost.
/// 2) Local monthly counts of Google Maps Platform API calls made by this app so you can
///    estimate remaining free-tier calls per SKU (no client-side quota endpoint exists in Google APIs).
class UsageTracker {
  static const String _kApiMonth = 'usage_api_month';
  static const String _kIndiaBilling = 'usage_india_billing';
  static const String _kAutoCount = 'usage_count_autocomplete';
  static const String _kDetailsCount = 'usage_count_place_details';
  static const String _kRoutesCount = 'usage_count_routes_pro';
  static const String _kBatteryCap = 'usage_battery_capacity_mah';
  static const String _kPodDrawMa = 'usage_pod_battery_ma';
  static const String _kTrips = 'usage_trip_battery_logs';

  static const int maxSavedTrips = 20;
  static const int defaultBatteryCapacityMah = 800; // user's current flat LiPo pouch
  // Typical ESP32-S3 + NimBLE + GC9A01 backlight (~104 mA @ 5 V) / (3.7 V * 0.85 MT3608 eff) ≈ 165 mA @ LiPo.
  static const int defaultPodBatteryMa = 165;

  String _apiMonth = '';
  bool _indiaBilling = true;
  int _autocompleteUsed = 0;
  int _placeDetailsUsed = 0;
  int _routesProUsed = 0;
  int _batteryCapacityMah = defaultBatteryCapacityMah;
  int _podBatteryMa = defaultPodBatteryMa;
  List<TripBatteryLog> _trips = [];

  // In-flight trip state (null when not actively navigating)
  DateTime? _tripStartAt;
  String _tripDest = '';
  int _tripBleFrames = 0;
  int _tripBleBytes = 0;

  bool get indiaBilling => _indiaBilling;
  int get batteryCapacityMah => _batteryCapacityMah;
  int get podBatteryMa => _podBatteryMa;
  bool get hasActiveTrip => _tripStartAt != null;
  String get apiMonth => _apiMonth.isEmpty ? _currentMonthKey() : _apiMonth;
  List<TripBatteryLog> get trips => List.unmodifiable(_trips);

  static String _currentMonthKey([DateTime? now]) {
    final t = now ?? DateTime.now();
    return '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}';
  }

  /// Monthly free-tier limit per SKU under Google's per-SKU pricing model (March 2025+).
  static int freeMonthlyLimit(GoogleApiSku sku, {required bool indiaBilling}) {
    if (indiaBilling) {
      return switch (sku) {
        GoogleApiSku.autocomplete => 70000,
        GoogleApiSku.placeDetails => 70000, // Essentials ('id,location')
        GoogleApiSku.computeRoutesPro => 35000, // TRAFFIC_AWARE + TRAFFIC_ON_POLYLINE
      };
    }
    return switch (sku) {
      GoogleApiSku.autocomplete => 10000,
      GoogleApiSku.placeDetails => 10000, // Essentials ('id,location')
      GoogleApiSku.computeRoutesPro => 5000, // TRAFFIC_AWARE + TRAFFIC_ON_POLYLINE
    };
  }

  static String skuLabel(GoogleApiSku sku) => switch (sku) {
        GoogleApiSku.autocomplete => 'Places Autocomplete (Essentials)',
        GoogleApiSku.placeDetails => 'Place Details (Essentials)',
        GoogleApiSku.computeRoutesPro => 'Routes API (Pro, Live Traffic)',
      };

  int usedCount(GoogleApiSku sku) => switch (sku) {
        GoogleApiSku.autocomplete => _autocompleteUsed,
        GoogleApiSku.placeDetails => _placeDetailsUsed,
        GoogleApiSku.computeRoutesPro => _routesProUsed,
      };

  int remainingCount(GoogleApiSku sku) {
    final limit = freeMonthlyLimit(sku, indiaBilling: _indiaBilling);
    return math.max(0, limit - usedCount(sku));
  }

  double get estimatedHoursPerCharge =>
      _podBatteryMa > 0 ? _batteryCapacityMah / _podBatteryMa : 0.0;

  double get activeTripElapsedSeconds {
    final start = _tripStartAt;
    if (start == null) return 0;
    return math.max(0, DateTime.now().difference(start).inMilliseconds / 1000.0);
  }

  /// Live estimated mAh consumed so far during the active trip.
  double get activeTripEstimatedMah {
    final sec = activeTripElapsedSeconds;
    if (sec <= 0) return 0;
    final avgMa = _effectiveAvgMa(sec, _tripBleFrames);
    return avgMa * (sec / 3600.0);
  }

  double _effectiveAvgMa(double durationSec, int bleFrames) {
    if (durationSec <= 0) return _podBatteryMa.toDouble();
    final fps = (bleFrames / durationSec).clamp(0.0, 20.0);
    // Modest BLE TX/RX duty-cycle allowance on top of baseline draw.
    final bleExtraMa = (fps * 1.2).clamp(0.0, 25.0);
    return _podBatteryMa + bleExtraMa;
  }

  Future<void> load([SharedPreferences? existingPrefs]) async {
    final prefs = existingPrefs ?? await SharedPreferences.getInstance();
    final nowMonth = _currentMonthKey();
    _apiMonth = prefs.getString(_kApiMonth) ?? nowMonth;
    _indiaBilling = prefs.getBool(_kIndiaBilling) ?? true;
    _batteryCapacityMah =
        (prefs.getInt(_kBatteryCap) ?? defaultBatteryCapacityMah).clamp(300, 10000);
    _podBatteryMa = (prefs.getInt(_kPodDrawMa) ?? defaultPodBatteryMa).clamp(50, 500);

    if (_apiMonth == nowMonth) {
      _autocompleteUsed = prefs.getInt(_kAutoCount) ?? 0;
      _placeDetailsUsed = prefs.getInt(_kDetailsCount) ?? 0;
      _routesProUsed = prefs.getInt(_kRoutesCount) ?? 0;
    } else {
      _apiMonth = nowMonth;
      _autocompleteUsed = 0;
      _placeDetailsUsed = 0;
      _routesProUsed = 0;
      await _persistApiCounts(prefs);
    }

    final rawTrips = prefs.getString(_kTrips);
    if (rawTrips != null && rawTrips.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTrips) as List<dynamic>;
        _trips = decoded
            .whereType<Map<String, dynamic>>()
            .map(TripBatteryLog.fromJson)
            .whereType<TripBatteryLog>()
            .take(maxSavedTrips)
            .toList();
      } catch (_) {
        _trips = [];
      }
    }
  }

  void _ensureCurrentMonth([DateTime? now]) {
    final key = _currentMonthKey(now);
    if (_apiMonth != key) {
      _apiMonth = key;
      _autocompleteUsed = 0;
      _placeDetailsUsed = 0;
      _routesProUsed = 0;
    }
  }

  Future<void> recordApiCall(GoogleApiSku sku, {DateTime? now}) async {
    _ensureCurrentMonth(now);
    switch (sku) {
      case GoogleApiSku.autocomplete:
        _autocompleteUsed++;
      case GoogleApiSku.placeDetails:
        _placeDetailsUsed++;
      case GoogleApiSku.computeRoutesPro:
        _routesProUsed++;
    }
    final prefs = await SharedPreferences.getInstance();
    await _persistApiCounts(prefs);
  }

  Future<void> _persistApiCounts(SharedPreferences prefs) async {
    await prefs.setString(_kApiMonth, _apiMonth);
    await prefs.setInt(_kAutoCount, _autocompleteUsed);
    await prefs.setInt(_kDetailsCount, _placeDetailsUsed);
    await prefs.setInt(_kRoutesCount, _routesProUsed);
  }

  Future<void> setIndiaBilling(bool value) async {
    _indiaBilling = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kIndiaBilling, value);
  }

  Future<void> setBatteryCapacityMah(int mah) async {
    _batteryCapacityMah = mah.clamp(300, 10000);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kBatteryCap, _batteryCapacityMah);
  }

  Future<void> setPodBatteryMa(int ma) async {
    _podBatteryMa = ma.clamp(50, 500);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kPodDrawMa, _podBatteryMa);
  }

  Future<void> resetApiCounts() async {
    _apiMonth = _currentMonthKey();
    _autocompleteUsed = 0;
    _placeDetailsUsed = 0;
    _routesProUsed = 0;
    final prefs = await SharedPreferences.getInstance();
    await _persistApiCounts(prefs);
  }

  void startTrip(String destinationName, {DateTime? startedAt}) {
    _tripStartAt = startedAt ?? DateTime.now();
    _tripDest = destinationName.trim().isEmpty ? 'Trip' : destinationName.trim();
    _tripBleFrames = 0;
    _tripBleBytes = 0;
  }

  void recordBleFrame(int byteLength) {
    if (_tripStartAt == null) return;
    _tripBleFrames++;
    _tripBleBytes += math.max(0, byteLength);
  }

  /// Finalize the active trip and save its estimated mAh consumption.
  /// Returns null if no trip was active or if duration is shorter than [minDurationSeconds].
  Future<TripBatteryLog?> endTrip({
    required double distanceMeters,
    DateTime? endedAt,
    int minDurationSeconds = 5,
  }) async {
    final start = _tripStartAt;
    if (start == null) return null;
    final end = endedAt ?? DateTime.now();
    final durationSec = math.max(0, end.difference(start).inSeconds);
    final frames = _tripBleFrames;
    final bytes = _tripBleBytes;
    final dest = _tripDest;

    _tripStartAt = null;
    _tripDest = '';
    _tripBleFrames = 0;
    _tripBleBytes = 0;

    if (durationSec < minDurationSeconds) return null;

    final avgMa = _effectiveAvgMa(durationSec.toDouble(), frames);
    final estMah = avgMa * (durationSec / 3600.0);
    final log = TripBatteryLog(
      destination: dest,
      startedAtMs: start.millisecondsSinceEpoch,
      durationSeconds: durationSec,
      distanceKm: math.max(0.0, distanceMeters / 1000.0),
      estimatedMah: estMah,
      avgBatteryMa: avgMa,
      bleFramesSent: frames,
      bleKbSent: bytes / 1024.0,
    );

    _trips = [log, ..._trips].take(maxSavedTrips).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTrips, jsonEncode(_trips.map((t) => t.toJson()).toList()));
    return log;
  }

  Future<void> clearTrips() async {
    _trips = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kTrips);
  }

  static String formatDurationShort(int seconds) {
    final s = math.max(0, seconds);
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final r = s % 60;
    if (h > 0) return '${h}h ${m}m';
    if (m > 0) return '${m}m ${r}s';
    return '${r}s';
  }
}
