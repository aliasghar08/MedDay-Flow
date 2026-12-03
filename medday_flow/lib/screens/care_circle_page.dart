import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_share_service.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

class CareCirclePage extends StatefulWidget {
  const CareCirclePage({super.key});

  @override
  State<CareCirclePage> createState() => _CareCirclePageState();
}

class _CareCirclePageState extends State<CareCirclePage> {
  final TextEditingController _inviteCodeController = TextEditingController();
  bool _isRedeeming = false;

  @override
  void dispose() {
    _inviteCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final lowStockAlerts = context.watch<MedicationProvider>().lowStockMedications();
    final circleProv = context.watch<CareCircleProvider>();
    final medProv = context.watch<MedicationProvider>();

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text(
          'Caregiver Circle',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
        ),
        elevation: 0,
        backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_rounded),
            tooltip: 'Invite Caregiver',
            onPressed: () => _showInviteCaregiverSheet(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        children: [
          StaggeredColumn(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── 1. Hero Summary & Profile Context ───────────────────────────
              _buildHeroHeader(context, circleProv, medProv, isDark),
              const SizedBox(height: 16),

              // ── 2. Missed Dose Alerts (if any) ──────────────────────────────
              if (circleProv.recentMissedDoseAlerts.isNotEmpty) ...[
                _buildMissedDoseAlertsSection(context, circleProv, medProv, isDark),
                const SizedBox(height: 16),
              ],

              // ── 3. Quick Action: Join with Invite Code ───────────────────────
              _buildJoinWithCodeCard(context, circleProv, isDark),
              const SizedBox(height: 24),

              // ── 4. Monitored Family Members ─────────────────────────────────
              _buildSectionTitle(
                context,
                title: 'Family Members You Monitor',
                subtitle: 'Real-time read-only adherence and schedules',
                count: circleProv.monitoredMembers.length,
              ),
              const SizedBox(height: 10),
              if (circleProv.monitoredMembers.isEmpty)
                _buildEmptyStateCard(
                  context,
                  icon: Icons.family_restroom_rounded,
                  title: 'No Monitored Members Yet',
                  description:
                      'Ask a family member or dependent to share their 6-character invite code so you can monitor their doses.',
                  actionLabel: 'Enter Invite Code',
                  onAction: () => FocusScope.of(context).unfocus(),
                  isDark: isDark,
                )
              else
                ...circleProv.monitoredMembers.map((member) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildMonitoredMemberCard(
                        context,
                        member,
                        circleProv,
                        medProv,
                        isDark,
                      ),
                    )),

              const SizedBox(height: 24),

              // ── 5. Managed Dependent Profiles (Same Phone) ─────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: _buildSectionTitle(
                      context,
                      title: 'Managed Dependents',
                      subtitle: 'Track children or seniors on this device',
                      count: circleProv.dependents.length,
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () => _showAddDependentSheet(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (circleProv.dependents.isEmpty)
                _buildEmptyStateCard(
                  context,
                  icon: Icons.child_care_rounded,
                  title: 'No Dependents Added',
                  description:
                      'Create a profile for children, parents, or pets to manage their medications separately on your phone.',
                  actionLabel: 'Add Dependent Profile',
                  onAction: () => _showAddDependentSheet(context),
                  isDark: isDark,
                )
              else
                ...circleProv.dependents.map((dependent) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildDependentCard(
                        context,
                        dependent,
                        circleProv,
                        medProv,
                        isDark,
                      ),
                    )),

              const SizedBox(height: 24),

              // ── 6. Caregivers Supporting You ────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: _buildSectionTitle(
                      context,
                      title: 'Caregivers Supporting You',
                      subtitle: 'Supporters who can view your adherence',
                      count: circleProv.caregivers.length,
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const Text('Invite', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () => _showInviteCaregiverSheet(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (lowStockAlerts.isNotEmpty) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF28191C) : const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.inventory_2_outlined, color: Color(0xFFDC2626), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Low-Stock Escalation: ${lowStockAlerts.map((f) => '${f.medication.name} (${(f.daysOfSupplyRemaining ?? 0).ceil()}d)').join(', ')}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.red.shade200 : const Color(0xFF991B1B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (circleProv.caregivers.isEmpty)
                _buildEmptyStateCard(
                  context,
                  icon: Icons.shield_outlined,
                  title: 'No Caregivers Connected',
                  description:
                      'Invite a family member, partner, or nurse to help you stay on track with your doses and send alerts if overdue.',
                  actionLabel: 'Invite a Caregiver',
                  onAction: () => _showInviteCaregiverSheet(context),
                  isDark: isDark,
                )
              else
                ...circleProv.caregivers.map((caregiver) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildCaregiverCard(
                        context,
                        caregiver,
                        circleProv,
                        isDark,
                      ),
                    )),

              const SizedBox(height: 32),
            ],
          ),
        ],
      ),
    );
  }

  // ── Header & Profile Switcher ──────────────────────────────────────────────

  Widget _buildHeroHeader(
    BuildContext context,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
    bool isDark,
  ) {
    final active = circleProv.activeProfile;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.hero,
        borderRadius: BorderRadius.circular(20),
        accentColor: const Color(0xFF2563EB),
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
              : [const Color(0xFF2563EB), const Color(0xFF1D4ED8)],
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
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.diversity_3_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Caregiver Circle',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${circleProv.totalCircleMembers} connected members & dependents',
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
          const SizedBox(height: 16),
          // Active Profile Chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  active.isReadOnly ? Icons.visibility_rounded : Icons.account_circle_rounded,
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ACTIVE PROFILE VIEW',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: Colors.white.withValues(alpha: 0.75),
                        ),
                      ),
                      Text(
                        active.displayName + (active.isReadOnly ? ' (Read-Only Caregiver)' : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!active.isSelf)
                  TactilePressScale(
                    onTap: () {
                      const self = ActiveProfileContext.self();
                      circleProv.switchProfile(self, medProv);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'Switch to Me',
                        style: TextStyle(
                          color: Color(0xFF2563EB),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Missed Dose Alerts ─────────────────────────────────────────────────────

  Widget _buildMissedDoseAlertsSection(
    BuildContext context,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: circleProv.recentMissedDoseAlerts.map((alert) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.red.shade50.withValues(alpha: isDark ? 0.15 : 0.9),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.redAccent, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${alert.patientName} missed a dose',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Colors.redAccent,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${alert.medicationName} was due at ${_formatTime(alert.scheduledTime)} (>30m overdue)',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => circleProv.dismissAlert(alert.deduplicationKey),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // ── Join with Code Card ────────────────────────────────────────────────────

  Widget _buildJoinWithCodeCard(
    BuildContext context,
    CareCircleProvider circleProv,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.vpn_key_rounded, color: Color(0xFF10B981), size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Join with Invite Code',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Enter the 6-character code given by a family member to start monitoring their medication schedule.',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inviteCodeController,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 6,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 4,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'e.g. K9X2B7',
                    hintStyle: TextStyle(
                      fontSize: 14,
                      letterSpacing: 1,
                      color: isDark ? Colors.grey.shade600 : Colors.grey.shade400,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              TactilePressScale(
                onTap: _isRedeeming ? null : () => _redeemInviteCode(context, circleProv),
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: _isRedeeming
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Text(
                          'Join',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _redeemInviteCode(
    BuildContext context,
    CareCircleProvider circleProv,
  ) async {
    final code = _inviteCodeController.text.trim();
    if (code.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid 6-character invite code.')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isRedeeming = true);
    try {
      final invite = await circleProv.redeemInvite(code);
      _inviteCodeController.clear();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Successfully linked to ${invite.ownerName}\'s schedule!'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceAll('Exception: ', '')),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isRedeeming = false);
      }
    }
  }

  // ── Monitored Member Card ──────────────────────────────────────────────────

  Widget _buildMonitoredMemberCard(
    BuildContext context,
    MonitoredPatient member,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
    bool isDark,
  ) {
    final isActive = circleProv.activeProfile.isMonitoredMember &&
        circleProv.activeProfile.profileId == member.patientUid;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
        accentColor: isActive ? const Color(0xFF2563EB) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.15),
                child: Text(
                  member.displayName.isNotEmpty ? member.displayName[0].toUpperCase() : 'F',
                  style: const TextStyle(
                    color: Color(0xFF2563EB),
                    fontWeight: FontWeight.bold,
                  ),
                ),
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
                            member.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'VIEWING',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      member.scope.isAllMedications
                          ? 'Sharing all medications'
                          : 'Sharing ${member.scope.allowedMedicationIds.length} selected medications',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.link_off_rounded, color: Colors.redAccent, size: 20),
                tooltip: 'Unlink member',
                onPressed: () => _confirmRemoveMember(context, member, circleProv, medProv),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(
                    isActive ? Icons.check_circle_rounded : Icons.visibility_rounded,
                    size: 16,
                  ),
                  label: Text(
                    isActive ? 'Currently Active' : 'View Schedule',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: () {
                    final profile = ActiveProfileContext.fromMonitored(member);
                    circleProv.switchProfile(profile, medProv);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Switched to ${member.displayName}\'s schedule')),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemoveMember(
    BuildContext context,
    MonitoredPatient member,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unlink Member'),
        content: Text('Are you sure you want to stop monitoring ${member.displayName}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      await circleProv.removeMonitoredMember(member.patientUid, medProv);
    }
  }

  // ── Dependent Profile Card ─────────────────────────────────────────────────

  Widget _buildDependentCard(
    BuildContext context,
    ManagedDependent dependent,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
    bool isDark,
  ) {
    final isActive = circleProv.activeProfile.isDependent &&
        circleProv.activeProfile.profileId == dependent.id;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
        accentColor: isActive ? const Color(0xFF2563EB) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.15),
                child: Text(
                  dependent.name.isNotEmpty ? dependent.name[0].toUpperCase() : 'D',
                  style: const TextStyle(
                    color: Color(0xFF10B981),
                    fontWeight: FontWeight.bold,
                  ),
                ),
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
                            dependent.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            dependent.relationship.toUpperCase(),
                            style: const TextStyle(
                              color: Color(0xFF10B981),
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Managed on this device · Cutoff: ${dependent.wakingDayCutoffHour}:00 AM',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                tooltip: 'Delete dependent',
                onPressed: () => _confirmDeleteDependent(context, dependent, circleProv, medProv),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(
                    isActive ? Icons.check_circle_rounded : Icons.switch_account_rounded,
                    size: 16,
                  ),
                  label: Text(
                    isActive ? 'Active Profile' : 'Switch to Profile',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: () {
                    final profile = ActiveProfileContext.fromDependent(dependent);
                    circleProv.switchProfile(profile, medProv);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Switched to ${dependent.name}\'s profile')),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteDependent(
    BuildContext context,
    ManagedDependent dependent,
    CareCircleProvider circleProv,
    MedicationProvider medProv,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Profile'),
        content: Text(
          'Are you sure you want to delete ${dependent.name}\'s profile and all their medications?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      await circleProv.deleteDependent(dependent.id, medProv);
    }
  }

  // ── Caregiver Supporting You Card ──────────────────────────────────────────

  Widget _buildCaregiverCard(
    BuildContext context,
    CaregiverMember caregiver,
    CareCircleProvider circleProv,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE5E7EB),
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: const Color(0xFF6366F1).withValues(alpha: 0.15),
            child: Text(
              caregiver.displayName.isNotEmpty ? caregiver.displayName[0].toUpperCase() : 'C',
              style: const TextStyle(
                color: Color(0xFF6366F1),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  caregiver.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  caregiver.scope.isAllMedications
                      ? 'Access to all medications'
                      : 'Access to ${caregiver.scope.allowedMedicationIds.length} medications',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
                Builder(
                  builder: (ctx) {
                    final lowStock = ctx
                        .watch<MedicationProvider>()
                        .lowStockMedications()
                        .where((f) => caregiver.scope.isMedicationAllowed(f.medication.medicationId))
                        .toList();
                    if (lowStock.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Low Stock (${lowStock.length}): ${lowStock.first.medication.name}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.redAccent, size: 20),
            tooltip: 'Revoke access',
            onPressed: () => _confirmRevokeCaregiver(context, caregiver, circleProv),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRevokeCaregiver(
    BuildContext context,
    CaregiverMember caregiver,
    CareCircleProvider circleProv,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Caregiver Access'),
        content: Text('Revoke ${caregiver.displayName}\'s access to view your medication schedule?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      await circleProv.revokeCaregiver(caregiver.caregiverUid);
    }
  }

  // ── Invite Caregiver Bottom Sheet ──────────────────────────────────────────

  void _showInviteCaregiverSheet(BuildContext context) {
    final medProv = context.read<MedicationProvider>();
    final circleProv = context.read<CareCircleProvider>();
    final medications = medProv.medications;

    bool shareAll = true;
    final Set<String> selectedMedIds = {};

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 18,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade400,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Invite a Caregiver',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Generate a 24-hour code. When your family member enters it, they can view your schedule.',
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'SHARING SCOPE',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setSheetState(() => shareAll = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: shareAll ? const Color(0xFF2563EB).withValues(alpha: 0.08) : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: shareAll ? const Color(0xFF2563EB) : (isDark ? Colors.white12 : Colors.black12),
                            width: shareAll ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              shareAll ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: shareAll ? const Color(0xFF2563EB) : Colors.grey,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('All Medications (Recommended)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                                  SizedBox(height: 2),
                                  Text('Caregiver sees complete adherence and schedule', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setSheetState(() => shareAll = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: !shareAll ? const Color(0xFF2563EB).withValues(alpha: 0.08) : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: !shareAll ? const Color(0xFF2563EB) : (isDark ? Colors.white12 : Colors.black12),
                            width: !shareAll ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              !shareAll ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: !shareAll ? const Color(0xFF2563EB) : Colors.grey,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Selected Medications Only', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                                  SizedBox(height: 2),
                                  Text('Pick specific prescriptions to share', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!shareAll) ...[
                      const Divider(),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 180),
                        child: ListView(
                          shrinkWrap: true,
                          children: medications.map((med) {
                            final isChecked = selectedMedIds.contains(med.medicationId);
                            return CheckboxListTile(
                              value: isChecked,
                              title: Text(med.name),
                              subtitle: Text('${med.dosage} ${med.unit.name}'),
                              contentPadding: EdgeInsets.zero,
                              onChanged: (val) {
                                setSheetState(() {
                                  if (val == true) {
                                    selectedMedIds.add(med.medicationId);
                                  } else {
                                    selectedMedIds.remove(med.medicationId);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final scope = shareAll
                              ? const CareSharingScope(type: SharingScopeType.allMedications)
                              : CareSharingScope(
                                  type: SharingScopeType.selectedOnly,
                                  allowedMedicationIds: selectedMedIds.toList(),
                                );

                          try {
                            final invite = await circleProv.createInvite(scope);
                            if (!context.mounted) return;
                            _showInviteCodeGeneratedDialog(context, invite);
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to generate invite: $e')),
                            );
                          }
                        },
                        child: const Text('Generate 24h Invite Code'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showInviteCodeGeneratedDialog(BuildContext context, CareInvite invite) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Caregiver Code Ready'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Share this 6-character code with your caregiver (valid for 24 hours):'),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF2563EB).withValues(alpha: 0.3)),
                ),
                child: Text(
                  invite.code,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 6,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Expires in 24 hours',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: invite.code));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Code copied to clipboard!')),
                );
                Navigator.pop(ctx);
              },
            ),
            FilledButton.icon(
              icon: const Icon(Icons.share_rounded, size: 18),
              label: const Text('Share Code'),
              onPressed: () {
                Navigator.pop(ctx);
                final message =
                    'Join my MedDay Flow Caregiver Circle to help monitor my medication schedule. '
                    'Enter code: ${invite.code} in MedDay Flow (valid for 24 hours).\n'
                    'Download: https://apps.apple.com/app/id6817110679';
                NativeShareService.share(message, subject: 'MedDay Flow Caregiver Invite');
              },
            ),
          ],
        );
      },
    );
  }

  // ── Add Dependent Bottom Sheet ─────────────────────────────────────────────

  void _showAddDependentSheet(BuildContext context) {
    final circleProv = context.read<CareCircleProvider>();
    final nameCtrl = TextEditingController();
    String relationship = 'Child';
    int cutoff = 4;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 18,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade400,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Add Dependent Profile',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Track medications for a family member or pet on your phone without needing a separate account.',
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Full Name / Nickname',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: relationship,
                      decoration: InputDecoration(
                        labelText: 'Relationship',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Child', child: Text('Child')),
                        DropdownMenuItem(value: 'Parent', child: Text('Parent / Senior')),
                        DropdownMenuItem(value: 'Spouse', child: Text('Spouse / Partner')),
                        DropdownMenuItem(value: 'Pet', child: Text('Pet')),
                        DropdownMenuItem(value: 'Other', child: Text('Other')),
                      ],
                      onChanged: (val) {
                        if (val != null) setSheetState(() => relationship = val);
                      },
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<int>(
                      initialValue: cutoff,
                      decoration: InputDecoration(
                        labelText: 'Day Rollover Cutoff',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      items: const [
                        DropdownMenuItem(value: 3, child: Text('3:00 AM (Early Riser)')),
                        DropdownMenuItem(value: 4, child: Text('4:00 AM (Standard Default)')),
                        DropdownMenuItem(value: 5, child: Text('5:00 AM (Night Owl)')),
                        DropdownMenuItem(value: 6, child: Text('6:00 AM (Late Night)')),
                      ],
                      onChanged: (val) {
                        if (val != null) setSheetState(() => cutoff = val);
                      },
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed: () async {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter a name.')),
                            );
                            return;
                          }
                          Navigator.pop(ctx);
                          try {
                            await circleProv.addDependent(
                              name,
                              relationship,
                              wakingDayCutoffHour: cutoff,
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Added $name\'s profile successfully!')),
                            );
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to add profile: $e')),
                            );
                          }
                        },
                        child: const Text('Create Profile'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ── Helper UI Components ───────────────────────────────────────────────────

  Widget _buildSectionTitle(
    BuildContext context, {
    required String title,
    required String subtitle,
    required int count,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    color: Color(0xFF2563EB),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.grey.shade400
                : Colors.grey.shade600,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyStateCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required String actionLabel,
    required VoidCallback onAction,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 36, color: Colors.grey.shade400),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: onAction,
            child: Text(actionLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  static String _formatTime(DateTime dt) {
    final hour = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }
}
