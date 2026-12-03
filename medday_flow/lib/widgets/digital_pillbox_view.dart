import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// Circadian 4-compartment 3D Digital Pillbox tray.
///
/// Groups scheduled intakes into Morning, Afternoon, Evening, and Night
/// compartments, renders each dose using [MedicationPillGraphic], animates
/// tapped pills out with haptic feedback, and displays a translucent "All Taken"
/// lid state when every dose in a compartment is completed.
class DigitalPillboxView extends StatefulWidget {
  final Map<String, List<MedicationIntake>> intakesByWindow;
  final Future<void> Function(MedicationIntake intake) onLogIntake;
  final void Function(MedicationIntake intake)? onInspectIntake;
  final bool isReadOnly;

  const DigitalPillboxView({
    super.key,
    required this.intakesByWindow,
    required this.onLogIntake,
    this.onInspectIntake,
    this.isReadOnly = false,
  });

  static const List<({String key, String label, String timeRange, IconData icon, Color accent})>
      compartments = [
    (
      key: 'Morning',
      label: 'Morning',
      timeRange: '5 AM – 12 PM',
      icon: Icons.wb_sunny_outlined,
      accent: Color(0xFFF59E0B),
    ),
    (
      key: 'Afternoon',
      label: 'Afternoon',
      timeRange: '12 PM – 5 PM',
      icon: Icons.wb_cloudy_outlined,
      accent: Color(0xFFEA580C),
    ),
    (
      key: 'Evening',
      label: 'Evening',
      timeRange: '5 PM – 9 PM',
      icon: Icons.nights_stay_outlined,
      accent: Color(0xFF6366F1),
    ),
    (
      key: 'Night',
      label: 'Night',
      timeRange: '9 PM – 5 AM',
      icon: Icons.bedtime_outlined,
      accent: Color(0xFF8B5CF6),
    ),
  ];

  @override
  State<DigitalPillboxView> createState() => _DigitalPillboxViewState();
}

class _DigitalPillboxViewState extends State<DigitalPillboxView> {
  final Set<String> _animatingOutIds = <String>{};

  Color _parseColor(String hex) {
    try {
      final clean = hex.replaceAll('#', '');
      if (clean.length == 6) {
        return Color(int.parse('FF$clean', radix: 16));
      }
      if (clean.length == 8) {
        return Color(int.parse(clean, radix: 16));
      }
    } catch (_) {}
    return const Color(0xFF2563EB);
  }

  Future<void> _handlePillTap(MedicationIntake intake) async {
    if (widget.isReadOnly || intake.status == IntakeStatus.taken) {
      widget.onInspectIntake?.call(intake);
      return;
    }
    if (_animatingOutIds.contains(intake.intakeId)) return;

    HapticFeedback.mediumImpact();
    setState(() {
      _animatingOutIds.add(intake.intakeId);
    });

    await Future<void>.delayed(const Duration(milliseconds: 240));
    if (!mounted) return;

    try {
      await widget.onLogIntake(intake);
    } finally {
      if (mounted) {
        setState(() {
          _animatingOutIds.remove(intake.intakeId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A1D24) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.06),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: StaggeredColumn(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.grid_view_rounded,
                  size: 18,
                  color: isDark ? Colors.blue.shade300 : const Color(0xFF2563EB),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '3D Digital Pillbox',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                Text(
                  widget.isReadOnly ? 'Tap pill to inspect' : 'Tap pill to take',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: DigitalPillboxView.compartments.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 0.92,
              ),
              itemBuilder: (context, index) {
                final comp = DigitalPillboxView.compartments[index];
                final items = widget.intakesByWindow[comp.key] ?? const [];
                return _buildCompartment(context, comp, items, isDark);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompartment(
    BuildContext context,
    ({String key, String label, String timeRange, IconData icon, Color accent})
        comp,
    List<MedicationIntake> items,
    bool isDark,
  ) {
    final takenCount = items.where((i) => i.status == IntakeStatus.taken).length;
    final pendingItems =
        items.where((i) => i.status != IntakeStatus.taken).toList();
    final isAllTaken = items.isNotEmpty && pendingItems.isEmpty;

    return RepaintBoundary(
      child: Container(
        decoration: AppElevation.decoration(
          context,
          isAllTaken ? ElevationTier.recessed : ElevationTier.hero,
          borderRadius: BorderRadius.circular(18),
          accentColor: isAllTaken ? const Color(0xFF10B981) : comp.accent,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: comp.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(comp.icon, size: 15, color: comp.accent),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                comp.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              Text(
                                comp.timeRange,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isDark
                                      ? Colors.grey.shade400
                                      : Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (items.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isAllTaken
                                  ? const Color(0xFF10B981).withValues(alpha: 0.15)
                                  : comp.accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '$takenCount/${items.length}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: isAllTaken
                                    ? const Color(0xFF10B981)
                                    : comp.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                'No doses',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.grey.shade600
                                      : Colors.grey.shade400,
                                ),
                              ),
                            )
                          : Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.black.withValues(alpha: 0.28)
                                    : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.06)
                                      : Colors.black.withValues(alpha: 0.04),
                                ),
                              ),
                              child: SingleChildScrollView(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: items.map((intake) {
                                    Medication med = intake.schedule.medication;
                                    try {
                                      med = context
                                          .read<MedicationProvider>()
                                          .resolveMedicationForIntake(intake);
                                    } catch (_) {}
                                    final isTaken =
                                        intake.status == IntakeStatus.taken;
                                    final isAnimatingOut = _animatingOutIds
                                        .contains(intake.intakeId);

                                    return Tooltip(
                                      message:
                                          '${med.name} • ${intake.dosageTaken ?? med.dosage} ${med.unit.name}',
                                      child: TactilePressScale(
                                        onTap: () => _handlePillTap(intake),
                                        child: AnimatedOpacity(
                                          duration:
                                              const Duration(milliseconds: 220),
                                          opacity: isAnimatingOut
                                              ? 0.0
                                              : (isTaken ? 0.35 : 1.0),
                                          child: AnimatedScale(
                                            duration: const Duration(
                                                milliseconds: 220),
                                            scale: isAnimatingOut ? 1.35 : 1.0,
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Stack(
                                                  alignment: Alignment.center,
                                                  children: [
                                                    MedicationPillGraphic(
                                                      shape: MedicationShape
                                                          .fromString(
                                                              med.shape),
                                                      primaryColor:
                                                          _parseColor(med.color),
                                                      secondaryColor:
                                                          med.secondaryColor !=
                                                                  null
                                                              ? _parseColor(med
                                                                  .secondaryColor!)
                                                              : null,
                                                      size: 36,
                                                      showShadow: !isTaken,
                                                    ),
                                                    if (isTaken)
                                                      const Icon(
                                                        Icons
                                                            .check_circle_rounded,
                                                        size: 16,
                                                        color:
                                                            Color(0xFF10B981),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 2),
                                                SizedBox(
                                                  width: 48,
                                                  child: Text(
                                                    med.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      decoration: isTaken
                                                          ? TextDecoration
                                                              .lineThrough
                                                          : null,
                                                      color: isDark
                                                          ? Colors.grey.shade300
                                                          : Colors
                                                              .grey.shade700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              if (isAllTaken)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      decoration: BoxDecoration(
                        color: (isDark
                                ? const Color(0xFF064E3B)
                                : const Color(0xFFECFDF5))
                            .withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF10B981)
                                    .withValues(alpha: 0.35),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'All Taken',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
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
}
