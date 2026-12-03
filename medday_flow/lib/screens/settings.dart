import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/settings_provider.dart';
import 'package:medday_flow/providers/theme_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/native_permission_service.dart';
import 'package:medday_flow/utils/passkey_auth_service.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/screens/care_circle_page.dart';
import 'package:medday_flow/screens/sync_integrations_page.dart';
import 'package:medday_flow/screens/legal_view.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'dart:io' show Platform;

class SettingsPage extends StatefulWidget {
  final bool isInsideNavShell;
  const SettingsPage({super.key, this.isInsideNavShell = false});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // ── Biometric / Passkey ──────────────────────────────────────────────────
  bool _passkeySupported = false;
  bool _passkeyEnabled = false;

  // ── Notification permission state (Android) ──────────────────────────────
  bool _notifPermGranted = false;
  bool _exactAlarmGranted = false;
  int _androidSdk = 0;

  // ── Notification permission state (iOS) ──────────────────────────────────
  bool _iosNotifGranted = false;

  bool _loadingPerms = true;
  bool _maskWidgetMedNames = false;

  @override
  void initState() {
    super.initState();
    _loadAllState();
  }

  // ── Load / Reload everything ─────────────────────────────────────────────

  Future<void> _loadAllState() async {
    if (!mounted) return;
    setState(() => _loadingPerms = true);

    // Reload the native prefs cache so we always read fresh values
    // (fixes the passkey toggle appearing OFF after navigating away & back)
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      _maskWidgetMedNames =
          prefs.getBool(NativeSiriService.prefsKeyMaskWidgetMedNames) ?? false;
    } catch (_) {}

    await Future.wait([
      _checkPasskeySupport(),
      _loadNotifPermissions(),
    ]);

    if (mounted) setState(() => _loadingPerms = false);
  }

  Future<void> _checkPasskeySupport() async {
    final supported = await PasskeyAuthService().isPasskeySupported();
    final isEnabled = await PasskeyAuthService().isPasskeyEnabled();
    if (mounted) {
      setState(() {
        _passkeySupported = supported;
        _passkeyEnabled = isEnabled;
      });
    }
  }

  Future<void> _loadNotifPermissions() async {
    if (Platform.isAndroid) {
      final notif = await NativePermissionService.isNotificationPermissionGranted();
      final exact = await NativePermissionService.isExactAlarmPermissionGranted();
      final sdk = await NativePermissionService.getAndroidSdkVersion();
      if (mounted) {
        setState(() {
          _notifPermGranted = notif;
          _exactAlarmGranted = exact;
          _androidSdk = sdk;
        });
      }
    } else if (Platform.isIOS) {
      final granted = await NativePermissionService.isNotificationPermissionGranted();
      if (mounted) {
        setState(() => _iosNotifGranted = granted);
      }
    }
  }

  // ── Dialog helpers ────────────────────────────────────────────────────────

  void _showThemeDialog(BuildContext context, ThemeProvider themeProvider) {
    final modes = [
      {'title': 'System Default', 'mode': ThemeMode.system, 'icon': Icons.brightness_auto},
      {'title': 'Light Mode', 'mode': ThemeMode.light, 'icon': Icons.light_mode_outlined},
      {'title': 'Dark Mode', 'mode': ThemeMode.dark, 'icon': Icons.dark_mode_outlined},
    ];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Select Theme"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: modes.map((item) {
            final mode = item['mode'] as ThemeMode;
            final isSelected = themeProvider.themeMode == mode;
            return ListTile(
              leading: Icon(
                item['icon'] as IconData,
                color: isSelected ? const Color(0xFF2563EB) : Colors.grey,
              ),
              title: Text(
                item['title'] as String,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              trailing: Icon(
                isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: isSelected ? const Color(0xFF2563EB) : Colors.grey,
              ),
              onTap: () {
                themeProvider.setThemeMode(mode);
                Navigator.pop(ctx);
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  void _showSiriShortcutsSheet(BuildContext context, bool isDark) {
    final medProvider = context.read<MedicationProvider>();
    final activeCount = medProvider.activeMedicationCount;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFEA580C), Color(0xFFF97316)],
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 24),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Siri, Shortcuts & Spotlight',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$activeCount medications indexed in Siri & Spotlight',
                              style: const TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Say any of these natural phrases to Siri on your iPhone, Apple Watch, or HomePod without setting up anything manually:',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white70 : Colors.black87,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildSiriPhraseItem(
                    phrase: '"Hey Siri, log my next dose in MedDay Flow"',
                    description: 'Instantly marks your next scheduled dose as taken with a native SwiftUI confirmation card.',
                    icon: Icons.check_circle_outline_rounded,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 10),
                  _buildSiriPhraseItem(
                    phrase: '"Hey Siri, log [Med Name] in MedDay Flow"',
                    description: 'Directly logs a specific prescription name from your active cabinet with drug interaction guards.',
                    icon: Icons.medication_rounded,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 10),
                  _buildSiriPhraseItem(
                    phrase: '"Hey Siri, what medications are due in MedDay Flow?"',
                    description: 'Reads your remaining doses, scheduled times, and daily adherence progress ring.',
                    icon: Icons.schedule_rounded,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 10),
                  _buildSiriPhraseItem(
                    phrase: '"Hey Siri, add a task in MedDay Flow"',
                    description: 'Instantly adds a health routine or reminder task directly to your daily to-do planner.',
                    icon: Icons.checklist_rounded,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF6366F1).withValues(alpha: 0.2),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.bedtime_rounded, size: 18, color: Color(0xFF6366F1)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'iOS Focus Filter Ready: Connects to Sleep & Work Focus to quiet non-urgent items while prioritizing doses.',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white70 : const Color(0xFF3730A3),
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!kIsWeb && Platform.isIOS)
                    TactilePressScale(
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.launch_rounded, size: 18),
                          label: const Text(
                            'Open Apple Shortcuts App',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            NativeSiriService.openShortcutsApp();
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSiriPhraseItem({
    required String phrase,
    required String description,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: const Color(0xFFEA580C)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  phrase,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFEA580C),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white60 : Colors.black54,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _logout(BuildContext context) async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Sign Out Confirmation"),
        content: const Text("Are you sure you want to sign out?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Sign Out"),
          ),
        ],
      ),
    );

    if (shouldLogout == true && context.mounted) {
      try {
        await context.read<app_auth.AuthProvider>().signOut();
        if (context.mounted) {
          context.read<TaskProvider>().clearTasks();
          context.read<MedicationProvider>().reset();
          context.read<CareCircleProvider>().reset();
          Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Logout failed: ${e.toString()}')),
          );
        }
      }
    }
  }

  // ── Delete Account (required by App Store Guideline 5.1.1) ──────────────

  Future<void> _deleteAccount(BuildContext context) async {
    // ── Step 1: First confirmation ──────────────────────────────────────
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444)),
            SizedBox(width: 8),
            Text('Delete Account?'),
          ],
        ),
        content: const Text(
          'This will permanently delete:\n\n'
          '• Your account and login credentials\n'
          '• All tasks, medications, and reminders\n'
          '• All app preferences and settings\n\n'
          'This action CANNOT be undone.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    // ── Step 2: Type "DELETE" to confirm ────────────────────────────────
    final controller = TextEditingController();
    final typed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Type "DELETE" to confirm'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            hintText: 'DELETE',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(
                ctx,
                controller.text.trim().toUpperCase() == 'DELETE',
              );
            },
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    );

    if (typed != true || !context.mounted) return;

    // ── Step 3: Perform the deletion ────────────────────────────────────
    try {
      // Show a blocking loading dialog
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      final authProvider = context.read<app_auth.AuthProvider>();
      await authProvider.deleteAccount();

      if (!context.mounted) return;

      // Pop the loading dialog
      Navigator.of(context).pop();

      // Show success message
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your account has been deleted.'),
          backgroundColor: Color(0xFF10B981),
        ),
      );

      // Navigate to login screen
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/login',
        (route) => false,
      );
    } catch (e) {
      if (!context.mounted) return;

      // Pop the loading dialog
      Navigator.of(context).pop();

      // Show error
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$e'),
          backgroundColor: const Color(0xFFEF4444),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  void _showOptimizeStorageDialog(BuildContext context, MedicationProvider medProvider) {
    bool purgeOrphaned = true;
    bool isOptimizing = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Row(
              children: [
                Icon(Icons.cleaning_services_rounded, color: Color(0xFF0EA5E9)),
                SizedBox(width: 10),
                Text('Optimize Account Cache', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Compacts memory indexes, clears redundant notification signatures, and removes stale cache so your account operates at constant sub-second speed.',
                  style: TextStyle(fontSize: 13.5, height: 1.4),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Purge orphaned test logs (>30 days old)',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Removes historical intake entries from deleted medications.',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: purgeOrphaned,
                    onChanged: isOptimizing
                        ? null
                        : (val) {
                            setDialogState(() {
                              purgeOrphaned = val ?? true;
                            });
                          },
                  ),
                ),
                if (isOptimizing) ...[
                  const SizedBox(height: 16),
                  const Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                        SizedBox(width: 12),
                        Text('Optimizing cache & storage...', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: isOptimizing ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0EA5E9),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: isOptimizing
                    ? null
                    : () async {
                        setDialogState(() {
                          isOptimizing = true;
                        });
                        try {
                          final syncProvider = context.read<SyncProvider>();
                          final result = await medProvider.optimizeStorageAndCache(
                            purgeOrphanedLogs: purgeOrphaned,
                          );
                          try {
                            await syncProvider.clearLogs();
                            syncProvider.clearDirtyTasks();
                          } catch (_) {}
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  result.purgedRecordsCount > 0
                                      ? '✅ Optimization complete: ${result.purgedRecordsCount} orphaned logs purged & index compacted.'
                                      : '✅ Optimization complete: active indexes compacted & cache refreshed.',
                                ),
                                behavior: SnackBarBehavior.floating,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Optimization failed: $e')),
                            );
                          }
                        }
                      },
                child: const Text('Optimize Now'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Build helpers ─────────────────────────────────────────────────────────

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 16),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.bold,
          color: Color(0xFF2563EB),
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children, required bool isDark}) {
    return Container(
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: children,
        ),
      ),
    );
  }

  /// Compact permission row with a status chip and an action button.
  Widget _buildPermissionRow({
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool granted,
    String actionLabel = 'Enable',
    VoidCallback? onAction,
  }) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54)),
      trailing: granted
          ? const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
                SizedBox(width: 4),
                Text('Granted', style: TextStyle(fontSize: 11, color: Color(0xFF10B981), fontWeight: FontWeight.w600)),
              ],
            )
          : TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: const Color(0xFF2563EB),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: onAction,
              child: Text(actionLabel, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            ),
    );
  }

  // ── Android notification permissions section ──────────────────────────────

  Widget _buildAndroidNotificationSection(bool isDark) {
    return _buildSettingsCard(
      isDark: isDark,
      children: [
        // Standard notifications
        _buildPermissionRow(
          isDark: isDark,
          icon: Icons.notifications_active_outlined,
          iconColor: const Color(0xFF10B981),
          title: 'Notifications',
          subtitle: _androidSdk >= 33
              ? 'Android 13+ runtime permission required'
              : 'Post alerts, task reminders & alarms',
          granted: _notifPermGranted,
          actionLabel: 'Request',
          onAction: () async {
            final granted = await NativePermissionService.requestNotificationPermission();
            if (!granted && mounted) {
              // Permission denied — open system settings
              await NativePermissionService.openNotificationSettings();
            }
            await _loadNotifPermissions();
          },
        ),
        const Divider(indent: 56),

        // Exact alarms (Android 12+ API 31+)
        if (_androidSdk >= 31) ...[
          _buildPermissionRow(
            isDark: isDark,
            icon: Icons.alarm_outlined,
            iconColor: const Color(0xFF2563EB),
            title: 'Exact Alarms',
            subtitle: 'Android 12+ — required to ring at precise times',
            granted: _exactAlarmGranted,
            actionLabel: 'Open Settings',
            onAction: () async {
              await NativePermissionService.requestExactAlarmPermission();
              await _loadNotifPermissions();
            },
          ),
          const Divider(indent: 56),
        ],

        // Open system notification settings shortcut
        ListTile(
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF6366F1).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.tune_outlined, color: Color(0xFF6366F1), size: 20),
          ),
          title: const Text('Notification Channels', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: const Text('Manage per-channel sound, vibration & importance', style: TextStyle(fontSize: 12)),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => NativePermissionService.openNotificationSettings(),
        ),
      ],
    );
  }

  // ── iOS notification permissions section ──────────────────────────────────

  Widget _buildIosNotificationSection(bool isDark) {
    return _buildSettingsCard(
      isDark: isDark,
      children: [
        ListTile(
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              _iosNotifGranted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
              color: _iosNotifGranted ? const Color(0xFF10B981) : Colors.orange,
              size: 20,
            ),
          ),
          title: const Text('Notification Status', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            _iosNotifGranted
                ? 'Notifications are enabled — alerts, banners & sounds active'
                : 'Notifications are disabled — tap to enable in iOS Settings',
            style: TextStyle(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54),
          ),
          trailing: _iosNotifGranted
              ? const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
                    SizedBox(width: 4),
                    Text('On', style: TextStyle(fontSize: 11, color: Color(0xFF10B981), fontWeight: FontWeight.w600)),
                  ],
                )
              : const Icon(Icons.chevron_right, size: 20, color: Colors.orange),
          onTap: _iosNotifGranted
              ? null
              : () async {
                  await NativePermissionService.openNotificationSettings();
                  // Re-check after returning from iOS Settings
                  await Future.delayed(const Duration(milliseconds: 500));
                  await _loadNotifPermissions();
                },
        ),
        const Divider(indent: 56),
        ListTile(
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF6366F1).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.settings_outlined, color: Color(0xFF6366F1), size: 20),
          ),
          title: const Text('Open iOS Settings', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: const Text('Manage notifications, sounds & critical alerts', style: TextStyle(fontSize: 12)),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => NativePermissionService.openNotificationSettings(),
        ),
      ],
    );
  }

  // ── Main build ────────────────────────────────────────────────────────────

  Future<void> _showLanguagePicker(
    BuildContext context,
    SettingsProvider? settingsProvider,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final activeCode = settingsProvider?.appLocale?.languageCode;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('Language'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: SettingsProvider.supportedLocaleOptions.map((opt) {
                      final selected = opt.code == activeCode;
                      return ListTile(
                        dense: true,
                        title: Text(
                          opt.nativeName,
                          style: TextStyle(
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        trailing: selected
                            ? Icon(
                                Icons.check_circle_rounded,
                                color: Theme.of(context).colorScheme.primary,
                              )
                            : null,
                        onTap: () async {
                          Navigator.pop(sheetCtx);
                          final targetLocale =
                              opt.code != null ? Locale(opt.code!) : null;
                          if (settingsProvider != null) {
                            await settingsProvider.setAppLocale(targetLocale);
                          } else {
                            await NeuralLocalizationService.instance
                                .setLanguageAndPreWarm(opt.code ?? 'en');
                          }
                        },
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final medProvider = context.watch<MedicationProvider>();
    SettingsProvider? settingsProvider;
    try {
      settingsProvider = context.watch<SettingsProvider>();
    } catch (_) {}
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isInsideNavShell,
        title: Text(context.tr('Settings')),
        actions: [
          // Refresh button to re-check all permission states
          if (!_loadingPerms)
            IconButton(
              icon: const Icon(Icons.refresh_outlined),
              tooltip: 'Refresh permissions',
              onPressed: _loadAllState,
            ),
        ],
      ),
      body: _loadingPerms
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                StaggeredColumn(
                  children: [
                    // ── 1. Preferences ──────────────────────────────────────────
                    _buildSectionHeader('PREFERENCES'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          themeProvider.themeMode == ThemeMode.dark
                              ? Icons.dark_mode_outlined
                              : (themeProvider.themeMode == ThemeMode.light
                                  ? Icons.light_mode_outlined
                                  : Icons.brightness_auto),
                          color: const Color(0xFF6366F1),
                          size: 20,
                        ),
                      ),
                      title: const Text('Theme Mode', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(themeProvider.themeModeName),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => _showThemeDialog(context, themeProvider),
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.translate_rounded,
                          color: Color(0xFF0EA5E9),
                          size: 20,
                        ),
                      ),
                      title: Text(
                        context.tr('Language'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        settingsProvider?.selectedLanguage ??
                            context.tr('System Default'),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => _showLanguagePicker(context, settingsProvider),
                    ),
                    const Divider(height: 1, indent: 56),
                    SwitchListTile(
                      secondary: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.auto_awesome_rounded,
                          color: Color(0xFF8B5CF6),
                          size: 20,
                        ),
                      ),
                      title: const Text('Smart Personalization', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Adaptive reminder timing & circadian day alignment'),
                      value: medProvider.isPersonalizationEnabled,
                      onChanged: (val) async {
                        await medProvider.setPersonalizationEnabled(val);
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.notifications_active_outlined,
                          color: Color(0xFF10B981),
                          size: 20,
                        ),
                      ),
                      title: const Text('Adaptive Reminder Mode', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(medProvider.notificationProfileConfig.description),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: _getProfileBadgeColor(medProvider.notificationProfileConfig.profile).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _getProfileBadgeColor(medProvider.notificationProfileConfig.profile).withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          medProvider.notificationProfileConfig.displayLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _getProfileBadgeColor(medProvider.notificationProfileConfig.profile),
                          ),
                        ),
                      ),
                      onTap: () => _showPersonalizationProfileDialog(context, medProvider.notificationProfileConfig),
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.cleaning_services_rounded,
                          color: Color(0xFF0EA5E9),
                          size: 20,
                        ),
                      ),
                      title: const Text('Optimize Storage & Sync Cache', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Purge stale cache, clear orphaned intake logs, & compact index'),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => _showOptimizeStorageDialog(context, medProvider),
                    ),
                  ],
                ),

                // ── 2. Notifications ────────────────────────────────────────
                _buildSectionHeader('NOTIFICATIONS'),
                if (Platform.isAndroid)
                  _buildAndroidNotificationSection(isDark)
                else if (Platform.isIOS)
                  _buildIosNotificationSection(isDark),

                // ── 3. Cloud Sync & Integrations ────────────────────────────
                _buildSectionHeader('CLOUD SYNC & INTEGRATIONS'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.sync_outlined, color: Color(0xFF2563EB), size: 20),
                      ),
                      title: const Text('Cloud Sync & Integrations', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        'Google Calendar & Google Tasks',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const SyncIntegrationsPage()),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.watch_rounded, color: Color(0xFF0284C7), size: 20),
                      ),
                      title: const Text('Smartwatch & Wearables', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        'Da Fit, CO-FIT, FitCloudPro, Amazfit & Apple Watch',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const SyncIntegrationsPage()),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF97316).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.mic_rounded, color: Color(0xFFF97316), size: 20),
                      ),
                      title: const Text('Siri & Apple Shortcuts', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        'Voice logging & hands-free schedule check',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => _showSiriShortcutsSheet(context, isDark),
                    ),
                  ],
                ),

                // ── 4. Family & Caregiver Circle ────────────────────────────
                _buildSectionHeader('FAMILY & CAREGIVER CIRCLE'),
                Consumer<CareCircleProvider>(
                  builder: (context, circleProv, _) {
                    final memberCount = circleProv.totalCircleMembers;
                    final subtitle = memberCount > 0
                        ? '$memberCount connected members & dependents'
                        : 'Share schedule & monitor family members';

                    return _buildSettingsCard(
                      isDark: isDark,
                      children: [
                        ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.family_restroom_rounded, color: Color(0xFF10B981), size: 20),
                          ),
                          title: const Text('Family & Caregiver Circle', style: TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 20),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const CareCirclePage()),
                            );
                          },
                        ),
                      ],
                    );
                  },
                ),

                // ── 4. Security & Passkeys ──────────────────────────────────
                _buildSectionHeader('SECURITY & PASSKEYS'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    if (_passkeySupported) ...[
                      SwitchListTile(
                        secondary: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.fingerprint, color: Color(0xFF6366F1), size: 20),
                        ),
                        title: const Text('Passkey / Biometric Login', style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: const Text('Unlock and sign in instantly using fingerprint or face'),
                        value: _passkeyEnabled,
                        onChanged: (val) async {
                          if (val) {
                            final verified = await PasskeyAuthService().verifyPasskey(
                              reason: 'Authenticate to enable Passkey login',
                            );
                            if (verified) {
                              await PasskeyAuthService().setPasskeyEnabled(true);
                              if (mounted) setState(() => _passkeyEnabled = true);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Passkey authentication enabled!')),
                                );
                              }
                            }
                          } else {
                            await PasskeyAuthService().setPasskeyEnabled(false);
                            await PasskeyAuthService().clearPasskey();
                            if (mounted) setState(() => _passkeyEnabled = false);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Biometric authentication disabled.')),
                              );
                            }
                          }
                        },
                      ),
                      const Divider(indent: 56),
                      SwitchListTile.adaptive(
                        secondary: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.visibility_off_outlined, color: Color(0xFF0284C7), size: 20),
                        ),
                        title: const Text(
                          'Hide Medication Names on Lock Screen Widgets',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Masks drug names on Lock Screen widgets while preserving dose times & adherence',
                        ),
                        value: _maskWidgetMedNames,
                        onChanged: (val) async {
                          final medProvider = context.read<MedicationProvider>();
                          setState(() => _maskWidgetMedNames = val);
                          final prefs = await NativePreferencesService.getInstance();
                          await prefs.setBool(
                            NativeSiriService.prefsKeyMaskWidgetMedNames,
                            val,
                          );
                          await medProvider.syncSiriSnapshot();
                        },
                      ),
                      const Divider(indent: 56),
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.verified_user_outlined, color: Color(0xFF10B981), size: 20),
                        ),
                        title: const Text('Test Passkey Sensor', style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: const Text('Verify biometric prompt responsiveness'),
                        trailing: const Icon(Icons.play_circle_outline, size: 20),
                        onTap: () async {
                          final success = await PasskeyAuthService().verifyPasskey(
                            reason: 'Testing biometric sensor',
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  success
                                      ? '✅ Passkey sensor verified successfully!'
                                      : '❌ Passkey verification cancelled or failed.',
                                ),
                                backgroundColor: success ? const Color(0xFF10B981) : Colors.red,
                              ),
                            );
                          }
                        },
                      ),
                      const Divider(indent: 56),
                    ],
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.password, color: Color(0xFF0EA5E9), size: 20),
                      ),
                      title: const Text('Google & Apple Password Managers', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Active • Automatically prompts to save & autofill passwords'),
                      trailing: const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
                    ),
                  ],
                ),

                // ── 5. Alarm & Background Reliability (Android only) ────────
                if (Platform.isAndroid) ...[
                  _buildSectionHeader('ALARM & BACKGROUND RELIABILITY'),
                  _buildSettingsCard(
                    isDark: isDark,
                    children: [
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.battery_charging_full, color: Color(0xFFF59E0B), size: 20),
                        ),
                        title: const Text('Background & Auto-Start Setup', style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: const Text('Ensure alarms ring on Infinix, Tecno, Xiaomi, Oppo, Vivo, Samsung'),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () => NativeAlarmHelper.showOemOptimizationGuide(context),
                      ),
                      const Divider(indent: 56),
                      SwitchListTile.adaptive(
                        secondary: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.visibility_off_outlined, color: Color(0xFF0284C7), size: 20),
                        ),
                        title: const Text(
                          'Hide Medication Names on Lock Screen Widgets',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Masks drug names on Lock Screen widgets while preserving dose times & adherence',
                        ),
                        value: _maskWidgetMedNames,
                        onChanged: (val) async {
                          final medProvider = context.read<MedicationProvider>();
                          setState(() => _maskWidgetMedNames = val);
                          final prefs = await NativePreferencesService.getInstance();
                          await prefs.setBool(
                            NativeSiriService.prefsKeyMaskWidgetMedNames,
                            val,
                          );
                          await medProvider.syncSiriSnapshot();
                        },
                      ),
                      const Divider(indent: 56),
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.alarm_on, color: Color(0xFF10B981), size: 20),
                        ),
                        title: const Text('Test Native Alarm (10s)', style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: const Text('Test full-screen ringing and audio'),
                        trailing: const Icon(Icons.play_circle_outline, size: 20),
                        onTap: () async {
                          await NativeAlarmHelper.testAlarm();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('⏰ Test alarm scheduled for 10s from now. Lock phone to test!'),
                                backgroundColor: Color(0xFF10B981),
                                behavior: SnackBarBehavior.floating,
                                duration: Duration(seconds: 4),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ],

                // ── 6. Legal & Compliance ───────────────────────────────────
                _buildSectionHeader('LEGAL & COMPLIANCE'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.health_and_safety_outlined, color: Color(0xFF2563EB), size: 20),
                      ),
                      title: const Text('Medical & Health Disclaimer', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Not medical advice; consult a doctor', style: TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => LegalView.openLegalPage(context, initialTab: 0),
                    ),
                    const Divider(indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.privacy_tip_outlined, color: Color(0xFF10B981), size: 20),
                      ),
                      title: const Text('Privacy Policy', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Data usage & privacy protection', style: TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => LegalView.openLegalPage(context, initialTab: 1),
                    ),
                    const Divider(indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.description_outlined, color: Color(0xFF6366F1), size: 20),
                      ),
                      title: const Text('Terms of Service', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Terms & conditions of usage', style: TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => LegalView.openLegalPage(context, initialTab: 2),
                    ),
                  ],
                ),

                // ── 7. Account ──────────────────────────────────────────────
                _buildSectionHeader('ACCOUNT'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF64748B).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.lock_reset_outlined, color: Color(0xFF64748B), size: 20),
                      ),
                      title: const Text('Change Password', style: TextStyle(fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => Navigator.pushNamed(context, "/changepassword"),
                    ),
                    const Divider(indent: 56),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.logout_rounded, color: Color(0xFFEF4444), size: 20),
                      ),
                      title: const Text('Sign Out', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFEF4444))),
                      onTap: () => _logout(context),
                    ),
                  ],
                ),

                // ── 7. Danger Zone ──────────────────────────────────────────
                _buildSectionHeader('DANGER ZONE'),
                _buildSettingsCard(
                  isDark: isDark,
                  children: [
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.delete_forever, color: Color(0xFFEF4444), size: 20),
                      ),
                      title: const Text(
                        'Delete Account',
                        style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFEF4444)),
                      ),
                      subtitle: const Text(
                        'Permanently delete your account and all data',
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20, color: Color(0xFFEF4444)),
                      onTap: () => _deleteAccount(context),
                    ),
                  ],
                ),

                const SizedBox(height: 80),
                  ],
                ),
              ],
            ),
      bottomNavigationBar: widget.isInsideNavShell ? null : const AdBannerWidget(),
    );
  }

  Color _getProfileBadgeColor(NotificationProfile profile) {
    switch (profile) {
      case NotificationProfile.calm:
        return const Color(0xFF10B981);
      case NotificationProfile.standard:
        return const Color(0xFF3B82F6);
      case NotificationProfile.supportive:
        return const Color(0xFFF59E0B);
    }
  }

  void _showPersonalizationProfileDialog(
    BuildContext context,
    NotificationProfileConfig config,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.psychology_outlined, color: Color(0xFF6366F1)),
            const SizedBox(width: 8),
            Text('${config.displayLabel} Mode'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(config.description),
            const SizedBox(height: 12),
            Text(
              'Rolling 7-day adherence: ${(config.adherenceRate * 100).toInt()}% (${config.takenDoses}/${config.totalScheduledDoses} doses logged)',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            if (config.dropOffTimeWindow != null) ...[
              const SizedBox(height: 6),
              Text(
                'Identified drop-off window: ${config.dropOffTimeWindow}',
                style: const TextStyle(fontSize: 13, color: Colors.amber),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}