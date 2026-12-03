import 'package:flutter/material.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// 14 clinical pill colors matching the medication editor palette.
const List<({String hex, String name})> kClinicalPillColors = [
  (hex: '#2563EB', name: 'Sky Blue'),
  (hex: '#1D4ED8', name: 'Royal Navy'),
  (hex: '#EF4444', name: 'Coral Red'),
  (hex: '#B91C1C', name: 'Ruby Red'),
  (hex: '#10B981', name: 'Emerald'),
  (hex: '#047857', name: 'Forest Green'),
  (hex: '#F59E0B', name: 'Amber'),
  (hex: '#EAB308', name: 'Sun Yellow'),
  (hex: '#8B5CF6', name: 'Lavender'),
  (hex: '#6D28D9', name: 'Purple'),
  (hex: '#06B6D4', name: 'Teal Cyan'),
  (hex: '#EC4899', name: 'Rose Pink'),
  (hex: '#F1F5F9', name: 'Pill White'),
  (hex: '#64748B', name: 'Slate Grey'),
];

/// O(1) hash-indexed lookup table for matching loose pills against the active cabinet.
class PillCabinetIndex {
  final List<Medication> allActive;
  final Map<String, List<Medication>> _byShapePrimarySecondary = {};
  final Map<String, List<Medication>> _byShapePrimary = {};
  final Map<MedicationShape, List<Medication>> _byShape = {};
  final Map<String, List<Medication>> _byPrimary = {};

  PillCabinetIndex(List<Medication> medications)
      : allActive = medications.where((m) => m.isActive).toList() {
    for (final med in allActive) {
      final shape = MedicationShape.fromString(med.shape);
      final primary = med.color.trim().toUpperCase();
      final secondary = (med.secondaryColor ?? '').trim().toUpperCase();

      _byShape.putIfAbsent(shape, () => []).add(med);
      _byPrimary.putIfAbsent(primary, () => []).add(med);

      final spKey = '${shape.name}|$primary';
      _byShapePrimary.putIfAbsent(spKey, () => []).add(med);

      final spsKey = '${shape.name}|$primary|$secondary';
      _byShapePrimarySecondary.putIfAbsent(spsKey, () => []).add(med);
    }
  }

  /// Returns matching active medications in O(1) map lookup time.
  List<Medication> match({
    MedicationShape? shape,
    String? primaryColorHex,
    String? secondaryColorHex,
  }) {
    final p = primaryColorHex?.trim().toUpperCase();
    final s = secondaryColorHex?.trim().toUpperCase();

    if (shape != null && p != null && p.isNotEmpty) {
      if (s != null && s.isNotEmpty) {
        return List.unmodifiable(
          _byShapePrimarySecondary['${shape.name}|$p|$s'] ?? const [],
        );
      }
      return List.unmodifiable(
        _byShapePrimary['${shape.name}|$p'] ?? const [],
      );
    }
    if (shape != null) {
      return List.unmodifiable(_byShape[shape] ?? const []);
    }
    if (p != null && p.isNotEmpty) {
      return List.unmodifiable(_byPrimary[p] ?? const []);
    }
    return List.unmodifiable(allActive);
  }
}

/// Bottom sheet allowing a user holding an unlabeled pill to filter their active
/// cabinet by form factor (10 shapes) and primary/secondary color (14 colors).
class PillIdentifierSheet extends StatefulWidget {
  final List<Medication> activeMedications;
  final void Function(Medication medication)? onSelectMedication;

  const PillIdentifierSheet({
    super.key,
    required this.activeMedications,
    this.onSelectMedication,
  });

  static Future<void> show(
    BuildContext context, {
    required List<Medication> activeMedications,
    void Function(Medication medication)? onSelectMedication,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PillIdentifierSheet(
        activeMedications: activeMedications,
        onSelectMedication: onSelectMedication,
      ),
    );
  }

  @override
  State<PillIdentifierSheet> createState() => _PillIdentifierSheetState();
}

class _PillIdentifierSheetState extends State<PillIdentifierSheet> {
  late PillCabinetIndex _index;
  MedicationShape? _selectedShape;
  String? _selectedPrimaryHex;
  String? _selectedSecondaryHex;

  @override
  void initState() {
    super.initState();
    _index = PillCabinetIndex(widget.activeMedications);
  }

  @override
  void didUpdateWidget(covariant PillIdentifierSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeMedications != widget.activeMedications) {
      _index = PillCabinetIndex(widget.activeMedications);
    }
  }

  Color _parseColor(String hex) {
    try {
      final clean = hex.replaceAll('#', '');
      if (clean.length == 6) return Color(int.parse('FF$clean', radix: 16));
      if (clean.length == 8) return Color(int.parse(clean, radix: 16));
    } catch (_) {}
    return const Color(0xFF2563EB);
  }

  List<DrugInteractionAlert> _foodSpacingGuidance(Medication med) {
    final alerts = DrugInteractionService.evaluate(
      candidate: med,
      activeMedications: widget.activeMedications,
    );
    return alerts
        .where((a) => a.type == InteractionType.foodSpacing)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final matches = _index.match(
      shape: _selectedShape,
      primaryColorHex: _selectedPrimaryHex,
      secondaryColorHex: _selectedSecondaryHex,
    );

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Container(
          decoration: AppElevation.decoration(
            context,
            ElevationTier.floating,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            isBottomDock: true,
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.manage_search_rounded,
                        color: Color(0xFF2563EB),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Verify My Loose Pill',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'Match shape & color against your active cabinet',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.grey.shade400
                                  : Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_selectedShape != null ||
                        _selectedPrimaryHex != null ||
                        _selectedSecondaryHex != null)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _selectedShape = null;
                            _selectedPrimaryHex = null;
                            _selectedSecondaryHex = null;
                          });
                        },
                        child: const Text('Reset'),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildSectionLabel('1. Form Factor (10 Shapes)', isDark),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: MedicationShape.values.map((shape) {
                        final selected = _selectedShape == shape;
                        return Tooltip(
                          message: shape.displayName,
                          child: TactilePressScale(
                            onTap: () {
                              setState(() {
                                _selectedShape = selected ? null : shape;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? const Color(0xFF2563EB)
                                        .withValues(alpha: 0.14)
                                    : (isDark
                                        ? const Color(0xFF212633)
                                        : const Color(0xFFF8FAFC)),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: selected
                                      ? const Color(0xFF2563EB)
                                      : (isDark
                                          ? Colors.white12
                                          : const Color(0xFFE2E8F0)),
                                  width: selected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  MedicationPillGraphic(
                                    shape: shape,
                                    primaryColor: _selectedPrimaryHex != null
                                        ? _parseColor(_selectedPrimaryHex!)
                                        : const Color(0xFF2563EB),
                                    secondaryColor:
                                        _selectedSecondaryHex != null
                                            ? _parseColor(
                                                _selectedSecondaryHex!)
                                            : null,
                                    size: 22,
                                    showShadow: false,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    shape.displayName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: selected
                                          ? const Color(0xFF2563EB)
                                          : (isDark
                                              ? Colors.white70
                                              : const Color(0xFF334155)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),
                    _buildSectionLabel('2. Primary Color (14 Clinical Colors)', isDark),
                    const SizedBox(height: 8),
                    _buildColorGrid(
                      selectedHex: _selectedPrimaryHex,
                      onSelect: (hex) {
                        setState(() {
                          _selectedPrimaryHex =
                              _selectedPrimaryHex == hex ? null : hex;
                          if (_selectedPrimaryHex == null) {
                            _selectedSecondaryHex = null;
                          }
                        });
                      },
                      isDark: isDark,
                    ),
                    const SizedBox(height: 16),
                    _buildSectionLabel(
                      '3. Secondary Color (Optional Dual-Tone)',
                      isDark,
                    ),
                    const SizedBox(height: 8),
                    _buildColorGrid(
                      selectedHex: _selectedSecondaryHex,
                      onSelect: (hex) {
                        setState(() {
                          _selectedSecondaryHex =
                              _selectedSecondaryHex == hex ? null : hex;
                        });
                      },
                      isDark: isDark,
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        _buildSectionLabel(
                          'Matching Prescriptions (${matches.length})',
                          isDark,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (matches.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E222D)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isDark
                                ? Colors.white12
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 32,
                              color: Colors.grey.shade500,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'No active medications match this exact shape & color.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark
                                    ? Colors.grey.shade400
                                    : Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ...matches.map((med) {
                        final guidance = _foodSpacingGuidance(med);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: RepaintBoundary(
                            child: TactilePressScale(
                              onTap: widget.onSelectMedication == null
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      widget.onSelectMedication!(med);
                                    },
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF1E222D)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white12
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        MedicationPillGraphic(
                                          shape: MedicationShape.fromString(
                                              med.shape),
                                          primaryColor: _parseColor(med.color),
                                          secondaryColor:
                                              med.secondaryColor != null
                                                  ? _parseColor(
                                                      med.secondaryColor!)
                                                  : null,
                                          size: 42,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                med.name,
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700,
                                                  color: isDark
                                                      ? Colors.white
                                                      : const Color(0xFF0F172A),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '${med.dosage} ${med.unit.name}'
                                                '${med.formula != null && med.formula!.isNotEmpty ? ' • ${med.formula}' : ''}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: isDark
                                                      ? Colors.grey.shade400
                                                      : Colors.grey.shade600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (med.medicationClass != null &&
                                            med.medicationClass!.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF2563EB)
                                                  .withValues(alpha: 0.12),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              med.medicationClass!,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF2563EB),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (guidance.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0EA5E9)
                                              .withValues(alpha: 0.10),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: const Color(0xFF0EA5E9)
                                                .withValues(alpha: 0.25),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: guidance
                                              .map(
                                                (g) => Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          bottom: 4),
                                                  child: Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      const Icon(
                                                        Icons
                                                            .restaurant_rounded,
                                                        size: 14,
                                                        color:
                                                            Color(0xFF0284C7),
                                                      ),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Text(
                                                          '${g.title}: ${g.recommendation}',
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: isDark
                                                                ? Colors.white70
                                                                : const Color(
                                                                    0xFF0F172A),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionLabel(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: isDark ? Colors.grey.shade300 : const Color(0xFF334155),
      ),
    );
  }

  Widget _buildColorGrid({
    required String? selectedHex,
    required void Function(String hex) onSelect,
    required bool isDark,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: kClinicalPillColors.map((c) {
        final selected = selectedHex?.toUpperCase() == c.hex.toUpperCase();
        final color = _parseColor(c.hex);
        return Tooltip(
          message: c.name,
          child: TactilePressScale(
            onTap: () => onSelect(c.hex),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? const Color(0xFF2563EB)
                      : (isDark ? Colors.white24 : Colors.black26),
                  width: selected ? 2.5 : 1,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                          blurRadius: 6,
                        ),
                      ]
                    : null,
              ),
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: color.computeLuminance() > 0.5
                          ? Colors.black
                          : Colors.white,
                    )
                  : null,
            ),
          ),
        );
      }).toList(),
    );
  }
}
