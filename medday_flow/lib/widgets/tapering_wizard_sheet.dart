import 'package:flutter/material.dart';
import 'package:medday_flow/models/tapering_model.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

enum TaperingDirection {
  stepDown, // Decreasing dose (e.g. Prednisone, Steroids, Benzos)
  stepUp, // Increasing dose (e.g. Semaglutide, Lamotrigine, Titration)
}

/// Visual Tapering & Titration Wizard Bottom Sheet.
class TaperingWizardSheet extends StatefulWidget {
  final double initialDose;
  final DosageUnit unit;
  final DateTime? initialStartDate;
  final List<TaperingStep>? existingSteps;
  final ValueChanged<List<TaperingStep>> onScheduleGenerated;

  const TaperingWizardSheet({
    super.key,
    required this.initialDose,
    required this.unit,
    this.initialStartDate,
    this.existingSteps,
    required this.onScheduleGenerated,
  });

  static Future<List<TaperingStep>?> show({
    required BuildContext context,
    required double initialDose,
    required DosageUnit unit,
    DateTime? initialStartDate,
    List<TaperingStep>? existingSteps,
  }) {
    return showModalBottomSheet<List<TaperingStep>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => TaperingWizardSheet(
        initialDose: initialDose,
        unit: unit,
        initialStartDate: initialStartDate,
        existingSteps: existingSteps,
        onScheduleGenerated: (steps) => Navigator.pop(ctx, steps),
      ),
    );
  }

  @override
  State<TaperingWizardSheet> createState() => _TaperingWizardSheetState();
}

class _TaperingWizardSheetState extends State<TaperingWizardSheet> {
  late TaperingDirection _direction;
  late double _startingDose;
  late double _stepDelta;
  late int _durationDaysPerStep;
  late int _numberOfPhases;
  late int _dosesPerDay;
  late DateTime _startDate;

  List<TaperingStep> _computedSteps = [];

  @override
  void initState() {
    super.initState();
    _direction = TaperingDirection.stepDown;
    _startingDose = widget.initialDose > 0 ? widget.initialDose : 40.0;
    _stepDelta = (_startingDose / 4).clamp(2.5, 20.0);
    _durationDaysPerStep = 7;
    _numberOfPhases = 4;
    _dosesPerDay = 1;
    _startDate = widget.initialStartDate ?? DateTime.now();

    if (widget.existingSteps != null && widget.existingSteps!.isNotEmpty) {
      _computedSteps = List.from(widget.existingSteps!);
      if (_computedSteps.length >= 2) {
        final firstDose = _computedSteps.first.dosageAmount;
        final secondDose = _computedSteps[1].dosageAmount;
        _direction = firstDose >= secondDose
            ? TaperingDirection.stepDown
            : TaperingDirection.stepUp;
        _startingDose = firstDose;
        _stepDelta = (firstDose - secondDose).abs();
        _numberOfPhases = _computedSteps.length;
        _durationDaysPerStep = _computedSteps.first.durationDays;
        _dosesPerDay = _computedSteps.first.dosesPerDay;
        _startDate = _computedSteps.first.startDate;
      }
    } else {
      _regenerateSteps();
    }
  }

  void _regenerateSteps() {
    final List<TaperingStep> steps = [];
    DateTime currentStart = DateTime(_startDate.year, _startDate.month, _startDate.day);

    for (int i = 0; i < _numberOfPhases; i++) {
      final stepNum = i + 1;
      final currentEndDate = currentStart.add(Duration(days: _durationDaysPerStep - 1));

      double currentDose;
      if (_direction == TaperingDirection.stepDown) {
        currentDose = (_startingDose - (i * _stepDelta)).clamp(0.0, 9999.0);
      } else {
        currentDose = (_startingDose + (i * _stepDelta)).clamp(0.0, 9999.0);
      }

      // Format dose display string cleanly (e.g. 40 or 12.5)
      final doseStr = currentDose == currentDose.toInt()
          ? currentDose.toInt().toString()
          : currentDose.toStringAsFixed(1);

      final label = 'Phase $stepNum of $_numberOfPhases • $doseStr ${widget.unit.name}';

      steps.add(TaperingStep(
        stepNumber: stepNum,
        startDate: currentStart,
        endDate: currentEndDate,
        dosageAmount: currentDose,
        dosesPerDay: _dosesPerDay,
        label: label,
      ));

      currentStart = currentEndDate.add(const Duration(days: 1));
    }

    setState(() {
      _computedSteps = steps;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final totalUnits = TaperingStep.calculateTotalUnits(_computedSteps);

    final isStepDown = _direction == TaperingDirection.stepDown;
    final accentColor = isStepDown ? const Color(0xFF2563EB) : const Color(0xFF10B981);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.floating,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        isBottomDock: true,
      ),
      child: SafeArea(
        child: Column(
          children: [
            // Handle Bar
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Sheet Title
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isStepDown ? Icons.trending_down_rounded : Icons.trending_up_rounded,
                      color: accentColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isStepDown ? 'Step-Down Taper Wizard' : 'Step-Up Titration Wizard',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          'Visual staircase dose planning & inventory calculation',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),

            // Scrollable Config & Preview
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  // Direction Selector
                  Row(
                    children: [
                      Expanded(
                        child: _buildDirectionCard(
                          direction: TaperingDirection.stepDown,
                          title: 'Step-Down Taper',
                          subtitle: 'Prednisone, Steroids, Benzos',
                          icon: Icons.trending_down_rounded,
                          accent: const Color(0xFF2563EB),
                          isSelected: isStepDown,
                          isDark: isDark,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildDirectionCard(
                          direction: TaperingDirection.stepUp,
                          title: 'Step-Up Titration',
                          subtitle: 'Semaglutide, Lamotrigine',
                          icon: Icons.trending_up_rounded,
                          accent: const Color(0xFF10B981),
                          isSelected: !isStepDown,
                          isDark: isDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Controls Grid
                  _buildSectionHeader('PARAMETERS'),
                  const SizedBox(height: 8),

                  Row(
                    children: [
                      Expanded(
                        child: _buildNumericField(
                          label: 'Starting Dose',
                          valueText: '${_startingDose.toStringAsFixed(1)} ${widget.unit.name}',
                          onDecrement: () {
                            if (_startingDose > 5) {
                              _startingDose -= 5;
                              _regenerateSteps();
                            }
                          },
                          onIncrement: () {
                            _startingDose += 5;
                            _regenerateSteps();
                          },
                          isDark: isDark,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildNumericField(
                          label: isStepDown ? 'Step Decrement' : 'Step Increment',
                          valueText: '${_stepDelta.toStringAsFixed(1)} ${widget.unit.name}',
                          onDecrement: () {
                            if (_stepDelta > 2.5) {
                              _stepDelta -= 2.5;
                              _regenerateSteps();
                            }
                          },
                          onIncrement: () {
                            _stepDelta += 2.5;
                            _regenerateSteps();
                          },
                          isDark: isDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  Row(
                    children: [
                      Expanded(
                        child: _buildNumericField(
                          label: 'Days Per Phase',
                          valueText: '$_durationDaysPerStep days (${_durationDaysPerStep ~/ 7}w)',
                          onDecrement: () {
                            if (_durationDaysPerStep > 3) {
                              _durationDaysPerStep -= (_durationDaysPerStep > 7 ? 7 : 1);
                              _regenerateSteps();
                            }
                          },
                          onIncrement: () {
                            _durationDaysPerStep += 7;
                            _regenerateSteps();
                          },
                          isDark: isDark,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildNumericField(
                          label: 'Number of Phases',
                          valueText: '$_numberOfPhases Phases',
                          onDecrement: () {
                            if (_numberOfPhases > 2) {
                              _numberOfPhases -= 1;
                              _regenerateSteps();
                            }
                          },
                          onIncrement: () {
                            if (_numberOfPhases < 10) {
                              _numberOfPhases += 1;
                              _regenerateSteps();
                            }
                          },
                          isDark: isDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Total Units Needed Banner (Inventory Integration)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: isDark
                            ? [const Color(0xFF1E3A8A), const Color(0xFF1E293B)]
                            : [const Color(0xFFEFF6FF), const Color(0xFFDBEAFE)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: accentColor.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.inventory_2_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'TOTAL SUPPLY NEEDED',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.7,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '$totalUnits ${widget.unit.name}s for full $_numberOfPhases-phase course',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Visual Staircase Schedule Preview
                  _buildSectionHeader('DOSE STAIRCASE PREVIEW'),
                  const SizedBox(height: 8),

                  ...List.generate(_computedSteps.length, (index) {
                    final step = _computedSteps[index];
                    final isFirst = index == 0;
                    final isLast = index == _computedSteps.length - 1;

                    final startStr = '${step.startDate.month}/${step.startDate.day}';
                    final endStr = '${step.endDate.month}/${step.endDate.day}';

                    // Relative height bar for visual staircase
                    final maxDose = _computedSteps
                        .map((s) => s.dosageAmount)
                        .reduce((a, b) => a > b ? a : b);
                    final ratio = maxDose > 0 ? (step.dosageAmount / maxDose).clamp(0.15, 1.0) : 0.5;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDark ? Colors.white12 : Colors.black12,
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          // Step index badge
                          Container(
                            width: 28,
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${step.stepNumber}',
                              style: TextStyle(
                                color: accentColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),

                          // Dates & Label
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'Phase ${step.stepNumber}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                    if (isFirst)
                                      _buildTag('Starts Today', const Color(0xFF3B82F6))
                                    else if (isLast)
                                      _buildTag(isStepDown ? 'Finish / Zero' : 'Target Dose', const Color(0xFF10B981)),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$startStr – $endStr (${step.durationDays} days)',
                                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                                ),
                              ],
                            ),
                          ),

                          // Visual Dose Level Bar & Amount
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${step.dosageAmount.toStringAsFixed(1)} ${widget.unit.name}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: accentColor,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 60 * ratio,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: accentColor,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),

                  const SizedBox(height: 20),
                ],
              ),
            ),

            // Action Buttons
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: TactilePressScale(
                onTap: () {
                  widget.onScheduleGenerated(_computedSteps);
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Text(
                    'Apply Tapering Schedule (${_computedSteps.length} Phases)',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.8,
        color: Colors.grey,
      ),
    );
  }

  Widget _buildDirectionCard({
    required TaperingDirection direction,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required bool isSelected,
    required bool isDark,
  }) {
    return TactilePressScale(
      onTap: () {
        setState(() {
          _direction = direction;
          _regenerateSteps();
        });
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: isDark ? 0.2 : 0.08)
              : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.03)),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? accent : (isDark ? Colors.white12 : Colors.black12),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: isSelected ? accent : Colors.grey, size: 22),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: isSelected ? accent : (isDark ? Colors.white : Colors.black87),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNumericField({
    required String label,
    required String valueText,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.remove_circle_outline_rounded),
                onPressed: onDecrement,
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    valueText,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: onIncrement,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}
