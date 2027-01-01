import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives geo:, google.navigation:, Google Maps links, and Share intents from Android.
class MapIntentService {
  static const MethodChannel _channel = MethodChannel('com.motomaps/intents');

  final StreamController<String> _linksController = StreamController<String>.broadcast();
  bool _initialized = false;

  Stream<String> get links => _linksController.stream;

  Future<String?> initAndGetInitialLink() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onMapLink') {
          final raw = call.arguments;
          if (raw is String && raw.trim().isNotEmpty) {
            _linksController.add(raw);
          }
        }
      });
    }
    try {
      final initial = await _channel.invokeMethod<String>('getInitialLink');
      if (initial != null && initial.trim().isNotEmpty) {
        return initial;
      }
    } catch (_) {}
    return null;
  }

  void dispose() {
    _linksController.close();
  }
}
