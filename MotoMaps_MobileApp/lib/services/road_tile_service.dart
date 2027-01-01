import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../models/nav_models.dart';
import 'mvt_road_decoder.dart';

class DecodedRoadTile {
  final int z;
  final int x;
  final int y;
  final Uint8List? lum; // Optional legacy 256x256 grayscale luminance fallback
  final DecodedVectorRoads? vectorRoads; // Crisp OpenFreeMap MVT road centerlines

  const DecodedRoadTile({
    required this.z,
    required this.x,
    required this.y,
    this.lum,
    this.vectorRoads,
  });
}

class RoadTileSnapshot {
  final int zoom;
  final Map<String, DecodedRoadTile> tiles;

  const RoadTileSnapshot({required this.zoom, required this.tiles});
}

/// Fast LRU-cached OpenFreeMap vector road tile provider (no API key required).
///
/// Decodes only the `transportation` LineStrings into compact integer polylines
/// so surrounding grey roads stay razor-straight, uniform-width, and completely
/// free of baked-in text labels or JPEG blur at every zoom (40m to 2km) and heading.
class RoadTileService {
  static const int tileSize = 256;
  static const int maxVectorZoom = 14;
  static const int _maxCachedTiles = 36;
  static const String _fallbackTemplate =
      'https://tiles.openfreemap.org/planet/20261214_190122_pt/{z}/{x}/{y}.pbf';

  final LinkedHashMap<String, DecodedRoadTile> _cache = LinkedHashMap();
  final Set<String> _inFlight = {};
  String? _tileTemplate;
  Future<String>? _templateFetch;

  static String tileKey(int z, int x, int y) => '$z/$x/$y';

  /// Pick the cleanest vector tile zoom for the requested TFT px-per-meter scale.
  /// Capped at z=14 (OpenFreeMap's max native detail: 0.59m precision over 2.4km tiles).
  static int pickZoom(double latDeg, double pxPerMeter) {
    final latRad = latDeg * math.pi / 180.0;
    final targetMpp = 1.0 / pxPerMeter.clamp(0.05, 12.0);
    final rawZ = math.log((156543.03392 * math.cos(latRad)) / targetMpp) / math.ln2;
    return rawZ.round().clamp(12, maxVectorZoom);
  }

  /// Convert lat/lon to continuous global Web Mercator pixel coordinate at zoom [z].
  static (double, double) latLonToWorldPx(double latDeg, double lonDeg, int z) {
    final worldPx = tileSize * (1 << z).toDouble();
    final clampedLat = latDeg.clamp(-85.0511, 85.0511);
    final latRad = clampedLat * math.pi / 180.0;
    final wx = ((lonDeg + 180.0) / 360.0) * worldPx;
    final wy = (1.0 -
            (math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi)) /
        2.0 *
        worldPx;
    return (wx, wy);
  }

  static double metersPerTilePx(double latDeg, int z) {
    final latRad = latDeg * math.pi / 180.0;
    return 156543.03392 * math.cos(latRad) / (1 << z);
  }

  /// Snapshot of cached tiles for the zoom level matching [pxPerMeter].
  RoadTileSnapshot snapshotFor(GeoPoint center, double pxPerMeter) {
    final z = pickZoom(center.lat, pxPerMeter);
    final out = <String, DecodedRoadTile>{};
    for (final entry in _cache.entries) {
      if (entry.value.z == z) {
        out[entry.key] = entry.value;
      }
    }
    return RoadTileSnapshot(zoom: z, tiles: out);
  }

  /// Ensure all vector road tiles covering the circular 240x240 view are loaded.
  /// Returns true if at least one new tile finished loading.
  Future<bool> ensureVisibleTiles(GeoPoint center, double pxPerMeter) async {
    final z = pickZoom(center.lat, pxPerMeter);
    final maxTile = (1 << z) - 1;
    final mpp = metersPerTilePx(center.lat, z);
    final radiusTilePx = (145.0 / pxPerMeter.clamp(0.05, 12.0)) / mpp;
    final (wx, wy) = latLonToWorldPx(center.lat, center.lon, z);

    final minTx = ((wx - radiusTilePx) / tileSize).floor().clamp(0, maxTile);
    final maxTx = ((wx + radiusTilePx) / tileSize).floor().clamp(0, maxTile);
    final minTy = ((wy - radiusTilePx) / tileSize).floor().clamp(0, maxTile);
    final maxTy = ((wy + radiusTilePx) / tileSize).floor().clamp(0, maxTile);

    final needed = <(int, int)>[];
    for (int ty = minTy; ty <= maxTy; ty++) {
      for (int tx = minTx; tx <= maxTx; tx++) {
        final key = tileKey(z, tx, ty);
        if (_cache.containsKey(key)) {
          final existing = _cache.remove(key)!;
          _cache[key] = existing;
          continue;
        }
        if (!_inFlight.contains(key)) {
          needed.add((tx, ty));
        }
      }
    }

    if (needed.isEmpty) return false;

    final futures = needed.map((coord) => _fetchTile(z, coord.$1, coord.$2)).toList();
    final results = await Future.wait(futures);
    return results.any((ok) => ok);
  }

  Future<String> _resolveTemplate() {
    final cached = _tileTemplate;
    if (cached != null) return Future.value(cached);
    return _templateFetch ??= () async {
      try {
        final resp = await http
            .get(
              Uri.https('tiles.openfreemap.org', '/planet'),
              headers: const {'User-Agent': 'com.motomaps.motomaps_mobile/1.0'},
            )
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final tiles = json['tiles'];
          if (tiles is List && tiles.isNotEmpty && tiles.first is String) {
            final tpl = tiles.first as String;
            if (tpl.contains('{z}') && tpl.contains('{x}') && tpl.contains('{y}')) {
              _tileTemplate = tpl;
              return tpl;
            }
          }
        }
      } catch (_) {}
      _tileTemplate = _fallbackTemplate;
      return _fallbackTemplate;
    }();
  }

  Future<bool> _fetchTile(int z, int x, int y) async {
    final key = tileKey(z, x, y);
    _inFlight.add(key);
    try {
      final tpl = await _resolveTemplate();
      final url = tpl
          .replaceAll('{z}', '$z')
          .replaceAll('{x}', '$x')
          .replaceAll('{y}', '$y');
      final resp = await http
          .get(
            Uri.parse(url),
            headers: const {'User-Agent': 'com.motomaps.motomaps_mobile/1.0'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
        return false;
      }

      final vector = MvtRoadDecoder.decodeTransportation(resp.bodyBytes);
      if (vector == null) return false;

      _cache[key] = DecodedRoadTile(z: z, x: x, y: y, vectorRoads: vector);
      while (_cache.length > _maxCachedTiles) {
        _cache.remove(_cache.keys.first);
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _inFlight.remove(key);
    }
  }
}
