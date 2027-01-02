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
import '../widgets/live_tracking_map.dart';
import '../widgets/maplibre_3d_map.dart';
import 'apple_maps_sheets.dart';
import 'settings_tab.dart';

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
        if (mounted && _profileSheetOpen) setState(() {});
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
  bool _showZoomDrawer = false;
  bool _searchExpanded = false;
  bool _navSheetExpanded = false;
  bool _profileSheetOpen = false;
  int _exploreDetent = 1; // 0 = collapsed (search only), 1 = medium (Places+Recents), 2 = expanded (+Pod/Zoom)
  double _exploreDragDy = 0.0;
  double _searchDragDy = 0.0;
  bool _showSummaryEvery5Min = true;
  bool _hapticsEnabled = true;
  bool _wasBleConnected = false;
  bool _wasArrived = false;
  int _lastZoomDetent = -1;
  final FocusNode _searchFocus = FocusNode();
  String _homeLabel = 'Home';
  GeoPoint? _homePoint;
  String _workLabel = 'Work';
  GeoPoint? _workPoint;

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
    _searchFocus.dispose();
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
      final hLat = prefs.getDouble('saved_home_lat');
      final hLon = prefs.getDouble('saved_home_lon');
      if (hLat != null && hLon != null) {
        _homePoint = GeoPoint(hLat, hLon);
        _homeLabel = prefs.getString('saved_home_label') ?? 'Home';
      }
      final wLat = prefs.getDouble('saved_work_lat');
      final wLon = prefs.getDouble('saved_work_lon');
      if (wLat != null && wLon != null) {
        _workPoint = GeoPoint(wLat, wLon);
        _workLabel = prefs.getString('saved_work_label') ?? 'Work';
      }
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
      _searchExpanded = false;
      _navSheetExpanded = false;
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
      _navSheetExpanded = false;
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

  String get _podStatusShort {
    if (_locating) return 'Locating...';
    if (_ble.isConnected) {
      return 'Pod • ${(_lastSentRleBytes / 1024).toStringAsFixed(1)} KB • ${_ble.lastTransferMs} ms';
    }
    return 'Pod • ${(_lastSentRleBytes / 1024).toStringAsFixed(1)} KB';
  }

  Widget _buildSettingsWidget() {
    return SettingsTab(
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
    );
  }

  void _openPreferencesSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ApplePreferencesSheet(
        child: _buildSettingsWidget(),
      ),
    );
  }

  void _openProfileSheet() {
    AppHaptics.tick();
    setState(() => _profileSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AppleProfileSheet(
        bleConnected: _ble.isConnected,
        bleScanning: _ble.isScanning,
        podSubtitle: _ble.isConnected
            ? 'Pod connected • MTU ${_ble.negotiatedMtu}'
            : _ble.isScanning
                ? 'Searching for MotoMaps pod...'
                : 'Handlebar pod ready to pair',
        tripCount: _usage.trips.length,
        estHours: _usage.estimatedHoursPerCharge,
        is3d: _tftBuildings3d,
        zoomLabel: _formatRadiusLabel(_pxPerMeter),
        onToggleBle: () {
          Navigator.pop(ctx);
          if (_ble.isConnected) {
            _ble.disconnect();
          } else {
            _ble.scanAndConnect();
          }
        },
        onToggle3d: () {
          _setBuildings3d(!_tftBuildings3d);
          Navigator.pop(ctx);
        },
        onOpenZoom: () {
          Navigator.pop(ctx);
          setState(() => _showZoomDrawer = true);
        },
        onOpenPreferences: () {
          Navigator.pop(ctx);
          _openPreferencesSheet();
        },
        onClose: () => Navigator.pop(ctx),
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _profileSheetOpen = false);
    });
  }

  Future<void> _saveFavoritePlace(String slot, String label, GeoPoint pt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_${slot}_label', label);
    await prefs.setDouble('saved_${slot}_lat', pt.lat);
    await prefs.setDouble('saved_${slot}_lon', pt.lon);
    if (!mounted) return;
    setState(() {
      if (slot == 'home') {
        _homeLabel = label;
        _homePoint = pt;
      } else {
        _workLabel = label;
        _workPoint = pt;
      }
    });
  }

  void _handlePlaceShortcut(String slot) {
    final pt = slot == 'home' ? _homePoint : _workPoint;
    final label = slot == 'home' ? _homeLabel : _workLabel;
    if (pt != null) {
      AppHaptics.light();
      unawaited(_selectDestination(
        PlaceResult(title: label, subtitle: 'Saved place', location: pt),
      ));
      return;
    }
    AppHaptics.tick();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: AppleGlassSurface(
            borderRadius: 28,
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Set ${slot == 'home' ? 'Home' : 'Work'}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Save your current GPS location so you can route here in one tap.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: _secondary),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF007AFF),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_saveFavoritePlace(
                        slot,
                        slot == 'home' ? 'Home' : 'Work',
                        _riderPos,
                      ));
                    },
                    child: const Text('Use Current Location', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openAddPlacePrompt() {
    AppHaptics.tick();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: AppleGlassSurface(
            borderRadius: 28,
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Save Current Location',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink),
                ),
                const SizedBox(height: 14),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFF00B4D8),
                    child: Icon(Icons.home_rounded, color: Colors.white),
                  ),
                  title: const Text('Save as Home', style: TextStyle(fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(_saveFavoritePlace('home', 'Home', _riderPos));
                  },
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFF8D6E63),
                    child: Icon(Icons.work_rounded, color: Colors.white),
                  ),
                  title: const Text('Save as Work', style: TextStyle(fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(_saveFavoritePlace('work', 'Work', _riderPos));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _runNearbySearch(String category) {
    AppHaptics.light();
    _searchCtrl.text = category;
    setState(() => _searchExpanded = true);
    unawaited(_runSearch(category));
  }

  /// Exact Apple Maps screenshot #12: top-left compact Liquid Glass status badge.
  Widget _buildTopLeftStatusPill() {
    return GestureDetector(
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
      child: AppleGlassSurface(
        borderRadius: 999,
        blur: 24,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _ble.isConnected
                  ? Icons.bluetooth_connected_rounded
                  : _ble.isScanning
                      ? Icons.bluetooth_searching_rounded
                      : Icons.bluetooth_rounded,
              size: 14,
              color: _ble.isConnected
                  ? const Color(0xFF34C759)
                  : _ble.isScanning
                      ? _orange
                      : const Color(0xFF007AFF),
            ),
            const SizedBox(width: 5),
            Text(
              _ble.isConnected
                  ? 'Live'
                  : _ble.isScanning
                      ? 'Find'
                      : 'Connect',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: Color(0xFF1C1C1E),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Exact Apple Maps screenshot #12 circular profile/places shortcut button.
  Widget _buildPlaceCircle({
    required IconData icon,
    required Color bg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color iconColor = Colors.white,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(icon, size: 30, color: iconColor),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1C1C1E),
              ),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF8E8E93),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Exact Apple Maps screenshot #12 bottom Liquid Glass Explore sheet
  /// with 3 real iOS swipe detents:
  ///   0 = collapsed (search bar only, ~85% map)
  ///   1 = medium (search + Places + Recents — screenshot #12 default)
  ///   2 = expanded (adds Display Zoom & 2D/3D controls)
  Widget _buildExploreSheet() {
    final lastTrip = _usage.trips.isNotEmpty ? _usage.trips.first : null;
    final showPlaces = _exploreDetent >= 1;
    final showExpandedPod = _exploreDetent >= 2 || _showZoomDrawer;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (d) {
        setState(() {
          final raw = _exploreDragDy + d.delta.dy;
          // Soft iOS rubber-band damping past min/max detents.
          if ((_exploreDetent == 2 && raw < 0) || (_exploreDetent == 0 && raw > 0)) {
            _exploreDragDy = raw * 0.25;
          } else {
            _exploreDragDy = raw.clamp(-140.0, 140.0);
          }
        });
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        final dy = _exploreDragDy;
        int next = _exploreDetent;
        if (v < -220 || dy < -45) {
          next = (_exploreDetent + 1).clamp(0, 2);
        } else if (v > 220 || dy > 45) {
          next = (_exploreDetent - 1).clamp(0, 2);
        }
        setState(() {
          _exploreDragDy = 0.0;
          if (next != _exploreDetent) {
            AppHaptics.tick();
            _exploreDetent = next;
            _showZoomDrawer = next == 2;
          }
        });
      },
      onVerticalDragCancel: () => setState(() => _exploreDragDy = 0.0),
      child: AnimatedContainer(
        duration: _exploreDragDy == 0 ? const Duration(milliseconds: 260) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _exploreDragDy * 0.45, 0),
        child: AppleGlassSurface(
          borderRadius: 34,
          blur: 30,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    AppHaptics.tick();
                    setState(() {
                      _exploreDetent = (_exploreDetent + 1) % 3;
                      _showZoomDrawer = _exploreDetent == 2;
                    });
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: AppleGrabber(margin: EdgeInsets.only(bottom: 6)),
                  ),
                ),
                // Search capsule + circular profile avatar button (exact screenshot #12!)
                Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    AppHaptics.tick();
                    setState(() => _searchExpanded = true);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _searchFocus.requestFocus();
                    });
                  },
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(118, 118, 128, 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.search_rounded, color: Color(0xFF1C1C1E), size: 20),
                        SizedBox(width: 8),
                        Text(
                          'MotoMaps',
                          style: TextStyle(
                            color: Color(0xFF8E8E93),
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Spacer(),
                        Icon(Icons.mic_none_rounded, color: Color(0xFF3A3A3C), size: 19),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: _openProfileSheet,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Color.fromRGBO(0, 0, 0, 0.10),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.asset(
                    'assets/images/motomaps_logo.png',
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: const Color(0xFF007AFF),
                      child: const Icon(Icons.person_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
              ),
            ],
          ),

          if (showExpandedPod) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _podStatusShort,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _secondary),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(118, 118, 128, 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ZoomPill(label: '2D', selected: !_tftBuildings3d, onTap: () => _setBuildings3d(false)),
                            _ZoomPill(label: '3D', selected: _tftBuildings3d, onTap: () => _setBuildings3d(true)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _buildZoomControls(),
                ],
              ),
            ),
          ],

          if (showPlaces) ...[
          const SizedBox(height: 14),
          // "Places >" row (exact screenshot #12!)
          const Row(
            children: [
              Text(
                'Places',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: Color(0xFF1C1C1E)),
              ),
              SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF8E8E93)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildPlaceCircle(
                icon: Icons.work_rounded,
                bg: const Color(0xFF8D6E63),
                title: _workLabel,
                subtitle: _workPoint != null ? 'Saved' : 'Tap to set',
                onTap: () => _handlePlaceShortcut('work'),
              ),
              _buildPlaceCircle(
                icon: Icons.home_rounded,
                bg: const Color(0xFF00B4D8),
                title: _homeLabel,
                subtitle: _homePoint != null ? 'Saved' : 'Tap to set',
                onTap: () => _handlePlaceShortcut('home'),
              ),
              _buildPlaceCircle(
                icon: Icons.add_rounded,
                bg: const Color.fromRGBO(118, 118, 128, 0.16),
                iconColor: const Color(0xFF007AFF),
                title: 'Add',
                subtitle: 'Save spot',
                onTap: _openAddPlacePrompt,
              ),
            ],
          ),

          const SizedBox(height: 14),
          // "Recents >" row (exact screenshot #12!)
          const Row(
            children: [
              Text(
                'Recents',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: Color(0xFF1C1C1E)),
              ),
              SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF8E8E93)),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(118, 118, 128, 0.09),
              borderRadius: BorderRadius.circular(20),
            ),
            child: InkWell(
              onTap: () {
                if (lastTrip != null) {
                  _runNearbySearch(lastTrip.destination);
                } else {
                  setState(() => _searchExpanded = true);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _searchFocus.requestFocus();
                  });
                }
              },
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      color: Color(0xFF636366),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.turn_right_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lastTrip != null ? lastTrip.destination : 'Start a Ride',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1C1C1E),
                          ),
                        ),
                        Text(
                          lastTrip != null
                              ? '${lastTrip.distanceKm.toStringAsFixed(1)} km • ~${lastTrip.estimatedMah.toStringAsFixed(0)} mAh'
                              : 'Search any place or open a Maps link',
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF8E8E93)),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.more_horiz_rounded, color: Color(0xFF636366)),
                ],
              ),
            ),
          ),

          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _red, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ] else if (_locationPerm != LocationPermission.always) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: () {
                AppHaptics.light();
                _ensureAlwaysLocationDialog();
              },
              child: const Row(
                children: [
                  Icon(Icons.location_on_outlined, color: _orange, size: 14),
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Enable "Allow all the time" for locked-screen riding',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: _orange, size: 16),
                ],
              ),
            ),
          ],
          ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Exact Apple Maps screenshots #10 & #11: Search + Find Nearby sheet.
  Widget _buildSearchSheet(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    const categories = [
      ('Petrol Pumps', Icons.local_gas_station_rounded, Color(0xFF007AFF)),
      ('Hotels', Icons.hotel_rounded, Color(0xFFAF52DE)),
      ('Railway Stations', Icons.train_rounded, Color(0xFF007AFF)),
      ('Metro Station', Icons.subway_rounded, Color(0xFF32ADE6)),
      ('Restaurants', Icons.restaurant_rounded, Color(0xFFFF9500)),
      ('Fast Food', Icons.fastfood_rounded, Color(0xFFFF9500)),
      ('Parking', Icons.local_parking_rounded, Color(0xFF007AFF)),
    ];

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (d) {
        if (d.delta.dy > 0 || _searchDragDy > 0) {
          setState(() => _searchDragDy = (_searchDragDy + d.delta.dy).clamp(0.0, 420.0));
        }
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        final dismiss = v > 420 || _searchDragDy > 110;
        setState(() => _searchDragDy = 0.0);
        if (dismiss) {
          AppHaptics.tick();
          FocusScope.of(context).unfocus();
          setState(() {
            _searchExpanded = false;
            _results = [];
          });
        }
      },
      onVerticalDragCancel: () => setState(() => _searchDragDy = 0.0),
      child: AnimatedContainer(
        duration: _searchDragDy == 0 ? const Duration(milliseconds: 260) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _searchDragDy, 0),
        margin: EdgeInsets.only(top: topPad + 28),
        child: AppleGlassSurface(
          borderRadius: 34,
          blur: 32,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppleGrabber(margin: EdgeInsets.only(bottom: 10)),
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(118, 118, 128, 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: TextField(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      onChanged: _onSearchChanged,
                      onSubmitted: _runSearch,
                      style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        hintText: 'MotoMaps',
                        hintStyle: const TextStyle(color: Color(0xFF8E8E93), fontSize: 16),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF1C1C1E), size: 20),
                        suffixIcon: _searching || _loadingRoute
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: _blue),
                                ),
                              )
                            : _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.cancel_rounded, color: Color(0xFF1C1C1E), size: 19),
                                    onPressed: () {
                                      AppHaptics.tick();
                                      _clearRouteAndAddress();
                                    },
                                  )
                                : const Icon(Icons.mic_none_rounded, color: Color(0xFF3A3A3C), size: 19),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                AppleCircleButton(
                  icon: Icons.close_rounded,
                  size: 40,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _searchExpanded = false;
                      _results = [];
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n is OverscrollNotification && n.overscroll < 0 && n.metrics.pixels <= 0) {
                    setState(() => _searchDragDy = (_searchDragDy - n.overscroll).clamp(0.0, 420.0));
                  } else if (n is ScrollEndNotification && _searchDragDy > 0) {
                    final dismiss = _searchDragDy > 80;
                    setState(() => _searchDragDy = 0.0);
                    if (dismiss) {
                      AppHaptics.tick();
                      FocusScope.of(context).unfocus();
                      setState(() {
                        _searchExpanded = false;
                        _results = [];
                      });
                    }
                  }
                  return false;
                },
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                  child: _results.isNotEmpty
                      ? Material(
                          color: Colors.white.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(24),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (int i = 0; i < _results.length; i++) ...[
                                if (i > 0) const Divider(height: 1, indent: 60),
                                ListTile(
                                  leading: const CircleAvatar(
                                    radius: 17,
                                    backgroundColor: Color(0xFF007AFF),
                                    child: Icon(Icons.location_on_rounded, color: Colors.white, size: 18),
                                  ),
                                  title: Text(
                                    _results[i].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: _ink, fontWeight: FontWeight.w600, fontSize: 15.5),
                                  ),
                                  subtitle: Text(
                                    _results[i].subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, color: Color(0xFF8E8E93)),
                                  ),
                                  onTap: () {
                                    AppHaptics.light();
                                    _selectDestination(_results[i]);
                                  },
                                ),
                              ],
                            ],
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(left: 4, bottom: 10),
                              child: Text(
                                'Find Nearby',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                  color: Color(0xFF1C1C1E),
                                ),
                              ),
                            ),
                            Material(
                              color: Colors.white.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(24),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                              children: [
                                for (int i = 0; i < categories.length; i++) ...[
                                  if (i > 0) const Divider(height: 1, indent: 58),
                                  ListTile(
                                    leading: CircleAvatar(
                                      radius: 16,
                                      backgroundColor: categories[i].$3.withValues(alpha: 0.14),
                                      child: Icon(categories[i].$2, color: categories[i].$3, size: 18),
                                    ),
                                    title: Text(
                                      categories[i].$1,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1C1C1E),
                                      ),
                                    ),
                                    onTap: () => _runNearbySearch(categories[i].$1),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  /// Find the step immediately AFTER the current maneuver for Apple Maps' "Then" row.
  RouteStep? _findThenStep(ActiveRoute? r, RouteProgress? prog) {
    if (r == null || prog == null || r.steps.length < 2) return null;
    for (int i = 0; i < r.steps.length - 1; i++) {
      if (r.steps[i].turn == prog.nextTurn &&
          r.steps[i].streetName == prog.nextStreetName) {
        return r.steps[i + 1];
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final prog = route != null ? _routing.computeProgress(route, _riderPos) : null;
    final (mapRiderPos, mapHeadingDeg) = _snappedRiderForPhoneMap(route);
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;
    final thenStep = _navigating ? _findThenStep(route, prog) : null;

    // Exact clearance so map floating controls hover cleanly above the active sheet.
    final double mapBottomOffset;
    if (_navigating) {
      mapBottomOffset = (_navSheetExpanded ? 365.0 : 126.0) + botPad + 16.0;
    } else if (route != null) {
      mapBottomOffset = (_showZoomDrawer ? 395.0 : 300.0) + botPad + 16.0;
    } else {
      final base = _exploreDetent == 0
          ? 78.0
          : _exploreDetent == 1
              ? 305.0
              : 420.0;
      mapBottomOffset = base + botPad + 16.0;
    }

    return Scaffold(
      backgroundColor: _navigating ? const Color(0xFF0E1520) : const Color(0xFFEAF2FA),
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          // 1. Full-bleed edge-to-edge live map (light in explore/directions, dark in nav!)
          Positioned.fill(
            child: (_useMapLibre3d || kIsWeb)
                ? MapLibre3dMap(
                    route: _routeForDisplay(route),
                    riderPosition: mapRiderPos,
                    headingDeg: mapHeadingDeg,
                    fullBleed: true,
                    topInset: topPad,
                    topBannerOffset: thenStep != null ? 156.0 : 114.0,
                    bottomOverlayOffset: mapBottomOffset,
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
                : Stack(
                    children: [
                      LiveTrackingMap(
                        route: _routeForDisplay(route),
                        riderPosition: mapRiderPos,
                        headingDeg: mapHeadingDeg,
                        height: MediaQuery.sizeOf(context).height,
                        rerouting: _rerouting,
                        arrived: prog?.arrived ?? false,
                        navigating: _navigating,
                        remainingMeters: prog?.remainingMeters ?? double.infinity,
                      ),
                      Positioned(
                        top: topPad + 12,
                        right: 12,
                        child: AppleGlassSurface(
                          borderRadius: 999,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () {
                              AppHaptics.tick();
                              setState(() => _useMapLibre3d = true);
                              _saveBoolPref('phone_map_use_maplibre', true);
                            },
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              child: Text(
                                '3D Map',
                                style: TextStyle(color: _blue, fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),

          // 2. Top chrome: Dark maneuver banner in active nav (screenshots #1 & #7) OR status pill (screenshot #12)
          if (_navigating && route != null && prog != null)
            Positioned(
              top: topPad + 8,
              left: 10,
              right: 10,
              child: AppleNavTopBanner(
                prog: prog,
                route: route,
                rerouting: _rerouting,
                thenStreet: thenStep?.streetName,
                thenTurn: thenStep?.turn,
              ),
            )
          else if (!_searchExpanded)
            Positioned(
              top: topPad + 10,
              left: 12,
              child: _buildTopLeftStatusPill(),
            ),

          // 3. Bottom-left circular zoom/pod button matching screenshot #12's Binoculars button
          if (!_navigating && !_searchExpanded)
            Positioned(
              left: 12,
              bottom: mapBottomOffset,
              child: AppleCircleButton(
                icon: _showZoomDrawer ? Icons.close_rounded : Icons.zoom_in_rounded,
                size: 44,
                tooltip: 'Display zoom & 2D/3D',
                onTap: () => setState(() => _showZoomDrawer = !_showZoomDrawer),
              ),
            ),

          // 4. Bottom sheet for the active state (exact screenshot match!)
          if (_searchExpanded && route == null)
            Positioned.fill(child: _buildSearchSheet(context))
          else
            Positioned(
              left: 10,
              right: 10,
              bottom: botPad + 10,
              child: _navigating && route != null && prog != null
                  ? AppleNavBottomSheet(
                      prog: prog,
                      route: route,
                      expanded: _navSheetExpanded,
                      is3d: _tftBuildings3d,
                      trafficOn: _showLiveTraffic,
                      podStatus: _podStatusShort,
                      showZoom: _showZoomDrawer,
                      zoomControls: _buildZoomControls(),
                      onToggleExpand: () => setState(() => _navSheetExpanded = !_navSheetExpanded),
                      onReroute: _triggerReroute,
                      onToggleTraffic: _toggleTraffic,
                      on3dChanged: _setBuildings3d,
                      onToggleZoom: () => setState(() => _showZoomDrawer = !_showZoomDrawer),
                      onEndRoute: _stopNavigation,
                    )
                  : route != null && prog != null
                      ? AppleDirectionsSheet(
                          route: route,
                          prog: prog,
                          rerouting: _rerouting,
                          is3d: _tftBuildings3d,
                          trafficOn: _showLiveTraffic,
                          podStatus: _podStatusShort,
                          showZoom: _showZoomDrawer,
                          zoomControls: _buildZoomControls(),
                          onClose: _clearRouteAndAddress,
                          onGo: _startNavigation,
                          onReroute: _triggerReroute,
                          onToggleTraffic: _toggleTraffic,
                          on3dChanged: _setBuildings3d,
                          onToggleZoom: () => setState(() => _showZoomDrawer = !_showZoomDrawer),
                        )
                      : _buildExploreSheet(),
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
