import 'package:flutter/services.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/services/medication_ml_classifier_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';

/// Structured result produced by parsing prescription bottle / blister-pack OCR lines.
class OcrMedicationParseResult {
  final List<String> rawLines;
  final String? medicationName;
  final String? formula;
  final double? dosage;
  final DosageUnit? unit;
  final MedicationShape? shape;
  final String? medicationClass;
  final MedicationMLPrediction? mlPrediction;
  final List<DrugInteractionAlert> interactionAlerts;

  const OcrMedicationParseResult({
    this.rawLines = const [],
    this.medicationName,
    this.formula,
    this.dosage,
    this.unit,
    this.shape,
    this.medicationClass,
    this.mlPrediction,
    this.interactionAlerts = const [],
  });

  bool get hasAnyData =>
      (medicationName != null && medicationName!.isNotEmpty) ||
      (formula != null && formula!.isNotEmpty) ||
      dosage != null;
}

/// Zero-dependency native OCR bridge (`daily_planner/native_ocr`) + bottle label parser.
class NativeOcrService {
  static const MethodChannel _channel =
      MethodChannel('daily_planner/native_ocr');

  static final RegExp _dosageRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s*(mg|mcg|g|ml|iu|units|drops|puffs)\b',
    caseSensitive: false,
  );

  static final RegExp _noiseLineRegex = RegExp(
    r'^(rx\s*#?|ndc|lot|exp|qty|refill|tel|fax|dr\.?|take\s+\d|store\s+at|keep\s+out)',
    caseSensitive: false,
  );

  /// Captures a prescription bottle or blister pack using the device camera.
  static Future<List<String>> scanFromCamera() async {
    final result = await _channel.invokeMethod<List<dynamic>>('scanFromCamera');
    return (result ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// Selects a prescription bottle or blister pack photo from the photo library.
  static Future<List<String>> scanFromGallery() async {
    final result = await _channel.invokeMethod<List<dynamic>>('scanFromGallery');
    return (result ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// Parses raw OCR text lines into structured medication fields and runs
  /// [MedicationMLClassifierService.classify] + [DrugInteractionService.evaluate].
  static OcrMedicationParseResult parseOcrLines(
    List<String> lines, {
    List<Medication> activeMedications = const [],
  }) {
    final cleanedLines = lines
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (cleanedLines.isEmpty) {
      return const OcrMedicationParseResult();
    }

    final joined = cleanedLines.join(' ');
    final mlPrediction = MedicationMLClassifierService.classify(joined);

    // Extract dosage and unit from OCR lines (fallback to ML extraction)
    double? dosage = mlPrediction.extractedDosage;
    DosageUnit? unit = mlPrediction.suggestedUnit;

    for (final line in cleanedLines) {
      final match = _dosageRegex.firstMatch(line);
      if (match != null) {
        dosage ??= double.tryParse(match.group(1) ?? '');
        unit ??= _parseUnit(match.group(2));
        if (dosage != null && unit != null) break;
      }
    }

    // Detect physical form factor from label keywords
    final MedicationShape? shape =
        _detectShape(joined) ?? mlPrediction.suggestedShape;

    // Pick best candidate line for medication name / active formula
    String? candidateName;
    String? candidateFormula;

    for (final line in cleanedLines) {
      if (_noiseLineRegex.hasMatch(line)) continue;
      if (RegExp(r'^\d[\d\s\-\(\)]+$').hasMatch(line)) continue;

      final lineClean = line
          .replaceAll(_dosageRegex, '')
          .replaceAll(RegExp(r'\b(tablets?|capsules?|caplets?|oral|usp|bp)\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      if (lineClean.length < 3) continue;

      final linePred = MedicationMLClassifierService.classify(line);
      if (candidateFormula == null &&
          (linePred.hasPrediction ||
              DrugInteractionService.extractActiveMolecules(line).isNotEmpty)) {
        candidateFormula = lineClean;
      }
      candidateName ??= lineClean;
    }

    candidateFormula ??=
        mlPrediction.matchedFeature.isNotEmpty ? mlPrediction.matchedFeature : candidateName;
    candidateName ??= candidateFormula;

    final medClass = mlPrediction.predictedClass?.name;

    final candidateMed = Medication(
      name: candidateName ?? 'Scanned Medication',
      dosage: dosage ?? 0.0,
      unit: unit ?? DosageUnit.mg,
      formula: candidateFormula,
      medicationClass: medClass,
      shape: (shape ?? MedicationShape.capsule).name,
    );

    final alerts = DrugInteractionService.evaluate(
      candidate: candidateMed,
      activeMedications: activeMedications,
    );

    return OcrMedicationParseResult(
      rawLines: cleanedLines,
      medicationName: candidateName,
      formula: candidateFormula,
      dosage: dosage,
      unit: unit,
      shape: shape,
      medicationClass: medClass,
      mlPrediction: mlPrediction,
      interactionAlerts: alerts,
    );
  }

  static DosageUnit? _parseUnit(String? raw) {
    if (raw == null) return null;
    switch (raw.toLowerCase()) {
      case 'mg':
        return DosageUnit.mg;
      case 'mcg':
        return DosageUnit.mcg;
      case 'ml':
        return DosageUnit.ml;
      case 'tablet':
      case 'tablets':
        return DosageUnit.tablet;
      case 'capsule':
      case 'capsules':
        return DosageUnit.capsule;
      case 'drop':
      case 'drops':
        return DosageUnit.drop;
      case 'spray':
      case 'sprays':
        return DosageUnit.spray;
      case 'puff':
      case 'puffs':
        return DosageUnit.puff;
      default:
        return null;
    }
  }

  static MedicationShape? _detectShape(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('capsule') || lower.contains('caps')) {
      return MedicationShape.capsule;
    }
    if (lower.contains('caplet')) return MedicationShape.oblong;
    if (lower.contains('tablet') || lower.contains('tabs')) {
      return MedicationShape.round;
    }
    if (lower.contains('syrup') || lower.contains('solution') || lower.contains('suspension')) {
      return MedicationShape.liquid;
    }
    if (lower.contains('drops') || lower.contains('ophthalmic')) {
      return MedicationShape.drops;
    }
    if (lower.contains('inhaler') || lower.contains('puff')) {
      return MedicationShape.inhaler;
    }
    if (lower.contains('injection') || lower.contains('syringe') || lower.contains('pen')) {
      return MedicationShape.injection;
    }
    if (lower.contains('patch')) return MedicationShape.patch;
    if (lower.contains('cream') || lower.contains('ointment') || lower.contains('gel')) {
      return MedicationShape.topical;
    }
    return null;
  }
}
