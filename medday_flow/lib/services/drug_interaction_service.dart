import 'dart:isolate';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/services/medication_ml_classifier_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';

/// Fast, offline clinical drug interaction, duplicate therapy, and food/timing engine.
class DrugInteractionService {
  // Common brand to generic mapping for accurate entity recognition
  static const Map<String, String> _brandToGeneric = {
    'advil': 'ibuprofen',
    'motrin': 'ibuprofen',
    'nurofen': 'ibuprofen',
    'aleve': 'naproxen',
    'voltaren': 'diclofenac',
    'cataflam': 'diclofenac',
    'celebrex': 'celecoxib',
    'mobic': 'meloxicam',
    'tylenol': 'acetaminophen',
    'panadol': 'paracetamol',
    'calpol': 'paracetamol',
    'aspirin': 'aspirin',
    'bayer': 'aspirin',
    'eliquis': 'apixaban',
    'xarelto': 'rivaroxaban',
    'pradaxa': 'dabigatran',
    'coumadin': 'warfarin',
    'jantoven': 'warfarin',
    'plavix': 'clopidogrel',
    'brilinta': 'ticagrelor',
    'lipitor': 'atorvastatin',
    'crestor': 'rosuvastatin',
    'zocor': 'simvastatin',
    'pravachol': 'pravastatin',
    'synthroid': 'levothyroxine',
    'levoxyl': 'levothyroxine',
    'eltroxin': 'levothyroxine',
    'prilosec': 'omeprazole',
    'nexium': 'esomeprazole',
    'protonix': 'pantoprazole',
    'prevacid': 'lansoprazole',
    'zoloft': 'sertraline',
    'prozac': 'fluoxetine',
    'lexapro': 'escitalopram',
    'celexa': 'citalopram',
    'cymbalta': 'duloxetine',
    'effexor': 'venlafaxine',
    'valium': 'diazepam',
    'xanax': 'alprazolam',
    'ativan': 'lorazepam',
    'klonopin': 'clonazepam',
    'percocet': 'oxycodone',
    'vicodin': 'hydrocodone',
    'ultram': 'tramadol',
    'duragesic': 'fentanyl',
    'viagra': 'sildenafil',
    'cialis': 'tadalafil',
    'levitra': 'vardenafil',
    'nitrostat': 'nitroglycerin',
    'imdur': 'isosorbide',
    'biaxin': 'clarithromycin',
    'zithromax': 'azithromycin',
    'cipro': 'ciprofloxacin',
    'levaquin': 'levofloxacin',
    'aldactone': 'spironolactone',
    'prinivil': 'lisinopril',
    'zestril': 'lisinopril',
    'cozaar': 'losartan',
    'diovan': 'valsartan',
    'lopressor': 'metoprolol',
    'toprol': 'metoprolol',
    'calan': 'verapamil',
    'cardizem': 'diltiazem',
    'norvasc': 'amlodipine',
    'fosamax': 'alendronate',
    'actonel': 'risedronate',
    'boniva': 'ibandronate',
    'trexall': 'methotrexate',
    'imitrex': 'sumatriptan',
  };

  static const Map<String, String> _moleculeSynonyms = {
    'paracetamol': 'acetaminophen',
    'apap': 'acetaminophen',
  };

  static String _canonicalMolecule(String molecule) {
    return _moleculeSynonyms[molecule.toLowerCase()] ?? molecule.toLowerCase();
  }

  /// Tokenizes and cleans medication name or formula into active chemical candidates.
  static Set<String> extractActiveMolecules(String text) {
    if (text.trim().isEmpty) return {};
    final lower = text.toLowerCase();

    final Set<String> molecules = {};

    // Remove punctuation
    final cleaned = lower.replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ');
    final tokens = cleaned.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    // Check direct brand mapping
    for (final token in tokens) {
      if (_brandToGeneric.containsKey(token)) {
        molecules.add(_canonicalMolecule(_brandToGeneric[token]!));
      }
    }

    // Combine into normalized string and check known active molecules from ML service
    for (final token in tokens) {
      // Check known drug table
      if (MedicationMLClassifierService.predict(token).hasPrediction) {
        molecules.add(_canonicalMolecule(token));
      }
    }

    // Add whole cleaned string if concise
    if (tokens.length <= 2) {
      final joined = tokens.join(' ');
      if (_brandToGeneric.containsKey(joined)) {
        molecules.add(_canonicalMolecule(_brandToGeneric[joined]!));
      } else {
        molecules.add(_canonicalMolecule(joined));
      }
    }

    return molecules;
  }

  /// Evaluates a candidate medication against user's active medications.
  static List<DrugInteractionAlert> evaluate({
    required Medication candidate,
    required List<Medication> activeMedications,
  }) {
    final List<DrugInteractionAlert> alerts = [];

    final candidateName = candidate.name.trim();
    final candidateFormula = candidate.formula?.trim() ?? '';
    final candidateCombined = '$candidateName $candidateFormula'.trim();

    if (candidateCombined.isEmpty) return alerts;

    final candidateMolecules = extractActiveMolecules(candidateCombined);
    final candidatePrediction = MedicationMLClassifierService.predict(candidateCombined);
    final candidateClass = (candidate.medicationClass != null && candidate.medicationClass!.isNotEmpty)
        ? candidate.medicationClass!
        : candidatePrediction.predictedClass?.name ?? '';

    // Filter out self if editing existing medication
    final otherActiveMeds = activeMedications.where((m) {
      if (candidate.medicationId.isNotEmpty && m.medicationId == candidate.medicationId) {
        return false;
      }
      return m.isActive;
    }).toList();

    // ─────────────────────────────────────────────────────────────────────────
    // 1. DUPLICATE-THERAPY DETECTION
    // ─────────────────────────────────────────────────────────────────────────
    for (final activeMed in otherActiveMeds) {
      final activeCombined = '${activeMed.name} ${activeMed.formula ?? ''}'.trim();
      final activeMolecules = extractActiveMolecules(activeCombined);
      final activePred = MedicationMLClassifierService.predict(activeCombined);
      final activeClass = (activeMed.medicationClass != null && activeMed.medicationClass!.isNotEmpty)
          ? activeMed.medicationClass!
          : activePred.predictedClass?.name ?? '';

      // Check molecule intersection (e.g. Paracetamol in Panadol & Tylenol)
      final commonMolecules = candidateMolecules.intersection(activeMolecules);
      if (commonMolecules.isNotEmpty) {
        final molecule = commonMolecules.first;
        alerts.add(DrugInteractionAlert(
          severity: InteractionSeverity.moderate,
          type: InteractionType.duplicateTherapy,
          title: 'Duplicate Active Molecule: ${molecule.toUpperCase()}',
          description:
              'Both "$candidateName" and "${activeMed.name}" appear to contain the same active ingredient ($molecule). '
              'Taking multiple medications with the same active molecule increases the risk of accidental overdose and side effects.',
          candidateMedicationName: candidateName,
          conflictingMedicationName: activeMed.name,
          recommendation:
              'Verify total daily dosage across both products with your doctor or pharmacist to avoid exceeding the maximum safe limit.',
          ruleId: 'dup_molecule_$molecule',
        ));
        continue;
      }

      // Check identical pharmacological class for high-risk classes (NSAIDs, PPIs, Statins, Anticoagulants)
      if (candidateClass.isNotEmpty && activeClass.isNotEmpty && candidateClass == activeClass) {
        final className = candidatePrediction.predictedClass?.name ?? candidateClass;
        final isHighRiskClass = _isHighRiskDuplicateClass(candidateClass);

        alerts.add(DrugInteractionAlert(
          severity: isHighRiskClass ? InteractionSeverity.severe : InteractionSeverity.moderate,
          type: InteractionType.duplicateTherapy,
          title: 'Duplicate Therapy: $className',
          description:
              '"$candidateName" and "${activeMed.name}" belong to the same therapeutic class ($className). '
              'Combining two medications from the same class rarely provides additional benefit and increases adverse reaction risks.',
          candidateMedicationName: candidateName,
          conflictingMedicationName: activeMed.name,
          recommendation:
              'Discuss with your prescriber whether both medications are intended concurrently or if one is meant to replace the other.',
          ruleId: 'dup_class_$candidateClass',
        ));
      }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. MAJOR DRUG-TO-DRUG INTERACTIONS
    // ─────────────────────────────────────────────────────────────────────────
    for (final activeMed in otherActiveMeds) {
      final activeCombined = '${activeMed.name} ${activeMed.formula ?? ''}'.trim();
      final pairAlert = _checkPairwiseInteraction(
        nameA: candidateName,
        textA: candidateCombined,
        classA: candidateClass,
        nameB: activeMed.name,
        textB: activeCombined,
        classB: activeMed.medicationClass ?? '',
      );
      if (pairAlert != null) {
        alerts.add(pairAlert);
      }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. FOOD, BEVERAGE & TIMING GUIDANCE
    // ─────────────────────────────────────────────────────────────────────────
    final timingAlerts = _checkFoodAndTiming(candidateName, candidateCombined, candidateClass);
    alerts.addAll(timingAlerts);

    return alerts;
  }

  static bool _isHighRiskDuplicateClass(String classId) {
    final lower = classId.toLowerCase();
    return lower.contains('analgesic') ||
        lower.contains('nsaid') ||
        lower.contains('anticoagulant') ||
        lower.contains('statin') ||
        lower.contains('gastrointestinal') ||
        lower.contains('opioid') ||
        lower.contains('sedative');
  }

  /// Evaluates high-risk drug-drug interaction pairs.
  static DrugInteractionAlert? _checkPairwiseInteraction({
    required String nameA,
    required String textA,
    required String classA,
    required String nameB,
    required String textB,
    required String classB,
  }) {
    // 1. Anticoagulant / Antiplatelet + NSAID
    if ((_isAnticoagulantOrAntiplatelet(textA, classA) && _isNsaid(textB, classB)) ||
        (_isAnticoagulantOrAntiplatelet(textB, classB) && _isNsaid(textA, classA))) {
      final antiName = _isAnticoagulantOrAntiplatelet(textA, classA) ? nameA : nameB;
      final nsaidName = _isNsaid(textA, classA) ? nameA : nameB;
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Major Bleeding Risk: Anticoagulant + NSAID',
        description:
            'Combining blood thinner "$antiName" with NSAID pain reliever "$nsaidName" significantly elevates gastrointestinal and systemic bleeding risks.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Consult your doctor or pharmacist. Consider alternative pain relief (e.g. Paracetamol/Acetaminophen) or adding a gastroprotective agent.',
        ruleId: 'ddi_anticoag_nsaid',
      );
    }

    // 2. ACE Inhibitor / ARB + Potassium-Sparing Diuretic / Potassium
    if ((_isAceOrArb(textA, classA) && _isPotassiumSparing(textB, classB)) ||
        (_isAceOrArb(textB, classB) && _isPotassiumSparing(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Severe Hyperkalemia Risk: ACE/ARB + Potassium-Sparing Agent',
        description:
            'Co-administration of "$nameA" and "$nameB" can cause dangerous potassium accumulation in the blood (hyperkalemia), risking serious cardiac arrhythmias.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Requires regular serum potassium and kidney function monitoring by your physician. Avoid high-potassium salt substitutes.',
        ruleId: 'ddi_ace_potassium',
      );
    }

    // 3. Serotonergic Agents: SSRI/SNRI + Triptan / MAOI / Tramadol
    if ((_isSerotonergic(textA, classA) && _isTriptanOrMaoiOrTramadol(textB, classB)) ||
        (_isSerotonergic(textB, classB) && _isTriptanOrMaoiOrTramadol(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Serotonin Syndrome Warning: SSRI/SNRI Combination',
        description:
            'Concurrent use of "$nameA" and "$nameB" produces cumulative serotonergic activity, increasing the risk of potentially fatal Serotonin Syndrome (fever, tremors, rapid heart rate, confusion).',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Discuss with your physician to monitor for symptoms or evaluate non-serotonergic treatment alternatives.',
        ruleId: 'ddi_serotonin_syndrome',
      );
    }

    // 4. Nitrate + PDE5 Inhibitor
    if ((_isNitrate(textA, classA) && _isPde5Inhibitor(textB, classB)) ||
        (_isNitrate(textB, classB) && _isPde5Inhibitor(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Dangerous Hypotension: Nitrate + PDE5 Inhibitor',
        description:
            'Taking nitrates ("$nameA") with PDE5 inhibitors ("$nameB") causes severe, life-threatening drops in blood pressure and circulatory collapse.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Strict contraindication. Do not use together without emergency medical clearance.',
        ruleId: 'ddi_nitrate_pde5',
      );
    }

    // 5. Statin + Macrolide Antibiotic
    if ((_isStatin(textA, classA) && _isMacrolide(textB, classB)) ||
        (_isStatin(textB, classB) && _isMacrolide(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Rhabdomyolysis Risk: Statin + Macrolide Antibiotic',
        description:
            'Macrolide antibiotics (such as Clarithromycin or Erythromycin) inhibit statin metabolism, multiplying blood levels and raising risk of severe muscle breakdown (rhabdomyolysis) and kidney injury.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Prescribers often temporarily hold the statin during short antibiotic courses or choose an alternative antibiotic.',
        ruleId: 'ddi_statin_macrolide',
      );
    }

    // 6. Benzodiazepine + Opioid
    if ((_isBenzodiazepine(textA, classA) && _isOpioid(textB, classB)) ||
        (_isBenzodiazepine(textB, classB) && _isOpioid(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Respiratory Depression Warning: Benzodiazepine + Opioid',
        description:
            'Combining sedatives ("$nameA") and opioids ("$nameB") produces profound additive central nervous system depression, extreme sedation, and risk of respiratory arrest.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Ensure this combination is strictly monitored by your doctor. Carry naloxone if recommended.',
        ruleId: 'ddi_benzo_opioid',
      );
    }

    // 7. Methotrexate + NSAID
    if ((_isMethotrexate(textA, classA) && _isNsaid(textB, classB)) ||
        (_isMethotrexate(textB, classB) && _isNsaid(textA, classA))) {
      return DrugInteractionAlert(
        severity: InteractionSeverity.severe,
        type: InteractionType.drugInteraction,
        title: 'Methotrexate Toxicity: Methotrexate + NSAID',
        description:
            'NSAIDs reduce renal clearance of Methotrexate, leading to elevated blood concentrations and severe bone marrow, hepatic, and gastrointestinal toxicity.',
        candidateMedicationName: nameA,
        conflictingMedicationName: nameB,
        recommendation:
            'Avoid over-the-counter NSAIDs while taking methotrexate unless specifically authorized and monitored by your rheumatologist/oncologist.',
        ruleId: 'ddi_methotrexate_nsaid',
      );
    }

    return null;
  }

  /// Evaluates food, beverage, and mineral spacing guidance.
  static List<DrugInteractionAlert> _checkFoodAndTiming(String name, String text, String classId) {
    final List<DrugInteractionAlert> tips = [];
    final lower = '$name $text'.toLowerCase();

    // Levothyroxine
    if (lower.contains('levothyroxine') || lower.contains('synthroid') || lower.contains('eltroxin') || lower.contains('thyroid')) {
      tips.add(DrugInteractionAlert(
        severity: InteractionSeverity.timingTip,
        type: InteractionType.foodSpacing,
        title: 'Empty Stomach & Mineral Spacing: Levothyroxine',
        description:
            'Levothyroxine absorption is significantly inhibited by food, calcium, iron, and multivitamins.',
        candidateMedicationName: name,
        recommendation:
            'Take first thing in the morning with a full glass of water, 30 to 60 minutes before breakfast. Separate from calcium, iron, or antacids by at least 4 hours.',
        ruleId: 'timing_levothyroxine',
      ));
    }

    // Tetracyclines & Fluoroquinolones (Doxycycline, Ciprofloxacin, Levofloxacin)
    if (lower.contains('doxycycline') ||
        lower.contains('tetracycline') ||
        lower.contains('minocycline') ||
        lower.contains('ciprofloxacin') ||
        lower.contains('levofloxacin') ||
        lower.contains('moxifloxacin') ||
        lower.contains('cipro')) {
      tips.add(DrugInteractionAlert(
        severity: InteractionSeverity.timingTip,
        type: InteractionType.foodSpacing,
        title: 'Dairy & Mineral Chelation: Antibiotic Spacing',
        description:
            'Calcium in milk/yogurt, magnesium, iron, and antacids bind to this antibiotic, dramatically reducing oral absorption.',
        candidateMedicationName: name,
        recommendation:
            'Take at least 2 hours before or 4 hours after consuming dairy products, antacids, or mineral supplements.',
        ruleId: 'timing_chelation_antibiotic',
      ));
    }

    // Statins (Grapefruit interaction)
    if (_isStatin(text, classId)) {
      tips.add(DrugInteractionAlert(
        severity: InteractionSeverity.timingTip,
        type: InteractionType.foodSpacing,
        title: 'Grapefruit Caution: Statin Therapy',
        description:
            'Grapefruit and grapefruit juice inhibit the intestinal CYP3A4 enzyme, causing higher statin concentrations in your bloodstream and increasing risk of muscle pain.',
        candidateMedicationName: name,
        recommendation:
            'Avoid large amounts of grapefruit juice while on statin therapy, or consult your pharmacist regarding safer citrus alternatives.',
        ruleId: 'timing_statin_grapefruit',
      ));
    }

    // NSAIDs & Corticosteroids (Take with food)
    if (_isNsaid(text, classId) || _isCorticosteroid(text, classId)) {
      tips.add(DrugInteractionAlert(
        severity: InteractionSeverity.timingTip,
        type: InteractionType.foodSpacing,
        title: 'Stomach Protection: Take With Food',
        description:
            'This medication can irritate the delicate lining of your stomach, causing heartburn, nausea, or mucosal ulcers.',
        candidateMedicationName: name,
        recommendation:
            'Always take with or immediately following a meal, substantial snack, or a glass of milk to buffer your stomach.',
        ruleId: 'timing_take_with_food',
      ));
    }

    // Bisphosphonates (Alendronate, etc.)
    if (lower.contains('alendronate') || lower.contains('risedronate') || lower.contains('ibandronate') || lower.contains('fosamax')) {
      tips.add(DrugInteractionAlert(
        severity: InteractionSeverity.timingTip,
        type: InteractionType.foodSpacing,
        title: 'Esophageal Care: Morning Upright Routine',
        description:
            'Bisphosphonates can cause severe esophageal irritation and must be swallowed with plain water.',
        candidateMedicationName: name,
        recommendation:
            'Take upon waking with a full 8 oz glass of plain tap water. Do not lie down and wait at least 30 minutes before consuming food or other medications.',
        ruleId: 'timing_bisphosphonate',
      ));
    }

    return tips;
  }

  // ── Pharmacological Classifier Predicates ───────────────────────────────────

  static bool _isAnticoagulantOrAntiplatelet(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('anticoagulant') ||
        lower.contains('antiplatelet') ||
        lower.contains('warfarin') ||
        lower.contains('coumadin') ||
        lower.contains('apixaban') ||
        lower.contains('eliquis') ||
        lower.contains('rivaroxaban') ||
        lower.contains('xarelto') ||
        lower.contains('dabigatran') ||
        lower.contains('heparin') ||
        lower.contains('enoxaparin') ||
        lower.contains('clopidogrel') ||
        lower.contains('plavix') ||
        lower.contains('ticagrelor') ||
        lower.contains('aspirin');
  }

  static bool _isNsaid(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('nsaid') ||
        lower.contains('analgesic') ||
        lower.contains('ibuprofen') ||
        lower.contains('naproxen') ||
        lower.contains('diclofenac') ||
        lower.contains('celecoxib') ||
        lower.contains('meloxicam') ||
        lower.contains('ketoprofen') ||
        lower.contains('indomethacin') ||
        lower.contains('advil') ||
        lower.contains('aleve') ||
        lower.contains('voltaren');
  }

  static bool _isAceOrArb(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('ace_inhibitor') ||
        lower.contains('arb') ||
        lower.contains('pril') ||
        lower.contains('sartan') ||
        lower.contains('lisinopril') ||
        lower.contains('enalapril') ||
        lower.contains('ramipril') ||
        lower.contains('losartan') ||
        lower.contains('valsartan') ||
        lower.contains('candesartan');
  }

  static bool _isPotassiumSparing(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('spironolactone') ||
        lower.contains('aldactone') ||
        lower.contains('eplerenone') ||
        lower.contains('amiloride') ||
        lower.contains('triamterene') ||
        lower.contains('potassium chloride') ||
        lower.contains('klor-con');
  }

  static bool _isSerotonergic(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('antidepressant') ||
        lower.contains('ssri') ||
        lower.contains('snri') ||
        lower.contains('sertraline') ||
        lower.contains('fluoxetine') ||
        lower.contains('citalopram') ||
        lower.contains('escitalopram') ||
        lower.contains('paroxetine') ||
        lower.contains('venlafaxine') ||
        lower.contains('duloxetine') ||
        lower.contains('zoloft') ||
        lower.contains('prozac') ||
        lower.contains('lexapro');
  }

  static bool _isTriptanOrMaoiOrTramadol(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('triptan') ||
        lower.contains('sumatriptan') ||
        lower.contains('zolmitriptan') ||
        lower.contains('rizatriptan') ||
        lower.contains('tramadol') ||
        lower.contains('ultram') ||
        lower.contains('selegiline') ||
        lower.contains('phenelzine') ||
        lower.contains('linezolid');
  }

  static bool _isNitrate(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('nitroglycerin') ||
        lower.contains('isosorbide') ||
        lower.contains('nitrostat') ||
        lower.contains('imdur') ||
        lower.contains('nitrate');
  }

  static bool _isPde5Inhibitor(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('sildenafil') ||
        lower.contains('tadalafil') ||
        lower.contains('vardenafil') ||
        lower.contains('viagra') ||
        lower.contains('cialis') ||
        lower.contains('levitra');
  }

  static bool _isStatin(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('statin') ||
        lower.contains('atorvastatin') ||
        lower.contains('rosuvastatin') ||
        lower.contains('simvastatin') ||
        lower.contains('pravastatin') ||
        lower.contains('lipitor') ||
        lower.contains('crestor') ||
        lower.contains('zocor');
  }

  static bool _isMacrolide(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('clarithromycin') ||
        lower.contains('erythromycin') ||
        lower.contains('biaxin') ||
        lower.contains('gemfibrozil') ||
        lower.contains('thromycin');
  }

  static bool _isBenzodiazepine(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('anxiolytic') ||
        lower.contains('diazepam') ||
        lower.contains('alprazolam') ||
        lower.contains('lorazepam') ||
        lower.contains('clonazepam') ||
        lower.contains('midazolam') ||
        lower.contains('valium') ||
        lower.contains('xanax') ||
        lower.contains('ativan') ||
        lower.contains('klonopin');
  }

  static bool _isOpioid(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('opioid') ||
        lower.contains('morphine') ||
        lower.contains('oxycodone') ||
        lower.contains('hydrocodone') ||
        lower.contains('fentanyl') ||
        lower.contains('codeine') ||
        lower.contains('tramadol') ||
        lower.contains('percocet') ||
        lower.contains('vicodin');
  }

  static bool _isMethotrexate(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('methotrexate') || lower.contains('trexall');
  }

  static bool _isCorticosteroid(String text, String classId) {
    final lower = '$text $classId'.toLowerCase();
    return lower.contains('corticosteroid') ||
        lower.contains('prednisone') ||
        lower.contains('prednisolone') ||
        lower.contains('dexamethasone') ||
        lower.contains('hydrocortisone') ||
        lower.contains('methylprednisolone');
  }

  /// Evaluates drug-drug interactions, duplicate therapies, food rules, and ML classification
  /// in a separate background Dart isolate via Isolate.run().
  static Future<List<DrugInteractionAlert>> evaluateRegimenInIsolate({
    required Medication candidate,
    required List<Medication> activeMedications,
  }) async {
    final payload = DrugInteractionPayload(
      candidate: candidate,
      activeMedications: List.unmodifiable(activeMedications),
    );
    return await Isolate.run(() => evaluateRegimenInWorker(payload));
  }

  /// Sums the total active-ingredient dosage consumed over the rolling 24-hour
  /// window ending at [referenceTime] across all taken [intakes] that share
  /// any normalized molecule with [candidate].
  static double calculateCumulativeMolecule24h({
    required Medication candidate,
    required List<MedicationIntake> intakes,
    DateTime? referenceTime,
  }) {
    final now = referenceTime ?? DateTime.now();
    final windowStart = now.subtract(const Duration(hours: 24));

    final candidateText = '${candidate.name} ${candidate.formula ?? ''}'.trim();
    final targetMolecules = extractActiveMolecules(candidateText)
        .map(_canonicalMolecule)
        .toSet();
    final normalizedName = _canonicalMolecule(candidate.name.trim());

    double total = 0.0;
    for (final intake in intakes) {
      if (intake.status != IntakeStatus.taken) continue;
      final takenAt = intake.actualTime ?? intake.scheduledTime;
      if (takenAt.isBefore(windowStart) || takenAt.isAfter(now)) continue;

      final med = intake.schedule.medication;
      final medText = '${med.name} ${med.formula ?? ''}'.trim();
      final medMolecules =
          extractActiveMolecules(medText).map(_canonicalMolecule).toSet();

      final sharesMolecule = targetMolecules.isNotEmpty &&
          medMolecules.intersection(targetMolecules).isNotEmpty;
      final sameId = med.medicationId == candidate.medicationId;
      final sameName = _canonicalMolecule(med.name.trim()) == normalizedName &&
          normalizedName.isNotEmpty;

      if (sharesMolecule || sameId || sameName) {
        total += intake.dosageTaken ?? med.dosage;
      }
    }
    return total;
  }
}

/// Serializable payload container for evaluating drug regimens across Dart isolate boundaries.
class DrugInteractionPayload {
  final Medication candidate;
  final List<Medication> activeMedications;

  const DrugInteractionPayload({
    required this.candidate,
    required this.activeMedications,
  });
}

/// Top-level pure-Dart worker function for DrugInteractionService.
List<DrugInteractionAlert> evaluateRegimenInWorker(DrugInteractionPayload payload) {
  return DrugInteractionService.evaluate(
    candidate: payload.candidate,
    activeMedications: payload.activeMedications,
  );
}
