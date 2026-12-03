import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/screens/care_circle_page.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/vitals_provider.dart';
import 'package:medday_flow/screens/add_medication_page.dart';
import 'package:medday_flow/screens/medication_detail_page.dart';
import 'package:medday_flow/services/medication_pdf_report_service.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/widgets/digital_pillbox_view.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/native_ad_card_widget.dart';
import 'package:medday_flow/widgets/pill_identifier_sheet.dart';
import 'package:medday_flow/widgets/post_dose_symptom_widgets.dart';
import 'package:medday_flow/widgets/premium_animations.dart';
import 'package:medday_flow/widgets/prn_and_refill_cards.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:medday_flow/services/custom_state_management.dart';

class MedicationListPage extends StatefulWidget {
  final bool isInsideNavShell;
  const MedicationListPage({super.key, this.isInsideNavShell = false});

  @override
  State<MedicationListPage> createState() => _MedicationListPageState();
}

class _MedicationListPageState extends State<MedicationListPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late ScrollController _dateStripScrollController;
  bool _isPillboxView = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _dateStripScrollController = ScrollController();

    // Initial load from Provider
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final authProvider = context.read<app_auth.AuthProvider>();
      if (authProvider.user != null) {
        context
            .read<MedicationProvider>()
            .loadMedications(authProvider.user!.uid);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _dateStripScrollController.dispose();
    super.dispose();
  }

  Color _parseColor(String colorHex) {
    try {
      final hex = colorHex.replaceAll('#', '');
      return Color(int.parse('FF$hex', radix: 16));
    } catch (_) {
      return Colors.blueAccent;
    }
  }

  void _openPillIdentifier(MedicationProvider medProvider) {
    PillIdentifierSheet.show(
      context,
      activeMedications: medProvider.medications,
      onSelectMedication: (med) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MedicationDetailPage(medication: med),
          ),
        );
      },
    );
  }

  Widget _buildScheduleViewToggleBar(
    MedicationProvider medProvider,
    bool isDark,
  ) {
    final segmentedControl = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E222D) : const Color(0xFFE2E8F0),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: TactilePressScale(
              onTap: () => setState(() => _isPillboxView = false),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                decoration: BoxDecoration(
                  color: !_isPillboxView
                      ? (isDark ? const Color(0xFF2E3446) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.view_agenda_outlined,
                      size: 15,
                      color: !_isPillboxView
                          ? const Color(0xFF2563EB)
                          : (isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'List View',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: !_isPillboxView ? FontWeight.w700 : FontWeight.w500,
                            color: !_isPillboxView
                                ? (isDark ? Colors.white : const Color(0xFF0F172A))
                                : (isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: TactilePressScale(
              onTap: () => setState(() => _isPillboxView = true),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                decoration: BoxDecoration(
                  color: _isPillboxView
                      ? (isDark ? const Color(0xFF2E3446) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.grid_view_rounded,
                      size: 15,
                      color: _isPillboxView
                          ? const Color(0xFF2563EB)
                          : (isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '3D Pillbox',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: _isPillboxView ? FontWeight.w700 : FontWeight.w500,
                            color: _isPillboxView
                                ? (isDark ? Colors.white : const Color(0xFF0F172A))
                                : (isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final identifyButton = Tooltip(
      message: 'Identify Loose Pill',
      child: TactilePressScale(
        onTap: () => _openPillIdentifier(medProvider),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0xFF2563EB).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: const Color(0xFF2563EB).withValues(alpha: 0.35),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.manage_search_rounded,
                size: 16,
                color: Color(0xFF2563EB),
              ),
              SizedBox(width: 4),
              Text(
                'Identify Pill',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF2563EB),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 310 ||
              MediaQuery.textScalerOf(context).scale(1.0) > 1.15 &&
                  constraints.maxWidth < 340;
          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                segmentedControl,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: identifyButton),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: segmentedControl),
              const SizedBox(width: 8),
              identifyButton,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final medProvider = context.watch<MedicationProvider>();
    final circleProvider = context.watch<CareCircleProvider>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : const Color(0xFFF6F8FA),
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isInsideNavShell,
        elevation: 0,
        backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        title: Text(
          context.tr('Medications'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.manage_search_rounded),
            tooltip: 'Identify Loose Pill',
            onPressed: () => _openPillIdentifier(medProvider),
          ),
          IconButton(
            icon: const Icon(Icons.today_rounded),
            tooltip: 'Go to Today',
            onPressed: () {
              medProvider.selectDate(DateTime.now());
            },
          ),
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'Add Medication',
            onPressed: () async {
              if (medProvider.isCurrentProfileReadOnly) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cannot add medications in read-only caregiver view.')),
                );
                return;
              }
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const AddMedicationPage(),
                ),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.blueAccent,
          indicatorWeight: 3,
          labelColor: Colors.blueAccent,
          unselectedLabelColor: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold),
          tabs: [
            const Tab(
              icon: Icon(Icons.calendar_today_rounded, size: 20),
              child: FittedBox(fit: BoxFit.scaleDown, child: Text('Daily Schedule')),
            ),
            Tab(
              icon: const Icon(Icons.medication_rounded, size: 20),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(medProvider.isCurrentProfileReadOnly ? 'Medications' : 'My Medications'),
              ),
            ),
          ],
        ),
      ),
      body: (medProvider.isInitialLoading || (medProvider.isLoading && medProvider.medications.isEmpty))
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(
                    strokeWidth: 3,
                    valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Loading medications...',
                    style: TextStyle(
                      color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                _buildProfileSwitcherPills(context, circleProvider, medProvider, isDark),
                if (medProvider.isCurrentProfileReadOnly)
                  _buildReadOnlyCaregiverBanner(context, circleProvider.activeProfile, isDark),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildDailyScheduleTab(medProvider, isDark),
                      _buildMedicationsListTab(medProvider, isDark),
                    ],
                  ),
                ),
              ],
            ),
      floatingActionButton: medProvider.isCurrentProfileReadOnly
          ? null
          : FloatingActionButton.extended(
              heroTag: 'meds_add_fab',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AddMedicationPage()),
                );
              },
              backgroundColor: Colors.blueAccent,
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text('Add Medication', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
      bottomNavigationBar: widget.isInsideNavShell ? null : const AdBannerWidget(),
    );
  }

  Widget _buildProfileSwitcherPills(
    BuildContext context,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
    bool isDark,
  ) {
    final profiles = circleProv.allAvailableProfiles;
    if (profiles.length <= 1) return const SizedBox.shrink();

    return Container(
      height: 42,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: profiles.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (index == profiles.length) {
            return TactilePressScale(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CareCirclePage()),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.group_add_rounded, size: 16, color: Theme.of(context).primaryColor),
                    const SizedBox(width: 6),
                    Text(
                      'Circle',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).primaryColor,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final profile = profiles[index];
          final isSelected = circleProv.activeProfile == profile;

          return TactilePressScale(
            onTap: () => circleProv.switchProfile(profile, medProv),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFF2563EB)
                    : (isDark ? const Color(0xFF1E1E1E) : Colors.white),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFF2563EB)
                      : (isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    profile.isSelf
                        ? Icons.person_rounded
                        : (profile.isDependent
                            ? Icons.child_care_rounded
                            : Icons.visibility_rounded),
                    size: 14,
                    color: isSelected
                        ? Colors.white
                        : (isDark ? Colors.grey.shade300 : Colors.grey.shade700),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    profile.displayName,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      color: isSelected
                          ? Colors.white
                          : (isDark ? Colors.grey.shade200 : Colors.grey.shade800),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildReadOnlyCaregiverBanner(
    BuildContext context,
    ActiveProfileContext profile,
    bool isDark,
  ) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50.withValues(alpha: isDark ? 0.15 : 0.9),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.shade600.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, color: Colors.amber, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Viewing ${profile.displayName}\'s schedule in read-only caregiver mode.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: DAILY SCHEDULE (APPLE HEALTH STYLE)
  // ==========================================
  Widget _buildDailyScheduleTab(MedicationProvider medProvider, bool isDark) {
    final timeGroups = medProvider.intakesByTimeOfDay;
    final totalDoses = medProvider.totalIntakesCount;
    final dueNow = medProvider.dueNowIntakes;
    final isToday = medProvider.isSelectedDateToday;
    final lowStockAlerts = isToday ? medProvider.lowStockMedications() : const <RefillForecast>[];
    final prnSchedules = medProvider.schedules
        .where((s) => s.frequency == MedicationFrequency.asNeeded && s.medication.isActive)
        .toList();

    return RefreshIndicator(
      onRefresh: () async {
        final authProvider = context.read<app_auth.AuthProvider>();
        if (authProvider.user != null) {
          await medProvider.loadMedications(authProvider.user!.uid);
        }
      },
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: StaggeredColumn(
              children: [
                // 1. Horizontal 7-Day Date Picker (Apple Health Strip)
                _buildAppleHealthDateStrip(medProvider, isDark),

                const SizedBox(height: 12),

                // 2. Today's Adherence Summary Card
                _buildAdherenceCard(medProvider, isDark),

                // 3. Due Now / Action Required Hero Card (Apple Health Priority)
                if (isToday && dueNow.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _buildDueNowHeroCard(dueNow, medProvider, isDark),
                ] else if (isToday && totalDoses > 0) ...[
                  const SizedBox(height: 12),
                  _buildUpNextBanner(medProvider, isDark),
                ],
                if (lowStockAlerts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ...lowStockAlerts.map((f) => RefillDueAlertCard(forecast: f)),
                ],
                if (isToday && prnSchedules.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...prnSchedules.map(
                    (s) => PrnMedicationCard(
                      schedule: s,
                      medProvider: medProvider,
                      isReadOnly: medProvider.isCurrentProfileReadOnly,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _buildScheduleViewToggleBar(medProvider, isDark),
                const SizedBox(height: 12),
              ],
            ),
          ),
          if (totalDoses == 0)
            SliverToBoxAdapter(
              child: _buildEmptyScheduleCard(medProvider, isDark),
            )
          else if (_isPillboxView)
            SliverToBoxAdapter(
              child: DigitalPillboxView(
                intakesByWindow: timeGroups,
                isReadOnly: medProvider.isCurrentProfileReadOnly,
                onLogIntake: (intake) async {
                  await medProvider.markIntake(
                    intake: intake,
                    status: IntakeStatus.taken,
                    actualTime: DateTime.now(),
                  );
                  if (!mounted) return;
                  showPostDoseCheckInBanner(
                    context,
                    medication: intake.schedule.medication,
                    medProvider: medProvider,
                  );
                },
                onInspectIntake: (intake) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MedicationDetailPage(
                        medication: intake.schedule.medication,
                      ),
                    ),
                  );
                },
              ),
            )
          else
            _buildVirtualizedTimeSectionsSliver(timeGroups, medProvider, isDark),
          const SliverToBoxAdapter(
            child: NativeAdCardWidget(variant: NativeCardVariant.compact),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 90)),
        ],
      ),
    );
  }

  /// Virtualized SliverList.builder for time-of-day headers and intake cards so off-screen
  /// rows are never built or laid out when an account has 100+ scheduled doses.
  Widget _buildVirtualizedTimeSectionsSliver(
    Map<String, List<MedicationIntake>> timeGroups,
    MedicationProvider medProvider,
    bool isDark,
  ) {
    final List<Object> rows = [];
    void appendGroup(String title, String timeRange, IconData icon, Color iconColor, List<MedicationIntake> list) {
      if (list.isEmpty) return;
      rows.add((title: title, timeRange: timeRange, icon: icon, iconColor: iconColor));
      rows.addAll(list);
    }

    appendGroup('Morning', '5:00 AM - 12:00 PM', Icons.wb_sunny_outlined, Colors.amber.shade700, timeGroups['Morning']!);
    appendGroup('Afternoon', '12:00 PM - 5:00 PM', Icons.wb_cloudy_outlined, Colors.orange.shade700, timeGroups['Afternoon']!);
    appendGroup('Evening', '5:00 PM - 9:00 PM', Icons.nights_stay_outlined, Colors.indigo.shade400, timeGroups['Evening']!);
    appendGroup('Night & Bedtime', '9:00 PM - 5:00 AM', Icons.bedtime_outlined, Colors.purple.shade400, timeGroups['Night']!);

    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final item = rows[index];
        if (item is MedicationIntake) {
          return _buildAppleHealthIntakeCard(item, medProvider, isDark);
        }
        final header = item as ({String title, String timeRange, IconData icon, Color iconColor});
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Icon(header.icon, color: header.iconColor, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  header.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '• ${header.timeRange}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ----------------------------------------------------
  // Priority "Due Now" Hero Card
  // ----------------------------------------------------
  Widget _buildDueNowHeroCard(
    List<MedicationIntake> dueNow,
    MedicationProvider medProvider,
    bool isDark,
  ) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF241432) : const Color(0xFFF3E8FF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.purple.shade700 : Colors.purple.shade300,
          width: 1.5,
        ),
        boxShadow: AppElevation.shadows(
          context,
          ElevationTier.hero,
          accentColor: Colors.purple,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.purple.shade600,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.access_alarm_rounded, color: Colors.white, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Due Now (${dueNow.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.purple.shade200 : Colors.purple.shade900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Action required',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.purple.shade300 : Colors.purple.shade700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...dueNow.map((intake) {
            final med = medProvider.resolveMedicationForIntake(intake);
            final medColor = _parseColor(med.color);
            final timeStr = DateFormat('h:mm a').format(intake.scheduledTime);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: medColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: MedicationPillGraphic(
                        shape: MedicationShape.fromString(med.shape),
                        primaryColor: medColor,
                        secondaryColor: med.secondaryColor != null ? _parseColor(med.secondaryColor!) : null,
                        size: 26,
                        fallbackIcon: med.icon,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Dedicated row for medicine name (maxLines: 1, ellipsis)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                med.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (med.formula != null && med.formula!.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Row(
                            children: [
                              Icon(
                                Icons.biotech_outlined,
                                size: 11,
                                color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                              ),
                              const SizedBox(width: 3),
                              Expanded(
                                child: Text(
                                  med.formula!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w500,
                                    color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 2),
                        Text(
                          '${med.dosage} ${med.unit.name} • Scheduled $timeStr',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      elevation: 0,
                    ),
                    onPressed: medProvider.isCurrentProfileReadOnly
                        ? null
                        : () async {
                            await medProvider.markIntake(
                              intake: intake,
                              status: IntakeStatus.taken,
                              actualTime: DateTime.now(),
                            );
                            if (!mounted) return;
                            showPostDoseCheckInBanner(
                              context,
                              medication: intake.schedule.medication,
                              medProvider: medProvider,
                            );
                          },
                    child: Text(
                      medProvider.isCurrentProfileReadOnly ? 'Due' : 'Take',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // ----------------------------------------------------
  // "Up Next" Reassurance Banner
  // ----------------------------------------------------
  Widget _buildUpNextBanner(MedicationProvider medProvider, bool isDark) {
    final next = medProvider.nextUpcomingIntake;
    final allDone = medProvider.pendingIntakesCount == 0 && medProvider.totalIntakesCount > 0;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1B2A1B) : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.green.shade800 : Colors.green.shade200,
        ),
      ),
      child: Row(
        children: [
          Icon(
            allDone ? Icons.celebration_rounded : Icons.check_circle_outline_rounded,
            color: Colors.green,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              allDone
                  ? 'All caught up! Excellent job staying on track.'
                  : (next != null
                      ? 'Up Next: ${next.schedule.medication.name} at ${DateFormat('h:mm a').format(next.scheduledTime)}'
                      : 'No further doses due right now.'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.green.shade300 : Colors.green.shade900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------
  // Apple Health Style Horizontal Date Strip (14 days)
  // ----------------------------------------------------
  Widget _buildAppleHealthDateStrip(MedicationProvider medProvider, bool isDark) {
    final today = medProvider.currentLogicalDate;
    // Generate dates: 6 days before logical today to 7 days after
    final dates = List.generate(
      14,
      (i) => today.subtract(const Duration(days: 6)).add(Duration(days: i)),
    );

    return Container(
      color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    DateFormat('MMMM yyyy').format(medProvider.selectedDate),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    DateFormat('EEEE, MMM d').format(medProvider.selectedDate),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Colors.blueAccent,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 82,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: dates.length,
              itemBuilder: (context, index) {
                final date = dates[index];
                final isSelected = date.year == medProvider.selectedDate.year &&
                    date.month == medProvider.selectedDate.month &&
                    date.day == medProvider.selectedDate.day;
                final isCurrentToday = date.year == today.year &&
                    date.month == today.month &&
                    date.day == today.day;

                return GestureDetector(
                  onTap: () {
                    medProvider.selectDate(date);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 52,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? Colors.blueAccent
                          : (isCurrentToday
                              ? (isDark
                                  ? Colors.blueAccent.withValues(alpha: 0.2)
                                  : Colors.blue.shade50)
                              : (isDark
                                  ? const Color(0xFF2A2A2A)
                                  : Colors.grey.shade100)),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected
                            ? Colors.blueAccent
                            : (isCurrentToday
                                ? Colors.blueAccent.withValues(alpha: 0.5)
                                : Colors.transparent),
                        width: 1.5,
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            DateFormat('E').format(date).toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : (isDark
                                      ? Colors.grey.shade400
                                      : Colors.grey.shade600),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${date.day}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isSelected
                                  ? Colors.white
                                  : (isDark ? Colors.white : Colors.black87),
                            ),
                          ),
                          if (isCurrentToday)
                            Container(
                              margin: const EdgeInsets.only(top: 3),
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isSelected ? Colors.white : Colors.blueAccent,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------
  // Adherence Card (Circular Progress & Counters)
  // ----------------------------------------------------
  Widget _buildAdherenceCard(MedicationProvider medProvider, bool isDark) {
    final pct = medProvider.adherencePercentage;
    final total = medProvider.totalIntakesCount;
    final taken = medProvider.takenIntakesCount;
    final skipped = medProvider.skippedIntakesCount;
    final pending = medProvider.pendingIntakesCount;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
              : [Colors.blue.shade700, Colors.indigo.shade800],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppElevation.shadows(
          context,
          ElevationTier.hero,
          accentColor: Colors.blueAccent,
        ),
      ),
      child: Row(
        children: [
          // Circular Progress
          SizedBox(
            width: 70,
            height: 70,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  value: total == 0 ? 0.0 : pct,
                  strokeWidth: 7,
                  backgroundColor: Colors.white.withValues(alpha: 0.2),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.greenAccent),
                ),
                Center(
                  child: Text(
                    total == 0 ? '0%' : '${(pct * 100).toInt()}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          // Info & Badges
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    total == 0
                        ? 'No Medications Scheduled'
                        : (pct >= 1.0
                            ? '🎉 All Medications Taken!'
                            : '$taken of $total doses completed'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _buildStatPill('Taken: $taken', Colors.greenAccent.shade400, Colors.green.shade900),
                    _buildStatPill('Pending: $pending', Colors.blue.shade100, Colors.blue.shade900),
                    if (skipped > 0)
                      _buildStatPill('Skipped: $skipped', Colors.amber.shade200, Colors.brown.shade800),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatPill(String label, Color textColor, Color bgColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          style: TextStyle(
            color: textColor,
            fontWeight: FontWeight.bold,
            fontSize: 11,
          ),
          maxLines: 1,
        ),
      ),
    );
  }

  // ----------------------------------------------------
  // Apple Health Style Intake Card with Quick Actions
  // ----------------------------------------------------
  Widget _buildAppleHealthIntakeCard(
    MedicationIntake intake,
    MedicationProvider medProvider,
    bool isDark,
  ) {
    final med = medProvider.resolveMedicationForIntake(intake);
    final medColor = _parseColor(med.color);
    final timeStr = DateFormat('h:mm a').format(intake.scheduledTime);
    final isTaken = intake.status == IntakeStatus.taken;
    final isSkipped = intake.status == IntakeStatus.skipped;

    return TactilePressScale(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MedicationDetailPage(medication: med),
          ),
        );
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        decoration: AppElevation.decoration(
          context,
          isTaken ? ElevationTier.recessed : ElevationTier.card,
          borderRadius: BorderRadius.circular(18),
          accentColor: isTaken ? Colors.green : null,
        ),
        child: Padding(
          padding: const EdgeInsets.all(14.0),
          child: Row(
            children: [
              // Medication Pill Graphic with Hero transition
              Hero(
                tag: 'med_pill_sched_${intake.intakeId}',
                child: MedicationPillGraphic(
                  shape: MedicationShape.fromString(med.shape),
                  primaryColor: medColor,
                  secondaryColor: med.secondaryColor != null ? _parseColor(med.secondaryColor!) : null,
                  size: 46,
                ),
              ),
              const SizedBox(width: 14),

              // Title, Formula, Dosage, Instructions
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top row: scheduled time badge + class badge
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.blueAccent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.access_time_rounded, size: 12, color: Colors.blueAccent),
                                const SizedBox(width: 4),
                                Text(
                                  timeStr,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.blueAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (med.medicationClass != null && med.medicationClass!.trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: (isDark ? Colors.purple.shade900 : Colors.purple.shade50),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Colors.purple.withValues(alpha: 0.3),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              med.medicationClass!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.purple.shade200 : Colors.purple.shade800,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),

                    // Dedicated row for medicine name (maxLines: 1, ellipsis)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            med.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              decoration: isSkipped
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Formula row (active ingredient / chemical composition)
                    if (med.formula != null && med.formula!.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            Icons.biotech_outlined,
                            size: 13,
                            color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              med.formula!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                                fontWeight: FontWeight.w500,
                                color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 3),
                    Text(
                      '${intake.dosageTaken ?? med.dosage} ${med.unit.name}${intake.schedule.instructions != null && intake.schedule.instructions!.isNotEmpty ? ' • ${intake.schedule.instructions}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      ),
                    ),
                    if (intake.schedule.isTapering && intake.notes != null) ...[
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          intake.notes!,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ),
                    ],
                    if (intake.schedule.isHabitStacked && intake.schedule.linkedTaskTitle != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(Icons.link_rounded, size: 12, color: Color(0xFF0284C7)),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              'Linked to: ${intake.schedule.linkedTaskTitle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0284C7),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (isTaken && intake.actualTime != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(Icons.check_circle, size: 13, color: Colors.green),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Taken at ${DateFormat('h:mm a').format(intake.actualTime!)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.green,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(width: 10),

              // Action Buttons: Taken / Skipped / Toggle
              if (isTaken)
                IconButton(
                  icon: const Icon(Icons.check_circle_rounded, color: Colors.green, size: 28),
                  tooltip: 'Mark as Pending',
                  onPressed: () async {
                    final bool? confirm = await showDialog<bool>(
                      context: context,
                      builder: (BuildContext context) {
                        return AlertDialog(
                          title: const Text('Undo Taken Dose?'),
                          content: const Text('Are you sure you want to mark this dose as pending?'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(true),
                              child: const Text('Confirm', style: TextStyle(color: Colors.red)),
                            ),
                          ],
                        );
                      },
                    );

                    if (confirm == true) {
                      medProvider.markIntake(
                        intake: intake,
                        status: IntakeStatus.pending,
                        allowDowngrade: true,
                      );
                    }
                  },
                )
              else if (isSkipped)
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.orange, size: 28),
                  tooltip: 'Mark as Pending',
                  onPressed: () {
                    medProvider.markIntake(
                      intake: intake,
                      status: IntakeStatus.pending,
                      allowDowngrade: true,
                    );
                  },
                )
              else if (medProvider.isCurrentProfileReadOnly)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Scheduled',
                    style: TextStyle(
                      color: Colors.blue,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Skip Button
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.grey, size: 22),
                      tooltip: 'Skip dose',
                      onPressed: () {
                        medProvider.markIntake(
                          intake: intake,
                          status: IntakeStatus.skipped,
                        );
                      },
                    ),
                    // Take Button (Apple Health Pill)
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        elevation: 0,
                      ),
                      onPressed: () async {
                        await medProvider.markIntake(
                          intake: intake,
                          status: IntakeStatus.taken,
                          actualTime: DateTime.now(),
                        );
                        if (!mounted) return;
                        showPostDoseCheckInBanner(
                          context,
                          medication: intake.schedule.medication,
                          medProvider: medProvider,
                        );
                      },
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check, size: 16),
                          SizedBox(width: 4),
                          Text('Take', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyScheduleCard(MedicationProvider medProvider, bool isDark) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Icon(Icons.event_available_rounded, size: 48, color: Colors.blueAccent.withValues(alpha: 0.5)),
          const SizedBox(height: 12),
          const Text(
            'No Intakes Scheduled',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            'You have no medications scheduled for ${DateFormat('MMMM d, yyyy').format(medProvider.selectedDate)}.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 13.5),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AddMedicationPage()),
              );
            },
            icon: const Icon(Icons.add),
            label: const Text('Add Medication Schedule'),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 2: MY MEDICATIONS LIST
  // ==========================================
  Widget _buildMedicationsListTab(MedicationProvider medProvider, bool isDark) {
    if (medProvider.isInitialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final medications = medProvider.medications;

    if (medications.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.medication_outlined, size: 70, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              const Text(
                'No Medications Added Yet',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Add your prescriptions, vitamins, and supplements to manage intake schedules and adherence.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AddMedicationPage()),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Your First Medication'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      itemCount: medications.length,
      itemBuilder: (context, index) {
        final med = medications[index];
        final medColor = _parseColor(med.color);

        // Find schedules for this med
        final schedules = medProvider.schedules
            .where((s) => s.medication.medicationId == med.medicationId)
            .toList();

        return Card(
          elevation: 1,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MedicationDetailPage(medication: med),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  // Pill Graphic
                  MedicationPillGraphic(
                    shape: MedicationShape.fromString(med.shape),
                    primaryColor: medColor,
                    secondaryColor: med.secondaryColor != null ? _parseColor(med.secondaryColor!) : null,
                    size: 46,
                  ),
                  const SizedBox(width: 14),

                  // Info Column
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (med.medicationClass != null && med.medicationClass!.trim().isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: (isDark ? Colors.purple.shade900 : Colors.purple.shade50),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Colors.purple.withValues(alpha: 0.3),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              med.medicationClass!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.purple.shade200 : Colors.purple.shade800,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],

                        // Dedicated row for medicine name (maxLines: 1, ellipsis)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                med.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Formula row (active ingredient / chemical composition)
                        if (med.formula != null && med.formula!.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Icon(
                                Icons.biotech_outlined,
                                size: 13,
                                color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  med.formula!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w500,
                                    color: isDark ? Colors.cyan.shade200 : const Color(0xFF0E7490),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 3),
                        Text(
                          '${med.dosage} ${med.unit.name}${schedules.isNotEmpty ? ' • ${schedules.first.frequency.name.toUpperCase()} (${schedules.first.timesPerDay.length}x daily)' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Actions menu
                  PopupMenuButton<String>(
                    onSelected: (value) async {
                      final schedule = schedules.isNotEmpty ? schedules.first : null;
                      if (value == 'analytics') {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => MedicationDetailPage(
                              medication: med,
                              initialTabIndex: 1, // Analytics tab
                            ),
                          ),
                        );
                      } else if (value == 'export_pdf') {
                        final auth = context.read<app_auth.AuthProvider>();
                        final userId = auth.user?.uid;
                        List<MedicationIntake> history = medProvider.historicalIntakes
                            .where((i) => i.schedule.medication.medicationId == med.medicationId)
                            .toList();
                        if (history.isEmpty && userId != null) {
                          try {
                            final query = FirebaseFirestore.instance
                                .collection('users')
                                .doc(userId)
                                .collection('medications')
                                .doc(med.medicationId)
                                .collection('intakes')
                                .orderBy('scheduledTime', descending: true)
                                .limit(150);
                            QuerySnapshot<Map<String, dynamic>> snap;
                            try {
                              snap = await query.get(const GetOptions(source: Source.cache));
                              if (snap.docs.isEmpty) snap = await query.get();
                            } catch (_) {
                              snap = await query.get();
                            }
                            history = snap.docs
                                .map((d) => MedicationIntake.fromMap(d.data(), d.id, schedule))
                                .toList();
                          } catch (_) {}
                        }
                        if (context.mounted) {
                          VitalsProvider? vitalsProvider;
                          try {
                            vitalsProvider = context.read<VitalsProvider>();
                          } catch (_) {}
                          await MedicationPdfReportService.exportPdfReport(
                            context: context,
                            medication: med,
                            history: history,
                            schedule: schedule,
                            symptomLogs: medProvider
                                .symptomLogsForMedication(med.medicationId),
                            vitalsSnapshot: vitalsProvider?.snapshot,
                            vitalReadings: vitalsProvider?.history ?? const [],
                            userName: auth.user?.displayName,
                            userEmail: auth.user?.email,
                          );
                        }
                      } else if (value == 'edit') {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AddMedicationPage(
                              existingMedication: med,
                              existingSchedule: schedule,
                            ),
                          ),
                        );
                      } else if (value == 'delete') {
                        _showDeleteConfirmDialog(med, medProvider);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'analytics',
                        child: Row(
                          children: [
                            Icon(Icons.insights_rounded, size: 20, color: Colors.blueAccent),
                            SizedBox(width: 8),
                            Text('View Analytics & Charts'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'export_pdf',
                        child: Row(
                          children: [
                            Icon(Icons.picture_as_pdf_rounded, size: 20, color: Colors.deepPurple),
                            SizedBox(width: 8),
                            Text('Export PDF Report'),
                          ],
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit, size: 20),
                            SizedBox(width: 8),
                            Text('Edit'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete, size: 20, color: Colors.red),
                            SizedBox(width: 8),
                            Text('Delete', style: TextStyle(color: Colors.red)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showDeleteConfirmDialog(Medication med, MedicationProvider medProvider) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${med.name}?'),
        content: const Text(
          'This will permanently delete this medication, its schedules, and all recorded intake logs.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await medProvider.deleteMedication(med.medicationId);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('${med.name} deleted')),
                );
              }
            },
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}
