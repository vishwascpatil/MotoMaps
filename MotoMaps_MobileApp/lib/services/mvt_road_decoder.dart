import 'dart:convert';
import 'dart:typed_data';

/// A single road polyline extracted from an MVT `transportation` layer.
///
/// Coordinates are packed `[x0, y0, x1, y1, ...]` in tile-local units (`0..extent`).
/// [rank]: 1 = minor/service, 2 = tertiary/secondary, 3 = primary/trunk/motorway.
class VectorRoad {
  final int rank;
  final Int16List xy;

  const VectorRoad({required this.rank, required this.xy});
}

/// A single building footprint polygon extracted from an MVT `building` layer.
class BuildingPoly {
  final int heightM;
  final Int16List xy;

  const BuildingPoly({required this.heightM, required this.xy});
}

/// Decoded vector road + optional building bundle for one `{z}/{x}/{y}` tile.
class DecodedVectorRoads {
  final int extent;
  final List<VectorRoad> roads;
  final List<BuildingPoly> buildings;

  const DecodedVectorRoads({
    required this.extent,
    required this.roads,
    this.buildings = const [],
  });
}

/// Zero-dependency Mapbox Vector Tile (MVT) decoder that extracts ONLY road
/// LineStrings from the `transportation` layer, discarding buildings, POIs,
/// labels, and water immediately for tiny memory footprint and razor-sharp
/// heading-up rendering at any zoom level.
class MvtRoadDecoder {
  static DecodedVectorRoads? decodeTransportation(Uint8List bytes) {
    // Bail cleanly if caller passed gzip-compressed bytes instead of raw protobuf.
    if (bytes.length < 4 || (bytes[0] == 0x1F && bytes[1] == 0x8B)) {
      return null;
    }

    int extent = 4096;
    List<VectorRoad>? roads;
    List<BuildingPoly> buildings = const [];

    int pos = 0;
    final len = bytes.length;
    while (pos < len) {
      final (tag, p1) = _readVarint(bytes, pos, len);
      if (p1 < 0) break;
      pos = p1;
      final field = tag >> 3;
      final wire = tag & 7;
      if (field == 3 && wire == 2) {
        final (layerLen, p2) = _readVarint(bytes, pos, len);
        if (p2 < 0 || p2 + layerLen > len) break;
        final layerEnd = p2 + layerLen;
        if (roads == null) {
          final decoded = _decodeLayer(bytes, p2, layerEnd);
          if (decoded != null) {
            extent = decoded.extent;
            roads = decoded.roads;
          }
        }
        if (buildings.isEmpty) {
          final b = _decodeBuildingLayer(bytes, p2, layerEnd);
          if (b != null && b.isNotEmpty) {
            buildings = b;
          }
        }
        if (roads != null && buildings.isNotEmpty) break;
        pos = layerEnd;
      } else {
        pos = _skipField(bytes, pos, len, wire);
        if (pos < 0) break;
      }
    }
    if (roads == null) return null;
    return DecodedVectorRoads(extent: extent, roads: roads, buildings: buildings);
  }

  static DecodedVectorRoads? _decodeLayer(Uint8List buf, int start, int end) {
    String? name;
    int extent = 4096;
    final keys = <String>[];
    final strVals = <String?>[];
    final featRanges = <(int, int)>[];

    int pos = start;
    while (pos < end) {
      final (tag, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) return null;
      pos = p1;
      final field = tag >> 3;
      final wire = tag & 7;

      if (field == 1 && wire == 2) {
        final (sLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + sLen > end) return null;
        name = utf8.decode(buf.sublist(p2, p2 + sLen), allowMalformed: true);
        if (name != 'transportation') return null;
        pos = p2 + sLen;
      } else if (field == 2 && wire == 2) {
        final (fLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + fLen > end) return null;
        featRanges.add((p2, p2 + fLen));
        pos = p2 + fLen;
      } else if (field == 3 && wire == 2) {
        final (kLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + kLen > end) return null;
        keys.add(utf8.decode(buf.sublist(p2, p2 + kLen), allowMalformed: true));
        pos = p2 + kLen;
      } else if (field == 4 && wire == 2) {
        final (vLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + vLen > end) return null;
        strVals.add(_decodeValueString(buf, p2, p2 + vLen));
        pos = p2 + vLen;
      } else if (field == 5 && wire == 0) {
        final (v, p2) = _readVarint(buf, pos, end);
        if (p2 < 0) return null;
        if (v > 0) extent = v;
        pos = p2;
      } else {
        pos = _skipField(buf, pos, end, wire);
        if (pos < 0) return null;
      }
    }

    if (name != 'transportation' || featRanges.isEmpty) return null;

    final classKeyIdx = keys.indexOf('class');
    final serviceKeyIdx = keys.indexOf('service');
    final roads = <VectorRoad>[];

    for (final (fStart, fEnd) in featRanges) {
      int fp = fStart;
      int geomType = 0;
      int tagsStart = -1;
      int tagsEnd = -1;
      int geomStart = -1;
      int geomEnd = -1;

      while (fp < fEnd) {
        final (tag, p1) = _readVarint(buf, fp, fEnd);
        if (p1 < 0) break;
        fp = p1;
        final field = tag >> 3;
        final wire = tag & 7;

        if (field == 2 && wire == 2) {
          final (tLen, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0 || p2 + tLen > fEnd) break;
          tagsStart = p2;
          tagsEnd = p2 + tLen;
          fp = tagsEnd;
        } else if (field == 3 && wire == 0) {
          final (v, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0) break;
          geomType = v;
          fp = p2;
        } else if (field == 4 && wire == 2) {
          final (gLen, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0 || p2 + gLen > fEnd) break;
          geomStart = p2;
          geomEnd = p2 + gLen;
          fp = geomEnd;
        } else {
          fp = _skipField(buf, fp, fEnd, wire);
          if (fp < 0) break;
        }
      }

      // Only LineString geometries (2) are road centerlines.
      if (geomType != 2 || geomStart < 0 || tagsStart < 0) continue;

      String? roadClass;
      String? serviceType;
      int tp = tagsStart;
      while (tp < tagsEnd) {
        final (ki, p1) = _readVarint(buf, tp, tagsEnd);
        if (p1 < 0) break;
        final (vi, p2) = _readVarint(buf, p1, tagsEnd);
        if (p2 < 0) break;
        tp = p2;
        if (vi >= 0 && vi < strVals.length) {
          if (ki == classKeyIdx) {
            roadClass = strVals[vi];
          } else if (ki == serviceKeyIdx) {
            serviceType = strVals[vi];
          }
        }
      }

      final rank = _rankFor(roadClass, serviceType);
      if (rank == 0) continue;

      _decodeLineStrings(buf, geomStart, geomEnd, rank, roads);
    }

    return DecodedVectorRoads(extent: extent, roads: roads);
  }

  static int _rankFor(String? roadClass, String? serviceType) {
    switch (roadClass) {
      case 'motorway':
      case 'trunk':
      case 'primary':
        return 3;
      case 'secondary':
      case 'tertiary':
      case 'busway':
        return 2;
      case 'minor':
      case 'unclassified':
      case 'living_street':
      case 'raceway':
        return 1;
      case 'service':
        // Skip tiny parking aisles and private driveways so round TFT stays crisp.
        if (serviceType == 'parking_aisle' || serviceType == 'driveway') {
          return 0;
        }
        return 1;
      default:
        return 0;
    }
  }

  static void _decodeLineStrings(
    Uint8List buf,
    int start,
    int end,
    int rank,
    List<VectorRoad> out,
  ) {
    int pos = start;
    int cx = 0;
    int cy = 0;
    final pts = <int>[];

    void flush() {
      if (pts.length >= 4) {
        out.add(VectorRoad(rank: rank, xy: Int16List.fromList(pts)));
      }
      pts.clear();
    }

    while (pos < end) {
      final (cmdInt, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) break;
      pos = p1;
      final cmdId = cmdInt & 0x7;
      final count = cmdInt >> 3;

      if (cmdId == 1) {
        // MoveTo
        for (int i = 0; i < count; i++) {
          final (dxRaw, p2) = _readVarint(buf, pos, end);
          if (p2 < 0) return;
          final (dyRaw, p3) = _readVarint(buf, p2, end);
          if (p3 < 0) return;
          pos = p3;
          cx += _zigzag(dxRaw);
          cy += _zigzag(dyRaw);
          flush();
          pts.add(cx.clamp(-32768, 32767));
          pts.add(cy.clamp(-32768, 32767));
        }
      } else if (cmdId == 2) {
        // LineTo
        for (int i = 0; i < count; i++) {
          final (dxRaw, p2) = _readVarint(buf, pos, end);
          if (p2 < 0) return;
          final (dyRaw, p3) = _readVarint(buf, p2, end);
          if (p3 < 0) return;
          pos = p3;
          cx += _zigzag(dxRaw);
          cy += _zigzag(dyRaw);
          pts.add(cx.clamp(-32768, 32767));
          pts.add(cy.clamp(-32768, 32767));
        }
      } else if (cmdId == 7) {
        // ClosePath (rare on LineStrings)
        if (pts.length >= 4) {
          pts.add(pts[0]);
          pts.add(pts[1]);
        }
      } else {
        break;
      }
    }
    flush();
  }

  static List<BuildingPoly>? _decodeBuildingLayer(Uint8List buf, int start, int end) {
    String? name;
    final keys = <String>[];
    final numVals = <double?>[];
    final featRanges = <(int, int)>[];

    int pos = start;
    while (pos < end) {
      final (tag, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) return null;
      pos = p1;
      final field = tag >> 3;
      final wire = tag & 7;

      if (field == 1 && wire == 2) {
        final (sLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + sLen > end) return null;
        name = utf8.decode(buf.sublist(p2, p2 + sLen), allowMalformed: true);
        if (name != 'building') return null;
        pos = p2 + sLen;
      } else if (field == 2 && wire == 2) {
        final (fLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + fLen > end) return null;
        featRanges.add((p2, p2 + fLen));
        pos = p2 + fLen;
      } else if (field == 3 && wire == 2) {
        final (kLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + kLen > end) return null;
        keys.add(utf8.decode(buf.sublist(p2, p2 + kLen), allowMalformed: true));
        pos = p2 + kLen;
      } else if (field == 4 && wire == 2) {
        final (vLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + vLen > end) return null;
        numVals.add(_decodeValueNumber(buf, p2, p2 + vLen));
        pos = p2 + vLen;
      } else {
        pos = _skipField(buf, pos, end, wire);
        if (pos < 0) return null;
      }
    }

    if (name != 'building' || featRanges.isEmpty) return null;
    final heightKeyIdx = keys.indexOf('render_height');
    final out = <BuildingPoly>[];
    const maxBuildingsPerTile = 12000;

    for (final (fStart, fEnd) in featRanges) {
      if (out.length >= maxBuildingsPerTile) break;
      int fp = fStart;
      int geomType = 0;
      int tagsStart = -1;
      int tagsEnd = -1;
      int geomStart = -1;
      int geomEnd = -1;

      while (fp < fEnd) {
        final (tag, p1) = _readVarint(buf, fp, fEnd);
        if (p1 < 0) break;
        fp = p1;
        final field = tag >> 3;
        final wire = tag & 7;
        if (field == 2 && wire == 2) {
          final (tLen, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0 || p2 + tLen > fEnd) break;
          tagsStart = p2;
          tagsEnd = p2 + tLen;
          fp = tagsEnd;
        } else if (field == 3 && wire == 0) {
          final (v, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0) break;
          geomType = v;
          fp = p2;
        } else if (field == 4 && wire == 2) {
          final (gLen, p2) = _readVarint(buf, fp, fEnd);
          if (p2 < 0 || p2 + gLen > fEnd) break;
          geomStart = p2;
          geomEnd = p2 + gLen;
          fp = geomEnd;
        } else {
          fp = _skipField(buf, fp, fEnd, wire);
          if (fp < 0) break;
        }
      }

      if (geomType != 3 || geomStart < 0) continue; // Polygon only

      int heightM = 12;
      if (heightKeyIdx >= 0 && tagsStart >= 0) {
        int tp = tagsStart;
        while (tp < tagsEnd) {
          final (ki, p1) = _readVarint(buf, tp, tagsEnd);
          if (p1 < 0) break;
          final (vi, p2) = _readVarint(buf, p1, tagsEnd);
          if (p2 < 0) break;
          tp = p2;
          if (ki == heightKeyIdx && vi >= 0 && vi < numVals.length) {
            final hv = numVals[vi];
            if (hv != null && hv > 0) {
              heightM = hv.round().clamp(8, 120);
            }
          }
        }
      }

      _decodePolygonOuterRings(buf, geomStart, geomEnd, heightM, out, maxBuildingsPerTile);
    }
    return out;
  }

  static void _decodePolygonOuterRings(
    Uint8List buf,
    int start,
    int end,
    int heightM,
    List<BuildingPoly> out,
    int maxCount,
  ) {
    int pos = start;
    int cx = 0;
    int cy = 0;
    final pts = <int>[];

    void flushRing() {
      if (pts.length >= 6) {
        int minX = pts[0], maxX = pts[0], minY = pts[1], maxY = pts[1];
        for (int i = 2; i < pts.length; i += 2) {
          final x = pts[i], y = pts[i + 1];
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
        // Skip tiny sub-pixel slivers so rendering & BLE RLE stay fast.
        if ((maxX - minX) >= 14 || (maxY - minY) >= 14) {
          if (out.length < maxCount) {
            out.add(BuildingPoly(heightM: heightM, xy: Int16List.fromList(pts)));
          }
        }
      }
      pts.clear();
    }

    while (pos < end) {
      final (cmdInt, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) break;
      pos = p1;
      final cmdId = cmdInt & 0x7;
      final count = cmdInt >> 3;

      if (cmdId == 1) {
        for (int i = 0; i < count; i++) {
          final (dxRaw, p2) = _readVarint(buf, pos, end);
          if (p2 < 0) return;
          final (dyRaw, p3) = _readVarint(buf, p2, end);
          if (p3 < 0) return;
          pos = p3;
          cx += _zigzag(dxRaw);
          cy += _zigzag(dyRaw);
          flushRing();
          pts.add(cx.clamp(-32768, 32767));
          pts.add(cy.clamp(-32768, 32767));
        }
      } else if (cmdId == 2) {
        for (int i = 0; i < count; i++) {
          final (dxRaw, p2) = _readVarint(buf, pos, end);
          if (p2 < 0) return;
          final (dyRaw, p3) = _readVarint(buf, p2, end);
          if (p3 < 0) return;
          pos = p3;
          cx += _zigzag(dxRaw);
          cy += _zigzag(dyRaw);
          pts.add(cx.clamp(-32768, 32767));
          pts.add(cy.clamp(-32768, 32767));
        }
      } else if (cmdId == 7) {
        flushRing();
      } else {
        break;
      }
    }
    flushRing();
  }

  static double? _decodeValueNumber(Uint8List buf, int start, int end) {
    int pos = start;
    while (pos < end) {
      final (tag, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) return null;
      pos = p1;
      final field = tag >> 3;
      final wire = tag & 7;
      if (field == 2 && wire == 5 && pos + 4 <= end) {
        return ByteData.sublistView(buf, pos, pos + 4).getFloat32(0, Endian.little);
      } else if (field == 3 && wire == 1 && pos + 8 <= end) {
        return ByteData.sublistView(buf, pos, pos + 8).getFloat64(0, Endian.little);
      } else if ((field == 4 || field == 5) && wire == 0) {
        final (v, p2) = _readVarint(buf, pos, end);
        return p2 >= 0 ? v.toDouble() : null;
      } else if (field == 6 && wire == 0) {
        final (v, p2) = _readVarint(buf, pos, end);
        return p2 >= 0 ? _zigzag(v).toDouble() : null;
      } else {
        pos = _skipField(buf, pos, end, wire);
        if (pos < 0) return null;
      }
    }
    return null;
  }

  static String? _decodeValueString(Uint8List buf, int start, int end) {
    int pos = start;
    while (pos < end) {
      final (tag, p1) = _readVarint(buf, pos, end);
      if (p1 < 0) return null;
      pos = p1;
      final field = tag >> 3;
      final wire = tag & 7;
      if (field == 1 && wire == 2) {
        final (sLen, p2) = _readVarint(buf, pos, end);
        if (p2 < 0 || p2 + sLen > end) return null;
        return utf8.decode(buf.sublist(p2, p2 + sLen), allowMalformed: true);
      } else {
        pos = _skipField(buf, pos, end, wire);
        if (pos < 0) return null;
      }
    }
    return null;
  }

  static int _zigzag(int v) => (v >>> 1) ^ -(v & 1);

  static (int, int) _readVarint(Uint8List buf, int pos, int end) {
    int result = 0;
    int shift = 0;
    while (pos < end) {
      final b = buf[pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return (result, pos);
      shift += 7;
      if (shift > 63) return (0, -1);
    }
    return (0, -1);
  }

  static int _skipField(Uint8List buf, int pos, int end, int wire) {
    switch (wire) {
      case 0:
        final (_, next) = _readVarint(buf, pos, end);
        return next;
      case 1:
        return pos + 8 <= end ? pos + 8 : -1;
      case 2:
        final (len, p1) = _readVarint(buf, pos, end);
        if (p1 < 0 || p1 + len > end) return -1;
        return p1 + len;
      case 5:
        return pos + 4 <= end ? pos + 4 : -1;
      default:
        return -1;
    }
  }
}
