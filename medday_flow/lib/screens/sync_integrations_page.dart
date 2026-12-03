import 'package:medday_flow/models/sync_config_model.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/screens/vitals_health_page.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class SyncIntegrationsPage extends StatefulWidget {
  const SyncIntegrationsPage({super.key});

  @override
  State<SyncIntegrationsPage> createState() => _SyncIntegrationsPageState();
}

class _SyncIntegrationsPageState extends State<SyncIntegrationsPage> {
  bool _isSyncingCalendar = false;
  bool _isSyncingTasks = false;
  bool _isSyncingAll = false;
  bool _isSendingWatchTest = false;

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'Never';
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return DateFormat('MMM d, h:mm a').format(dt);
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 20),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: Color(0xFF2563EB),
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _buildWatchStep(String step, String text, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF0EA5E9).withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Text(
              step,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0284C7),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.grey.shade300 : const Color(0xFF334155),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required List<Widget> children,
    required bool isDark,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _buildStatusBadge(SyncStatus status) {
    Color bg;
    Color fg;
    String text;
    IconData icon;

    switch (status) {
      case SyncStatus.syncing:
        bg = const Color(0xFF3B82F6).withValues(alpha: 0.15);
        fg = const Color(0xFF2563EB);
        text = 'Syncing...';
        icon = Icons.sync;
        break;
      case SyncStatus.success:
        bg = const Color(0xFF10B981).withValues(alpha: 0.15);
        fg = const Color(0xFF059669);
        text = 'Synced';
        icon = Icons.check_circle_outline;
        break;
      case SyncStatus.error:
        bg = const Color(0xFFEF4444).withValues(alpha: 0.15);
        fg = const Color(0xFFDC2626);
        text = 'Error';
        icon = Icons.error_outline;
        break;
      case SyncStatus.disconnected:
        bg = Colors.grey.withValues(alpha: 0.15);
        fg = Colors.grey;
        text = 'Disconnected';
        icon = Icons.cloud_off_outlined;
        break;
      case SyncStatus.idle:
        bg = const Color(0xFF6366F1).withValues(alpha: 0.12);
        fg = const Color(0xFF4F46E5);
        text = 'Ready';
        icon = Icons.cloud_queue_outlined;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status == SyncStatus.syncing)
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2563EB)),
            )
          else
            Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final syncProvider = context.watch<SyncProvider>();
    final taskProvider = context.watch<TaskProvider>();
    final medProvider = context.watch<MedicationProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final allTasks = taskProvider.tasks;
    final allIntakes = medProvider.todayIntakes;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Sync & Integrations')),
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          StaggeredColumn(
            children: [
              // 1. Unified Master Sync Banner
              Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.3),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.sync, color: Colors.white, size: 24),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Universal Cloud Sync',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Google Calendar & Tasks integration',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${[
                        if (syncProvider.isCalendarEnabled) 'Calendar',
                        if (syncProvider.isTasksEnabled) 'Tasks',
                      ].length} of 2 active',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF2563EB),
                        disabledBackgroundColor: Colors.white.withValues(alpha: 0.85),
                        disabledForegroundColor: const Color(0xFF2563EB),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),
                      onPressed: (_isSyncingAll || syncProvider.isSyncingAll)
                          ? null
                          : () async {
                              setState(() => _isSyncingAll = true);
                              try {
                                await syncProvider.syncAll(
                                  tasks: allTasks,
                                  intakes: allIntakes,
                                );
                                if (!context.mounted) return;
                                final takenCount = allIntakes
                                    .where((i) => i.status == IntakeStatus.taken)
                                    .length;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      takenCount > 0
                                          ? 'Sync completed: $takenCount dose(s) & ${allTasks.length} task(s) synced'
                                          : 'Universal sync complete across active services',
                                    ),
                                    backgroundColor: const Color(0xFF16A34A),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              } finally {
                                if (mounted) setState(() => _isSyncingAll = false);
                              }
                            },
                      icon: (_isSyncingAll || syncProvider.isSyncingAll)
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.refresh, size: 18),
                      label: Text(
                        (_isSyncingAll || syncProvider.isSyncingAll) ? 'Syncing...' : 'Sync All Now',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // 2. Google Calendar Card
          _buildSectionHeader('GOOGLE CALENDAR'),
          _buildCard(
            isDark: isDark,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4285F4).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.calendar_month_outlined, color: Color(0xFF4285F4), size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Google Calendar',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          syncProvider.googleEmail ?? 'Sync tasks and schedules with Google Calendar',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: syncProvider.isCalendarEnabled,
                    onChanged: (val) => syncProvider.toggleCalendarSync(val),
                  ),
                ],
              ),
              const Divider(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Last Synced: ${_formatTimestamp(syncProvider.lastCalendarSync)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _buildStatusBadge(syncProvider.calendarStatus),
                    ],
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      disabledBackgroundColor: const Color(0xFF4285F4),
                      disabledForegroundColor: Colors.white,
                    ),
                    onPressed: (_isSyncingCalendar || syncProvider.calendarStatus == SyncStatus.syncing)
                        ? null
                        : () async {
                            setState(() => _isSyncingCalendar = true);
                            try {
                              final res = await syncProvider.syncCalendar(allTasks);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(res.message),
                                    backgroundColor: res.isSuccess ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            } finally {
                              if (mounted) setState(() => _isSyncingCalendar = false);
                            }
                          },
                    icon: (_isSyncingCalendar || syncProvider.calendarStatus == SyncStatus.syncing)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.sync, size: 16),
                    label: Text(
                      (_isSyncingCalendar || syncProvider.calendarStatus == SyncStatus.syncing)
                          ? 'Syncing...'
                          : 'Sync Calendar',
                    ),
                  ),
                ],
              ),
            ],
          ),

          // 3. Google Tasks Card
          _buildSectionHeader('GOOGLE TASKS'),
          _buildCard(
            isDark: isDark,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F9D58).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.task_alt, color: Color(0xFF0F9D58), size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Google Tasks',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          syncProvider.googleEmail ?? 'Two-way sync for todo items and completion status',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: syncProvider.isTasksEnabled,
                    onChanged: (val) => syncProvider.toggleTasksSync(val),
                  ),
                ],
              ),
              const Divider(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Last Synced: ${_formatTimestamp(syncProvider.lastTasksSync)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _buildStatusBadge(syncProvider.tasksStatus),
                    ],
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      disabledBackgroundColor: const Color(0xFF0F9D58),
                      disabledForegroundColor: Colors.white,
                    ),
                    onPressed: (_isSyncingTasks || syncProvider.tasksStatus == SyncStatus.syncing)
                        ? null
                        : () async {
                            setState(() => _isSyncingTasks = true);
                            try {
                              final res = await syncProvider.syncGoogleTasks(allTasks);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(res.message),
                                    backgroundColor: res.isSuccess ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            } finally {
                              if (mounted) setState(() => _isSyncingTasks = false);
                            }
                          },
                    icon: (_isSyncingTasks || syncProvider.tasksStatus == SyncStatus.syncing)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.sync, size: 16),
                    label: Text(
                      (_isSyncingTasks || syncProvider.tasksStatus == SyncStatus.syncing)
                          ? 'Syncing...'
                          : 'Sync Tasks',
                    ),
                  ),
                ],
              ),
            ],
          ),

          // 4. Smartwatch & Wearables Setup Hub
          _buildSectionHeader('SMARTWATCH & WEARABLES'),
          _buildCard(
            isDark: isDark,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0EA5E9).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.watch_rounded,
                      color: Color(0xFF0284C7),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Smartwatch & Wearables',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Da Fit • CO-FIT • FitCloudPro • Amazfit • Wear OS • Apple Watch',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Smartwatch Compact Alerts',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Formats titles as "💊 MedName • Dosage" so small watch screens never cut off your dose.',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                    ),
                  ),
                  value: medProvider.smartwatchCompactAlerts,
                  onChanged: (val) {
                    medProvider.setSmartwatchCompactAlerts(val);
                  },
                ),
              ),
              const Divider(height: 20),
              Text(
                '3-Step Setup Guide',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              _buildWatchStep(
                '1',
                'Open your watch app (CO-FIT, Da Fit, Zepp, Galaxy Wearable, Garmin, Fitbit, or Wear OS) → enable Apple Health / Health Connect & toggle ON MedDay Flow under App Notifications.',
                isDark,
              ),
              _buildWatchStep(
                '2',
                'Tap "Send Test Watch Alert" below to confirm wrist vibration and Take Dose / Snooze 15m buttons.',
                isDark,
              ),
              _buildWatchStep(
                '3',
                'Press your watch Voice Assistant button and say "Log my next dose in MedDay Flow" for hands-free Siri/Assistant logging.',
                isDark,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isSendingWatchTest
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => _isSendingWatchTest = true);
                          try {
                            final ok = await NativeSiriService
                                .sendTestWatchNotification();
                            if (!mounted) return;
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Test watch alert sent! Check your wrist for vibration & actions.'
                                      : 'Could not send test alert on this device.',
                                ),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          } finally {
                            if (mounted) {
                              setState(() => _isSendingWatchTest = false);
                            }
                          }
                        },
                  icon: _isSendingWatchTest
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.notifications_active_outlined, size: 17),
                  label: Text(
                    _isSendingWatchTest
                        ? 'Sending Test Alert...'
                        : 'Send Test Watch Alert',
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const VitalsHealthPage()),
                    );
                  },
                  icon: const Icon(Icons.monitor_heart_rounded, size: 17),
                  label: const Text('Open Watch & Biometric Vitals'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // 5. Sync Activity History
          _buildSectionHeader('RECENT SYNC ACTIVITY'),
          _buildCard(
            isDark: isDark,
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              if (syncProvider.logs.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24.0),
                  child: Center(
                    child: Text(
                      'No sync activity recorded yet.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              else
                ...syncProvider.logs.take(10).map((log) {
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      log.isSuccess ? Icons.check_circle : Icons.error,
                      color: log.isSuccess ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      size: 18,
                    ),
                    title: Text(
                      log.serviceType.displayName,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    subtitle: Text(
                      '${log.message} • ${_formatTimestamp(log.timestamp)}',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                    trailing: log.itemsSynced > 0
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '+${log.itemsSynced}',
                              style: const TextStyle(
                                color: Color(0xFF2563EB),
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                          )
                        : null,
                  );
                }),
              if (syncProvider.logs.isNotEmpty) ...[
                const Divider(),
                Center(
                  child: TextButton.icon(
                    onPressed: () => syncProvider.clearLogs(),
                    icon: const Icon(Icons.delete_outline, size: 16, color: Colors.grey),
                    label: const Text('Clear Activity Logs', style: TextStyle(color: Colors.grey, fontSize: 12)),
                  ),
                ),
              ],
            ],
          ),
            ],
          ),
          const SizedBox(height: 30),
        ],
      ),
      bottomNavigationBar: const AdBannerWidget(),
    );
  }
}
