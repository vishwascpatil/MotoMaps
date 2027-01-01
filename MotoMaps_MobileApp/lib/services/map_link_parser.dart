import 'package:http/http.dart' as http;
import '../models/nav_models.dart';

class ParsedMapDestination {
  final GeoPoint? location;
  final String? query;
  final String label;

  const ParsedMapDestination({
    this.location,
    this.query,
    required this.label,
  });

  bool get hasCoordinates => location != null;
}

/// Parses incoming geo:, google.navigation:, motomaps://, maps://, Google Maps URLs,
/// short maps.app.goo.gl / goo.gl/maps links, and plain shared text from WhatsApp/Swiggy/Zomato.
class MapLinkParser {
  static final RegExp _latLngRe = RegExp(r'(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)');
  static final RegExp _exactPinRe = RegExp(r'!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)');
  static final RegExp _atCoordRe = RegExp(r'@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)');
  static final RegExp _dmsRe = RegExp(
    r'''(\d{1,3})°(\d{1,2})'([\d.]+)"?\s*([NSns])[\s,+]+(\d{1,3})°(\d{1,2})'([\d.]+)"?\s*([EWew])''',
  );
  static final RegExp _urlInTextRe = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
  static final RegExp _geoLabelRe = RegExp(r'\(([^)]+)\)');
  static final RegExp _metaRefreshRe = RegExp(
    r'''content\s*=\s*["'][^"']*url\s*=\s*([^"'>\s]+)''',
    caseSensitive: false,
  );
  static final RegExp _ogUrlRe = RegExp(
    r'''property\s*=\s*["']og:url["'][^>]*content\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _canonicalRe = RegExp(
    r'''rel\s*=\s*["']canonical["'][^>]*href\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _ogTitleRe = RegExp(
    r'''property\s*=\s*["']og:title["'][^>]*content\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _htmlTitleRe = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false);
  static final RegExp _embeddedGoogleMapsRe = RegExp(
    r'''https?://(?:www\.|maps\.)?google\.[a-z.]+/maps[^\s"'<>\\]*''',
    caseSensitive: false,
  );

  static const String _browserUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// Follow HTTP redirects and inspect HTML meta tags / canonical URLs for short links
  /// (`maps.app.goo.gl`, `goo.gl/maps`, or coordinate-less Google Maps URLs).
  static Future<String> resolveShortLinkIfNeeded(String rawInput) async {
    final trimmed = rawInput.trim();
    final extracted = _extractCleanUrl(trimmed);
    if (extracted == null) return trimmed;

    // Immediately unwrap nested link=/continue= parameters if already present.
    final unwrappedInitial = _unwrapNestedUrl(extracted);
    if (unwrappedInitial != null && unwrappedInitial != extracted) {
      final parsedInner = parse(unwrappedInitial);
      if (parsedInner != null && parsedInner.hasCoordinates) {
        return unwrappedInitial;
      }
    }

    String current = unwrappedInitial ?? extracted;
    final uri = Uri.tryParse(current);
    if (uri == null) return trimmed;

    final host = uri.host.toLowerCase();
    final isShort = host == 'maps.app.goo.gl' ||
        host.endsWith('.app.goo.gl') ||
        (host == 'goo.gl' && uri.path.toLowerCase().startsWith('/maps'));

    final alreadyParsed = parse(current);
    if (!isShort && alreadyParsed != null && alreadyParsed.hasCoordinates) {
      return current;
    }
    if (!isShort && !host.contains('google.')) {
      return trimmed;
    }

    final client = http.Client();
    try {
      for (int hop = 0; hop < 8; hop++) {
        final target = Uri.tryParse(current);
        if (target == null) break;

        final req = http.Request('GET', target)
          ..followRedirects = false
          ..headers['User-Agent'] = _browserUa
          ..headers['Accept'] = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'
          ..headers['Accept-Language'] = 'en-US,en;q=0.9';

        final resp = await client.send(req).timeout(const Duration(seconds: 7));
        final location = resp.headers['location'];
        if (resp.statusCode >= 300 &&
            resp.statusCode < 400 &&
            location != null &&
            location.isNotEmpty) {
          await resp.stream.drain<void>();
          final nextRaw = target.resolve(location).toString();
          final next = _unwrapNestedUrl(nextRaw) ?? nextRaw;
          current = next;
          final parsed = parse(current);
          if (parsed != null && parsed.hasCoordinates) {
            return current;
          }
          continue;
        }

        // Handle 200 OK HTML interstitials (Firebase Dynamic Link / meta refresh / og:url / og:title)
        final ct = (resp.headers['content-type'] ?? '').toLowerCase();
        if (resp.statusCode == 200 && (ct.contains('html') || ct.isEmpty)) {
          final bytes = await resp.stream.toBytes().timeout(const Duration(seconds: 6));
          final snippetLen = bytes.length > 65536 ? 65536 : bytes.length;
          final html = _unescapeHtml(String.fromCharCodes(bytes.take(snippetLen)));

          final candidate = _extractUrlFromHtml(html, baseUri: target);
          if (candidate != null) {
            final cleanCandidate = _unwrapNestedUrl(candidate) ?? candidate;
            final parsedCandidate = parse(cleanCandidate);
            if (parsedCandidate != null) {
              if (parsedCandidate.hasCoordinates) return cleanCandidate;
              current = cleanCandidate;
              continue;
            }
          }

          final exactPin = _extractExactPin(html);
          if (exactPin != null) {
            final title = _extractTitleFromHtml(html) ?? 'Destination';
            return 'motomaps://route?lat=${exactPin.lat}&lng=${exactPin.lon}'
                '&name=${Uri.encodeQueryComponent(title)}';
          }

          final staticCoord = _extractStaticMapCoord(html);
          if (staticCoord != null) {
            final title = _extractTitleFromHtml(html) ?? 'Destination';
            return 'motomaps://route?lat=${staticCoord.lat}&lng=${staticCoord.lon}'
                '&name=${Uri.encodeQueryComponent(title)}';
          }

          final title = _extractTitleFromHtml(html);
          if (title != null && title.isNotEmpty) {
            return 'motomaps://route?q=${Uri.encodeQueryComponent(title)}';
          }
        } else {
          await resp.stream.drain<void>();
        }
        break;
      }
    } catch (_) {
      // Return best URL we resolved so far.
    } finally {
      client.close();
    }
    return current;
  }

  /// Synchronously extract coordinates or place query from a link or shared text.
  static ParsedMapDestination? parse(String rawInput, {int depth = 0}) {
    if (depth > 3) return null;
    final input = rawInput.trim();
    if (input.isEmpty) return null;
    final lower = input.toLowerCase();

    // 1. geo: URI (e.g. geo:12.9756,77.6066?q=12.9756,77.6066(MG+Road) or geo:0,0?q=Indiranagar)
    if (lower.startsWith('geo:')) {
      return _parseGeoUri(input);
    }

    // 2. google.navigation: URI (e.g. google.navigation:q=12.9756,77.6066&mode=d)
    if (lower.startsWith('google.navigation:')) {
      return _parseGoogleNavigationUri(input);
    }

    // 3. Custom motomaps:// URI
    if (lower.startsWith('motomaps://')) {
      return _parseCustomUri(input);
    }

    // 4. Apple maps:// URI
    if (lower.startsWith('maps://')) {
      final asHttp = 'https://${input.substring('maps://'.length)}';
      final uri = Uri.tryParse(asHttp);
      if (uri != null) return _parseHttpMapsUrl(uri, depth: depth + 1);
    }

    // 5. Extract embedded URL from shared text (WhatsApp / Google Maps Share / Swiggy / Zomato)
    final urlStr = _extractCleanUrl(input);
    final urlMatch = _urlInTextRe.firstMatch(input);
    final prefixText = urlMatch != null ? input.substring(0, urlMatch.start).trim() : '';
    final fallbackLabel = _cleanTextLabel(prefixText);

    if (urlStr != null) {
      final unwrapped = _unwrapNestedUrl(urlStr);
      if (unwrapped != null && unwrapped != urlStr) {
        final nested = parse(unwrapped, depth: depth + 1);
        if (nested != null) return nested;
      }

      final uri = Uri.tryParse(urlStr);
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
        final parsed = _parseHttpMapsUrl(uri, fallbackLabel: fallbackLabel, depth: depth + 1);
        if (parsed != null) return parsed;
      }
    }

    // 6. Fallback: DMS or decimal coordinates anywhere in the text
    final dms = _extractDmsLatLng(input);
    if (dms != null) {
      return ParsedMapDestination(location: dms, label: fallbackLabel ?? 'Shared Location');
    }
    final coord = _extractNonZeroLatLng(input);
    if (coord != null) {
      return ParsedMapDestination(location: coord, label: fallbackLabel ?? 'Shared Location');
    }

    return null;
  }

  static String? _extractCleanUrl(String input) {
    final m = _urlInTextRe.firstMatch(input);
    if (m == null) return null;
    var url = m.group(0)!;
    // Strip trailing punctuation often appended by WhatsApp/SMS sentences.
    while (url.isNotEmpty) {
      final last = url[url.length - 1];
      if (last == '.' || last == ',' || last == ';' || last == '>' || last == '"' || last == "'") {
        url = url.substring(0, url.length - 1);
      } else if (last == ')' && !url.contains('(')) {
        url = url.substring(0, url.length - 1);
      } else {
        break;
      }
    }
    return url.isEmpty ? null : url;
  }

  static String? _unwrapNestedUrl(String urlStr) {
    final uri = Uri.tryParse(urlStr);
    if (uri == null) return null;
    final params = _safeSplitQuery(uri.query);
    for (final key in const ['link', 'continue', 'url', 'redirect_url', 'dest']) {
      final val = params[key];
      if (val != null && (val.startsWith('http://') || val.startsWith('https://'))) {
        return val;
      }
    }
    return null;
  }

  static Map<String, String> _safeSplitQuery(String query) {
    final out = <String, String>{};
    if (query.isEmpty) return out;
    for (final part in query.split('&')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      final rawKey = eq >= 0 ? part.substring(0, eq) : part;
      final rawVal = eq >= 0 ? part.substring(eq + 1) : '';
      final key = _safeDecodeComponent(rawKey).trim();
      final val = _safeDecodeComponent(rawVal).trim();
      if (key.isNotEmpty) out[key] = val;
    }
    return out;
  }

  static String _safeDecodeComponent(String raw) {
    try {
      return Uri.decodeQueryComponent(raw);
    } catch (_) {
      try {
        return Uri.decodeComponent(raw.replaceAll('+', ' '));
      } catch (_) {
        return raw.replaceAll('+', ' ');
      }
    }
  }

  static ParsedMapDestination? _parseGeoUri(String raw) {
    final withoutScheme = raw.substring(4);
    final qIdx = withoutScheme.indexOf('?');
    final coordPart = qIdx >= 0 ? withoutScheme.substring(0, qIdx) : withoutScheme;
    final queryPart = qIdx >= 0 ? withoutScheme.substring(qIdx + 1) : '';

    final baseCoord = _extractNonZeroLatLng(coordPart);
    final params = _safeSplitQuery(queryPart);
    final q = params['q']?.trim() ?? '';

    if (q.isNotEmpty) {
      final labelMatch = _geoLabelRe.firstMatch(q);
      final label = labelMatch?.group(1)?.replaceAll('+', ' ').trim();
      final qCoord = _extractNonZeroLatLng(q) ?? _extractDmsLatLng(q);
      if (qCoord != null) {
        return ParsedMapDestination(
          location: qCoord,
          label: (label != null && label.isNotEmpty) ? label : 'Destination',
        );
      }
      if (baseCoord != null) {
        return ParsedMapDestination(
          location: baseCoord,
          label: q.replaceAll('+', ' '),
        );
      }
      return ParsedMapDestination(
        query: q.replaceAll('+', ' '),
        label: q.replaceAll('+', ' '),
      );
    }

    if (baseCoord != null) {
      return ParsedMapDestination(location: baseCoord, label: 'Destination');
    }
    return null;
  }

  static ParsedMapDestination? _parseGoogleNavigationUri(String raw) {
    final body = raw.substring('google.navigation:'.length);
    final params = _safeSplitQuery(body);
    final q = params['q']?.trim() ?? '';
    if (q.isEmpty) return null;

    final coord = _extractNonZeroLatLng(q) ?? _extractDmsLatLng(q);
    if (coord != null) {
      final labelMatch = _geoLabelRe.firstMatch(q);
      final label = labelMatch?.group(1)?.replaceAll('+', ' ').trim();
      return ParsedMapDestination(
        location: coord,
        label: (label != null && label.isNotEmpty) ? label : 'Destination',
      );
    }
    return ParsedMapDestination(query: q, label: q);
  }

  static ParsedMapDestination? _parseCustomUri(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return null;
    final params = _safeSplitQuery(uri.query);
    final lat = double.tryParse(params['lat'] ?? '');
    final lng = double.tryParse(params['lng'] ?? params['lon'] ?? '');
    final name = params['name']?.trim() ?? params['q']?.trim() ?? '';
    if (lat != null && lng != null && _isValidLatLng(lat, lng)) {
      return ParsedMapDestination(
        location: GeoPoint(lat, lng),
        label: name.isNotEmpty ? name : 'Destination',
      );
    }
    if (name.isNotEmpty) {
      return ParsedMapDestination(query: name, label: name);
    }
    return null;
  }

  static ParsedMapDestination? _parseHttpMapsUrl(
    Uri uri, {
    String? fallbackLabel,
    int depth = 0,
  }) {
    final decodedFull = _safeDecodeFull(uri.toString());
    final params = _safeSplitQuery(uri.query);

    // Priority 0: check nested link=/continue= redirect wrappers
    for (final key in const ['link', 'continue', 'url']) {
      final nested = params[key];
      if (nested != null && (nested.startsWith('http://') || nested.startsWith('https://'))) {
        final parsed = parse(nested, depth: depth + 1);
        if (parsed != null) return parsed;
      }
    }

    // Priority 1: explicit destination/daddr/query/q/ll/center/sll/viewpoint parameters
    const paramKeys = ['destination', 'daddr', 'query', 'q', 'll', 'center', 'sll', 'viewpoint'];
    for (final key in paramKeys) {
      final val = params[key]?.trim();
      if (val == null || val.isEmpty) continue;
      final coord = _extractNonZeroLatLng(val) ?? _extractDmsLatLng(val);
      if (coord != null) {
        final labelMatch = _geoLabelRe.firstMatch(val);
        final label = labelMatch?.group(1)?.trim() ?? fallbackLabel ?? 'Destination';
        return ParsedMapDestination(location: coord, label: label);
      }
      final pin = _extractExactPin(decodedFull);
      if (pin != null) {
        return ParsedMapDestination(location: pin, label: val);
      }
      return ParsedMapDestination(query: val, label: val);
    }

    final segs = uri.pathSegments;

    // Extract place name from /maps/place/<name>/
    String? placeName = fallbackLabel;
    final placeIdx = segs.indexOf('place');
    if (placeIdx >= 0 && placeIdx + 1 < segs.length) {
      final rawName = _safeDecodeComponent(segs[placeIdx + 1]).trim();
      final dmsInName = _extractDmsLatLng(rawName);
      if (dmsInName != null) {
        return ParsedMapDestination(location: dmsInName, label: fallbackLabel ?? 'Destination');
      }
      final coordInName = _extractNonZeroLatLng(rawName);
      if (coordInName != null && _looksLikePureCoord(rawName)) {
        return ParsedMapDestination(location: coordInName, label: fallbackLabel ?? 'Destination');
      }
      if (rawName.isNotEmpty) {
        placeName = rawName;
      }
    }

    // Extract query from /maps/search/<query>/
    final searchIdx = segs.indexOf('search');
    if (searchIdx >= 0 && searchIdx + 1 < segs.length) {
      final rawQuery = _safeDecodeComponent(segs[searchIdx + 1]).trim();
      final coord = _extractNonZeroLatLng(rawQuery) ?? _extractDmsLatLng(rawQuery);
      if (coord != null) {
        return ParsedMapDestination(location: coord, label: fallbackLabel ?? 'Destination');
      }
      if (rawQuery.isNotEmpty) {
        placeName ??= rawQuery;
      }
    }

    // Extract destination from /maps/dir/<origin>/<destination>/
    final dirIdx = segs.indexOf('dir');
    if (dirIdx >= 0 && dirIdx + 1 < segs.length) {
      String? dirDest;
      for (int i = segs.length - 1; i > dirIdx; i--) {
        final s = _safeDecodeComponent(segs[i]).trim();
        if (s.isEmpty || s.startsWith('@') || s.startsWith('data=') || s.startsWith('am=')) {
          continue;
        }
        if (s.toLowerCase() == 'current location' || s.toLowerCase() == 'my location') {
          continue;
        }
        dirDest = s;
        break;
      }
      if (dirDest != null) {
        final coord = _extractNonZeroLatLng(dirDest) ?? _extractDmsLatLng(dirDest);
        if (coord != null) {
          return ParsedMapDestination(location: coord, label: fallbackLabel ?? 'Destination');
        }
        placeName ??= dirDest;
      }
    }

    // Priority 2: exact Google Maps pin (!3dLAT!4dLNG)
    final exactPin = _extractExactPin(decodedFull);
    if (exactPin != null) {
      return ParsedMapDestination(
        location: exactPin,
        label: (placeName != null && placeName.isNotEmpty) ? placeName : 'Destination',
      );
    }

    // Priority 3: viewport center (@lat,lng)
    final atMatch = _atCoordRe.firstMatch(decodedFull);
    if (atMatch != null) {
      final lat = double.tryParse(atMatch.group(1)!);
      final lng = double.tryParse(atMatch.group(2)!);
      if (lat != null && lng != null && _isValidLatLng(lat, lng)) {
        return ParsedMapDestination(
          location: GeoPoint(lat, lng),
          label: (placeName != null && placeName.isNotEmpty) ? placeName : 'Destination',
        );
      }
    }

    if (placeName != null && placeName.isNotEmpty) {
      return ParsedMapDestination(query: placeName, label: placeName);
    }
    return null;
  }

  static String? _extractUrlFromHtml(String html, {required Uri baseUri}) {
    for (final re in [_metaRefreshRe, _ogUrlRe, _canonicalRe]) {
      final m = re.firstMatch(html);
      if (m != null) {
        final raw = m.group(1)!.trim();
        if (raw.isNotEmpty && !raw.contains('maps.app.goo.gl')) {
          return baseUri.resolve(raw).toString();
        }
      }
    }
    final emb = _embeddedGoogleMapsRe.firstMatch(html);
    if (emb != null) return emb.group(0);
    return null;
  }

  static String? _extractTitleFromHtml(String html) {
    final og = _ogTitleRe.firstMatch(html)?.group(1)?.trim();
    final raw = (og != null && og.isNotEmpty) ? og : _htmlTitleRe.firstMatch(html)?.group(1)?.trim();
    if (raw == null || raw.isEmpty) return null;
    var clean = raw
        .replaceAll(RegExp(r'\s*[-·|]\s*Google Maps.*$', caseSensitive: false), '')
        .trim();
    if (clean.isEmpty ||
        clean.toLowerCase() == 'google maps' ||
        clean.toLowerCase() == 'before you continue to google maps') {
      return null;
    }
    // Strip trailing rating/address clutter separated by middle dot if too long
    if (clean.length > 80 && clean.contains('·')) {
      clean = clean.split('·').first.trim();
    }
    return clean;
  }

  static GeoPoint? _extractStaticMapCoord(String html) {
    final re = RegExp(r'(?:center|markers)=[^&"\s]*?(-?\d{1,2}\.\d+)(?:%2C|,)(-?\d{1,3}\.\d+)',
        caseSensitive: false);
    final m = re.firstMatch(html);
    if (m == null) return null;
    final lat = double.tryParse(m.group(1)!);
    final lng = double.tryParse(m.group(2)!);
    if (lat != null && lng != null && _isValidLatLng(lat, lng)) {
      if (lat.abs() < 0.0001 && lng.abs() < 0.0001) return null;
      return GeoPoint(lat, lng);
    }
    return null;
  }

  static String _unescapeHtml(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll(r'\u003d', '=')
      .replaceAll(r'\u0026', '&')
      .replaceAll(r'\u003D', '=')
      .replaceAll(r'\/', '/');

  static String _safeDecodeFull(String raw) {
    try {
      return Uri.decodeFull(raw);
    } catch (_) {
      return raw;
    }
  }

  static GeoPoint? _extractExactPin(String text) {
    final matches = _exactPinRe.allMatches(text);
    if (matches.isEmpty) return null;
    final last = matches.last;
    final lat = double.tryParse(last.group(1)!);
    final lng = double.tryParse(last.group(2)!);
    if (lat != null && lng != null && _isValidLatLng(lat, lng)) {
      return GeoPoint(lat, lng);
    }
    return null;
  }

  static GeoPoint? _extractDmsLatLng(String text) {
    final m = _dmsRe.firstMatch(text);
    if (m == null) return null;
    double lat = double.parse(m.group(1)!) +
        double.parse(m.group(2)!) / 60.0 +
        double.parse(m.group(3)!) / 3600.0;
    double lng = double.parse(m.group(5)!) +
        double.parse(m.group(6)!) / 60.0 +
        double.parse(m.group(7)!) / 3600.0;
    if (m.group(4)!.toUpperCase() == 'S') lat = -lat;
    if (m.group(8)!.toUpperCase() == 'W') lng = -lng;
    if (!_isValidLatLng(lat, lng)) return null;
    return GeoPoint(lat, lng);
  }

  static GeoPoint? _extractValidLatLng(String text) {
    final m = _latLngRe.firstMatch(text);
    if (m == null) return null;
    final lat = double.tryParse(m.group(1)!);
    final lng = double.tryParse(m.group(2)!);
    if (lat != null && lng != null && _isValidLatLng(lat, lng)) {
      return GeoPoint(lat, lng);
    }
    return null;
  }

  static GeoPoint? _extractNonZeroLatLng(String text) {
    final pt = _extractValidLatLng(text);
    if (pt == null) return null;
    if (pt.lat.abs() < 0.0001 && pt.lon.abs() < 0.0001) return null;
    return pt;
  }

  static bool _looksLikePureCoord(String s) {
    return RegExp(r'^\s*-?\d{1,2}\.\d+\s*,\s*-?\d{1,3}\.\d+\s*$').hasMatch(s);
  }

  static bool _isValidLatLng(double lat, double lng) {
    return lat >= -90.0 && lat <= 90.0 && lng >= -180.0 && lng <= 180.0;
  }

  static String? _cleanTextLabel(String raw) {
    if (raw.isEmpty) return null;
    final firstLine = raw.split('\n').first.trim();
    if (firstLine.isEmpty || firstLine.length > 48) return null;
    if (firstLine.toLowerCase().startsWith('http')) return null;
    return firstLine;
  }
}
