import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/theme_provider.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/settings_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/vitals_provider.dart';
import 'package:medday_flow/screens/medication_detail_page.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/native_permission_service.dart';
import 'package:medday_flow/utils/push_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:medday_flow/screens/main_navigation_shell.dart';
import 'package:medday_flow/screens/login.dart';
import 'package:medday_flow/screens/change_pass.dart';
import 'package:medday_flow/screens/forgot_pass.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/utils/app_theme.dart';
import 'package:medday_flow/utils/reset_task.dart';
import 'package:medday_flow/widgets/app_lock_wrapper.dart';
import 'package:medday_flow/services/ad_service.dart';
import 'firebase_options.dart';

// Global navigator key for notifications
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final RouteObserver<ModalRoute<void>> appRouteObserver = RouteObserver<ModalRoute<void>>();

// ✅ Tracks whether all initialization has finished
final ValueNotifier<bool> _appReady = ValueNotifier<bool>(false);

// Background message handler (must be top-level)
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint("Handling a background message: ${message.messageId}");

  if (message.notification != null) {
    await NativeAlarmHelper.showNow(
      id: message.hashCode.abs() % 100000,
      title: message.notification!.title ?? 'MedDay Flow',
      body: message.notification!.body ?? 'New notification',
    );
  }
}

Future<void> showNotification({
  required String title,
  required String body,
}) async {
  await NativeAlarmHelper.showNow(
    id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
    title: title,
    body: body,
  );
}

Future<void> _showNotification({
  required String title,
  required String body,
}) async {
  await NativeAlarmHelper.showNow(
    id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
    title: title,
    body: body,
  );
}

Future<void> _initializeNotificationService() async {
  try {
    await NativeAlarmHelper.initialize();
    debugPrint('✅ NotificationService initialized successfully');
  } catch (e) {
    debugPrint('❌ Error initializing NotificationService: $e');
  }
}

// ✅ THE FIX: runApp is called FIRST, then heavy init runs in background
Future<void> main() async {
  // 1. Minimum required to boot the engine
  WidgetsFlutterBinding.ensureInitialized();

  // 2. Draw the first frame IMMEDIATELY — satisfies the iOS watchdog
  runApp(const MyApp());

  // 3. Everything else runs AFTER the first frame
  _runStartupTasks();
}

// All slow work runs here, AFTER the UI is on screen
Future<void> _runStartupTasks() async {
  try {
    // Firebase
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: 40 * 1024 * 1024, // 40 MB bounded disk cache for fast cold starts
      );

      // Enable automatic local SQLite/LevelDB query indexing for O(log N) cache lookups
      try {
        await FirebaseFirestore.instance.persistentCacheIndexManager()?.enableIndexAutoCreation();
        debugPrint("✅ Firestore local cache auto-indexing enabled");
      } catch (e) {
        debugPrint("⚠️ Firestore persistentCacheIndexManager error: $e");
      }

      if (kIsWeb) {
        await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
      }

      debugPrint("✅ Firebase initialized with offline persistence");
    } catch (e) {
      debugPrint("❌ Firebase initialization error: $e");
    }

    // Notification service
    await _initializeNotificationService();

    // Ensure persistent preferences finish loading before first authenticated frame
    await NativePreferencesService.getInstance();

    // Signal to the UI that it's safe to show the real app immediately
    _appReady.value = true;

    // FCM + platform services run asynchronously without blocking the UI
    _initializeFCM().catchError((e) => debugPrint('FCM init non-fatal error: $e'));
    _initializePlatformServices().catchError((e) => debugPrint('Platform services non-fatal error: $e'));

    // Initialize Google Mobile Ads on the very first post-frame callback without artificial sleep
    // so pre-warmed adaptive banners are ready immediately while startup frames stay smooth.
    AdService.instance
        .initialize(deferPastFirstFrame: true)
        .catchError((e) => debugPrint('AdService init non-fatal error: $e'));

    // Background task
    Future<void>.delayed(const Duration(milliseconds: 400), resetAllTasksIfNeeded);

    debugPrint('✅ All startup tasks completed');
  } catch (e) {
    debugPrint('❌ Startup task error: $e');
  } finally {
    _appReady.value = true;
  }
}

Future<void> testNotificationSystem() async {
  final notifications = PushNotifications();
  await notifications.initialize();

  final testTime = DateTime.now().add(const Duration(minutes: 1));
  final testId = DateTime.now().millisecondsSinceEpoch;

  final success = await notifications.scheduleNotification(
    id: testId,
    title: 'Test Notification',
    body: 'This is a test scheduled notification',
    scheduledTime: testTime,
  );

  debugPrint('Test notification scheduled: $success');
  await notifications.debugPrintScheduledNotifications();
}

Future<void> _initializeFCM() async {
  try {
    final FirebaseMessaging messaging = FirebaseMessaging.instance;

    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    final NotificationSettings settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
    );

    debugPrint('FCM Permission status: ${settings.authorizationStatus}');

    try {
      final String? token = await messaging.getToken();
      debugPrint('FCM Token: $token');

      if (FirebaseAuth.instance.currentUser != null) {
        await _saveFCMTokenToFirestore(token);
      }
    } catch (e) {
      debugPrint("Error uploading FCM token $e");
    }

    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('Got a message whilst in the foreground!');
      debugPrint('Message data: ${message.data}');

      if (message.notification != null) {
        _showNotification(
          title: message.notification!.title ?? 'MedDay Flow',
          body: message.notification!.body ?? 'New notification',
        );
      }
    });

    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('App opened via notification');
      debugPrint('Message data: ${message.data}');
      navigatorKey.currentState?.pushNamed('/home');
    });

    messaging.onTokenRefresh.listen((String newToken) {
      debugPrint('FCM token refreshed: $newToken');
      _saveFCMTokenToFirestore(newToken);
    });
  } catch (e) {
    debugPrint('FCM initialization error: $e');
  }
}

Future<void> _saveFCMTokenToFirestore(String? token) async {
  if (token == null) return;

  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'fcmTokens': FieldValue.arrayUnion([token]),
        'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      debugPrint('FCM token saved to Firestore for user: ${user.uid}');
    }
  } catch (e) {
    debugPrint('Error saving FCM token to Firestore: $e');
  }
}

Future<void> _initializePlatformServices() async {
  try {
    await NativePermissionService.requestAllCorePermissions();

    NativeAlarmHelper.listenToActions((actionData) {
      debugPrint('Notification action received: $actionData');
      final action = actionData['action'];
      if (action == 'tap') {
        final payloadStr = actionData['payload']?.toString();
        if (payloadStr != null && payloadStr.isNotEmpty) {
          try {
            final payload = jsonDecode(payloadStr);
            if (payload['type'] == 'medication') {
              final medicationId = payload['medicationId'];
              final context = navigatorKey.currentContext;
              if (context != null) {
                final medProvider = Provider.of<MedicationProvider>(context, listen: false);
                try {
                  final med = medProvider.medications.firstWhere((m) => m.medicationId == medicationId);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MedicationDetailPage(medication: med),
                  ));
                  return;
                } catch (e) {
                  debugPrint('Medication not found for tap action: $medicationId');
                }
              }
            }
          } catch (e) {
            debugPrint('Failed to parse payload: $e');
          }
        }
        navigatorKey.currentState?.pushNamed('/home');
      }
    });

    // Initialize Native Siri Service & Callbacks
    NativeSiriService.initialize();
    NativeSiriService.onNavigateToSchedule = () {
      final nav = navigatorKey.currentState;
      nav?.popUntil((route) => route.isFirst);
    };
    NativeSiriService.onVoiceDoseAction = (medId, action, timestamp) async {
      final context = navigatorKey.currentContext;
      if (context != null) {
        final medProvider = Provider.of<MedicationProvider>(context, listen: false);
        await medProvider.logVoiceDoseAction(medId: medId, action: action, takenAt: timestamp);
      }
    };
    NativeSiriService.onVoiceDoseLogged = (medId, medName, takenAt) async {
      final context = navigatorKey.currentContext;
      if (context != null) {
        final medProvider = Provider.of<MedicationProvider>(context, listen: false);
        await medProvider.logVoiceDoseAction(medId: medId, action: 'take', takenAt: takenAt);
      }
    };
    NativeSiriService.onVoiceTaskAdded = (taskTitle, {dueDate, isRecurring = false}) async {
      final context = navigatorKey.currentContext;
      if (context != null) {
        final taskProvider = Provider.of<TaskProvider>(context, listen: false);
        await taskProvider.addVoiceTask(taskTitle, dueDate: dueDate, isRecurring: isRecurring);
      }
    };

    debugPrint('✅ Platform services initialized successfully');
  } catch (e) {
    debugPrint('❌ Error initializing platform services: $e');
  }
}

// ✅ MyApp shows a splash screen until _appReady becomes true
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _appReady,
      builder: (context, ready, _) {
        if (!ready) {
          return const MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        return const _MyAppBody();
      },
    );
  }
}

// The actual app UI — only built after init is done
class _MyAppBody extends StatefulWidget {
  const _MyAppBody();

  @override
  State<_MyAppBody> createState() => _MyAppBodyState();
}

class _MyAppBodyState extends State<_MyAppBody> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final context = navigatorKey.currentContext;
      if (context != null) {
        final medProvider = Provider.of<MedicationProvider>(context, listen: false);
        final taskProvider = Provider.of<TaskProvider>(context, listen: false);
        medProvider.onAppResumed();
        medProvider.drainAndProcessSiriLogs(
          onTaskAdded: (title) => taskProvider.addVoiceTask(title),
          taskProvider: taskProvider,
        );
        medProvider.syncSiriSnapshot();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => app_auth.AuthProvider()),
        ChangeNotifierProvider(create: (_) => TaskProvider()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => MedicationProvider()),
        ChangeNotifierProvider(create: (_) => SyncProvider()),
        ChangeNotifierProvider(create: (_) => CareCircleProvider()),
        ChangeNotifierProvider(create: (_) => VitalsProvider()),
      ],
      child: Consumer2<ThemeProvider, SettingsProvider>(
        builder: (context, themeProvider, settingsProvider, _) {
          return AnimatedBuilder(
            animation: NeuralLocalizationService.instance,
            builder: (context, _) {
              return MaterialApp(
                title: "MedDay Flow",
                debugShowCheckedModeBanner: false,
                theme: AppTheme.lightTheme,
                darkTheme: AppTheme.darkTheme,
                themeMode: themeProvider.themeMode,
                locale: settingsProvider.appLocale,
                supportedLocales: const [
                  Locale('en'),
                  Locale('es'),
                  Locale('fr'),
                  Locale('de'),
                  Locale('ar'),
                  Locale('ur'),
                  Locale('hi'),
                ],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                navigatorKey: navigatorKey,
                navigatorObservers: [appRouteObserver],
                builder: (context, child) {
                  return AppLockWrapper(child: child!);
                },
                home: const AuthWrapper(),
                routes: {
                  "/home": (_) => const MainNavigationShell(),
                  "/login": (_) => const LoginPage(),
                  "/changepassword": (_) => const ChangePasswordPage(),
                  "/forgotpass": (_) => const ForgotPasswordScreen(),
                },
              );
            },
          );
        },
      ),
    );
  }
}

// Clean themed AuthWrapper with waiting stream gate
class AuthWrapper extends StatelessWidget {
  const AuthWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<app_auth.AuthProvider>();

    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting || authProvider.isLoading) {
          final theme = Theme.of(context);
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Icon(
                      Icons.medication_rounded,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  CircularProgressIndicator(
                    strokeWidth: 3,
                    valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Loading MedDay Flow...',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (authProvider.error != null) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.error_outline, size: 64, color: Colors.red.shade400),
                    const SizedBox(height: 16),
                    const Text(
                      'Authentication Error',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      authProvider.error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: () => authProvider.retry(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final user = snapshot.data ?? authProvider.user;
        return user != null ? const MainNavigationShell() : const LoginPage();
      },
    );
  }
}