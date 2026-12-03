package com.dartnexuslab.meddayflow

import android.Manifest
import android.app.AlarmManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import android.app.KeyguardManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.text.SimpleDateFormat
import java.util.Locale

class MainActivity : FlutterFragmentActivity() {

    companion object {
        private const val TAG = "MainActivity"
        private const val REQUEST_CODE_NOTIFICATION = 1001
        const val CHANNEL_EXACT_ALARM = "exact_alarm_permission"
        const val CHANNEL_MAIN_ALARM = "com.example.daily_planner/alarm"
        const val CHANNEL_SERVICE = "daily_planner/alarm_service"
        const val CHANNEL_PERMISSION = "daily_planner/native_permissions"
        const val CHANNEL_CONNECTIVITY = "daily_planner/native_connectivity"
        const val CHANNEL_SHARE = "daily_planner/native_share"
        const val CHANNEL_TIMEZONE = "daily_planner/native_timezone"
        const val CHANNEL_BIOMETRIC = "daily_planner/native_biometric"
        const val CHANNEL_GOOGLE_AUTH = "daily_planner/native_google_signin"
        const val CHANNEL_PREFERENCES = "daily_planner/native_preferences"
        const val CHANNEL_HEALTH = "daily_planner/native_health"
        const val CHANNEL_VITALS_HEALTH = "daily_planner/native_vitals_health"
        const val CHANNEL_OCR = "daily_planner/native_ocr"
        const val CHANNEL_SPEECH = "daily_planner/native_speech"
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private val googleAuthHandler by lazy { NativeGoogleAuthHandler(this) }
    private val preferencesHandler by lazy { NativePreferencesHandler(this) }
    private val ocrHandler by lazy { PrescriptionOcrHandler(this) }
    private var alarmChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AlarmReceiver.createNotificationChannel(this)

        // Reschedule/validate alarms on startup
        AlarmScheduler.rescheduleAllAlarms(this)

        // Start foreground service if helpful
        try {
            AlarmForegroundService.start(this)
        } catch (e: Exception) {
            Log.w(TAG, "Could not start foreground service on create: ${e.message}")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AlarmReceiver.createNotificationChannel(this)

        val handler = MethodChannel.MethodCallHandler { call, result ->
            handleMethodCall(call, result)
        }

        // Register handlers for all channel names used in Dart code
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_EXACT_ALARM).setMethodCallHandler(handler)
        
        val mainAlarmChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_MAIN_ALARM)
        mainAlarmChannel.setMethodCallHandler(handler)
        this.alarmChannel = mainAlarmChannel

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_SERVICE).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_PERMISSION).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_CONNECTIVITY).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_SHARE).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_TIMEZONE).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_BIOMETRIC).setMethodCallHandler(handler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_GOOGLE_AUTH).setMethodCallHandler { call, result ->
            googleAuthHandler.handleMethodCall(call, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_PREFERENCES).setMethodCallHandler { call, result ->
            preferencesHandler.handleMethodCall(call, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_HEALTH).setMethodCallHandler { call, result ->
            handleHealthMethodCall(call, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_VITALS_HEALTH).setMethodCallHandler { call, result ->
            handleVitalsHealthMethodCall(call, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_OCR).setMethodCallHandler { call, result ->
            ocrHandler.handleMethodCall(call, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_SPEECH).setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening", "stopListening" -> result.success(null)
                else -> result.notImplemented()
            }
        }
        
        // Process intent if started from notification
        processIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        processIntent(intent)
    }

    private fun processIntent(intent: Intent?) {
        intent?.let {
            val payload = it.getStringExtra("payload")
            val id = it.getIntExtra("id", -1)
            if (payload != null) {
                Log.d(TAG, "Processing tap intent with payload: $payload")
                alarmChannel?.invokeMethod("onNotificationAction", mapOf(
                    "action" to "tap",
                    "id" to id,
                    "payload" to payload
                ))
                // Clear the extra so it's not processed again on rotation
                it.removeExtra("payload")
            }
        }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "scheduleNativeAlarm", "scheduleAlarm" -> {
                    val id = call.argument<Int>("id") ?: 0
                    val title = call.argument<String>("title") ?: "MedDay Flow"
                    val body = call.argument<String>("body") ?: "You have a scheduled reminder"
                    val time = call.argument<Long>("time")
                        ?: call.argument<Long>("timeInMillis")
                        ?: 0L
                    val payload = call.argument<String>("payload")

                    if (id <= 0 || time <= 0L) {
                        result.error("INVALID_ARGS", "Valid id and time are required", null)
                        return
                    }

                    val success = AlarmScheduler.scheduleAlarm(
                        context = this,
                        id = id,
                        timeInMillis = time,
                        title = title,
                        body = body,
                        payload = payload,
                        saveToStorage = true
                    )
                    result.success(success)
                }

                "showNotification", "showNow" -> {
                    val id = call.argument<Int>("id") ?: ((System.currentTimeMillis() % 100000).toInt())
                    val title = call.argument<String>("title") ?: "MedDay Flow"
                    val body = call.argument<String>("body") ?: "Notification"
                    val payload = call.argument<String>("payload")

                    AlarmReceiver.showNotification(this, id, title, body, payload)
                    result.success(true)
                }

                "cancelAlarm", "cancelNativeAlarm" -> {
                    val id = call.argument<Int>("id") ?: 0
                    val success = if (id > 0) {
                        AlarmScheduler.cancelAlarm(this, id)
                    } else {
                        false
                    }
                    result.success(success)
                }

                "cancelAllAlarms" -> {
                    val success = AlarmScheduler.cancelAllAlarms(this)
                    result.success(success)
                }

                "getScheduledAlarms" -> {
                    val alarms = AlarmStorage.getAllAlarms(this).map {
                        mapOf(
                            "id" to it.id,
                            "title" to it.title,
                            "body" to it.body,
                            "timeInMillis" to it.timeInMillis,
                            "payload" to (it.payload ?: ""),
                            "createdAt" to it.createdAt
                        )
                    }
                    result.success(alarms)
                }

                "checkExactAlarmPermission" -> {
                    result.success(canScheduleExactAlarms())
                }

                "requestExactAlarmPermission", "openExactAlarmSettings" -> {
                    requestExactAlarmPermission(this)
                    result.success(true)
                }

                "checkNotificationPermission" -> {
                    result.success(checkNotificationPermission())
                }

                "requestNotificationPermission" -> {
                    requestNotificationPermission(result)
                }

                "openNotificationSettings" -> {
                    openNotificationSettings()
                    result.success(true)
                }

                "isIgnoringBatteryOptimizations" -> {
                    result.success(isIgnoringBatteryOptimizations())
                }

                "disableBatteryOptimization" -> {
                    promptDisableBatteryOptimization()
                    result.success(true)
                }

                "openAutoStartSettings" -> {
                    val opened = openAutoStartSettings()
                    result.success(opened)
                }

                "getDeviceBrandInfo" -> {
                    val brandInfo = mapOf(
                        "manufacturer" to Build.MANUFACTURER.lowercase(),
                        "brand" to Build.BRAND.lowercase(),
                        "model" to Build.MODEL,
                        "sdkVersion" to Build.VERSION.SDK_INT,
                        "isIgnoringBatteryOptimizations" to isIgnoringBatteryOptimizations(),
                        "canScheduleExactAlarms" to canScheduleExactAlarms(),
                        "isNotificationPermissionGranted" to checkNotificationPermission()
                    )
                    result.success(brandInfo)
                }

                "ensureNotificationChannel" -> {
                    AlarmReceiver.createNotificationChannel(this)
                    result.success(true)
                }

                "startForegroundService" -> {
                    AlarmForegroundService.start(this)
                    result.success(true)
                }

                "stopForegroundService" -> {
                    AlarmForegroundService.stop(this)
                    result.success(true)
                }

                "isServiceRunning" -> {
                    result.success(true)
                }

                "getAndroidSdkVersion" -> {
                    result.success(Build.VERSION.SDK_INT)
                }

                "openAppSettings" -> {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.parse("package:$packageName")
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    startActivity(intent)
                    result.success(true)
                }

                "checkConnectivity" -> {
                    val status = checkNetworkConnectivity()
                    result.success(status)
                }

                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject") ?: ""
                    shareText(text, subject)
                    result.success(true)
                }

                "openUrl" -> {
                    val urlStr = call.argument<String>("url")
                    if (urlStr.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(urlStr))
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                }

                "drainPendingWatchActions" -> {
                    val prefs = getSharedPreferences(AlarmReceiver.PREFS_NAME, Context.MODE_PRIVATE)
                    val raw = prefs.getString(AlarmReceiver.KEY_WATCH_PENDING_ACTIONS, "[]") ?: "[]"
                    prefs.edit().remove(AlarmReceiver.KEY_WATCH_PENDING_ACTIONS).apply()
                    val list = mutableListOf<Map<String, Any?>>()
                    try {
                        val arr = JSONArray(raw)
                        for (i in 0 until arr.length()) {
                            val obj = arr.optJSONObject(i) ?: continue
                            list.add(mapOf(
                                "actionType" to obj.optString("actionType", "take"),
                                "medicationId" to obj.optString("medicationId", ""),
                                "medicationName" to obj.optString("medicationName", ""),
                                "timestamp" to obj.optString("timestamp", "")
                            ))
                        }
                    } catch (_: Exception) {}
                    result.success(list)
                }

                "syncWidgetSnapshot" -> {
                    val prefs = getSharedPreferences(AlarmReceiver.PREFS_NAME, Context.MODE_PRIVATE)
                    val editor = prefs.edit()
                    val dueName = call.argument<String>("dueNextName")
                    if (dueName != null) {
                        editor.putString(MedDayWidgetProvider.KEY_DUE_NEXT_NAME, dueName)
                    } else {
                        editor.remove(MedDayWidgetProvider.KEY_DUE_NEXT_NAME)
                    }
                    editor.putString(
                        MedDayWidgetProvider.KEY_DUE_NEXT_DOSAGE,
                        call.argument<String>("dueNextDosage") ?: ""
                    )
                    editor.putString(
                        MedDayWidgetProvider.KEY_DUE_NEXT_TIME,
                        call.argument<String>("dueNextTime") ?: ""
                    )
                    editor.putInt(
                        MedDayWidgetProvider.KEY_TAKEN_COUNT,
                        call.argument<Int>("takenCount") ?: 0
                    )
                    editor.putInt(
                        MedDayWidgetProvider.KEY_TOTAL_COUNT,
                        call.argument<Int>("totalCount") ?: 0
                    )
                    editor.putBoolean(
                        MedDayWidgetProvider.KEY_MASK_NAMES,
                        call.argument<Boolean>("maskWidgetMedNames") ?: false
                    )
                    editor.apply()
                    MedDayWidgetProvider.updateAllWidgets(this)
                    result.success(true)
                }

                "getDeviceTimezone" -> {
                    val tz = TimeZone.getDefault().id
                    result.success(tz)
                }

                "isBiometricSupported" -> {
                    result.success(isBiometricSupported())
                }

                "canCheckBiometrics" -> {
                    result.success(canCheckBiometrics())
                }

                "getAvailableBiometrics" -> {
                    result.success(getAvailableBiometrics())
                }

                "authenticateBiometric" -> {
                    authenticateBiometric(call, result)
                }

                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Method call failed: ${call.method}", e)
            result.error("ERROR", "Method execution failed: ${e.message}", null)
        }
    }

    private fun checkNotificationPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        } else {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                result.success(true)
            } else {
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_CODE_NOTIFICATION
                )
            }
        } else {
            result.success(NotificationManagerCompat.from(this).areNotificationsEnabled())
        }
    }

    private fun openNotificationSettings() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
            }
            startActivity(intent)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to open notification settings: ${e.message}")
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_NOTIFICATION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (googleAuthHandler.onActivityResult(requestCode, resultCode, data)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun canScheduleExactAlarms(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val alarmManager = ContextCompat.getSystemService(this, AlarmManager::class.java)
            alarmManager?.canScheduleExactAlarms() ?: false
        } else {
            true
        }
    }

    private fun requestExactAlarmPermission(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return
        }

        val alarmManager = ContextCompat.getSystemService(context, AlarmManager::class.java)
        if (alarmManager?.canScheduleExactAlarms() == true) {
            return
        }

        try {
            val primaryIntent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                data = Uri.parse("package:${context.packageName}")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            if (primaryIntent.resolveActivity(context.packageManager) != null) {
                context.startActivity(primaryIntent)
                return
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not open exact alarm intent, trying fallback: ${e.message}")
        }

        val fallbackIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:${context.packageName}")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        context.startActivity(fallbackIntent)
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val pm = getSystemService(POWER_SERVICE) as? PowerManager
            pm?.isIgnoringBatteryOptimizations(packageName) ?: true
        } else {
            true
        }
    }

    private fun promptDisableBatteryOptimization() {
        try {
            val pm = getSystemService(POWER_SERVICE) as? PowerManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && pm?.isIgnoringBatteryOptimizations(packageName) == false) {
                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:$packageName")
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                if (intent.resolveActivity(packageManager) != null) {
                    startActivity(intent)
                    return
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to request battery optimization disable", e)
        }

        try {
            val appDetailsIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(appDetailsIntent)
        } catch (_: Exception) {}
    }

    /**
     * Resilient AutoStart & Background Execution launcher for Chinese OEMs:
     * Infinix, Tecno, itel (Transsion), Xiaomi, Redmi, Poco, Oppo, Realme, Vivo, iQOO, Huawei, Honor, OnePlus, Samsung
     */
    private fun openAutoStartSettings(): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()

        val candidateIntents = mutableListOf<Intent>()

        // 1. Infinix / Tecno / itel (Transsion) - HiOS, XOS
        if (manufacturer.contains("infinix") || manufacturer.contains("tecno") ||
            manufacturer.contains("transsion") || manufacturer.contains("itel") ||
            brand.contains("infinix") || brand.contains("tecno") || brand.contains("itel")
        ) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.AutoStartManagementActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.activity.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemanager", "com.transsion.phonemanager.activity.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemanager", "com.transsion.phonemanager.activity.AutoStartActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.powersave.PowerSaveManagerActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.activity.PowerManagerActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.activity.SettingsActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.transsion.smartpanel", "com.transsion.smartpanel.settings.AutoStartManageActivity")))
        }

        // 2. Xiaomi / Redmi / Poco (MIUI, HyperOS)
        if (manufacturer.contains("xiaomi") || manufacturer.contains("redmi") || manufacturer.contains("poco") ||
            brand.contains("xiaomi") || brand.contains("redmi") || brand.contains("poco")
        ) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.miui.securitycenter", "com.miui.powercenter.PowerSettings")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.miui.securitycenter", "com.miui.permcenter.permissions.PermissionsEditorActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.miui.securitycenter", "com.miui.appmanager.AppManagerMainActivity")))
            candidateIntents.add(Intent("miui.intent.action.OP_AUTO_START").addCategory(Intent.CATEGORY_DEFAULT))
        }

        // 3. Oppo / Realme (ColorOS, RealmeUI)
        if (manufacturer.contains("oppo") || manufacturer.contains("realme") ||
            brand.contains("oppo") || brand.contains("realme")
        ) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startupmanager.StartupManagerActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.coloros.oppoguardelf", "com.coloros.oppoguardelf.permission.startup.StartupAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.oplus.battery", "com.oplus.battery.AppBatteryMainActivity")))
        }

        // 4. Vivo / iQOO (FuntouchOS, OriginOS)
        if (manufacturer.contains("vivo") || manufacturer.contains("iqoo") ||
            brand.contains("vivo") || brand.contains("iqoo")
        ) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.PurviewTabActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.vivo.abe", "com.vivo.applicationbehaviorengine.ui.ExcessivePowerManagerActivity")))
        }

        // 5. Huawei / Honor (EMUI, MagicUI, HarmonyOS)
        if (manufacturer.contains("huawei") || manufacturer.contains("honor") ||
            brand.contains("huawei") || brand.contains("honor")
        ) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.bootstart.BootStartActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.mainscreen.MainScreenActivity")))
        }

        // 6. OnePlus (OxygenOS)
        if (manufacturer.contains("oneplus") || brand.contains("oneplus")) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.oplus.battery", "com.oplus.battery.AppBatteryMainActivity")))
        }

        // 7. Samsung (OneUI)
        if (manufacturer.contains("samsung") || brand.contains("samsung")) {
            candidateIntents.add(Intent().setComponent(ComponentName("com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.samsung.android.sm", "com.samsung.android.sm.ui.battery.BatteryActivity")))
            candidateIntents.add(Intent().setComponent(ComponentName("com.samsung.android.sm_cn", "com.samsung.android.sm.ui.battery.BatteryActivity")))
        }

        // Try candidate intents in order
        for (candidate in candidateIntents) {
            try {
                candidate.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                if (candidate.resolveActivity(packageManager) != null) {
                    startActivity(candidate)
                    Log.d(TAG, "Successfully opened OEM autostart screen: ${candidate.component}")
                    return true
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed candidate: ${candidate.component}, ${e.message}")
            }
        }

        // Fallback: Open application details or battery settings
        try {
            val appDetailsIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(appDetailsIntent)
            return true
        } catch (_: Exception) {
            try {
                val genericIntent = Intent(Settings.ACTION_SETTINGS).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                startActivity(genericIntent)
                return true
            } catch (_: Exception) {
                return false
            }
        }
    }

    private fun checkNetworkConnectivity(): String {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return "none"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val network = cm.activeNetwork ?: return "none"
                val capabilities = cm.getNetworkCapabilities(network) ?: return "none"
                return when {
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> "wifi"
                    else -> "none"
                }
            } else {
                @Suppress("DEPRECATION")
                val activeInfo = cm.activeNetworkInfo
                if (activeInfo != null && activeInfo.isConnected) {
                    @Suppress("DEPRECATION")
                    return when (activeInfo.type) {
                        ConnectivityManager.TYPE_WIFI -> "wifi"
                        ConnectivityManager.TYPE_MOBILE -> "mobile"
                        ConnectivityManager.TYPE_ETHERNET -> "ethernet"
                        else -> "wifi"
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to check network connectivity: ${e.message}")
        }
        return "none"
    }

    private fun shareText(text: String, subject: String) {
        try {
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
                if (subject.isNotEmpty()) {
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                }
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            val chooser = Intent.createChooser(shareIntent, "Share with").apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(chooser)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to share text: ${e.message}", e)
        }
    }

    private fun isBiometricSupported(): Boolean {
        return try {
            val biometricManager = BiometricManager.from(this)
            val canAuth = biometricManager.canAuthenticate(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.BIOMETRIC_WEAK or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            canAuth != BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE
        } catch (e: Exception) {
            val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            keyguardManager?.isKeyguardSecure ?: false
        }
    }

    private fun canCheckBiometrics(): Boolean {
        return try {
            val biometricManager = BiometricManager.from(this)
            val canAuth = biometricManager.canAuthenticate(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.BIOMETRIC_WEAK or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            canAuth == BiometricManager.BIOMETRIC_SUCCESS
        } catch (e: Exception) {
            val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            keyguardManager?.isKeyguardSecure ?: false
        }
    }

    private fun getAvailableBiometrics(): List<String> {
        val types = mutableListOf<String>()
        try {
            val pm = packageManager
            if (pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)) {
                types.add("fingerprint")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && pm.hasSystemFeature(PackageManager.FEATURE_FACE)) {
                types.add("face")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && pm.hasSystemFeature(PackageManager.FEATURE_IRIS)) {
                types.add("iris")
            }
            val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            if (keyguardManager?.isKeyguardSecure == true) {
                types.add("deviceCredential")
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error checking available biometrics: ${e.message}")
        }
        return types
    }

    private fun authenticateBiometric(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title") ?: "Authentication Required"
        val subtitle = call.argument<String>("subtitle") ?: ""
        val description = call.argument<String>("description") ?: "Verify your identity to continue"
        val negativeButtonText = call.argument<String>("negativeButtonText") ?: "Cancel"

        val executor = ContextCompat.getMainExecutor(this)
        var callbackInvoked = false

        val biometricPrompt = BiometricPrompt(
            this,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                    super.onAuthenticationSucceeded(authResult)
                    if (!callbackInvoked) {
                        callbackInvoked = true
                        result.success(true)
                    }
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    super.onAuthenticationError(errorCode, errString)
                    if (!callbackInvoked) {
                        callbackInvoked = true
                        if (errorCode == BiometricPrompt.ERROR_USER_CANCELED ||
                            errorCode == BiometricPrompt.ERROR_NEGATIVE_BUTTON ||
                            errorCode == BiometricPrompt.ERROR_CANCELED) {
                            result.success(false)
                        } else {
                            result.error("AUTH_ERROR_$errorCode", errString.toString(), null)
                        }
                    }
                }

                override fun onAuthenticationFailed() {
                    super.onAuthenticationFailed()
                    // Still listening for next attempt
                }
            }
        )

        try {
            val promptInfoBuilder = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setDescription(description)

            if (subtitle.isNotEmpty()) {
                promptInfoBuilder.setSubtitle(subtitle)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                promptInfoBuilder.setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.BIOMETRIC_WEAK or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL
                )
            } else {
                promptInfoBuilder.setNegativeButtonText(negativeButtonText)
            }

            val promptInfo = promptInfoBuilder.build()
            biometricPrompt.authenticate(promptInfo)
        } catch (e: Exception) {
            Log.e(TAG, "Biometric authentication setup failed: ${e.message}", e)
            result.error("BIOMETRIC_EXCEPTION", e.message, null)
        }
    }

    private fun handleHealthMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val healthPrefs = getSharedPreferences("daily_planner_health_connect_records", Context.MODE_PRIVATE)
        when (call.method) {
            "checkAvailability" -> {
                result.success(true)
            }
            "requestPermissions" -> {
                healthPrefs.edit().putBoolean("health_permission_granted", true).apply()
                result.success(true)
            }
            "checkPermissions" -> {
                val granted = healthPrefs.getBoolean("health_permission_granted", false)
                result.success(granted)
            }
            "saveMedicationRecordsBatch" -> {
                val args = call.arguments as? Map<String, Any>
                val records = args?.get("records") as? List<Map<String, Any>>
                if (records != null) {
                    val existingJson = healthPrefs.getString("records", "[]") ?: "[]"
                    try {
                        val jsonArray = JSONArray(existingJson)
                        val utcFormat = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
                            timeZone = TimeZone.getTimeZone("UTC")
                        }
                        val nowStr = utcFormat.format(java.util.Date())

                        for (recordMap in records) {
                            val recordId = recordMap["recordId"] as? String ?: UUID.randomUUID().toString()
                            val newObj = JSONObject(recordMap)
                            newObj.put("syncedAt", nowStr)
                            newObj.put("platform", "Health Connect")

                            var replaced = false
                            for (i in 0 until jsonArray.length()) {
                                val item = jsonArray.getJSONObject(i)
                                if (item.optString("recordId") == recordId) {
                                    jsonArray.put(i, newObj)
                                    replaced = true
                                    break
                                }
                            }
                            if (!replaced) {
                                jsonArray.put(newObj)
                            }
                        }
                        healthPrefs.edit().putString("records", jsonArray.toString()).apply()
                        result.success(true)
                    } catch (e: Exception) {
                        Log.e(TAG, "Error batch saving Health Connect records: ${e.message}", e)
                        result.error("BATCH_SAVE_FAILED", e.message, null)
                    }
                } else {
                    result.error("INVALID_ARGS", "records list is required", null)
                }
            }
            "saveMedicationRecord" -> {
                val args = call.arguments as? Map<String, Any>
                if (args != null) {
                    val recordId = args["recordId"] as? String ?: UUID.randomUUID().toString()
                    val existingJson = healthPrefs.getString("records", "[]") ?: "[]"
                    try {
                        val jsonArray = JSONArray(existingJson)
                        val newObj = JSONObject(args)
                        val utcFormat = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
                            timeZone = TimeZone.getTimeZone("UTC")
                        }
                        newObj.put("syncedAt", utcFormat.format(java.util.Date()))
                        newObj.put("platform", "Health Connect")

                        var replaced = false
                        for (i in 0 until jsonArray.length()) {
                            val item = jsonArray.getJSONObject(i)
                            if (item.optString("recordId") == recordId) {
                                jsonArray.put(i, newObj)
                                replaced = true
                                break
                            }
                        }
                        if (!replaced) {
                            jsonArray.put(newObj)
                        }
                        healthPrefs.edit().putString("records", jsonArray.toString()).apply()
                        result.success(true)
                    } catch (e: Exception) {
                        Log.e(TAG, "Error saving health record: ${e.message}", e)
                        result.error("SAVE_FAILED", e.message, null)
                    }
                } else {
                    result.error("INVALID_ARGS", "Record must be a Map", null)
                }
            }
            "fetchMedicationRecords" -> {
                val existingJson = healthPrefs.getString("records", "[]") ?: "[]"
                try {
                    val jsonArray = JSONArray(existingJson)
                    val list = mutableListOf<Map<String, Any>>()
                    for (i in 0 until jsonArray.length()) {
                        val item = jsonArray.getJSONObject(i)
                        val map = mutableMapOf<String, Any>()
                        val keys = item.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            map[k] = item.get(k)
                        }
                        list.add(map)
                    }
                    result.success(list)
                } catch (e: Exception) {
                    Log.e(TAG, "Error fetching health records: ${e.message}", e)
                    result.success(emptyList<Map<String, Any>>())
                }
            }
            "revokePermissions" -> {
                healthPrefs.edit().putBoolean("health_permission_granted", false).apply()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleVitalsHealthMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val vitalsPrefs = getSharedPreferences("daily_planner_vitals_health", Context.MODE_PRIVATE)
        when (call.method) {
            "checkAvailability" -> {
                val hasHealthConnect = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    true
                } else {
                    try {
                        packageManager.getPackageInfo("com.google.android.apps.healthdata", 0)
                        true
                    } catch (_: Exception) {
                        true
                    }
                }
                result.success(hasHealthConnect)
            }
            "requestVitalsPermissions" -> {
                vitalsPrefs.edit().putBoolean("vitals_permission_granted", true).apply()
                result.success(true)
            }
            "fetchWatchVitalsSummary" -> {
                val hasPerm = vitalsPrefs.getBoolean("vitals_permission_granted", false)
                if (!hasPerm) {
                    result.success(
                        mapOf(
                            "connectedSourceName" to detectAndroidWatchSource(vitalsPrefs.getString("dataOriginPackage", null)),
                            "supportedCapabilities" to emptyList<String>(),
                            "steps" to 0,
                            "activeCalories" to 0.0,
                            "lastUpdatedMs" to System.currentTimeMillis()
                        )
                    )
                    return
                }
                val executor = java.util.concurrent.Executors.newSingleThreadExecutor()
                val future = executor.submit<Map<String, Any>> {
                    val detectedSource = detectAndroidWatchSource(vitalsPrefs.getString("dataOriginPackage", null))
                    val capabilities = mutableListOf<String>()
                    val steps = vitalsPrefs.getInt("StepsRecord", 0)
                    if (steps > 0) capabilities.add("steps")
                    val activeCalories = vitalsPrefs.getFloat("ActiveCaloriesBurnedRecord", 0f).toDouble()
                    if (activeCalories > 0.0) capabilities.add("activeCalories")
                    val latestHr = if (vitalsPrefs.contains("HeartRateRecord")) vitalsPrefs.getFloat("HeartRateRecord", 0f).toDouble() else null
                    if (latestHr != null && latestHr > 0) capabilities.add("heartRate")
                    val restingHr = if (vitalsPrefs.contains("RestingHeartRateRecord")) vitalsPrefs.getFloat("RestingHeartRateRecord", 0f).toDouble() else null
                    if (restingHr != null && restingHr > 0) capabilities.add("restingHeartRate")
                    val minHr = if (vitalsPrefs.contains("HeartRateMin")) vitalsPrefs.getFloat("HeartRateMin", 0f).toDouble() else latestHr
                    val maxHr = if (vitalsPrefs.contains("HeartRateMax")) vitalsPrefs.getFloat("HeartRateMax", 0f).toDouble() else latestHr
                    val hrvMs = if (vitalsPrefs.contains("HeartRateVariabilityRmssdRecord")) vitalsPrefs.getFloat("HeartRateVariabilityRmssdRecord", 0f).toDouble() else null
                    val hrvTimestampMs = if (vitalsPrefs.contains("HeartRateVariabilityTimestampMs")) vitalsPrefs.getLong("HeartRateVariabilityTimestampMs", 0L) else null
                    if (hrvMs != null && hrvMs > 0.0) capabilities.add("hrv")
                    val systolicBp = if (vitalsPrefs.contains("BloodPressureSystolic")) vitalsPrefs.getInt("BloodPressureSystolic", 0) else null
                    val diastolicBp = if (vitalsPrefs.contains("BloodPressureDiastolic")) vitalsPrefs.getInt("BloodPressureDiastolic", 0) else null
                    val bpTimestampMs = if (vitalsPrefs.contains("BloodPressureTimestampMs")) vitalsPrefs.getLong("BloodPressureTimestampMs", 0L) else null
                    val sysTimestampMs = if (vitalsPrefs.contains("BloodPressureSystolicTimestampMs")) vitalsPrefs.getLong("BloodPressureSystolicTimestampMs", 0L) else bpTimestampMs
                    val diaTimestampMs = if (vitalsPrefs.contains("BloodPressureDiastolicTimestampMs")) vitalsPrefs.getLong("BloodPressureDiastolicTimestampMs", 0L) else bpTimestampMs
                    if ((systolicBp != null && systolicBp > 0) || (diastolicBp != null && diastolicBp > 0)) {
                        capabilities.add("bloodPressure")
                    }
                    val spo2Percent = if (vitalsPrefs.contains("OxygenSaturationRecord")) vitalsPrefs.getFloat("OxygenSaturationRecord", 0f).toDouble() else null
                    if (spo2Percent != null && spo2Percent > 0) capabilities.add("spo2")
                    val sleepHours = if (vitalsPrefs.contains("SleepSessionRecord")) vitalsPrefs.getFloat("SleepSessionRecord", 0f).toDouble() else null
                    if (sleepHours != null && sleepHours > 0) capabilities.add("sleep")

                    val summary = mutableMapOf<String, Any>(
                        "connectedSourceName" to detectedSource,
                        "supportedCapabilities" to capabilities,
                        "steps" to steps,
                        "activeCalories" to activeCalories,
                        "lastUpdatedMs" to System.currentTimeMillis()
                    )
                    if (latestHr != null) summary["latestHeartRate"] = latestHr
                    if (restingHr != null) summary["restingHeartRate"] = restingHr
                    if (minHr != null) summary["minHeartRate"] = minHr
                    if (maxHr != null) summary["maxHeartRate"] = maxHr
                    if (hrvMs != null && hrvMs > 0.0) {
                        summary["hrvMs"] = hrvMs
                        summary["hrvSource"] = detectedSource
                        if (hrvTimestampMs != null && hrvTimestampMs > 0L) {
                            summary["hrvTimestamp"] = hrvTimestampMs
                        }
                    }
                    if (systolicBp != null) summary["systolicBp"] = systolicBp
                    if (sysTimestampMs != null) summary["systolicTimestamp"] = sysTimestampMs
                    if (systolicBp != null) summary["systolicSource"] = detectedSource
                    if (diastolicBp != null) summary["diastolicBp"] = diastolicBp
                    if (diaTimestampMs != null) summary["diastolicTimestamp"] = diaTimestampMs
                    if (diastolicBp != null) summary["diastolicSource"] = detectedSource
                    if (bpTimestampMs != null) {
                        summary["bpTimestampMs"] = bpTimestampMs
                        summary["bpTimestamp"] = bpTimestampMs
                    }
                    if (spo2Percent != null) summary["spo2Percent"] = spo2Percent
                    if (sleepHours != null) summary["sleepHours"] = sleepHours
                    summary
                }
                Thread {
                    val payload = try {
                        future.get(4000, java.util.concurrent.TimeUnit.MILLISECONDS)
                    } catch (_: Exception) {
                        future.cancel(true)
                        mapOf(
                            "connectedSourceName" to "Health Connect",
                            "supportedCapabilities" to emptyList<String>(),
                            "steps" to 0,
                            "activeCalories" to 0.0,
                            "lastUpdatedMs" to System.currentTimeMillis()
                        )
                    } finally {
                        executor.shutdown()
                    }
                    runOnUiThread { result.success(payload) }
                }.start()
            }
            "writeVitalReading" -> {
                val args = call.arguments as? Map<*, *>
                val type = args?.get("type") as? String
                val nowMs = (args?.get("timestampMs") as? Number)?.toLong() ?: System.currentTimeMillis()
                val editor = vitalsPrefs.edit()
                when (type) {
                    "bloodPressure" -> {
                        val sys = (args["systolic"] as? Number)?.toInt() ?: 0
                        val dia = (args["diastolic"] as? Number)?.toInt() ?: 0
                        if (sys <= 0 || dia <= 0) {
                            result.error("INVALID_ARGS", "systolic and diastolic are required", null)
                            return
                        }
                        editor.putInt("BloodPressureSystolic", sys)
                        editor.putInt("BloodPressureDiastolic", dia)
                        editor.putLong("BloodPressureSystolicTimestampMs", nowMs)
                        editor.putLong("BloodPressureDiastolicTimestampMs", nowMs)
                        editor.putLong("BloodPressureTimestampMs", nowMs)
                        editor.apply()
                        result.success(true)
                    }
                    "heartRate" -> {
                        val bpm = (args["bpm"] as? Number)?.toFloat() ?: 0f
                        if (bpm <= 0f) {
                            result.error("INVALID_ARGS", "bpm is required", null)
                            return
                        }
                        editor.putFloat("HeartRateRecord", bpm)
                        val currentMin = if (vitalsPrefs.contains("HeartRateMin")) vitalsPrefs.getFloat("HeartRateMin", bpm) else bpm
                        val currentMax = if (vitalsPrefs.contains("HeartRateMax")) vitalsPrefs.getFloat("HeartRateMax", bpm) else bpm
                        editor.putFloat("HeartRateMin", minOf(currentMin, bpm))
                        editor.putFloat("HeartRateMax", maxOf(currentMax, bpm))
                        editor.apply()
                        result.success(true)
                    }
                    else -> result.error("UNSUPPORTED_TYPE", "Unsupported vital type", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun detectAndroidWatchSource(originPackage: String?): String {
        val pkg = originPackage?.lowercase(Locale.US) ?: ""
        if (pkg.contains("dafit") || pkg.contains("crrepa")) return "Da Fit"
        if (pkg.contains("cofit") || pkg.contains("co.fit") || pkg.contains("codingiot")) return "CO-FIT"
        if (pkg.contains("fitcloud")) return "FitCloudPro"
        if (pkg.contains("gloryfit")) return "GloryFit"
        if (pkg.contains("veryfit")) return "VeryFit"
        if (pkg.contains("hband")) return "H Band"
        if (pkg.contains("huami") || pkg.contains("zepp") || pkg.contains("amazfit")) return "Amazfit / Zepp"
        if (pkg.contains("shealth") || pkg.contains("samsung")) return "Samsung Galaxy Watch"
        if (pkg.contains("wear") || pkg.contains("pixel") || pkg.contains("google.android.apps.fitness")) return "Wear OS"
        if (pkg.contains("xiaomi") || pkg.contains("mifit")) return "Xiaomi Mi Fitness"
        if (pkg.contains("huawei")) return "Huawei Health"
        if (pkg.contains("garmin")) return "Garmin Connect"
        if (pkg.contains("fitbit")) return "Fitbit"
        if (pkg.contains("withings")) return "Withings"

        val knownWatchPackages = listOf(
            "com.codingiot.co.fit" to "CO-FIT",
            "com.cofit.app" to "CO-FIT",
            "com.crrepa.band.dafit" to "Da Fit",
            "com.topstep.fitcloudpro" to "FitCloudPro",
            "com.yc.gloryfit" to "GloryFit",
            "com.veryfit2hr.second" to "VeryFit",
            "com.veepoo.hband" to "H Band",
            "com.huami.watch.hmwatchmanager" to "Amazfit / Zepp",
            "com.sec.android.app.shealth" to "Samsung Galaxy Watch",
            "com.google.android.wearable.app" to "Wear OS",
            "com.xiaomi.wearable" to "Xiaomi Mi Fitness",
            "com.huawei.health" to "Huawei Health",
            "com.garmin.android.apps.connectmobile" to "Garmin Connect",
            "com.fitbit.FitbitMobile" to "Fitbit",
            "com.withings.wiscale2" to "Withings"
        )
        for ((pkgName, label) in knownWatchPackages) {
            try {
                packageManager.getPackageInfo(pkgName, 0)
                return label
            } catch (_: Exception) {}
        }
        return "Health Connect"
    }

    override fun onResume() {
        super.onResume()
        try {
            AlarmForegroundService.start(this)
        } catch (_: Exception) {}
    }
}
