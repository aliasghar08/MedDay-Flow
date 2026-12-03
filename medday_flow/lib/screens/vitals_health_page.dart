import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:medday_flow/providers/vitals_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/services/watch_vitals_service.dart';
import 'package:medday_flow/widgets/app_elevation.dart';

/// Adaptive Watch & Biometric Health Vitals dashboard.
/// Dynamically renders metric cards for capabilities supported by the
/// connected watch (Apple Watch, CO-FIT, Da Fit, FitCloudPro, Zepp) and
/// provides 1-tap Blood Pressure / Heart Rate logging back to Apple Health /
/// Health Connect.
class VitalsHealthPage extends StatefulWidget {
  const VitalsHealthPage({super.key});

  @override
  State<VitalsHealthPage> createState() => _VitalsHealthPageState();
}

class _VitalsHealthPageState extends State<VitalsHealthPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<VitalsProvider>();
      if (!provider.initialized) {
        provider.initialize();
      } else if (provider.hasPermission) {
        provider.refreshVitals(silent: true);
      }
    });
  }

  Future<void> _connectOrSync(VitalsProvider provider) async {
    if (!provider.hasPermission) {
      final ok = await provider.requestPermissionsAndSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Connected to ${!kIsWeb && Platform.isIOS ? "Apple Health" : "Health Connect"} Vitals'
                : 'Health permission was not granted. You can still log vitals manually.',
          ),
        ),
      );
      return;
    }
    await provider.refreshVitals(force: true);
  }

  Future<void> _showLogVitalsSheet(VitalsProvider provider) async {
    final sysController = TextEditingController(
      text: provider.snapshot.systolicBp?.toString() ?? '120',
    );
    final diaController = TextEditingController(
      text: provider.snapshot.diastolicBp?.toString() ?? '80',
    );
    final hrController = TextEditingController(
      text: provider.snapshot.latestHeartRate?.round().toString() ?? '72',
    );
    int tabIndex = 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Log Biometric Vital',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Blood Pressure')),
                      ButtonSegment(value: 1, label: Text('Heart Rate')),
                    ],
                    selected: {tabIndex},
                    onSelectionChanged: (sel) {
                      setSheetState(() => tabIndex = sel.first);
                    },
                  ),
                  const SizedBox(height: 16),
                  if (tabIndex == 0) ...[
                    Builder(
                      builder: (_) {
                        final liveSys =
                            int.tryParse(sysController.text.trim());
                        final liveDia =
                            int.tryParse(diaController.text.trim());
                        final sysCat =
                            WatchVitalsSnapshot.classifySystolic(liveSys);
                        final diaCat =
                            WatchVitalsSnapshot.classifyDiastolic(liveDia);
                        final livePp = (liveSys != null &&
                                liveDia != null &&
                                liveSys > 0 &&
                                liveDia > 0)
                            ? (liveSys - liveDia)
                            : null;
                        final liveMap = (livePp != null && liveDia != null)
                            ? (liveDia + (livePp / 3.0)).round()
                            : null;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      TextField(
                                        controller: sysController,
                                        keyboardType: TextInputType.number,
                                        onChanged: (_) => setSheetState(() {}),
                                        decoration: const InputDecoration(
                                          labelText: 'Systolic (mmHg)',
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Color(sysCat.badgeColorValue)
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'SYS: ${sysCat.label}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                Color(sysCat.badgeColorValue),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      TextField(
                                        controller: diaController,
                                        keyboardType: TextInputType.number,
                                        onChanged: (_) => setSheetState(() {}),
                                        decoration: const InputDecoration(
                                          labelText: 'Diastolic (mmHg)',
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Color(diaCat.badgeColorValue)
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'DIA: ${diaCat.label}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                Color(diaCat.badgeColorValue),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (livePp != null && liveMap != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                'Pulse Pressure: $livePp mmHg  •  MAP: $liveMap mmHg',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ] else ...[
                    TextField(
                      controller: hrController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Heart Rate (BPM)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.favorite_rounded),
                      label: Text(
                        tabIndex == 0
                            ? 'Save Blood Pressure'
                            : 'Save Heart Rate',
                      ),
                      onPressed: () async {
                        bool saved = false;
                        if (tabIndex == 0) {
                          final sys = int.tryParse(sysController.text.trim()) ?? 0;
                          final dia = int.tryParse(diaController.text.trim()) ?? 0;
                          if (sys >= 60 && sys <= 260 && dia >= 30 && dia <= 160) {
                            saved = await provider.logBloodPressure(
                              systolic: sys,
                              diastolic: dia,
                            );
                          }
                        } else {
                          final bpm = double.tryParse(hrController.text.trim()) ?? 0;
                          if (bpm >= 30 && bpm <= 240) {
                            saved = await provider.logHeartRate(bpm: bpm);
                          }
                        }
                        if (!ctx.mounted) return;
                        if (saved) {
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Vital saved & synced with Health.'),
                            ),
                          );
                        } else {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('Please enter a valid clinical reading.'),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<VitalsProvider>();
    final snap = provider.snapshot;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final platformHealthName =
        !kIsWeb && Platform.isIOS ? 'Apple Health' : 'Health Connect';

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Health & Watch Vitals')),
        actions: [
          IconButton(
            tooltip: 'Refresh Vitals',
            icon: provider.isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: provider.isLoading ? null : () => _connectOrSync(provider),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showLogVitalsSheet(provider),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Log BP / HR'),
      ),
      body: RefreshIndicator(
        onRefresh: () => _connectOrSync(provider),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            _buildSourceBanner(context, provider, snap, platformHealthName, isDark),
            const SizedBox(height: 14),
            _buildQuickLogBar(context, provider, isDark),
            const SizedBox(height: 16),
            _buildAdaptiveMetricCards(
              context,
              snap,
              provider.derivedAnalytics,
              isDark,
            ),
            const SizedBox(height: 16),
            _buildUniversalWatchGuide(context, platformHealthName, isDark),
            if (provider.history.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                'Recent Vitals Log',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 8),
              ...provider.history.take(10).map((entry) {
                final ts = DateFormat('MMM d, h:mm a').format(entry.recordedAt);
                final isBp = entry.type == VitalMetricType.bloodPressure;
                final valueText = isBp
                    ? 'SYS ${entry.systolicBp ?? '--'} • DIA ${entry.diastolicBp ?? '--'} mmHg'
                    : '${entry.heartRateBpm?.round() ?? 0} BPM';
                final ppText = isBp && entry.pulsePressure != null && entry.meanArterialPressure != null
                    ? ' • PP ${entry.pulsePressure} • MAP ${entry.meanArterialPressure}'
                    : '';
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      backgroundColor: (isBp ? Colors.red : Colors.pink)
                          .withValues(alpha: 0.12),
                      child: Icon(
                        isBp
                            ? Icons.monitor_heart_rounded
                            : Icons.favorite_rounded,
                        color: isBp ? Colors.red : Colors.pink,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      valueText,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text('$ts • ${entry.source}$ppText'),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSourceBanner(
    BuildContext context,
    VitalsProvider provider,
    WatchVitalsSnapshot snap,
    String platformHealthName,
    bool isDark,
  ) {
    final sourceLabel = snap.isWatchSource
        ? 'Connected via ${snap.connectedSourceName}'
        : 'Synced via $platformHealthName';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.hero,
        borderRadius: BorderRadius.circular(20),
        accentColor: const Color(0xFF0EA5E9),
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF1E293B), Color(0xFF0F172A)]
              : const [Color(0xFF2563EB), Color(0xFF0EA5E9)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.watch_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sourceLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      provider.hasPermission
                          ? '${snap.supportedMetrics.length} active sensor metric(s) • Updated ${DateFormat('h:mm a').format(snap.lastUpdated)}'
                          : 'Grant $platformHealthName access to auto-sync your watch vitals',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!provider.hasPermission) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1D4ED8),
                ),
                onPressed: () => _connectOrSync(provider),
                icon: const Icon(Icons.health_and_safety_rounded),
                label: Text('Connect $platformHealthName'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickLogBar(
    BuildContext context,
    VitalsProvider provider,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.08),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.add_chart_rounded, color: Color(0xFF2563EB)),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Using a cuff or watch without auto-BP export?',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: () => _showLogVitalsSheet(provider),
            child: const Text('+ Log Vitals'),
          ),
        ],
      ),
    );
  }

  Widget _buildAdaptiveMetricCards(
    BuildContext context,
    WatchVitalsSnapshot snap,
    DerivedVitalsAnalytics derived,
    bool isDark,
  ) {
    final cards = <Widget>[];
    final showDefaultCore = snap.supportedMetrics.isEmpty;

    if (showDefaultCore || snap.supports(VitalMetricType.steps)) {
      final progress = snap.stepGoal > 0
          ? (snap.steps / snap.stepGoal).clamp(0.0, 1.0)
          : 0.0;
      cards.add(
        _buildMetricTile(
          isDark: isDark,
          icon: Icons.directions_walk_rounded,
          accent: const Color(0xFF10B981),
          title: context.tr('Steps'),
          value: NumberFormat('#,###').format(snap.steps),
          subtitle: 'Goal ${NumberFormat('#,###').format(snap.stepGoal)}',
          footer: _buildDerivedFooter(
            isDark,
            '${derived.stepsPerWakingHour.round()}/hr  •  Proj: ${NumberFormat('#,###').format(derived.projectedWakingDaySteps)}  •  ${derived.estimatedDistanceKm.toStringAsFixed(1)} km',
          ),
          trailing: SizedBox(
            width: 38,
            height: 38,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 4.5,
              backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.18),
              valueColor: const AlwaysStoppedAnimation(Color(0xFF10B981)),
            ),
          ),
        ),
      );
    }

    if (showDefaultCore ||
        snap.supports(VitalMetricType.heartRate) ||
        snap.supports(VitalMetricType.restingHeartRate)) {
      final hrStr = snap.latestHeartRate != null
          ? '${snap.latestHeartRate!.round()} BPM'
          : '-- BPM';
      final rangeParts = <String>[];
      if (snap.minHeartRate != null && snap.maxHeartRate != null) {
        rangeParts.add(
          'Range ${snap.minHeartRate!.round()}–${snap.maxHeartRate!.round()}',
        );
      }
      if (snap.restingHeartRate != null) {
        rangeParts.add('Resting ${snap.restingHeartRate!.round()}');
      }
      final hrFooterParts = <String>[];
      if (derived.ratePressureProduct != null) {
        hrFooterParts.add(
          'RPP: ${NumberFormat('#,###').format(derived.ratePressureProduct)}',
        );
      }
      if (derived.shockIndex != null) {
        hrFooterParts.add(
          'Shock Index: ${derived.shockIndex!.toStringAsFixed(2)}',
        );
      }
      if (derived.dailyHeartRateSpan != null) {
        hrFooterParts.add('Span: ${derived.dailyHeartRateSpan} bpm');
      }
      cards.add(
        _buildMetricTile(
          isDark: isDark,
          icon: Icons.favorite_rounded,
          accent: const Color(0xFFE11D48),
          title: context.tr('Heart Rate'),
          value: hrStr,
          subtitle: rangeParts.isEmpty
              ? 'Optical / manual pulse'
              : rangeParts.join(' • '),
          footer: hrFooterParts.isNotEmpty
              ? _buildDerivedFooter(isDark, hrFooterParts.join('  •  '))
              : null,
        ),
      );
    }

    if (snap.supports(VitalMetricType.hrv) && snap.hrvMs != null) {
      cards.add(_buildHrvStressCard(context, snap, derived, isDark));
    }

    if (showDefaultCore || snap.supports(VitalMetricType.bloodPressure)) {
      cards.add(_buildSplitBloodPressureCard(context, snap, isDark));
    }

    if (snap.supports(VitalMetricType.spo2) && snap.spo2Percent != null) {
      final delta = derived.spo2Delta;
      final deltaStr = delta != null
          ? '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}% vs ${derived.hasPersonalSpo2Baseline ? '14d baseline' : 'ref 97%'}'
          : null;
      final tierColor = derived.spo2TierLabel == 'Optimal'
          ? const Color(0xFF16A34A)
          : derived.spo2TierLabel == 'Monitor'
              ? const Color(0xFFD97706)
              : const Color(0xFFDC2626);
      cards.add(
        _buildMetricTile(
          isDark: isDark,
          icon: Icons.air_rounded,
          accent: const Color(0xFF0284C7),
          title: 'Blood Oxygen (SpO₂)',
          value: '${snap.spo2Percent!.toStringAsFixed(1)}%',
          subtitle: 'Watch SpO₂ sensor',
          badgeText: derived.spo2TierLabel,
          badgeColor: tierColor,
          footer: deltaStr != null ? _buildDerivedFooter(isDark, deltaStr) : null,
        ),
      );
    }

    if (snap.supports(VitalMetricType.sleep) && snap.sleepHours != null) {
      cards.add(
        _buildMetricTile(
          isDark: isDark,
          icon: Icons.bedtime_rounded,
          accent: const Color(0xFF7C3AED),
          title: 'Sleep & Recovery',
          value: '${snap.sleepHours!.toStringAsFixed(1)} hrs',
          subtitle: 'Synced sleep stages',
        ),
      );
    }

    if (snap.supports(VitalMetricType.activeCalories) &&
        snap.activeCalories > 0) {
      cards.add(
        _buildMetricTile(
          isDark: isDark,
          icon: Icons.local_fire_department_rounded,
          accent: const Color(0xFFF97316),
          title: 'Active Calories',
          value: '${snap.activeCalories.round()} kcal',
          subtitle: 'Today active burn',
        ),
      );
    }

    return Column(
      children: cards
          .map((c) => Padding(padding: const EdgeInsets.only(bottom: 10), child: c))
          .toList(),
    );
  }

  Widget _buildSplitBloodPressureCard(
    BuildContext context,
    WatchVitalsSnapshot snap,
    bool isDark,
  ) {
    final cat = snap.bpCategory;
    final sysCat = snap.systolicCategory;
    final diaCat = snap.diastolicCategory;
    final sysTs = snap.systolicTimestamp ?? snap.bpTimestamp;
    final diaTs = snap.diastolicTimestamp ?? snap.bpTimestamp;
    final sysTimeStr =
        sysTs != null ? DateFormat('MMM d, h:mm a').format(sysTs) : 'No timestamp';
    final diaTimeStr =
        diaTs != null ? DateFormat('MMM d, h:mm a').format(diaTs) : 'No timestamp';
    final pp = snap.pulsePressure;
    final map = snap.meanArterialPressure;

    Widget buildComponentTile({
      required String label,
      required int? value,
      required BpComponentCategory componentCat,
      required String timestampText,
    }) {
      final badgeColor = Color(componentCat.badgeColorValue);
      return Expanded(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: badgeColor.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      componentCat.shortLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      value != null ? '$value' : '--',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'mmHg',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                timestampText,
                style: TextStyle(
                  fontSize: 10.5,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ElevatedSurface(
        tier: ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: Color(cat.badgeColorValue).withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.monitor_heart_rounded,
                    color: Color(cat.badgeColorValue),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    context.tr('Blood Pressure'),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
                if (cat != BpClinicalCategory.unknown)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Color(cat.badgeColorValue).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      cat.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(cat.badgeColorValue),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                buildComponentTile(
                  label: 'Systolic (SYS)',
                  value: snap.systolicBp,
                  componentCat: sysCat,
                  timestampText: sysTimeStr,
                ),
                const SizedBox(width: 10),
                buildComponentTile(
                  label: 'Diastolic (DIA)',
                  value: snap.diastolicBp,
                  componentCat: diaCat,
                  timestampText: diaTimeStr,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Pulse Pressure: ${pp != null ? '$pp mmHg' : '--'}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'MAP: ${map != null ? '$map mmHg' : '--'}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDerivedFooter(bool isDark, String text) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white70 : Colors.black87,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _buildHrvStressCard(
    BuildContext context,
    WatchVitalsSnapshot snap,
    DerivedVitalsAnalytics derived,
    bool isDark,
  ) {
    final stressColor = Color(derived.stressCategory.badgeColorValue);
    final hrvVal = snap.hrvMs?.round() ?? 0;
    final delta = derived.hrvBaselineDeltaMs ?? 0.0;
    final deltaText =
        '${delta >= 0 ? '+' : ''}${delta.round()} ms vs ${derived.hasPersonalHrvBaseline ? '14d baseline' : 'ref (${derived.baselineHrvMs.round()} ms)'}';

    return ElevatedSurface(
      tier: ElevationTier.card,
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: stressColor.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.spa_rounded,
                  color: stressColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'HRV & Stress Load',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: stressColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${derived.stressCategory.label} (${derived.stressLoadScore ?? '--'}/100)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: stressColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$hrvVal ms SDNN',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _buildDerivedFooter(
            isDark,
            'Recovery Score: ${derived.recoveryScore ?? '--'}/100  •  $deltaText',
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required bool isDark,
    required IconData icon,
    required Color accent,
    required String title,
    required String value,
    required String subtitle,
    Widget? trailing,
    String? badgeText,
    Color? badgeColor,
    Widget? footer,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (badgeText != null && badgeColor != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badgeText,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                if (footer != null) footer,
              ],
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildUniversalWatchGuide(
    BuildContext context,
    String platformHealthName,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF2563EB).withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.watch_rounded, size: 18, color: Color(0xFF2563EB)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Connect Any Smartwatch • 2-Step Setup',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Works with all smartwatches (CO-FIT, Da Fit, Apple Watch, Galaxy Watch, Amazfit/Zepp, Garmin, Fitbit, Wear OS, Xiaomi, Huawei & more):',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '1. Health Data Sync: Enable $platformHealthName in your watch\'s companion app so Steps, HR, BP, HRV & SpO₂ sync automatically.\n'
            '2. Wrist Dose Alerts & Actions: Enable MedDay Flow (or Other Apps) under Message Push / App Notifications in your watch app so Take Dose & Snooze 15m buttons appear on your wrist.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final ok = await NativeSiriService.sendTestWatchNotification();
                if (!mounted) return;
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Test watch alert sent! Check your wrist for vibration & actions.'
                          : 'Could not send test alert on this device.',
                    ),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              icon: const Icon(Icons.notifications_active_rounded, size: 18),
              label: const Text('Send Test Watch Alert'),
            ),
          ),
        ],
      ),
    );
  }
}
