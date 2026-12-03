import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/symptom_log.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// Shows a non-intrusive, auto-dismissing (4s) dose-logged confirmation banner
/// with a 1-tap Post-Dose Check-In strip.
void showPostDoseCheckInBanner(
  BuildContext context, {
  required Medication medication,
  required MedicationProvider medProvider,
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 4),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: const Color(0xFF0F172A),
      content: _PostDoseCheckInContent(
        medication: medication,
        onTapTag: (tag) async {
          await HapticFeedback.lightImpact();
          await medProvider.logSymptom(
            medicationId: medication.medicationId,
            symptomTags: [tag],
          );
          messenger.hideCurrentSnackBar();
          if (context.mounted) {
            messenger.showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                behavior: SnackBarBehavior.floating,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                content: Text('Logged "$tag" after ${medication.name}'),
              ),
            );
          }
        },
      ),
    ),
  );
}

class _PostDoseCheckInContent extends StatelessWidget {
  final Medication medication;
  final Future<void> Function(String tag) onTapTag;

  const _PostDoseCheckInContent({
    required this.medication,
    required this.onTapTag,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: Color(0xFF10B981),
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${medication.name} logged • How are you feeling?',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: kDefaultPostDoseSymptomTags.map((tag) {
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TactilePressScale(
                  onTap: () => onTapTag(tag),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Text(
                      tag,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}

/// Modal bottom sheet to log post-dose symptoms and vitals (BP, Glucose, Weight).
class LogSymptomVitalsSheet extends StatefulWidget {
  final Medication? medication;
  final MedicationProvider medProvider;

  const LogSymptomVitalsSheet({
    super.key,
    this.medication,
    required this.medProvider,
  });

  static Future<bool?> show(
    BuildContext context, {
    Medication? medication,
    required MedicationProvider medProvider,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LogSymptomVitalsSheet(
        medication: medication,
        medProvider: medProvider,
      ),
    );
  }

  @override
  State<LogSymptomVitalsSheet> createState() => _LogSymptomVitalsSheetState();
}

class _LogSymptomVitalsSheetState extends State<LogSymptomVitalsSheet> {
  final Set<String> _selectedTags = {};
  final _systolicController = TextEditingController();
  final _diastolicController = TextEditingController();
  final _glucoseController = TextEditingController();
  final _weightController = TextEditingController();
  final _notesController = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _systolicController.dispose();
    _diastolicController.dispose();
    _glucoseController.dispose();
    _weightController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final sys = int.tryParse(_systolicController.text.trim());
    final dia = int.tryParse(_diastolicController.text.trim());
    final glu = double.tryParse(_glucoseController.text.trim());
    final wt = double.tryParse(_weightController.text.trim());
    final notes = _notesController.text.trim();

    if (_selectedTags.isEmpty &&
        sys == null &&
        dia == null &&
        glu == null &&
        wt == null &&
        notes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a symptom tag or enter vitals.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      await widget.medProvider.logSymptom(
        medicationId: widget.medication?.medicationId,
        symptomTags: _selectedTags.toList(),
        systolicBp: sys,
        diastolicBp: dia,
        bloodGlucose: glu,
        weight: wt,
        notes: notes.isEmpty ? null : notes,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161922) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.medication != null
                  ? 'Log Symptom / Vitals • ${widget.medication!.name}'
                  : 'Log Symptom / Vitals',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kDefaultPostDoseSymptomTags.map((tag) {
                final selected = _selectedTags.contains(tag);
                return FilterChip(
                  label: Text(tag),
                  selected: selected,
                  onSelected: (val) {
                    setState(() {
                      if (val) {
                        _selectedTags.add(tag);
                      } else {
                        _selectedTags.remove(tag);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _systolicController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Systolic BP',
                      hintText: '120',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _diastolicController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Diastolic BP',
                      hintText: '80',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _glucoseController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Glucose (mg/dL)',
                      hintText: '98',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _weightController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Weight',
                      hintText: '70.5',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Notes (Optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _isSaving ? null : _save,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(_isSaving ? 'Saving...' : 'Save Check-In'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
