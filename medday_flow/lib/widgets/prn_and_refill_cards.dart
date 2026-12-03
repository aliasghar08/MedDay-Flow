import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_share_service.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/widgets/post_dose_symptom_widgets.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// Card for PRN ("As-Needed") medications showing a live cooldown countdown chip,
/// 24-hour cumulative molecule progress, and non-blocking clinical confirmation.
class PrnMedicationCard extends StatefulWidget {
  final MedicationSchedule schedule;
  final MedicationProvider medProvider;
  final bool isReadOnly;

  const PrnMedicationCard({
    super.key,
    required this.schedule,
    required this.medProvider,
    this.isReadOnly = false,
  });

  @override
  State<PrnMedicationCard> createState() => _PrnMedicationCardState();
}

class _PrnMedicationCardState extends State<PrnMedicationCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _formatCountdown(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60);
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  Future<void> _handleLogPrn() async {
    final med = widget.schedule.medication;
    final status = widget.medProvider.evaluatePrnSafety(widget.schedule);

    if (status.hasWarning) {
      final proceed = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetCtx) {
          final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF161922) : Colors.white,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFD97706),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Clinical PRN Safety Check',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (status.isCooldownActive)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '• Cooldown active: Next safe window in ${_formatCountdown(status.cooldownRemaining!)}.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                      ),
                    ),
                  ),
                if (status.wouldExceedDailyCeiling)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '• 24h Molecule Ceiling: You have consumed ${status.cumulative24h.toStringAsFixed(0)} ${med.unit.name} in the past 24 hours. Adding ${status.nextDoseAmount.toStringAsFixed(0)} ${med.unit.name} exceeds your ${status.maxDailyDoseAmount!.toStringAsFixed(0)} ${med.unit.name} ceiling.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetCtx, false),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFD97706),
                        ),
                        onPressed: () => Navigator.pop(sheetCtx, true),
                        child: const Text('Log Anyway'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
      if (!mounted || proceed != true) return;
    }

    await HapticFeedback.lightImpact();
    await widget.medProvider.logPrnDose(widget.schedule);
    if (!mounted) return;
    showPostDoseCheckInBanner(
      context,
      medication: med,
      medProvider: widget.medProvider,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final med = widget.schedule.medication;
    final status = widget.medProvider.evaluatePrnSafety(widget.schedule);
    final cooldown = status.cooldownRemaining;
    final hasCeiling = status.maxDailyDoseAmount != null &&
        status.maxDailyDoseAmount! > 0;
    final ceilingProgress = hasCeiling
        ? (status.cumulative24h / status.maxDailyDoseAmount!).clamp(0.0, 1.0)
        : 0.0;

    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E222D) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: status.isCooldownActive
                ? const Color(0xFFF59E0B).withValues(alpha: 0.45)
                : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: hasCeiling ? ceilingProgress : (status.isCooldownActive ? 0.65 : 1.0),
                    strokeWidth: 4,
                    backgroundColor:
                        isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      status.wouldExceedDailyCeiling
                          ? const Color(0xFFEF4444)
                          : (status.isCooldownActive
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981)),
                    ),
                  ),
                  Icon(
                    status.isCooldownActive
                        ? Icons.hourglass_top_rounded
                        : Icons.medication_liquid_rounded,
                    size: 18,
                    color: status.isCooldownActive
                        ? const Color(0xFFD97706)
                        : const Color(0xFF10B981),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${med.name} (PRN)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    status.isCooldownActive
                        ? 'Next safe window in ${_formatCountdown(cooldown!)}'
                        : 'Safe window open • ${med.dosage} ${med.unit.name}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: status.isCooldownActive
                          ? const Color(0xFFD97706)
                          : const Color(0xFF10B981),
                    ),
                  ),
                  if (hasCeiling)
                    Text(
                      '24h molecule total: ${status.cumulative24h.toStringAsFixed(0)} / ${status.maxDailyDoseAmount!.toStringAsFixed(0)} ${med.unit.name}',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                      ),
                    ),
                ],
              ),
            ),
            if (!widget.isReadOnly)
              TactilePressScale(
                onTap: _handleLogPrn,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: status.hasWarning
                        ? const Color(0xFFF59E0B).withValues(alpha: 0.16)
                        : const Color(0xFF10B981),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'Log PRN',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: status.hasWarning
                          ? const Color(0xFFD97706)
                          : Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Alert card displaying medications with <= 5 days of supply remaining,
/// with one-tap Call Pharmacy (`tel:` URI) and Add Refill Task actions.
class RefillDueAlertCard extends StatelessWidget {
  final RefillForecast forecast;

  const RefillDueAlertCard({super.key, required this.forecast});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final med = forecast.medication;
    final days = (forecast.daysOfSupplyRemaining ?? 0).ceil().clamp(0, 999);
    final hasPhone =
        med.pharmacyPhone != null && med.pharmacyPhone!.trim().isNotEmpty;

    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF28191C) : const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFFEF4444).withValues(alpha: 0.40),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.local_pharmacy_outlined,
                    size: 18,
                    color: Color(0xFFDC2626),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Refill Due in $days ${days == 1 ? 'Day' : 'Days'} • ${med.name}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF7F1D1D),
                        ),
                      ),
                      if (med.pharmacyName != null || med.rxNumber != null)
                        Text(
                          [
                            if (med.pharmacyName != null &&
                                med.pharmacyName!.isNotEmpty)
                              med.pharmacyName!,
                            if (med.rxNumber != null &&
                                med.rxNumber!.isNotEmpty)
                              'Rx #${med.rxNumber}',
                            if (med.remainingRefills != null)
                              '${med.remainingRefills} refills left',
                          ].join(' • '),
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark
                                ? Colors.red.shade200
                                : const Color(0xFF991B1B),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (hasPhone) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final cleanPhone =
                            med.pharmacyPhone!.replaceAll(RegExp(r'\s+'), '');
                        final ok =
                            await NativeShareService.openUrl('tel:$cleanPhone');
                        if (!context.mounted) return;
                        if (!ok) {
                          await Clipboard.setData(
                            ClipboardData(text: med.pharmacyPhone!),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Pharmacy number copied: ${med.pharmacyPhone}',
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.call_outlined, size: 15),
                      label: const Text('Call Pharmacy'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFDC2626),
                        side: BorderSide(
                          color:
                              const Color(0xFFEF4444).withValues(alpha: 0.45),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      final taskProvider = context.read<TaskProvider>();
                      await taskProvider.addTask(
                        title: 'Refill ${med.name} (High Priority)',
                        detail: [
                          if (med.pharmacyName != null)
                            'Pharmacy: ${med.pharmacyName}',
                          if (med.rxNumber != null) 'Rx #: ${med.rxNumber}',
                          if (med.pharmacyPhone != null)
                            'Phone: ${med.pharmacyPhone}',
                        ].join(' • '),
                        date: DateTime.now(),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Refill task added for ${med.name}.'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.add_task_rounded, size: 15),
                    label: const Text('Add Refill Task'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
