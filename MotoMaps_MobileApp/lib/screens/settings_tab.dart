import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_haptics.dart';
import '../services/ble_service.dart';
import '../services/usage_tracker.dart';

class SettingsTab extends StatefulWidget {
  final BleNavService ble;
  final UsageTracker usage;
  final LocationPermission locationPerm;
  final String googleMapsKey;
  final bool subscriptionActive;
  final bool autoStartOnLink;
  final bool autoReroute;
  final bool tftDarkMode;
  final bool showSummaryEvery5Min;
  final bool hapticsEnabled;
  final int lastSentRleBytes;
  final VoidCallback onOpenLocationSettings;
  final ValueChanged<String> onSaveApiKey;
  final ValueChanged<bool> onSubscriptionChanged;
  final ValueChanged<bool> onAutoStartChanged;
  final ValueChanged<bool> onAutoRerouteChanged;
  final ValueChanged<bool> onTftDarkModeChanged;
  final ValueChanged<bool> onShowSummaryChanged;
  final ValueChanged<bool> onHapticsChanged;
  final VoidCallback onResetZoom;
  final VoidCallback onResendFrame;
  final VoidCallback onResetAll;
  final VoidCallback onUsageChanged;

  const SettingsTab({
    super.key,
    required this.ble,
    required this.usage,
    required this.locationPerm,
    required this.googleMapsKey,
    required this.subscriptionActive,
    required this.autoStartOnLink,
    required this.autoReroute,
    required this.tftDarkMode,
    required this.showSummaryEvery5Min,
    required this.hapticsEnabled,
    required this.lastSentRleBytes,
    required this.onOpenLocationSettings,
    required this.onSaveApiKey,
    required this.onSubscriptionChanged,
    required this.onAutoStartChanged,
    required this.onAutoRerouteChanged,
    required this.onTftDarkModeChanged,
    required this.onShowSummaryChanged,
    required this.onHapticsChanged,
    required this.onResetZoom,
    required this.onResendFrame,
    required this.onResetAll,
    required this.onUsageChanged,
  });

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  late final TextEditingController _keyCtrl;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController(text: widget.googleMapsKey);
  }

  @override
  void didUpdateWidget(covariant SettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.googleMapsKey != widget.googleMapsKey &&
        _keyCtrl.text.trim() != widget.googleMapsKey) {
      _keyCtrl.text = widget.googleMapsKey;
    }
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  void _showFirmwareSheet() {
    AppHaptics.light();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: AppColors.darkBlueGradient,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.system_update_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Firmware Update',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Installed: v2.0  •  BLE Protocol v1',
                          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.iceBlueSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: const Text(
                  'You are on the latest local firmware (v2.0). '
                  'Wireless OTA updates over BLE/Wi-Fi are planned for v3 — '
                  'connect the ESP32-S3 via USB to flash newer builds today.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: AppColors.darkBlue,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmReset() {
    AppHaptics.light();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Reset Settings?',
          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        content: const Text(
          'This clears your saved Google Maps API key, zoom level, and display preferences.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppColors.textMuted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.roseError),
            onPressed: () {
              AppHaptics.confirmDestructive();
              Navigator.pop(ctx);
              widget.onResetAll();
            },
            child: const Text('Reset'),
          ),
        ],
      ),
    );
  }

  String _formatInt(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final revIdx = s.length - i;
      buf.write(s[i]);
      if (revIdx > 1 && revIdx % 3 == 1) buf.write(',');
    }
    return buf.toString();
  }

  Widget _apiQuotaRow(GoogleApiSku sku) {
    final usage = widget.usage;
    final used = usage.usedCount(sku);
    final limit = UsageTracker.freeMonthlyLimit(sku, indiaBilling: usage.indiaBilling);
    final remaining = usage.remainingCount(sku);
    final frac = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
    final barColor = frac > 0.85
        ? AppColors.roseError
        : frac > 0.65
            ? AppColors.amberWarning
            : AppColors.primaryBlue;

    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  UsageTracker.skuLabel(sku),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                '${_formatInt(remaining)} left',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: barColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 6,
              backgroundColor: AppColors.surfaceSubtle,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '${_formatInt(used)} used of ${_formatInt(limit)} free / month',
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildBatteryCard() {
    final usage = widget.usage;
    final cap = usage.batteryCapacityMah;
    final draw = usage.podBatteryMa;
    final hours = usage.estimatedHoursPerCharge;
    final presets = <int>[800, 2600, 3500];
    final trips = usage.trips.take(5).toList();

    return GlassmorphicCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.battery_charging_full_rounded,
                  color: AppColors.emeraldAccent, size: 20),
              const SizedBox(width: 8),
              const Text(
                'Est. Battery Life',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                '~${hours.toStringAsFixed(1)} hrs / charge',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Estimated at 3.7 V LiPo via MT3608 (~85% eff.) — no INA219 sensor fitted.',
            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted, height: 1.35),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text(
                'Pack',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              const SizedBox(width: 8),
              for (final p in presets) ...[
                GestureDetector(
                  onTap: () {
                    AppHaptics.tick();
                    usage.setBatteryCapacityMah(p).then((_) => widget.onUsageChanged());
                  },
                  child: Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: cap == p ? AppColors.primaryBlue : AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$p mAh',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: cap == p ? Colors.white : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Avg pod draw (calibrate w/ meter)',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 20, color: AppColors.textSecondary),
                onPressed: () {
                  AppHaptics.tick();
                  usage.setPodBatteryMa(draw - 10).then((_) => widget.onUsageChanged());
                },
              ),
              Text(
                '$draw mA',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 20, color: AppColors.textSecondary),
                onPressed: () {
                  AppHaptics.tick();
                  usage.setPodBatteryMa(draw + 10).then((_) => widget.onUsageChanged());
                },
              ),
            ],
          ),
          if (usage.hasActiveTrip) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.iceBlueSurface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Active trip: ${UsageTracker.formatDurationShort(usage.activeTripElapsedSeconds.round())}  •  '
                '~${usage.activeTripEstimatedMah.toStringAsFixed(1)} mAh so far',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.darkBlue,
                ),
              ),
            ),
          ],
          const Divider(height: 20),
          Row(
            children: [
              const Text(
                'Recent Trips',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              const Spacer(),
              if (trips.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    AppHaptics.light();
                    usage.clearTrips().then((_) => widget.onUsageChanged());
                  },
                  child: const Text('Clear', style: TextStyle(fontSize: 12, color: AppColors.roseError)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (trips.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'No trips recorded yet. Start & complete a ride to see estimated mAh per trip.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            )
          else
            for (final t in trips) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.destination,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            '${UsageTracker.formatDurationShort(t.durationSeconds)}  •  '
                            '${t.distanceKm.toStringAsFixed(1)} km  •  avg ${t.avgBatteryMa.round()} mA',
                            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '~${t.estimatedMah.toStringAsFixed(1)} mAh',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                        Text(
                          '${((t.estimatedMah / cap) * 100).toStringAsFixed(1)}% of pack',
                          style: const TextStyle(fontSize: 10.5, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildApiQuotaCard() {
    final usage = widget.usage;
    return GlassmorphicCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Month: ${usage.apiMonth}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () {
                  AppHaptics.tick();
                  usage.setIndiaBilling(true).then((_) => widget.onUsageChanged());
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: usage.indiaBilling ? AppColors.primaryBlue : AppColors.surfaceSubtle,
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(999)),
                  ),
                  child: Text(
                    'India',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: usage.indiaBilling ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () {
                  AppHaptics.tick();
                  usage.setIndiaBilling(false).then((_) => widget.onUsageChanged());
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: !usage.indiaBilling ? AppColors.primaryBlue : AppColors.surfaceSubtle,
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(999)),
                  ),
                  child: Text(
                    'Global',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: !usage.indiaBilling ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _apiQuotaRow(GoogleApiSku.autocomplete),
          _apiQuotaRow(GoogleApiSku.placeDetails),
          _apiQuotaRow(GoogleApiSku.computeRoutesPro),
          const Text(
            'Tracks calls from this phone app going forward (Google API keys cannot read account billing directly). '
            'Check Google Cloud Console → Quotas for exact account totals. Maps SDK on Android is free without a Map ID.',
            style: TextStyle(fontSize: 11, height: 1.35, color: AppColors.textMuted),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                AppHaptics.light();
                usage.resetApiCounts().then((_) => widget.onUsageChanged());
              },
              child: const Text('Reset Monthly Counter', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: AppColors.textMuted,
        ),
      ),
    );
  }

  Widget _modeTile({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            gradient: selected ? AppColors.liquidGradient : null,
            color: selected ? null : AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(14),
            border: selected ? null : Border.all(color: AppColors.glassBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isAlways = widget.locationPerm == LocationPermission.always;
    final String locStatus = isAlways
        ? 'Allow all the time (active)'
        : widget.locationPerm == LocationPermission.whileInUse
            ? 'While in use — tap to allow always'
            : 'Disabled — tap to enable';
    final bool hasKey = widget.googleMapsKey.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Location & Riding'),
        GlassmorphicCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              ListTile(
                onTap: () {
                  AppHaptics.light();
                  widget.onOpenLocationSettings();
                },
                leading: Icon(
                  isAlways ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  color: isAlways ? AppColors.emeraldAccent : AppColors.amberWarning,
                  size: 24,
                ),
                title: const Text(
                  'Allow Location Always',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  locStatus,
                  style: TextStyle(
                    fontSize: 12,
                    color: isAlways ? AppColors.emeraldAccent : AppColors.amberWarning,
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ),
              const Divider(indent: 56),
              SwitchListTile.adaptive(
                value: widget.autoStartOnLink,
                activeTrackColor: AppColors.primaryBlue,
                onChanged: (v) {
                  AppHaptics.tick();
                  widget.onAutoStartChanged(v);
                },
                title: const Text(
                  'Auto-start on Opened Links',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Route immediately from Swiggy, Zomato & WhatsApp',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const Divider(indent: 16),
              SwitchListTile.adaptive(
                value: widget.autoReroute,
                activeTrackColor: AppColors.primaryBlue,
                onChanged: (v) {
                  AppHaptics.tick();
                  widget.onAutoRerouteChanged(v);
                },
                title: const Text(
                  'Auto-reroute Off Course',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Recalculate when more than 45 m off route',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),

        _sectionTitle('Handlebar Display'),
        GlassmorphicCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Map Theme',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _modeTile(
                    label: 'Day (White)',
                    icon: Icons.light_mode_rounded,
                    selected: !widget.tftDarkMode,
                    onTap: () {
                      if (!widget.tftDarkMode) return;
                      AppHaptics.tick();
                      widget.onTftDarkModeChanged(false);
                    },
                  ),
                  const SizedBox(width: 10),
                  _modeTile(
                    label: 'Night (Dark)',
                    icon: Icons.dark_mode_rounded,
                    selected: widget.tftDarkMode,
                    onTap: () {
                      if (widget.tftDarkMode) return;
                      AppHaptics.tick();
                      widget.onTftDarkModeChanged(true);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: widget.showSummaryEvery5Min,
                activeTrackColor: AppColors.primaryBlue,
                onChanged: (v) {
                  AppHaptics.tick();
                  widget.onShowSummaryChanged(v);
                },
                title: const Text(
                  'Show ETA & km Every 5 Mins',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Briefly appears for 10 s, then vanishes',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const Divider(),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: widget.hapticsEnabled,
                activeTrackColor: AppColors.primaryBlue,
                onChanged: (v) {
                  widget.onHapticsChanged(v);
                  if (v) AppHaptics.tick();
                },
                title: const Text(
                  'Haptic Feedback',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Subtle touch nudges for buttons, tabs & alerts',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                onTap: () {
                  AppHaptics.light();
                  widget.onResetZoom();
                },
                leading: const Icon(Icons.center_focus_strong_rounded, color: AppColors.primaryBlue),
                title: const Text(
                  'Reset Display Zoom',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Restore 165 m default radius',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ),
            ],
          ),
        ),

        _sectionTitle('Device & Firmware'),
        GlassmorphicCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              ListTile(
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: widget.ble.isConnected
                        ? const Color(0xFFECFDF5)
                        : AppColors.iceBlueSurface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    widget.ble.isConnected
                        ? Icons.bluetooth_connected_rounded
                        : Icons.bluetooth_rounded,
                    color: widget.ble.isConnected
                        ? AppColors.emeraldAccent
                        : AppColors.primaryBlue,
                    size: 20,
                  ),
                ),
                title: Text(
                  widget.ble.isConnected ? 'MotoMaps Pod Connected' : 'MotoMaps Pod Disconnected',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  widget.ble.isConnected
                      ? 'MTU ${widget.ble.negotiatedMtu} • ${(widget.lastSentRleBytes / 1024).toStringAsFixed(1)} KB • ${widget.ble.lastTransferMs} ms'
                      : 'Tap Connect to pair over BLE',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                trailing: TextButton(
                  onPressed: widget.ble.isScanning
                      ? null
                      : widget.ble.isConnected
                          ? () {
                              AppHaptics.light();
                              widget.ble.disconnect();
                            }
                          : () {
                              AppHaptics.medium();
                              widget.ble.scanAndConnect();
                            },
                  child: Text(
                    widget.ble.isConnected ? 'Disconnect' : 'Connect',
                    style: TextStyle(
                      color: widget.ble.isConnected ? AppColors.roseError : AppColors.primaryBlue,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const Divider(indent: 62),
              ListTile(
                onTap: _showFirmwareSheet,
                leading: const Icon(Icons.system_update_rounded, color: AppColors.darkBlue),
                title: const Text(
                  'Firmware Update',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Version 2.0  •  BLE v1  •  Up to date',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ),
              const Divider(indent: 62),
              ListTile(
                onTap: widget.ble.isConnected
                    ? () {
                        AppHaptics.light();
                        widget.onResendFrame();
                      }
                    : null,
                leading: Icon(
                  Icons.refresh_rounded,
                  color: widget.ble.isConnected ? AppColors.primaryBlue : AppColors.textMuted,
                ),
                title: Text(
                  'Refresh Handlebar Screen',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: widget.ble.isConnected ? AppColors.textPrimary : AppColors.textMuted,
                  ),
                ),
                subtitle: const Text(
                  'Push latest frame immediately over BLE',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),

        _sectionTitle('Google Maps Subscription'),
        GlassmorphicCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: SwitchListTile.adaptive(
            value: widget.subscriptionActive,
            activeTrackColor: AppColors.primaryBlue,
            onChanged: (v) {
              AppHaptics.tick();
              widget.onSubscriptionChanged(v);
            },
            title: const Text(
              'Google Routing + Live Traffic',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
            ),
            subtitle: Text(
              widget.subscriptionActive
                  ? 'On: routes and traffic come from Google Maps.'
                  : 'Off: free OpenStreetMap routing. Turn on with a subscription for Google routing and live traffic.',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
        ),

        _sectionTitle('Google Maps API'),
        GlassmorphicCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    'API Key',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: hasKey ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      hasKey ? 'Active' : 'Not Set',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: hasKey ? AppColors.emeraldAccent : AppColors.amberWarning,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _keyCtrl,
                obscureText: _obscureKey,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Paste key (stored only on this phone)',
                  hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                  filled: true,
                  fillColor: AppColors.surfaceSubtle,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      color: AppColors.textSecondary,
                      size: 19,
                    ),
                    onPressed: () {
                      AppHaptics.tick();
                      setState(() => _obscureKey = !_obscureKey);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppColors.liquidGradient,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextButton(
                    onPressed: () {
                      AppHaptics.medium();
                      FocusScope.of(context).unfocus();
                      widget.onSaveApiKey(_keyCtrl.text.trim());
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('API key saved on device'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    child: const Text(
                      'Save API Key',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        _sectionTitle('Battery & Trip Log (Est.)'),
        _buildBatteryCard(),

        _sectionTitle('API Free Tier Left'),
        _buildApiQuotaCard(),

        _sectionTitle('About'),
        GlassmorphicCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              const ListTile(
                dense: true,
                leading: Icon(Icons.two_wheeler_rounded, color: AppColors.primaryBlue),
                title: Text(
                  'MotoMaps v1.0.0',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  'ESP32-S3 N16R8  •  1.28" GC9A01 (240×240)',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const Divider(indent: 56),
              ListTile(
                dense: true,
                onTap: _confirmReset,
                leading: const Icon(Icons.delete_outline_rounded, color: AppColors.roseError),
                title: const Text(
                  'Reset Saved Settings',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.roseError),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
