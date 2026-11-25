import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// Data emitted when a linked task is completed.
class HabitStackTrigger {
  final String taskId;
  final String taskTitle;
  final DateTime completedAt;
  final MedicationSchedule schedule;
  final MedicationIntake intake;

  const HabitStackTrigger({
    required this.taskId,
    required this.taskTitle,
    required this.completedAt,
    required this.schedule,
    required this.intake,
  });
}

/// Floating in-app prompt banner shown immediately upon completing a habit-stacked routine task.
class HabitStackPromptBanner extends StatelessWidget {
  final HabitStackTrigger trigger;
  final MedicationProvider medProvider;
  final VoidCallback onDismiss;

  const HabitStackPromptBanner({
    super.key,
    required this.trigger,
    required this.medProvider,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final med = trigger.schedule.medication;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
        border: Border.all(
          color: const Color(0xFF38BDF8).withValues(alpha: 0.4),
          width: 1.2,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_rounded, color: Colors.white, size: 13),
                    SizedBox(width: 4),
                    Text(
                      'HABIT STACK TRIGGER',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
                onPressed: onDismiss,
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Message
          RichText(
            text: TextSpan(
              style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.3),
              children: [
                const TextSpan(text: 'Routine completed: '),
                TextSpan(
                  text: '"${trigger.taskTitle}"\n',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)),
                ),
                const TextSpan(text: 'Ready for your stacked dose: '),
                TextSpan(
                  text: '${med.name} (${med.dosage} ${med.unit.name})',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Action Buttons
          Row(
            children: [
              Expanded(
                child: TactilePressScale(
                  onTap: () async {
                    HapticFeedback.mediumImpact();
                    try {
                      await medProvider.markIntake(
                        intake: trigger.intake,
                        status: IntakeStatus.taken,
                        actualTime: DateTime.now(),
                      );
                    } catch (e) {
                      debugPrint('Error marking habit stack dose: $e');
                    }
                    onDismiss();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.check_rounded, color: Colors.white, size: 16),
                        SizedBox(width: 6),
                        Text(
                          'Log Dose Now',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TactilePressScale(
                onTap: onDismiss,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Later',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
