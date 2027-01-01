import 'package:flutter/services.dart';

/// Centralized, subtle Apple-style haptic feedback helper.
///
/// Uses platform-native Taptic / Android haptic effects (`selectionClick`,
/// `lightImpact`, `mediumImpact`, `heavyImpact`) with zero extra dependencies
/// and obeys the user's Settings toggle ([enabled]).
class AppHaptics {
  AppHaptics._();

  static bool enabled = true;

  /// Crisp micro-tick for tab changes, toggles, zoom steps, and map icon buttons.
  static void tick() {
    if (!enabled) return;
    HapticFeedback.selectionClick();
  }

  /// Light tactile tap for picking search results, secondary actions, and sheets.
  static void light() {
    if (!enabled) return;
    HapticFeedback.lightImpact();
  }

  /// Confident nudge for Start/Stop navigation, BLE connect, save key, or arrival.
  static void medium() {
    if (!enabled) return;
    HapticFeedback.mediumImpact();
  }

  /// Stronger confirmation reserved strictly for destructive actions (e.g. reset all).
  static void confirmDestructive() {
    if (!enabled) return;
    HapticFeedback.heavyImpact();
  }
}
