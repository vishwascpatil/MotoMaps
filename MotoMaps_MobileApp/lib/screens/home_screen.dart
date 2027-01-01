import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_haptics.dart';
import '../models/nav_models.dart';
import '../services/ble_service.dart';
import '../services/map_frame_encoder.dart';
import '../services/map_intent_service.dart';
import '../services/map_link_parser.dart';
import '../services/road_tile_service.dart';
import '../services/routing_service.dart';
import '../services/usage_tracker.dart';
import '../widgets/liquid_nav_bar.dart';
import '../widgets/live_tracking_map.dart';
import '../widgets/maplibre_3d_map.dart';
import 'settings_tab.dart';

enum _AppTab { map, settings }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const Color _ink = AppColors.textPrimary;
  static const Color _secondary = AppColors.textSecondary;
  static const Color _tertiary = AppColors.textMuted;
  static const Color _blue = AppColors.primaryBlue;
  static const Color _orange = AppColors.amberWarning;
  static const Color _red = AppColors.roseError;

  static const double _minPpm = MapFrameEncoder.minZoomPpm; // ~2.4 km radius
  static const double _maxPpm = MapFrameEncoder.maxZoomPpm; // 10 m radius

  final BleNavService _ble = BleNavService();
  final UsageTracker _usage = UsageTracker();
  late final RoutingService _routing = RoutingService(
    onGoogleApiCall: (sku) {
      unawaited(_usage.recordApiCall(sku).then((_) {
        if (mounted && _tab == _AppTab.settings) setState(() {});
      }));
    },
  );
  final RoadTileService _roadTiles = RoadTileService();
  final MapIntentService _intents = MapIntentService();
  final TextEditingController _searchCtrl = TextEditingController();
  StreamSubscription<String>? _intentSub;

  List<PlaceResult> _results = [];
  bool _searching = false;
  bool _loadingRoute = false;
  bool _locating = false;
  String? _errorText;

  ActiveRoute? _route;
  GeoPoint _riderPos = RoutingService.defaultBangaloreOrigin; // latest raw GPS fix
  GeoPoint _displayPos = RoutingService.defaultBangaloreOrigin; // smoothly interpolated pos
  GeoPoint? _lastHeadingFix;
  bool _hasRealFix = false;
  double _headingDeg = 0; // smoothly interpolated display heading
  double _targetHeadingDeg = 0; // raw/route-locked target heading
  double _speedKmh = 0;
  double _pxPerMeter = 0.72; // smoothly animated current zoom
  double _targetPxPerMeter = 0.72; // target zoom (auto-zoom or manual)
  bool _autoZoomEnabled = true;
  double _lastPrefetchedPpm = 0.72;
  String _googleMapsKey = '';
  bool _subscriptionActive = false;
  bool _useMapLibre3d = true;
  bool _autoStartOnLink = true;
  bool _autoReroute = true;
  bool _tftDarkMode = false;
  bool _tftBuildings3d = false;
  bool _showSummaryEvery5Min = true;
  bool _hapticsEnabled = true;
  bool _wasBleConnected = false;
  bool _wasArrived = false;
  int _lastZoomDetent = -1;
  _AppTab _tab = _AppTab.map;

  bool _navigating = false;
  bool _showLiveTraffic = true;
  bool _rerouting = false;
  bool _bleDirty = false;
  int _offRouteStreak = 0;
  DateTime? _lastRerouteAt;
  LocationPermission _locationPerm = LocationPermission.denied;

  int _animTick = 0;
  int _lastSentRleBytes = 0;
  DateTime? _routeStartedAt;
  bool _lastSummaryVisible = true;
  EncodedTftFrame? _lastFrame;

  Timer? _tickTimer;
  Timer? _smoothTimer;
  Timer? _trafficRefreshTimer;
  Timer? _arrivalResetTimer;
  Timer? _searchDebounce;
  Timer? _zoomSendTimer;
  StreamSubscription<Position>? _gpsSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ble.addListener(_onBleChange);
    // Latest-wins BLE pump: never drop a newer position/turn frame while a send is in flight.
    _ble.onReadyForNextFrame = _flushPendingBleFrame;
    _bootstrap();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 900), (_) => _onTick());
  }

  Future<void> _bootstrap() async {
    await _loadPrefs();
    _renderAndMaybeSend(forceSend: false);
    final initialLink = await _intents.initAndGetInitialLink();
    _intentSub = _intents.links.listen(_handleIncomingMapLink);
    await _detectCurrentLocationOnOpen();
    if (initialLink != null && mounted) {
      await _handleIncomingMapLink(initialLink);
    }
  }

  Future<void> _handleIncomingMapLink(String rawLink) async {
    if (mounted) {
      setState(() {
        _loadingRoute = true;
        _errorText = null;
      });
    }
    try {
      final resolved = await MapLinkParser.resolveShortLinkIfNeeded(rawLink);
      final parsed = MapLinkParser.parse(resolved) ?? MapLinkParser.parse(rawLink);
      if (parsed == null) {
        if (mounted) {
          final preview = rawLink.length > 64 ? '${rawLink.substring(0, 64)}...' : rawLink;
          setState(() {
            _loadingRoute = false;
            _errorText = 'Could not read destination from: $preview';
          });
        }
        return;
      }

      if (parsed.hasCoordinates) {
        await _selectDestination(
          PlaceResult(
            title: parsed.label,
            subtitle: 'Opened from link',
            location: parsed.location,
          ),
          autoStartNav: true,
        );
        return;
      }

      final q = parsed.query;
      if (q != null && q.isNotEmpty) {
        final hits = await _routing.searchPlaces(
          q,
          near: _riderPos,
          googleApiKey: _googleMapsKey,
        );
        if (hits.isNotEmpty) {
          await _selectDestination(hits.first, autoStartNav: true);
          return;
        }
      }

      if (mounted) {
        setState(() {
          _loadingRoute = false;
          _errorText = 'No destination match found for "$rawLink".';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingRoute = false;
          _errorText = 'Link error: $e';
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshLocationPermission();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ble.onReadyForNextFrame = null;
    _ble.removeListener(_onBleChange);
    _ble.dispose();
    _routing.dispose();
    _tickTimer?.cancel();
    _smoothTimer?.cancel();
    _trafficRefreshTimer?.cancel();
    _arrivalResetTimer?.cancel();
    _searchDebounce?.cancel();
    _zoomSendTimer?.cancel();
    _intentSub?.cancel();
    _intents.dispose();
    _gpsSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onBleChange() {
    if (_ble.isConnected && !_wasBleConnected) {
      AppHaptics.medium();
    }
    _wasBleConnected = _ble.isConnected;
    if (mounted) setState(() {});
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await _usage.load(prefs);
    if (!mounted) return;
    final haptics = prefs.getBool('haptics_enabled') ?? true;
    AppHaptics.enabled = haptics;
    setState(() {
      _googleMapsKey = prefs.getString('google_maps_key') ?? '';
      _subscriptionActive = prefs.getBool('google_subscription_active') ?? false;
      _useMapLibre3d = prefs.getBool('phone_map_use_maplibre') ?? true;
      _pxPerMeter = (prefs.getDouble('zoom_ppm') ?? 0.72).clamp(_minPpm, _maxPpm);
      _targetPxPerMeter = _pxPerMeter;
      _lastPrefetchedPpm = _pxPerMeter;
      _autoZoomEnabled = prefs.getBool('auto_zoom_enabled') ?? true;
      _autoStartOnLink = prefs.getBool('auto_start_link') ?? true;
      _autoReroute = prefs.getBool('auto_reroute') ?? true;
      _tftDarkMode = prefs.getBool('tft_dark_mode') ?? false;
      _tftBuildings3d = prefs.getBool('tft_buildings_3d') ?? false;
      _showSummaryEvery5Min = prefs.getBool('show_summary_5min') ?? true;
      _hapticsEnabled = haptics;
    });
  }

  Future<void> _saveBoolPref(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _resetAllSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await _usage.load(prefs);
    if (!mounted) return;
    AppHaptics.enabled = true;
    setState(() {
      _googleMapsKey = '';
      _subscriptionActive = false;
      _useMapLibre3d = true;
      _pxPerMeter = 0.72;
      _targetPxPerMeter = 0.72;
      _autoZoomEnabled = true;
      _autoStartOnLink = true;
      _autoReroute = true;
      _tftDarkMode = false;
      _tftBuildings3d = false;
      _showSummaryEvery5Min = true;
      _hapticsEnabled = true;
      _errorText = null;
    });
    _renderAndMaybeSend(forceSend: true);
    _prefetchRoadTiles(sendWhenReady: true);
  }

  Future<void> _saveApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('google_maps_key', key);
  }

  Future<void> _saveZoom(double ppm) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('zoom_ppm', ppm.clamp(_minPpm, _maxPpm));
  }

  Future<void> _refreshLocationPermission() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (!mounted) return;
      setState(() => _locationPerm = perm);
    } catch (_) {}
  }

  /// Automatically locates the user the moment the app opens.
  Future<void> _detectCurrentLocationOnOpen() async {
    if (mounted) setState(() => _locating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (mounted) setState(() => _locationPerm = perm);

      if (!serviceEnabled ||
          (perm != LocationPermission.always && perm != LocationPermission.whileInUse)) {
        await _prefetchRoadTiles(sendWhenReady: true);
        return;
      }

      // Fast last-known fix first so map & TFT jump to the user's area immediately
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) {
        final lp = GeoPoint(last.latitude, last.longitude);
        setState(() {
          _riderPos = lp;
          _displayPos = lp;
          _hasRealFix = true;
          if (last.heading.isFinite && last.heading >= 0 && last.speed > 0.8) {
            _headingDeg = last.heading;
            _targetHeadingDeg = last.heading;
          }
        });
        _renderAndMaybeSend(forceSend: true);
        unawaited(_prefetchRoadTiles(sendWhenReady: true));
      }

      // Refine with fresh high-accuracy GPS fix
      final current = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      final cp = GeoPoint(current.latitude, current.longitude);
      setState(() {
        _riderPos = cp;
        _displayPos = cp;
        _hasRealFix = true;
        if (current.heading.isFinite && current.heading >= 0 && current.speed > 0.8) {
          _headingDeg = current.heading;
          _targetHeadingDeg = current.heading;
        }
      });
      _renderAndMaybeSend(forceSend: true);
      await _prefetchRoadTiles(sendWhenReady: true);
    } catch (_) {
      await _prefetchRoadTiles(sendWhenReady: true);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _prefetchRoadTiles({bool sendWhenReady = false}) async {
    final loaded = await _roadTiles.ensureVisibleTiles(_riderPos, _pxPerMeter);
    if (!mounted || !loaded) return;
    _renderAndMaybeSend(forceSend: sendWhenReady);
  }

  Future<bool> _ensureAlwaysLocationDialog() async {
    final bool? openSettings = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Allow Location Always',
          style: TextStyle(fontWeight: FontWeight.w700, color: _ink, fontSize: 18),
        ),
        content: const Text(
          'To keep streaming live maps to your handlebar display while your phone '
          'is locked:\n\n'
          '1. Tap "Open Settings"\n'
          '2. Go to Permissions → Location\n'
          '3. Select "Allow all the time"',
          style: TextStyle(color: _secondary, height: 1.45, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not Now', style: TextStyle(color: _secondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _blue),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
    if (openSettings == true) {
      await Geolocator.openAppSettings();
      return true;
    }
    return false;
  }

  LocationSettings _buildBackgroundLocationSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(milliseconds: 400),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'MotoMaps Navigating',
          notificationText: 'Streaming live map to your handlebar display',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 0,
        allowBackgroundLocationUpdates: true,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    );
  }

  double _signedAngleDelta(double fromDeg, double toDeg) {
    return ((toDeg - fromDeg + 540.0) % 360.0) - 180.0;
  }

  /// Smoothly interpolate position, heading, AND zoom at ~15 FPS (Google-Maps glide feel)
  /// between 1 Hz GPS fixes, stopping automatically once settled to save battery.
  void _setTargetHeading(double nextDeg, {bool snapImmediately = false}) {
    final normalized = (nextDeg % 360.0 + 360.0) % 360.0;
    _targetHeadingDeg = normalized;
    if (snapImmediately || _signedAngleDelta(_headingDeg, normalized).abs() < 1.5) {
      _headingDeg = normalized;
    } else {
      _ensureSmoothLoop();
    }
  }

  void _updateAutoZoomTarget(RouteProgress? prog, {bool snapImmediately = false}) {
    if (!_autoZoomEnabled || prog == null) return;
    final desired = MapFrameEncoder.computeAutoZoomPpm(
      nextTurn: prog.nextTurn,
      nextTurnMeters: prog.nextTurnMeters,
      remainingMeters: prog.remainingMeters,
      speedKmh: _speedKmh,
      arrived: prog.arrived,
    );
    _targetPxPerMeter = desired.clamp(_minPpm, _maxPpm);
    if (snapImmediately) {
      _pxPerMeter = _targetPxPerMeter;
    } else if ((math.log(_pxPerMeter) - math.log(_targetPxPerMeter)).abs() > 0.015) {
      _ensureSmoothLoop();
    }
    if ((_targetPxPerMeter / _lastPrefetchedPpm - 1.0).abs() > 0.25) {
      _lastPrefetchedPpm = _targetPxPerMeter;
      unawaited(_prefetchRoadTiles(sendWhenReady: true));
    }
  }

  void _ensureSmoothLoop() {
    _smoothTimer ??= Timer.periodic(const Duration(milliseconds: 65), (timer) {
      if (!mounted) {
        timer.cancel();
        _smoothTimer = null;
        return;
      }
      final distM = _displayPos.distanceToMeters(_riderPos);
      final deltaDeg = _signedAngleDelta(_headingDeg, _targetHeadingDeg);
      final logCur = math.log(_pxPerMeter.clamp(_minPpm, _maxPpm));
      final logTgt = math.log(_targetPxPerMeter.clamp(_minPpm, _maxPpm));
      final deltaLogZ = logTgt - logCur;
      bool changed = false;

      if (distM > 60.0) {
        _displayPos = _riderPos;
        changed = true;
      } else if (distM > 0.25) {
        // Fast ease-out glide (~90% settled in ~0.45s between GPS packets)
        const alphaPos = 0.28;
        _displayPos = GeoPoint(
          _displayPos.lat + (_riderPos.lat - _displayPos.lat) * alphaPos,
          _displayPos.lon + (_riderPos.lon - _displayPos.lon) * alphaPos,
        );
        changed = true;
      } else if (distM > 0.0) {
        _displayPos = _riderPos;
      }

      if (deltaDeg.abs() > 1.2) {
        // Shortest-arc turn glide (~90% of a 90° turn in ~0.45s)
        _headingDeg = (_headingDeg + deltaDeg * 0.28 + 360.0) % 360.0;
        changed = true;
      } else if (deltaDeg.abs() > 0.0) {
        _headingDeg = _targetHeadingDeg;
      }

      if (deltaLogZ.abs() > 0.012) {
        // Log-space zoom easing feels perfectly linear and natural like Google Maps.
        _pxPerMeter = math.exp(logCur + deltaLogZ * 0.16).clamp(_minPpm, _maxPpm);
        changed = true;
      } else if (deltaLogZ.abs() > 0.0) {
        _pxPerMeter = _targetPxPerMeter;
      }

      if (changed) {
        _renderAndMaybeSend(forceSend: true);
      } else {
        timer.cancel();
        _smoothTimer = null;
      }
    });
  }

  void _flushPendingBleFrame() {
    if (!mounted || !_bleDirty) return;
    final frame = _lastFrame;
    if (frame == null || !_ble.isConnected || _ble.deviceDemoMode || _ble.isSending) return;
    _bleDirty = false;
    _usage.recordBleFrame(frame.rleBytes.length);
    _ble.sendEncodedFrame(frame);
  }

  double _ppmToSlider(double ppm) {
    final clamped = ppm.clamp(_minPpm, _maxPpm);
    return math.log(clamped / _minPpm) / math.log(_maxPpm / _minPpm);
  }

  double _sliderToPpm(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return _minPpm * math.pow(_maxPpm / _minPpm, clamped).toDouble();
  }

  String _formatRadiusLabel(double ppm) {
    final radiusM = 118.0 / ppm;
    if (radiusM >= 1000) {
      return '${(radiusM / 1000.0).toStringAsFixed(1)} km';
    }
    return '${radiusM.round()} m';
  }

  void _setTftZoom(double nextPpm, {bool immediateSend = true, bool disableAuto = true}) {
    final clamped = nextPpm.clamp(_minPpm, _maxPpm);
    setState(() {
      _pxPerMeter = clamped;
      _targetPxPerMeter = clamped;
      if (disableAuto) {
        _autoZoomEnabled = false;
      }
    });
    if (disableAuto) {
      unawaited(_saveBoolPref('auto_zoom_enabled', false));
    }
    _renderAndMaybeSend(forceSend: false);
    _zoomSendTimer?.cancel();
    if (immediateSend) {
      _saveZoom(clamped);
      _renderAndMaybeSend(forceSend: true);
      _prefetchRoadTiles(sendWhenReady: true);
    } else {
      _zoomSendTimer = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        _saveZoom(_pxPerMeter);
        _renderAndMaybeSend(forceSend: true);
        _prefetchRoadTiles(sendWhenReady: true);
      });
    }
  }

  void _toggleAutoZoom() {
    final next = !_autoZoomEnabled;
    setState(() => _autoZoomEnabled = next);
    unawaited(_saveBoolPref('auto_zoom_enabled', next));
    if (next && _route != null) {
      final prog = _routing.computeProgress(_route!, _riderPos);
      _updateAutoZoomTarget(prog, snapImmediately: false);
    }
    _renderAndMaybeSend(forceSend: true);
  }

  void _fitRouteOnTft() {
    final r = _route;
    if (r == null || r.points.isEmpty) return;
    double maxDist = 60.0;
    for (final p in r.points) {
      final d = _riderPos.distanceToMeters(p);
      if (d > maxDist) maxDist = d;
    }
    final targetPpm = (92.0 / maxDist).clamp(_minPpm, _maxPpm);
    _setTftZoom(targetPpm, immediateSend: true);
  }

  void _clearRouteAndAddress({bool clearText = true}) {
    _searchDebounce?.cancel();
    if (clearText) _searchCtrl.clear();
    _resetAfterArrival(clearText: clearText, arrived: _wasArrived);
  }

  void _onSearchChanged(String text) {
    _searchDebounce?.cancel();
    if (text.trim().isEmpty) {
      // Clearing the address field clears the map, route, nav state, and pod screen too.
      _resetAfterArrival(clearText: false, arrived: _wasArrived);
      return;
    }
    if (text.trim().length < 3) {
      setState(() {
        _results = [];
        _errorText = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 420), () => _runSearch(text));
  }

  Future<void> _runSearch(String query) async {
    setState(() {
      _searching = true;
      _errorText = null;
    });
    try {
      final hits = await _routing.searchPlaces(
        query,
        near: _riderPos,
        googleApiKey: _googleMapsKey,
      );
      if (!mounted) return;
      setState(() {
        _results = hits;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _errorText = '$e';
      });
    }
  }

  Future<void> _selectDestination(PlaceResult place, {bool autoStartNav = false}) async {
    _arrivalResetTimer?.cancel();
    _arrivalResetTimer = null;
    FocusScope.of(context).unfocus();
    setState(() {
      _searchCtrl.text = place.title;
      _results = [];
      _loadingRoute = true;
      _errorText = null;
      _rerouting = false;
    });

    try {
      final destPoint = await _routing.resolvePlaceLocation(
        place,
        googleApiKey: _googleMapsKey,
      );
      if (!_hasRealFix) {
        await _detectCurrentLocationOnOpen();
      }
      final origin = _riderPos;
      var route = await _routing.fetchRoute(
        origin: origin,
        destination: destPoint,
        destinationName: place.title,
        googleApiKey: _googleMapsKey,
        subscriptionActive: _subscriptionActive,
      );

      if (!mounted) return;
      final initHeading = route.points.length >= 2
          ? route.points[0].bearingToDeg(route.points[1])
          : _headingDeg;

      setState(() {
        _route = route;
        _routeStartedAt = DateTime.now();
        _wasArrived = false;
        _lastHeadingFix = origin;
        _loadingRoute = false;
      });
      _setTargetHeading(initHeading, snapImmediately: true);
      _updateAutoZoomTarget(_routing.computeProgress(route, origin), snapImmediately: true);

      _renderAndMaybeSend(forceSend: true);
      _prefetchRoadTiles(sendWhenReady: true);

      if (autoStartNav &&
          _autoStartOnLink &&
          (_locationPerm == LocationPermission.always ||
              _locationPerm == LocationPermission.whileInUse)) {
        await _startNavigation(promptForAlways: false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingRoute = false;
        _errorText = '$e';
      });
    }
  }

  Future<void> _startNavigation({bool promptForAlways = true}) async {
    if (_route == null) {
      setState(() => _errorText = 'Search and pick a destination first.');
      return;
    }

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      setState(() => _errorText = 'Turn on Location / GPS on your phone.');
      return;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      setState(() {
        _locationPerm = perm;
        _errorText = 'Location permission is required for navigation.';
      });
      if (perm == LocationPermission.deniedForever && mounted) {
        await _ensureAlwaysLocationDialog();
      }
      return;
    }

    if (perm == LocationPermission.whileInUse && promptForAlways) {
      final upgraded = await Geolocator.requestPermission();
      perm = upgraded;
      if (mounted) setState(() => _locationPerm = perm);
      if (perm != LocationPermission.always && mounted) {
        final opened = await _ensureAlwaysLocationDialog();
        if (opened) return;
      }
    } else if (mounted) {
      setState(() => _locationPerm = perm);
    }

    setState(() {
      _navigating = true;
      _wasArrived = false;
      _errorText = null;
    });
    _usage.startTrip(_route!.destinationName);
    AppHaptics.medium();

    await _gpsSub?.cancel();
    _trafficRefreshTimer?.cancel();
    _trafficRefreshTimer = Timer.periodic(
      const Duration(minutes: 3),
      (_) => _refreshLiveTrafficSilently(),
    );
    _lastHeadingFix = _riderPos;
    _gpsSub = Geolocator.getPositionStream(
      locationSettings: _buildBackgroundLocationSettings(),
    ).listen((pos) {
      final gp = GeoPoint(pos.latitude, pos.longitude);
      _riderPos = gp;
      _hasRealFix = true;
      _speedKmh = (pos.speed > 0 ? pos.speed * 3.6 : 0.0).clamp(0.0, 160.0).toDouble();

      // Compute fast step-to-step GPS bearing so sharp 90° turns respond within ~1s
      // instead of waiting 8–10s for Android's heavily damped fused pos.heading.
      double? fastHeading;
      final prevFix = _lastHeadingFix;
      if (prevFix != null && prevFix.distanceToMeters(gp) >= 3.0) {
        fastHeading = prevFix.bearingToDeg(gp);
        _lastHeadingFix = gp;
      } else if (prevFix == null) {
        _lastHeadingFix = gp;
      }
      if (fastHeading != null) {
        _setTargetHeading(fastHeading);
      } else if (pos.heading.isFinite && pos.heading >= 0 && pos.speed > 0.8) {
        _setTargetHeading(pos.heading);
      }

      final r = _route;
      if (r != null) {
        final prog = _routing.computeProgress(r, gp);
        // When riding forward on-route, immediately lock target heading to the active
        // route segment bearing (unless riding backwards >135° for a U-turn).
        if (prog.offRouteMeters <= 28.0 && r.points.length >= 2) {
          final (_, snappedHeading) = _snappedRiderForPhoneMap(r);
          _setTargetHeading(snappedHeading);
        }
        if (_autoReroute && !_rerouting && !prog.arrived) {
          // Google-Maps-style fast off-route detection:
          // > 36 m triggers instantly; > 24 m triggers after 2 consecutive fixes (~0.8s).
          if (prog.offRouteMeters > 24.0) {
            _offRouteStreak++;
          } else {
            _offRouteStreak = 0;
          }
          final cooledDown = _lastRerouteAt == null ||
              DateTime.now().difference(_lastRerouteAt!).inMilliseconds >= 2500;
          if (cooledDown && (prog.offRouteMeters > 36.0 || _offRouteStreak >= 2)) {
            _offRouteStreak = 0;
            _triggerReroute();
          }
        }
        _updateAutoZoomTarget(prog);
      }
      _ensureSmoothLoop();
      _renderAndMaybeSend(forceSend: true);
      _prefetchRoadTiles(sendWhenReady: true);
    });
  }

  void _finalizeActiveTrip({bool arrived = false}) {
    if (!_usage.hasActiveTrip) return;
    final r = _route;
    double traveledM = 0;
    if (r != null) {
      if (arrived) {
        traveledM = r.totalDistanceMeters;
      } else {
        final prog = _routing.computeProgress(r, _riderPos);
        traveledM = math.max(0.0, r.totalDistanceMeters - prog.remainingMeters);
      }
    }
    unawaited(_usage.endTrip(distanceMeters: traveledM).then((_) {
      if (mounted) setState(() {});
    }));
  }

  void _stopNavigation() {
    _gpsSub?.cancel();
    _gpsSub = null;
    _trafficRefreshTimer?.cancel();
    _trafficRefreshTimer = null;
    _arrivalResetTimer?.cancel();
    _arrivalResetTimer = null;
    _smoothTimer?.cancel();
    _smoothTimer = null;
    _displayPos = _riderPos;
    _headingDeg = _targetHeadingDeg;
    if (_navigating) {
      _finalizeActiveTrip(arrived: _wasArrived);
      AppHaptics.medium();
      setState(() {
        _navigating = false;
        _speedKmh = 0;
      });
      _renderAndMaybeSend(forceSend: true);
    }
  }

  ActiveRoute? _routeForDisplay(ActiveRoute? r) {
    if (r == null || _showLiveTraffic) return r;
    final segCount = math.max(0, r.points.length - 1);
    return r.copyWith(
      segmentTraffic: List<TrafficLevel>.filled(segCount, TrafficLevel.free),
    );
  }

  /// Refresh Google live traffic quietly every 3 minutes while riding so cleared jams
  /// turn back from red to blue automatically without flashing the REROUTE pill.
  Future<void> _refreshLiveTrafficSilently() async {
    final r = _route;
    if (!_navigating || _rerouting || r == null || !_subscriptionActive || _googleMapsKey.trim().isEmpty) return;
    try {
      final fresh = await _routing.fetchRoute(
        origin: _riderPos,
        destination: r.destination,
        destinationName: r.destinationName,
        googleApiKey: _googleMapsKey,
        subscriptionActive: _subscriptionActive,
        fastReroute: true,
      );
      if (!mounted || !_navigating || _rerouting) return;
      final prog = _routing.computeProgress(fresh, _riderPos);
      if (!prog.arrived) {
        setState(() => _route = fresh);
        _renderAndMaybeSend(forceSend: true);
      }
    } catch (_) {}
  }

  void _toggleTraffic() {
    AppHaptics.light();
    if (!_subscriptionActive || _googleMapsKey.trim().isEmpty) {
      setState(() {
        _errorText = _subscriptionActive
            ? 'Add a Google Maps API key in Settings for live traffic colors.'
            : 'Live traffic is part of the Google Maps subscription. Enable it in Settings.';
      });
      return;
    }
    setState(() {
      _showLiveTraffic = !_showLiveTraffic;
      _errorText = null;
    });
    _renderAndMaybeSend(forceSend: true);
  }

  Future<void> _triggerReroute() async {
    final r = _route;
    if (r == null || _rerouting) return;
    _lastRerouteAt = DateTime.now();
    _offRouteStreak = 0;
    AppHaptics.medium();
    setState(() => _rerouting = true);
    _renderAndMaybeSend(forceSend: true);

    try {
      final fresh = await _routing.fetchRoute(
        origin: _riderPos,
        destination: r.destination,
        destinationName: r.destinationName,
        googleApiKey: _googleMapsKey,
        subscriptionActive: _subscriptionActive,
        fastReroute: true,
      );
      if (!mounted) return;
      final newProg = _routing.computeProgress(fresh, _riderPos);
      setState(() {
        _route = fresh;
        _rerouting = false;
        _errorText = null;
      });
      // Immediately re-align heading & dynamic zoom onto the new route and push frame with zero delay!
      if (fresh.points.length >= 2) {
        final (_, nextHeading) = _snappedRiderForPhoneMap(fresh);
        _setTargetHeading(nextHeading);
      }
      _updateAutoZoomTarget(newProg);
      _renderAndMaybeSend(forceSend: true);
      unawaited(_prefetchRoadTiles(sendWhenReady: true));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _rerouting = false;
        _errorText = 'Reroute failed: $e';
      });
      _renderAndMaybeSend(forceSend: true);
    }
  }

  void _resetAfterArrival({bool clearText = true, bool arrived = true}) {
    _finalizeActiveTrip(arrived: arrived);
    _gpsSub?.cancel();
    _gpsSub = null;
    _trafficRefreshTimer?.cancel();
    _trafficRefreshTimer = null;
    _arrivalResetTimer?.cancel();
    _arrivalResetTimer = null;
    _smoothTimer?.cancel();
    _smoothTimer = null;
    if (clearText) _searchCtrl.clear();
    if (!mounted) return;
    setState(() {
      _route = null;
      _results = [];
      _navigating = false;
      _rerouting = false;
      _wasArrived = false;
      _speedKmh = 0;
      _routeStartedAt = null;
      _errorText = null;
      _offRouteStreak = 0;
      _pxPerMeter = 0.72;
      _targetPxPerMeter = 0.72;
      _displayPos = _riderPos;
    });
    _renderAndMaybeSend(forceSend: true);
    unawaited(_prefetchRoadTiles(sendWhenReady: true));
  }
  bool _shouldShowTripSummary(bool arrived) {
    if (_route == null) return false;
    if (!_showSummaryEvery5Min) return arrived;
    if (arrived) return true;
    final started = _routeStartedAt;
    if (started == null) return true;
    final elapsedSec = DateTime.now().difference(started).inSeconds;
    if (elapsedSec < 8) return true;
    return (elapsedSec % 300) < 10;
  }

  void _onTick() {
    _animTick++;
    final prog = _route != null ? _routing.computeProgress(_route!, _riderPos) : null;
    final showSummary = _shouldShowTripSummary(prog?.arrived ?? false);
    final summaryFlipped = showSummary != _lastSummaryVisible;
    if (_rerouting || summaryFlipped || (_ble.isConnected && !_ble.deviceDemoMode)) {
      _renderAndMaybeSend(forceSend: _rerouting || summaryFlipped || _route != null || _hasRealFix);
    }
  }

  void _renderAndMaybeSend({required bool forceSend}) {
    final r = _route;
    final prog = r != null ? _routing.computeProgress(r, _riderPos) : null;
    final showSummary = _shouldShowTripSummary(prog?.arrived ?? false);
    final arrivedNow = prog?.arrived ?? false;
    if (arrivedNow && !_wasArrived && r != null) {
      AppHaptics.medium();
      if (_navigating) {
        // Let the rider see ARRIVED + zoomed-in house pin for 6s, then clear route automatically.
        _arrivalResetTimer?.cancel();
        _arrivalResetTimer = Timer(const Duration(seconds: 6), _resetAfterArrival);
      }
    }
    _wasArrived = arrivedNow;
    _lastSummaryVisible = showSummary;

    final displayRoute = _routeForDisplay(r);
    final state = TftFrameState(
      riderPosition: _displayPos,
      headingDeg: _headingDeg,
      pxPerMeter: _pxPerMeter,
      route: displayRoute,
      nextTurn: prog?.nextTurn ?? TurnKind.straight,
      nextTurnMeters: prog?.nextTurnMeters ?? 0,
      streetName: prog?.nextStreetName ?? 'READY',
      remainingMeters: prog?.remainingMeters ?? 0,
      remainingSeconds: prog?.remainingSeconds ?? 0,
      speedKmh: _speedKmh,
      progress: prog?.progress ?? 0,
      inHeavyTraffic: prog?.inHeavyTraffic ?? false,
      rerouting: _rerouting,
      arrived: prog?.arrived ?? false,
      simulated: false,
      showTripSummary: showSummary,
      darkMode: _tftDarkMode,
      buildings3d: _tftBuildings3d,
      animTick: _animTick,
      arrivalTimeText: r == null
          ? null
          : MapFrameEncoder.formatClockEta(prog?.remainingSeconds ?? 0, short: true),
    );

    final encoded = MapFrameEncoder.renderAndEncode(
      state,
      roadTiles: _roadTiles.snapshotFor(_displayPos, _pxPerMeter),
    );
    _lastSentRleBytes = encoded.rleBytes.length;

    if (mounted) {
      setState(() => _lastFrame = encoded);
    }
    if (forceSend && _ble.isConnected && !_ble.deviceDemoMode) {
      if (_ble.isSending) {
        // Coalesce to the newest frame — pumped the instant the current send finishes.
        _bleDirty = true;
      } else {
        _bleDirty = false;
        _usage.recordBleFrame(encoded.rleBytes.length);
        _ble.sendEncodedFrame(encoded);
      }
    }
  }

  Widget _card({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) {
    return GlassmorphicCard(padding: padding, child: child);
  }

  Widget _buildZoomControls() {
    final presets = <(String, double)>[
      ('10m', 11.80),
      ('20m', 5.90),
      ('30m', 3.93),
      ('50m', 2.36),
      ('100m', 1.18),
      ('200m', 0.59),
      ('500m', 0.24),
      ('1.5km', 0.08),
    ];

    return Column(
      children: [
        Row(
          children: [
            const Text(
              'Display Zoom',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _ink),
            ),
            const Spacer(),
            Text(
              _autoZoomEnabled
                  ? 'Auto • ${_formatRadiusLabel(_pxPerMeter)}'
                  : '${_formatRadiusLabel(_pxPerMeter)} radius',
              style: TextStyle(
                fontSize: 12,
                color: _autoZoomEnabled ? _blue : _tertiary,
                fontWeight: _autoZoomEnabled ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
        Row(
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Zoom out',
              color: _secondary,
              onPressed: () {
                AppHaptics.tick();
                _setTftZoom(_pxPerMeter / 1.28, immediateSend: true);
              },
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 22),
            ),
            Expanded(
              child: Slider(
                value: _ppmToSlider(_pxPerMeter),
                min: 0.0,
                max: 1.0,
                onChanged: (v) {
                  // Gentle iOS-camera-style detent tick across 8 evenly spaced zoom stops.
                  final detent = (v * 8.0).round();
                  if (_lastZoomDetent != -1 && detent != _lastZoomDetent) {
                    AppHaptics.tick();
                  }
                  _lastZoomDetent = detent;
                  _setTftZoom(_sliderToPpm(v), immediateSend: false);
                },
                onChangeEnd: (v) {
                  _lastZoomDetent = -1;
                  AppHaptics.tick();
                  _setTftZoom(_sliderToPpm(v), immediateSend: true);
                },
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Zoom in',
              color: _secondary,
              onPressed: () {
                AppHaptics.tick();
                _setTftZoom(_pxPerMeter * 1.28, immediateSend: true);
              },
              icon: const Icon(Icons.add_circle_outline_rounded, size: 22),
            ),
          ],
        ),
        SizedBox(
          height: 30,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _ZoomPill(
                  label: 'Auto',
                  selected: _autoZoomEnabled,
                  onTap: () {
                    AppHaptics.light();
                    _toggleAutoZoom();
                  },
                ),
              ),
              if (_route != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _ZoomPill(
                    label: 'Fit',
                    selected: false,
                    onTap: () {
                      AppHaptics.light();
                      _fitRouteOnTft();
                    },
                  ),
                ),
              ...presets.map((p) {
                final selected =
                    !_autoZoomEnabled && (_pxPerMeter - p.$2).abs() / p.$2 < 0.14;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _ZoomPill(
                    label: p.$1,
                    selected: selected,
                    onTap: () {
                      AppHaptics.tick();
                      _setTftZoom(p.$2, immediateSend: true);
                    },
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  /// Visually snap rider marker onto the route centerline on the phone map too (<= 30 m),
  /// while keeping raw [_riderPos] intact for real GPS off-route detection & rerouting.
  (GeoPoint, double) _snappedRiderForPhoneMap(ActiveRoute? route) {
    if (route == null || route.points.length < 2) {
      return (_riderPos, _targetHeadingDeg);
    }
    final latRad = _riderPos.lat * math.pi / 180.0;
    const mPerDegLat = 111320.0;
    final mPerDegLon = 111320.0 * math.cos(latRad);
    double bestDist = double.infinity;
    double bestX = 0.0;
    double bestY = 0.0;
    double bestTx = 0.0;
    double bestTy = 1.0;

    for (int i = 0; i < route.points.length - 1; i++) {
      final a = route.points[i];
      final b = route.points[i + 1];
      final ax = (a.lon - _riderPos.lon) * mPerDegLon;
      final ay = (a.lat - _riderPos.lat) * mPerDegLat;
      final bx = (b.lon - _riderPos.lon) * mPerDegLon;
      final by = (b.lat - _riderPos.lat) * mPerDegLat;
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
        bestX = cx;
        bestY = cy;
        final len = math.sqrt(len2);
        bestTx = vx / len;
        bestTy = vy / len;
      }
    }
    if (bestDist <= 30.0) {
      final snapped = GeoPoint(
        _riderPos.lat + bestY / mPerDegLat,
        _riderPos.lon + bestX / mPerDegLon,
      );
      final routeBearing = (math.atan2(bestTx, bestTy) * 180.0 / math.pi + 360.0) % 360.0;
      final absDiff = _signedAngleDelta(_targetHeadingDeg, routeBearing).abs();
      final heading = (_speedKmh < 6.0 || absDiff <= 135.0) ? routeBearing : _targetHeadingDeg;
      return (snapped, heading);
    }
    return (_riderPos, _targetHeadingDeg);
  }

  void _setBuildings3d(bool enabled) {
    if (_tftBuildings3d == enabled) return;
    setState(() => _tftBuildings3d = enabled);
    unawaited(_saveBoolPref('tft_buildings_3d', enabled));
    _renderAndMaybeSend(forceSend: true);
  }

  /// Fetch an exact live GPS fix and snap both the phone map and ESP32-S3 pod to it.
  Future<void> _recenterToExactLocation() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: Duration(seconds: 5),
        ),
      );
      if (!mounted) return;
      final exact = GeoPoint(pos.latitude, pos.longitude);
      setState(() {
        _riderPos = exact;
        _displayPos = exact;
        _hasRealFix = true;
        if (pos.heading.isFinite && pos.heading >= 0 && pos.speed > 0.8) {
          _headingDeg = pos.heading;
          _targetHeadingDeg = pos.heading;
        }
      });
      _renderAndMaybeSend(forceSend: true);
      unawaited(_prefetchRoadTiles(sendWhenReady: true));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final prog = _route != null ? _routing.computeProgress(_route!, _riderPos) : null;
    final (mapRiderPos, mapHeadingDeg) = _snappedRiderForPhoneMap(_route);

    return Scaffold(
      extendBody: true,
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: const Color(0xF0F8FAFC),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.8),
          child: Container(height: 0.8, color: AppColors.glassBorder),
        ),
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryBlue.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/images/motomaps_logo.png',
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    decoration: const BoxDecoration(gradient: AppColors.liquidGradient),
                    child: const Icon(Icons.navigation_rounded, color: Colors.white, size: 18),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'MotoMaps',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppColors.midnightNavy,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: InkWell(
              onTap: _ble.isScanning
                  ? null
                  : _ble.isConnected
                      ? () {
                          AppHaptics.light();
                          _ble.disconnect();
                        }
                      : () {
                          AppHaptics.medium();
                          _ble.scanAndConnect();
                        },
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  gradient: _ble.isConnected
                      ? const LinearGradient(
                          colors: [Color(0xFFECFDF5), Color(0xFFD1FAE5)],
                        )
                      : const LinearGradient(
                          colors: [Color(0xFFEFF6FF), Color(0xFFDBEAFE)],
                        ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _ble.isConnected
                        ? AppColors.emeraldAccent.withValues(alpha: 0.35)
                        : AppColors.primaryBlue.withValues(alpha: 0.28),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _ble.isConnected
                          ? Icons.bluetooth_connected_rounded
                          : _ble.isScanning
                              ? Icons.bluetooth_searching_rounded
                              : Icons.bluetooth_rounded,
                      size: 16,
                      color: _ble.isConnected ? AppColors.emeraldAccent : AppColors.primaryBlue,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _ble.isConnected
                          ? 'Connected'
                          : _ble.isScanning
                              ? 'Scanning'
                              : 'Connect',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _ble.isConnected ? AppColors.emeraldAccent : AppColors.primaryBlue,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: LiquidNavBar(
        selectedIndex: _tab.index,
        onSelect: (idx) => setState(() => _tab = _AppTab.values[idx]),
      ),
      body: Stack(
        children: [
          // Luminous H2O ambient ice-blue backdrop washes
          Positioned(
            top: -80,
            right: -60,
            child: IgnorePointer(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.skyHighlight.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 80,
            left: -80,
            child: IgnorePointer(
              child: Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.primaryBlue.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 108),
              child: Column(
                children: [
                  if (_tab == _AppTab.settings)
                    SettingsTab(
                      ble: _ble,
                      usage: _usage,
                      locationPerm: _locationPerm,
                      googleMapsKey: _googleMapsKey,
                      subscriptionActive: _subscriptionActive,
                      autoStartOnLink: _autoStartOnLink,
                      autoReroute: _autoReroute,
                      tftDarkMode: _tftDarkMode,
                      showSummaryEvery5Min: _showSummaryEvery5Min,
                      hapticsEnabled: _hapticsEnabled,
                      lastSentRleBytes: _lastSentRleBytes,
                      onOpenLocationSettings: _ensureAlwaysLocationDialog,
                      onSaveApiKey: (k) {
                        setState(() {
                          _googleMapsKey = k;
                          _errorText = null;
                        });
                        _saveApiKey(k);
                      },
                      onSubscriptionChanged: (v) {
                        setState(() {
                          _subscriptionActive = v;
                          _errorText = null;
                        });
                        _saveBoolPref('google_subscription_active', v);
                      },
                      onAutoStartChanged: (v) {
                        setState(() => _autoStartOnLink = v);
                        _saveBoolPref('auto_start_link', v);
                      },
                      onAutoRerouteChanged: (v) {
                        setState(() => _autoReroute = v);
                        _saveBoolPref('auto_reroute', v);
                      },
                      onTftDarkModeChanged: (v) {
                        setState(() => _tftDarkMode = v);
                        _saveBoolPref('tft_dark_mode', v);
                        _renderAndMaybeSend(forceSend: true);
                      },
                      onShowSummaryChanged: (v) {
                        setState(() => _showSummaryEvery5Min = v);
                        _saveBoolPref('show_summary_5min', v);
                        _renderAndMaybeSend(forceSend: true);
                      },
                      onHapticsChanged: (v) {
                        AppHaptics.enabled = v;
                        setState(() => _hapticsEnabled = v);
                        _saveBoolPref('haptics_enabled', v);
                      },
                      onResetZoom: () => _setTftZoom(0.72, immediateSend: true),
                      onResendFrame: () => _renderAndMaybeSend(forceSend: true),
                      onResetAll: _resetAllSettings,
                      onUsageChanged: () => setState(() {}),
                    )
                  else ...[
                  // Frosted H2O destination search bar
                  GlassmorphicCard(
                    padding: EdgeInsets.zero,
                    borderRadius: 18,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: _onSearchChanged,
                      onSubmitted: _runSearch,
                      style: const TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        hintText: 'Search destination',
                        hintStyle: const TextStyle(color: _tertiary, fontSize: 15),
                        prefixIcon: const Icon(Icons.search_rounded, color: _blue, size: 21),
                        suffixIcon: _searching || _loadingRoute
                            ? const Padding(
                                padding: EdgeInsets.all(13),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: _blue),
                                ),
                              )
                            : _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.cancel_rounded, color: _tertiary, size: 19),
                                    onPressed: () {
                                      AppHaptics.tick();
                                      FocusScope.of(context).unfocus();
                                      _clearRouteAndAddress();
                                    },
                                  )
                                : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 15),
                      ),
                    ),
                  ),

                  // Autocomplete dropdown
                  if (_results.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    GlassmorphicCard(
                      padding: EdgeInsets.zero,
                      borderRadius: 20,
                      child: Column(
                        children: [
                          for (int i = 0; i < _results.length; i++) ...[
                            if (i > 0) const Divider(indent: 48),
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.location_on_rounded, color: _blue, size: 20),
                              title: Text(
                                _results[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _ink,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                _results[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: _tertiary),
                              ),
                              onTap: () {
                                AppHaptics.light();
                                _selectDestination(_results[i]);
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  // Subtle action banners only when attention is needed
                  if (_locationPerm != LocationPermission.always) ...[
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: () {
                        AppHaptics.light();
                        _ensureAlwaysLocationDialog();
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.location_on_outlined, color: _orange, size: 17),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _locationPerm == LocationPermission.whileInUse
                                    ? 'Enable "Allow all the time" for locked-screen riding'
                                    : 'Turn on Location access to track your ride',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, color: _orange, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ],

                  if (_googleMapsKey.isEmpty) ...[
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () {
                        AppHaptics.tick();
                        setState(() => _tab = _AppTab.settings);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.iceBlueSurface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.key_rounded, color: _blue, size: 16),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Add your Google Maps API Key in Settings',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.darkBlue,
                                ),
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, color: _blue, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ],

                  if (_errorText != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF1F2),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFFECDD3)),
                      ),
                      child: Text(
                        _errorText!,
                        style: const TextStyle(color: _red, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Single unified live map (MapLibre 3D default, toggleable to Google Maps)
                  if (_tab == _AppTab.map) ...[
                    if (_useMapLibre3d || kIsWeb)
                      MapLibre3dMap(
                        route: _routeForDisplay(_route),
                        riderPosition: mapRiderPos,
                        headingDeg: mapHeadingDeg,
                        height: 460,
                        rerouting: _rerouting,
                        arrived: prog?.arrived ?? false,
                        navigating: _navigating,
                        remainingMeters: prog?.remainingMeters ?? double.infinity,
                        is3d: _tftBuildings3d,
                        on3dChanged: _setBuildings3d,
                        onRecenterGps: _recenterToExactLocation,
                        onSwitchToGoogle: () {
                          setState(() => _useMapLibre3d = false);
                          _saveBoolPref('phone_map_use_maplibre', false);
                        },
                      )
                    else
                      Stack(
                        children: [
                          LiveTrackingMap(
                            route: _routeForDisplay(_route),
                            riderPosition: mapRiderPos,
                            headingDeg: mapHeadingDeg,
                            height: 460,
                            rerouting: _rerouting,
                            arrived: prog?.arrived ?? false,
                            navigating: _navigating,
                            remainingMeters: prog?.remainingMeters ?? double.infinity,
                          ),
                          Positioned(
                            top: 12,
                            left: 98,
                            child: Material(
                              color: Colors.white.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(20),
                              elevation: 1.5,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  AppHaptics.tick();
                                  setState(() => _useMapLibre3d = true);
                                  _saveBoolPref('phone_map_use_maplibre', true);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  child: Text(
                                    '3D Map',
                                    style: TextStyle(
                                      color: AppColors.primaryBlue,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    _card(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _locating
                                      ? 'Finding your location...'
                                      : _ble.isConnected
                                          ? 'Pod live • ${(_lastSentRleBytes / 1024).toStringAsFixed(1)} KB • ${_ble.lastTransferMs} ms'
                                          : 'Pod disconnected • ${(_lastSentRleBytes / 1024).toStringAsFixed(1)} KB',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: _secondary,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: AppColors.glassBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _ZoomPill(
                                      label: '2D',
                                      selected: !_tftBuildings3d,
                                      onTap: () {
                                        AppHaptics.tick();
                                        _setBuildings3d(false);
                                      },
                                    ),
                                    const SizedBox(width: 2),
                                    _ZoomPill(
                                      label: '3D',
                                      selected: _tftBuildings3d,
                                      onTap: () {
                                        AppHaptics.tick();
                                        _setBuildings3d(true);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const Divider(),
                          const SizedBox(height: 10),
                          _buildZoomControls(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Clean route & navigation action card
                  if (_route != null && prog != null)
                    _card(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _route!.destinationName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: _ink,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              Text(
                                '${(prog.remainingSeconds / 60).ceil()} min',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: _blue,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _rerouting
                                ? 'Rerouting...'
                                : prog.arrived
                                    ? 'Arrived • ${MapFrameEncoder.formatClockEta(0)}'
                                    : '${(prog.remainingMeters / 1000).toStringAsFixed(1)} km left  •  ETA ${MapFrameEncoder.formatClockEta(prog.remainingSeconds)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: _rerouting ? _orange : _secondary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  onTap: _navigating ? _stopNavigation : _startNavigation,
                                  child: Container(
                                    height: 48,
                                    decoration: BoxDecoration(
                                      gradient: _navigating
                                          ? const LinearGradient(
                                              colors: [Color(0xFFF43F5E), Color(0xFFE11D48)],
                                            )
                                          : AppColors.liquidGradient,
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: [
                                        BoxShadow(
                                          color: (_navigating ? _red : _blue)
                                              .withValues(alpha: 0.30),
                                          blurRadius: 14,
                                          offset: const Offset(0, 5),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          _navigating
                                              ? Icons.stop_rounded
                                              : Icons.navigation_rounded,
                                          color: Colors.white,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 7),
                                        Text(
                                          _navigating ? 'Stop' : 'Start Navigation',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _SecondaryActionButton(
                                icon: Icons.alt_route_rounded,
                                tooltip: 'Reroute',
                                color: AppColors.midnightNavy,
                                onTap: _triggerReroute,
                              ),
                              const SizedBox(width: 8),
                              _SecondaryActionButton(
                                icon: Icons.traffic_rounded,
                                tooltip: _showLiveTraffic ? 'Hide live traffic colors' : 'Show live traffic colors',
                                color: _showLiveTraffic && (_route?.hasLiveTraffic ?? false) ? _blue : _secondary,
                                backgroundColor: _showLiveTraffic && (_route?.hasLiveTraffic ?? false)
                                    ? AppColors.iceBlueSurface
                                    : AppColors.surfaceSubtle,
                                onTap: _toggleTraffic,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoomPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ZoomPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          gradient: selected ? AppColors.liquidGradient : null,
          color: selected ? null : AppColors.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: selected ? null : Border.all(color: AppColors.glassBorder, width: 0.8),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _SecondaryActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final Color backgroundColor;
  final VoidCallback onTap;

  const _SecondaryActionButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    this.backgroundColor = AppColors.surfaceSubtle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.glassBorder, width: 0.8),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
      ),
    );
  }
}
