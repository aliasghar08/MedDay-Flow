import Flutter
import UIKit
import UserNotifications
import LocalAuthentication
import Network
import WatchConnectivity
#if canImport(HealthKit)
import HealthKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, WCSessionDelegate {

  static let appGroupIdentifier = "group.com.dartnexuslab.meddayflow"

  static var sharedDefaults: UserDefaults {
    UserDefaults(suiteName: appGroupIdentifier) ?? UserDefaults.standard
  }

  static weak var shared: AppDelegate?

  /// Shared concurrent GCD worker queue for background processing (Spotlight, alarms, preferences)
  static let workerQueue = DispatchQueue(
    label: "com.dartnexuslab.meddayflow.worker",
    qos: .utility,
    attributes: .concurrent
  )

  // 1. Create a shared Flutter Engine
  lazy var flutterEngine = FlutterEngine(name: "medday_flow_engine")

  // ✅ Track whether we've already started the engine
  private var engineStarted = false

  private var alarmChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?
  private var preferencesChannel: FlutterMethodChannel?
  private var biometricChannel: FlutterMethodChannel?
  private var timezoneChannel: FlutterMethodChannel?
  private var connectivityChannel: FlutterMethodChannel?
  private var shareChannel: FlutterMethodChannel?
  private var siriChannel: FlutterMethodChannel?
  private var ocrChannel: FlutterMethodChannel?
  private lazy var ocrHandler = PrescriptionOcrHandler()
  private var speechChannel: FlutterMethodChannel?
  private lazy var speechHandler = SpeechRecognitionHandler()
  private var vitalsHealthChannel: FlutterMethodChannel?
  #if canImport(HealthKit)
  private lazy var healthStore = HKHealthStore()
  #endif
  private let pathMonitor = NWPathMonitor()
  private let monitorQueue = DispatchQueue(label: "medday_flow.network_monitor")
  private var currentConnectivityStatus: String = "wifi"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    if engineStarted {
      print("⚠️ AppDelegate: flutterEngine already started — skipping run()")
    } else {
      print("✅ AppDelegate: starting flutterEngine for the first time")
      flutterEngine.run()
      engineStarted = true
    }

    GeneratedPluginRegistrant.register(with: flutterEngine)

    UNUserNotificationCenter.current().delegate = self
    setupNotificationCategories()
    application.registerForRemoteNotifications()
    startNetworkMonitoring()
    setupMethodChannels(messenger: flutterEngine.binaryMessenger)

    AppDelegate.shared = self
    if WCSession.isSupported() {
      let wcSession = WCSession.default
      wcSession.delegate = self
      wcSession.activate()
    }
    if #available(iOS 16.0, *) {
      AppDelegate.workerQueue.async {
        MedDayAppShortcuts.updateAppShortcutParameters()
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - Notification Categories Setup

  private func setupNotificationCategories() {
    let stopAction = UNNotificationAction(
      identifier: "stop_action",
      title: "Dismiss",
      options: [.destructive]
    )

    let snoozeAction = UNNotificationAction(
      identifier: "snooze_action",
      title: "Snooze 5m",
      options: []
    )

    let alarmCategory = UNNotificationCategory(
      identifier: "DAILY_PLANNER_ALARM",
      actions: [stopAction, snoozeAction],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )

    let takeDoseAction = UNNotificationAction(
      identifier: "TAKE_DOSE_ACTION",
      title: "Take Dose",
      options: []
    )

    let snoozeDoseAction = UNNotificationAction(
      identifier: "SNOOZE_DOSE_ACTION",
      title: "Snooze 15m",
      options: []
    )

    let doseCategory = UNNotificationCategory(
      identifier: "MEDDAY_DOSE_CATEGORY",
      actions: [takeDoseAction, snoozeDoseAction],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )

    let completeTaskAction = UNNotificationAction(
      identifier: "COMPLETE_TASK_ACTION",
      title: "Mark Done",
      options: []
    )
    let snoozeTask15Action = UNNotificationAction(
      identifier: "SNOOZE_TASK_15M_ACTION",
      title: "Snooze 15m",
      options: []
    )
    let snoozeTask1hAction = UNNotificationAction(
      identifier: "SNOOZE_TASK_1H_ACTION",
      title: "Push 1h",
      options: []
    )
    let taskCategory = UNNotificationCategory(
      identifier: "MEDDAY_TASK_CATEGORY",
      actions: [completeTaskAction, snoozeTask15Action, snoozeTask1hAction],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )

    UNUserNotificationCenter.current().setNotificationCategories([alarmCategory, doseCategory, taskCategory])
  }

  // MARK: - Foreground Notification Presentation

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .badge, .sound, .list])
    } else {
      completionHandler([.alert, .badge, .sound])
    }
  }

  // MARK: - Notification Tap & Action Response

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    let id = (userInfo["id"] as? NSNumber)?.intValue
      ?? (userInfo["id"] as? Int)
      ?? (Int(response.notification.request.identifier.replacingOccurrences(of: "alarm_", with: "")) ?? 0)
    let title = response.notification.request.content.title
    let body = response.notification.request.content.body
    let payload = userInfo["payload"] as? String

    if response.actionIdentifier == "TAKE_DOSE_ACTION" {
      let medId = (userInfo["medicationId"] as? String)
        ?? extractField("medicationId", fromPayload: payload)
        ?? ""
      let medName = (userInfo["medicationName"] as? String)
        ?? extractField("medicationName", fromPayload: payload)
        ?? title

      if !medId.isEmpty {
        let defaults = UserDefaults.standard
        var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
        pending.append([
          "actionType": "take",
          "medicationId": medId,
          "medicationName": medName,
          "timestamp": Date().timeIntervalSince1970 * 1000.0
        ])
        defaults.set(pending, forKey: "siri_pending_actions")

        DispatchQueue.main.async { [weak self] in
          _ = self?.logDoseActionViaMethodChannel(medicationId: medId, action: "take")
        }
      }
      completionHandler()
      return
    }

    if response.actionIdentifier == "SNOOZE_DOSE_ACTION" {
      let snoozeContent = UNMutableNotificationContent()
      snoozeContent.title = title
      snoozeContent.body = body
      snoozeContent.sound = .default
      snoozeContent.categoryIdentifier = "MEDDAY_DOSE_CATEGORY"
      if #available(iOS 15.0, *) {
        snoozeContent.interruptionLevel = .timeSensitive
      }
      snoozeContent.userInfo = userInfo

      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)
      let request = UNNotificationRequest(
        identifier: "alarm_\(id)_snooze_\(Int(Date().timeIntervalSince1970))",
        content: snoozeContent,
        trigger: trigger
      )
      UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
      completionHandler()
      return
    }

    if response.actionIdentifier == "COMPLETE_TASK_ACTION" {
      let taskId = (userInfo["taskId"] as? String)
        ?? extractField("taskId", fromPayload: payload)
        ?? ""
      if !taskId.isEmpty {
        let defaults = UserDefaults.standard
        var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
        pending.append([
          "actionType": "complete_task",
          "taskId": taskId,
          "title": title,
          "timestamp": Date().timeIntervalSince1970 * 1000.0
        ])
        defaults.set(pending, forKey: "siri_pending_actions")
      }
      DispatchQueue.main.async { [weak self] in
        self?.alarmChannel?.invokeMethod("onNotificationAction", arguments: [
          "action": "complete_task",
          "id": id,
          "taskId": taskId,
          "title": title,
          "body": body,
          "payload": payload ?? ""
        ])
      }
      completionHandler()
      return
    }

    if response.actionIdentifier == "SNOOZE_TASK_15M_ACTION" || response.actionIdentifier == "SNOOZE_TASK_1H_ACTION" {
      let delaySeconds: TimeInterval = response.actionIdentifier == "SNOOZE_TASK_1H_ACTION" ? 3600 : 900
      let snoozeContent = UNMutableNotificationContent()
      snoozeContent.title = title
      snoozeContent.subtitle = response.notification.request.content.subtitle
      snoozeContent.body = body
      snoozeContent.sound = .default
      snoozeContent.categoryIdentifier = "MEDDAY_TASK_CATEGORY"
      if #available(iOS 15.0, *) {
        snoozeContent.interruptionLevel = .timeSensitive
      }
      snoozeContent.userInfo = userInfo

      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delaySeconds, repeats: false)
      let request = UNNotificationRequest(
        identifier: "task_\(id)_snooze_\(Int(Date().timeIntervalSince1970))",
        content: snoozeContent,
        trigger: trigger
      )
      UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
      completionHandler()
      return
    }

    var action = "tap"
    if response.actionIdentifier == "stop_action" {
      action = "stop"
    } else if response.actionIdentifier == "snooze_action" {
      action = "snooze"
    } else if response.actionIdentifier == UNNotificationDismissActionIdentifier {
      action = "dismiss"
    }

    DispatchQueue.main.async { [weak self] in
      self?.alarmChannel?.invokeMethod("onNotificationAction", arguments: [
        "action": action,
        "id": id,
        "title": title,
        "body": body,
        "payload": payload ?? ""
      ])
    }

    completionHandler()
  }

  // MARK: - Method Channels Setup

  private func setupMethodChannels(messenger: FlutterBinaryMessenger) {
    alarmChannel = FlutterMethodChannel(name: "com.example.daily_planner/alarm", binaryMessenger: messenger)
    let exactAlarmChannel = FlutterMethodChannel(name: "exact_alarm_permission", binaryMessenger: messenger)
    let serviceChannel = FlutterMethodChannel(name: "daily_planner/alarm_service", binaryMessenger: messenger)

    let alarmHandler: FlutterMethodCallHandler = { [weak self] call, result in
      self?.handleAlarmCalls(call: call, result: result)
    }

    alarmChannel?.setMethodCallHandler(alarmHandler)
    exactAlarmChannel.setMethodCallHandler(alarmHandler)
    serviceChannel.setMethodCallHandler(alarmHandler)

    permissionsChannel = FlutterMethodChannel(name: "daily_planner/native_permissions", binaryMessenger: messenger)
    permissionsChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handlePermissionCalls(call: call, result: result)
    }

    preferencesChannel = FlutterMethodChannel(name: "daily_planner/native_preferences", binaryMessenger: messenger)
    preferencesChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handlePreferencesCalls(call: call, result: result)
    }

    biometricChannel = FlutterMethodChannel(name: "daily_planner/native_biometric", binaryMessenger: messenger)
    biometricChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleBiometricCalls(call: call, result: result)
    }

    timezoneChannel = FlutterMethodChannel(name: "daily_planner/native_timezone", binaryMessenger: messenger)
    timezoneChannel?.setMethodCallHandler { call, result in
      if call.method == "getDeviceTimezone" {
        result(TimeZone.current.identifier)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    connectivityChannel = FlutterMethodChannel(name: "daily_planner/native_connectivity", binaryMessenger: messenger)
    connectivityChannel?.setMethodCallHandler { [weak self] call, result in
      if call.method == "checkConnectivity" {
        result(self?.currentConnectivityStatus ?? "wifi")
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    shareChannel = FlutterMethodChannel(name: "daily_planner/native_share", binaryMessenger: messenger)
    shareChannel?.setMethodCallHandler { [weak self] call, result in
      if call.method == "shareText" {
        let args = call.arguments as? [String: Any]
        let text = args?["text"] as? String ?? ""
        let subject = args?["subject"] as? String

        if let rootVC = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow })?.rootViewController {
            self?.shareText(text: text, subject: subject, controller: rootVC, result: result)
        } else {
            result(FlutterError(code: "NO_VIEW_CONTROLLER", message: "Could not find root view controller", details: nil))
        }
      } else if call.method == "openUrl" {
        guard let args = call.arguments as? [String: Any],
              let urlStr = args["url"] as? String,
              let url = URL(string: urlStr) else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { success in
              result(success)
            }
          } else {
            result(false)
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    ocrChannel = FlutterMethodChannel(name: "daily_planner/native_ocr", binaryMessenger: messenger)
    ocrChannel?.setMethodCallHandler { [weak self] call, result in
      let rootVC = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first(where: { $0.isKeyWindow })?.rootViewController
      self?.ocrHandler.handle(call, result: result, from: rootVC)
    }

    speechChannel = FlutterMethodChannel(name: "daily_planner/native_speech", binaryMessenger: messenger)
    speechChannel?.setMethodCallHandler { [weak self] call, result in
      self?.speechHandler.handle(call, result: result)
    }

    let googleAuthChannel = FlutterMethodChannel(name: "daily_planner/native_google_auth", binaryMessenger: messenger)
    googleAuthChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "signIn":
        result(FlutterError(
          code: "UNSUPPORTED_ON_IOS",
          message: "Native Google Sign-In channel is optimized for Android Google Identity. On iOS, authenticate via standard Firebase Auth or web credentials.",
          details: nil
        ))
      case "signOut", "disconnect":
        result(true)
      case "getCurrentUser":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    siriChannel = FlutterMethodChannel(name: "daily_planner/native_siri", binaryMessenger: messenger)
    siriChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleSiriCalls(call: call, result: result)
    }

    vitalsHealthChannel = FlutterMethodChannel(name: "daily_planner/native_vitals_health", binaryMessenger: messenger)
    vitalsHealthChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleVitalsHealthCalls(call: call, result: result)
    }
  }

  // MARK: - Alarm & Notification Handler

  private func handleAlarmCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "scheduleNativeAlarm", "scheduleAlarm":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "INVALID_ARGS", message: "Arguments must be a Map", details: nil))
        return
      }

      let rawId = (args["id"] as? NSNumber)?.intValue ?? 0
      let id = rawId != 0 ? abs(rawId) : Int(Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100000)) + 1
      let title = args["title"] as? String ?? "MedDay Flow"
      let body = args["body"] as? String ?? "You have a scheduled task"
      let timeInMillis = (args["time"] as? NSNumber)?.int64Value
        ?? (args["timeInMillis"] as? NSNumber)?.int64Value
        ?? 0
      let payload = args["payload"] as? String ?? ""
      let explicitMedId = args["medicationId"] as? String
        ?? extractField("medicationId", fromPayload: payload)
      let explicitMedName = args["medicationName"] as? String
        ?? extractField("medicationName", fromPayload: payload)
      let payloadType = extractField("type", fromPayload: payload)
      let isMedication = payloadType == "medication" || (explicitMedId != nil && !(explicitMedId?.isEmpty ?? true))
      let explicitCategory = extractField("categoryIdentifier", fromPayload: payload)
      let subtitle = extractField("subtitle", fromPayload: payload) ?? ""
      let bodyOnly = extractField("body", fromPayload: payload) ?? body
      let iosRequestId = extractField("iosRequestId", fromPayload: payload) ?? "alarm_\(id)"
      let taskId = extractField("taskId", fromPayload: payload)
      let shouldRepeat = payload.contains("\"repeats\":true")

      AppDelegate.workerQueue.async {
        let content = UNMutableNotificationContent()
        content.title = title
        if !subtitle.isEmpty {
          content.subtitle = subtitle
        }
        content.body = bodyOnly
        content.sound = .default
        if let explicitCategory = explicitCategory, !explicitCategory.isEmpty {
          content.categoryIdentifier = explicitCategory
        } else {
          content.categoryIdentifier = isMedication ? "MEDDAY_DOSE_CATEGORY" : "MEDDAY_TASK_CATEGORY"
        }
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .timeSensitive
        }
        var info: [String: Any] = [
          "id": NSNumber(value: id),
          "title": title,
          "body": bodyOnly,
          "payload": payload,
          "timeInMillis": NSNumber(value: timeInMillis)
        ]
        if let taskId = taskId, !taskId.isEmpty {
          info["taskId"] = taskId
        }
        if let medId = explicitMedId, !medId.isEmpty {
          info["medicationId"] = medId
        }
        if let medName = explicitMedName, !medName.isEmpty {
          info["medicationName"] = medName
        }
        content.userInfo = info

        let trigger: UNNotificationTrigger?
        if timeInMillis > 0 {
          let targetDate = Date(timeIntervalSince1970: Double(timeInMillis) / 1000.0)
          let timeInterval = targetDate.timeIntervalSinceNow
          if timeInterval > 1.0 || shouldRepeat {
            let calendar = Calendar.current
            if shouldRepeat {
              let hasWeekday = payload.contains("\"weekday\":") && !payload.contains("\"weekday\":null")
              let comps: Set<Calendar.Component> = hasWeekday ? [.weekday, .hour, .minute] : [.hour, .minute]
              let components = calendar.dateComponents(comps, from: targetDate)
              trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            } else {
              let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: targetDate)
              trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            }
          } else {
            trigger = nil
          }
        } else {
          trigger = nil
        }

        let request = UNNotificationRequest(identifier: iosRequestId, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
      }

      DispatchQueue.main.async {
        result(true)
      }

    case "showNotification", "showNow":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "INVALID_ARGS", message: "Arguments must be a Map", details: nil))
        return
      }

      let rawId = (args["id"] as? NSNumber)?.intValue ?? 0
      let id = rawId != 0 ? abs(rawId) : Int(Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100000)) + 1
      let title = args["title"] as? String ?? "MedDay Flow"
      let body = args["body"] as? String ?? "Notification"
      let payload = args["payload"] as? String ?? ""
      let explicitMedId = args["medicationId"] as? String
        ?? extractField("medicationId", fromPayload: payload)
      let explicitMedName = args["medicationName"] as? String
        ?? extractField("medicationName", fromPayload: payload)
      let payloadType = extractField("type", fromPayload: payload)
      let isMedication = payloadType == "medication" || (explicitMedId != nil && !(explicitMedId?.isEmpty ?? true))

      AppDelegate.workerQueue.async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = isMedication ? "MEDDAY_DOSE_CATEGORY" : "DAILY_PLANNER_ALARM"
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .timeSensitive
        }
        var info: [String: Any] = [
          "id": NSNumber(value: id),
          "title": title,
          "body": body,
          "payload": payload
        ]
        if let medId = explicitMedId, !medId.isEmpty {
          info["medicationId"] = medId
        }
        if let medName = explicitMedName, !medName.isEmpty {
          info["medicationName"] = medName
        }
        content.userInfo = info

        let request = UNNotificationRequest(identifier: "alarm_\(id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
      }

      DispatchQueue.main.async {
        result(true)
      }

    case "cancelAlarm", "cancelNativeAlarm":
      let id: Int?
      if let args = call.arguments as? [String: Any], let rawId = (args["id"] as? NSNumber)?.intValue {
        id = rawId
      } else if let num = (call.arguments as? NSNumber)?.intValue {
        id = num
      } else {
        id = nil
      }

      if let id = id {
        AppDelegate.workerQueue.async {
          let identifiers = ["alarm_\(id)", "\(id)"]
          UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
          UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
      }
      DispatchQueue.main.async {
        result(true)
      }

    case "cancelAllAlarms":
      AppDelegate.workerQueue.async {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
      }
      DispatchQueue.main.async {
        result(true)
      }

    case "getScheduledAlarms":
      UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
        var alarms: [[String: Any]] = []
        for req in requests {
          let userInfo = req.content.userInfo
          let id = (userInfo["id"] as? NSNumber)?.intValue
            ?? (userInfo["id"] as? Int)
            ?? (Int(req.identifier.replacingOccurrences(of: "alarm_", with: "")) ?? 0)
          let timeInMillis = (userInfo["timeInMillis"] as? NSNumber)?.int64Value
            ?? (userInfo["timeInMillis"] as? Int64)
            ?? 0
          let payload = (userInfo["payload"] as? String) ?? ""

          alarms.append([
            "id": id,
            "title": req.content.title,
            "body": req.content.body,
            "timeInMillis": timeInMillis,
            "payload": payload
          ])
        }

        DispatchQueue.main.async {
          result(alarms)
        }
      }

    case "ensureNotificationChannel":
      setupNotificationCategories()
      result(true)

    case "checkExactAlarmPermission", "canScheduleExactAlarms":
      result(true)

    case "requestExactAlarmPermission", "openExactAlarmSettings":
      result(true)

    case "startForegroundService", "stopForegroundService", "isServiceRunning":
      result(true)

    case "getDeviceBrandInfo":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let granted = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
        DispatchQueue.main.async {
          result([
            "manufacturer": "Apple",
            "brand": "Apple",
            "model": UIDevice.current.model,
            "sdkVersion": UIDevice.current.systemVersion,
            "isIgnoringBatteryOptimizations": true,
            "canScheduleExactAlarms": true,
            "isNotificationPermissionGranted": granted
          ])
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Permissions Handler

  private func handlePermissionCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "checkNotificationPermission":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let granted = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
        DispatchQueue.main.async { result(granted) }
      }

    case "requestNotificationPermission":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
        DispatchQueue.main.async {
          if granted {
            UIApplication.shared.registerForRemoteNotifications()
          }
          result(granted)
        }
      }

    case "checkCriticalAlertPermission":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let granted: Bool
        if #available(iOS 12.0, *) {
          granted = (settings.criticalAlertSetting == .enabled)
        } else {
          granted = false
        }
        DispatchQueue.main.async { result(granted) }
      }

    case "requestCriticalAlertPermission":
      if #available(iOS 12.0, *) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound, .criticalAlert]) { granted, error in
          DispatchQueue.main.async { result(granted) }
        }
      } else {
        result(false)
      }

    case "openNotificationSettings", "openAppSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      }

    case "checkExactAlarmPermission", "isIgnoringBatteryOptimizations":
      result(true)

    case "requestExactAlarmPermission", "disableBatteryOptimization", "openAutoStartSettings":
      result(false)

    case "getAndroidSdkVersion":
      result(0)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Persistent Key-Value Preferences Handler

  private func handlePreferencesCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let defaults = UserDefaults.standard
    let args = call.arguments as? [String: Any]

    switch call.method {
    case "getAll", "getAllPreferences":
      var dict: [String: Any] = [:]
      let defaultsDict = defaults.dictionaryRepresentation()
      for (key, val) in defaultsDict {
        if let str = val as? String {
          dict[key] = str
        } else if let boolVal = val as? Bool {
          dict[key] = boolVal
        } else if let num = val as? NSNumber {
          dict[key] = num
        } else if let strArr = val as? [String] {
          dict[key] = strArr
        }
      }
      result(dict)

    case "setPreferencesBatch", "setBatch":
      let batch = (args?["preferences"] as? [String: Any]) ?? args ?? [:]
      for (key, val) in batch {
        defaults.set(val, forKey: key)
      }
      defaults.synchronize()
      result(true)

    case "getString":
      if let key = args?["key"] as? String {
        result(defaults.string(forKey: key))
      } else {
        result(nil)
      }

    case "getBool":
      if let key = args?["key"] as? String {
        if defaults.object(forKey: key) != nil {
          result(defaults.bool(forKey: key))
        } else {
          result(nil)
        }
      } else {
        result(nil)
      }

    case "getInt":
      if let key = args?["key"] as? String {
        if defaults.object(forKey: key) != nil {
          result(defaults.integer(forKey: key))
        } else {
          result(nil)
        }
      } else {
        result(nil)
      }

    case "getDouble":
      if let key = args?["key"] as? String {
        if defaults.object(forKey: key) != nil {
          result(defaults.double(forKey: key))
        } else {
          result(nil)
        }
      } else {
        result(nil)
      }

    case "setBool":
      if let key = args?["key"] as? String, let val = args?["value"] as? Bool {
        defaults.set(val, forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "setInt":
      if let key = args?["key"] as? String, let val = args?["value"] as? NSNumber {
        defaults.set(val.intValue, forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "setDouble":
      if let key = args?["key"] as? String, let val = args?["value"] as? NSNumber {
        defaults.set(val.doubleValue, forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "setString":
      if let key = args?["key"] as? String, let val = args?["value"] as? String {
        defaults.set(val, forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "setStringList":
      if let key = args?["key"] as? String, let val = args?["value"] as? [String] {
        defaults.set(val, forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "remove":
      if let key = args?["key"] as? String {
        defaults.removeObject(forKey: key)
        defaults.synchronize()
        result(true)
      } else {
        result(false)
      }

    case "clear":
      if let domain = Bundle.main.bundleIdentifier {
        defaults.removePersistentDomain(forName: domain)
        defaults.synchronize()
      }
      result(true)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Biometric Authentication Handler

  private func handleBiometricCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let context = LAContext()
    var error: NSError?

    switch call.method {
    case "isBiometricSupported":
      let canBiometric = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
      let canPasscode = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
      result(canBiometric || canPasscode)

    case "canCheckBiometrics":
      let canBiometric = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
      result(canBiometric)

    case "getAvailableBiometrics":
      _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
      var biometrics: [String] = []
      if #available(iOS 11.0, *) {
        switch context.biometryType {
        case .faceID:
          biometrics.append("face")
        case .touchID:
          biometrics.append("fingerprint")
        case .opticID:
          biometrics.append("iris")
        default:
          break
        }
      }
      result(biometrics)

    case "authenticateBiometric":
      let args = call.arguments as? [String: Any]
      let reason = args?["title"] as? String ?? "Verify your identity to proceed"
      context.localizedCancelTitle = args?["negativeButtonText"] as? String ?? "Cancel"

      guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
        DispatchQueue.main.async {
          var code = "AUTH_UNAVAILABLE"
          var message = error?.localizedDescription ?? "Authentication is not available on this device."

          if let laError = error as? LAError {
            switch laError.code {
            case .passcodeNotSet:
              code = "PASSCODE_NOT_SET"
              message = "Please set a passcode in Settings to secure your device."
            case .biometryNotEnrolled:
              code = "BIOMETRY_NOT_ENROLLED"
              message = "No biometrics enrolled. Falling back to passcode."
            case .biometryNotAvailable:
              code = "BIOMETRY_NOT_AVAILABLE"
              message = "Biometrics are not available right now."
            default:
              break
            }
          }

          result(FlutterError(code: code, message: message, details: nil))
        }
        return
      }

      context.evaluatePolicy(
        .deviceOwnerAuthentication,
        localizedReason: reason
      ) { success, authError in
        DispatchQueue.main.async {
          if success {
            result(true)
          } else {
            var code = "AUTH_FAILED"
            var message = authError?.localizedDescription ?? "Authentication failed."

            if let laError = authError as? LAError {
              switch laError.code {
              case .userCancel:
                code = "USER_CANCELLED"
                message = "Authentication was cancelled."
              case .userFallback:
                code = "USER_FALLBACK"
                message = "User chose to enter passcode."
              case .authenticationFailed:
                code = "AUTH_FAILED"
                message = "Could not verify your identity. Please try again."
              case .biometryLockout:
                code = "BIOMETRY_LOCKOUT"
                message = "Biometrics locked. Please enter your passcode."
              default:
                break
              }
            }

            result(FlutterError(code: code, message: message, details: nil))
          }
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Network Connectivity Monitoring

  private func startNetworkMonitoring() {
    pathMonitor.pathUpdateHandler = { [weak self] path in
      let status: String
      if path.status == .satisfied {
        if path.usesInterfaceType(.wifi) {
          status = "wifi"
        } else if path.usesInterfaceType(.cellular) {
          status = "mobile"
        } else if path.usesInterfaceType(.wiredEthernet) {
          status = "ethernet"
        } else {
          status = "wifi"
        }
      } else {
        status = "none"
      }

      self?.currentConnectivityStatus = status
      DispatchQueue.main.async {
        self?.connectivityChannel?.invokeMethod("onConnectivityChanged", arguments: status)
      }
    }
    pathMonitor.start(queue: monitorQueue)
  }

  // MARK: - Native Share Sheet Handler

  private func shareText(text: String, subject: String?, controller: UIViewController, result: @escaping FlutterResult) {
    guard !text.isEmpty else {
      result(false)
      return
    }

    let activityVC = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    if let subject = subject, !subject.isEmpty {
      activityVC.setValue(subject, forKey: "subject")
    }

    if let popover = activityVC.popoverPresentationController {
      popover.sourceView = controller.view
      popover.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 0, height: 0)
      popover.permittedArrowDirections = []
    }

    controller.present(activityVC, animated: true) {
      result(true)
    }
  }

  // MARK: - Native Siri & App Intents Handler

  private func handleSiriCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "syncSiriSnapshot":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "INVALID_ARGS", message: "Arguments must be a Map", details: nil))
        return
      }

      // Return immediately on the main thread so Flutter never blocks waiting on Spotlight or UserDefaults
      DispatchQueue.main.async {
        result(true)
      }

      let group = DispatchGroup()

      // 1. Snapshot persistence in UserDefaults on concurrent worker queue
      if let medications = args["medications"] as? [[String: Any]] {
        group.enter()
        AppDelegate.workerQueue.async {
          UserDefaults.standard.set(medications, forKey: "siri_active_medications")
          group.leave()
        }

        if #available(iOS 16.0, *) {
          group.enter()
          AppDelegate.workerQueue.async {
            MedDaySpotlightIndexer.indexMedications(medications, group: group)
          }
        }
      }

      // 2. Due Next & Daily Adherence metadata persistence
      group.enter()
      AppDelegate.workerQueue.async {
        let defaults = UserDefaults.standard

        // Due Next
        if let dueNextId = args["dueNextId"] as? String {
          defaults.set(dueNextId, forKey: "siri_due_next_id")
        } else {
          defaults.removeObject(forKey: "siri_due_next_id")
        }
        if let dueNextName = args["dueNextName"] as? String {
          defaults.set(dueNextName, forKey: "siri_due_next_name")
        } else {
          defaults.removeObject(forKey: "siri_due_next_name")
        }
        if let dueNextDosage = args["dueNextDosage"] as? String {
          defaults.set(dueNextDosage, forKey: "siri_due_next_dosage")
        } else {
          defaults.removeObject(forKey: "siri_due_next_dosage")
        }
        if let dueNextTime = args["dueNextTime"] as? String {
          defaults.set(dueNextTime, forKey: "siri_due_next_time")
        } else {
          defaults.removeObject(forKey: "siri_due_next_time")
        }
        if let dueNextSafety = args["dueNextSafety"] as? String {
          defaults.set(dueNextSafety, forKey: "siri_due_next_safety")
        } else {
          defaults.removeObject(forKey: "siri_due_next_safety")
        }
        if let dueNextColor = args["dueNextColor"] as? String {
          defaults.set(dueNextColor, forKey: "siri_due_next_color")
        } else {
          defaults.removeObject(forKey: "siri_due_next_color")
        }

        // 3. Daily Adherence & Dependent context
        let remainingCount = args["remainingCount"] as? Int ?? 0
        defaults.set(remainingCount, forKey: "siri_remaining_count")

        let takenCount = args["takenCount"] as? Int ?? 0
        defaults.set(takenCount, forKey: "siri_taken_count")

        let totalCount = args["totalCount"] as? Int ?? 0
        defaults.set(totalCount, forKey: "siri_total_count")

        let adherenceRate = (args["adherenceRate"] as? NSNumber)?.doubleValue ?? 0.0
        defaults.set(adherenceRate, forKey: "siri_adherence_rate")

        if let depName = args["dependentName"] as? String {
          defaults.set(depName, forKey: "siri_dependent_name")
        } else {
          defaults.removeObject(forKey: "siri_dependent_name")
        }

        let dueNextShape = args["dueNextShape"] as? String
        let maskWidgetMedNames = args["maskWidgetMedNames"] as? Bool ?? false
        defaults.set(maskWidgetMedNames, forKey: "mask_widget_med_names")

        // Mirror snapshot into App Group container for WidgetKit / Live Activities / Watch
        if let groupDefaults = UserDefaults(suiteName: AppDelegate.appGroupIdentifier) {
          if let id = args["dueNextId"] as? String {
            groupDefaults.set(id, forKey: "siri_due_next_id")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_id")
          }
          if let name = args["dueNextName"] as? String {
            groupDefaults.set(name, forKey: "siri_due_next_name")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_name")
          }
          if let dosage = args["dueNextDosage"] as? String {
            groupDefaults.set(dosage, forKey: "siri_due_next_dosage")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_dosage")
          }
          if let time = args["dueNextTime"] as? String {
            groupDefaults.set(time, forKey: "siri_due_next_time")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_time")
          }
          if let safety = args["dueNextSafety"] as? String {
            groupDefaults.set(safety, forKey: "siri_due_next_safety")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_safety")
          }
          if let color = args["dueNextColor"] as? String {
            groupDefaults.set(color, forKey: "siri_due_next_color")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_color")
          }
          if let shape = dueNextShape {
            groupDefaults.set(shape, forKey: "siri_due_next_shape")
          } else {
            groupDefaults.removeObject(forKey: "siri_due_next_shape")
          }
          groupDefaults.set(remainingCount, forKey: "siri_remaining_count")
          groupDefaults.set(takenCount, forKey: "siri_taken_count")
          groupDefaults.set(totalCount, forKey: "siri_total_count")
          groupDefaults.set(adherenceRate, forKey: "siri_adherence_rate")
          groupDefaults.set(maskWidgetMedNames, forKey: "mask_widget_med_names")
          if let topTasks = args["topTasks"] as? [[String: Any]],
             let encodedTopTasks = try? JSONSerialization.data(withJSONObject: topTasks, options: []) {
            groupDefaults.set(encodedTopTasks, forKey: "siri_top_tasks")
            defaults.set(encodedTopTasks, forKey: "siri_top_tasks")
          }
          groupDefaults.set(args["completedTaskCount"] as? Int ?? 0, forKey: "siri_completed_task_count")
          groupDefaults.set(args["totalTodayTaskCount"] as? Int ?? 0, forKey: "siri_total_today_task_count")
        } else if let topTasks = args["topTasks"] as? [[String: Any]],
                  let encodedTopTasks = try? JSONSerialization.data(withJSONObject: topTasks, options: []) {
          defaults.set(encodedTopTasks, forKey: "siri_top_tasks")
        }

        // Push compact snapshot to Apple Watch via WatchConnectivity
        AppDelegate.pushWatchApplicationContext(args: args)

        // Update Live Activity if a due-next dose is active
        AppDelegate.updateDoseLiveActivity(
          medicationId: args["dueNextId"] as? String,
          medicationName: args["dueNextName"] as? String,
          dosage: args["dueNextDosage"] as? String ?? "",
          colorHex: args["dueNextColor"] as? String ?? "#2563EB",
          maskOnLockScreen: maskWidgetMedNames
        )

        group.leave()
      }

      // 3. Coordinate completion on concurrent worker pool
      group.notify(queue: AppDelegate.workerQueue) {
        if #available(iOS 16.0, *) {
          MedDayAppShortcuts.updateAppShortcutParameters()
        }
        #if canImport(WidgetKit)
        if #available(iOS 14.0, *) {
          WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
      }

    case "drainPendingSiriActions", "drainPendingSiriLogs":
      let defaults = UserDefaults.standard
      var allActions: [[String: Any]] = []

      if let actions = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] {
        allActions.append(contentsOf: actions)
        defaults.removeObject(forKey: "siri_pending_actions")
      }
      if let groupDefaults = UserDefaults(suiteName: AppDelegate.appGroupIdentifier),
         let groupActions = groupDefaults.array(forKey: "siri_pending_actions") as? [[String: Any]] {
        allActions.append(contentsOf: groupActions)
        groupDefaults.removeObject(forKey: "siri_pending_actions")
      }

      // Legacy fallback
      if let logs = defaults.array(forKey: "siri_pending_dose_logs") as? [[String: Any]] {
        for log in logs {
          var mapped = log
          mapped["actionType"] = "take"
          allActions.append(mapped)
        }
        defaults.removeObject(forKey: "siri_pending_dose_logs")
      }

      result(allActions)

    case "isSiriSupported":
      if #available(iOS 16.0, *) {
        result(true)
      } else {
        result(false)
      }

    case "openShortcutsApp":
      if let url = URL(string: "shortcuts://"), UIApplication.shared.canOpenURL(url) {
        UIApplication.shared.open(url, options: [:], completionHandler: { success in
          result(success)
        })
      } else {
        result(false)
      }

    case "startTaskFocusLiveActivity":
      guard let args = call.arguments as? [String: Any],
            let taskId = args["taskId"] as? String,
            let taskTitle = args["taskTitle"] as? String else {
        result(false)
        return
      }
      let durationMinutes = max(1, (args["durationMinutes"] as? NSNumber)?.intValue ?? 25)
      #if canImport(ActivityKit)
      if #available(iOS 16.2, *) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
          result(false)
          return
        }
        let endTime = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
        let state = MedDayTaskFocusAttributes.ContentState(
          taskTitle: taskTitle,
          endTime: endTime,
          isCompleted: false
        )
        Task {
          if let existing = Activity<MedDayTaskFocusAttributes>.activities.first(where: { $0.attributes.taskId == taskId }) {
            await existing.update(ActivityContent(state: state, staleDate: endTime))
          } else {
            let attributes = MedDayTaskFocusAttributes(taskId: taskId)
            _ = try? Activity.request(
              attributes: attributes,
              content: ActivityContent(state: state, staleDate: endTime),
              pushType: nil
            )
          }
        }
        result(true)
        return
      }
      #endif
      result(false)

    case "endTaskFocusLiveActivity":
      let args = call.arguments as? [String: Any]
      let taskId = args?["taskId"] as? String
      #if canImport(ActivityKit)
      if #available(iOS 16.2, *) {
        Task {
          for activity in Activity<MedDayTaskFocusAttributes>.activities {
            if taskId == nil || activity.attributes.taskId == taskId {
              await activity.end(nil, dismissalPolicy: .immediate)
            }
          }
        }
        result(true)
        return
      }
      #endif
      result(false)

    case "sendTestWatchNotification":
      let args = call.arguments as? [String: Any]
      let title = args?["title"] as? String ?? "💊 Test Dose • 20 mg"
      let body = args?["body"] as? String ?? "Tap Take Dose or Snooze 15m on your watch to verify alerts."
      let medId = args?["medicationId"] as? String ?? "test_watch_med"
      let medName = args?["medicationName"] as? String ?? "Test Medication"

      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      content.categoryIdentifier = "MEDDAY_DOSE_CATEGORY"
      if #available(iOS 15.0, *) {
        content.interruptionLevel = .timeSensitive
      }
      content.userInfo = [
        "id": NSNumber(value: 999001),
        "title": title,
        "body": body,
        "medicationId": medId,
        "medicationName": medName
      ]

      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.0, repeats: false)
      let request = UNNotificationRequest(
        identifier: "watch_test_\(Int(Date().timeIntervalSince1970))",
        content: content,
        trigger: trigger
      )
      UNUserNotificationCenter.current().add(request) { error in
        DispatchQueue.main.async {
          result(error == nil)
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func extractField(_ key: String, fromPayload payload: String?) -> String? {
    guard let payload = payload,
          !payload.isEmpty,
          let data = payload.data(using: .utf8),
          let dict = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
      return nil
    }
    return dict[key] as? String
  }

  func logDoseActionViaMethodChannel(medicationId: String, action: String) -> Bool {
    guard let channel = siriChannel else { return false }
    channel.invokeMethod("onSiriDoseAction", arguments: [
      "medicationId": medicationId,
      "action": action
    ])
    return true
  }

  func logDoseViaMethodChannel(medicationId: String) -> Bool {
    return logDoseActionViaMethodChannel(medicationId: medicationId, action: "take")
  }

  func addTaskViaMethodChannel(title: String) -> Bool {
    guard let channel = siriChannel else { return false }
    channel.invokeMethod("onSiriTaskAdded", arguments: [
      "title": title
    ])
    return true
  }

  func notifyFocusFilterChanged(hideNonUrgentTasks: Bool, prioritizeBedtimeMeds: Bool) {
    siriChannel?.invokeMethod("onFocusFilterChanged", arguments: [
      "hideNonUrgentTasks": hideNonUrgentTasks,
      "prioritizeBedtimeMeds": prioritizeBedtimeMeds
    ])
  }

  func openScheduleViaMethodChannel() {
    siriChannel?.invokeMethod("navigateToSchedule", arguments: nil)
  }

  // MARK: - WatchConnectivity & Live Activity Helpers

  private static func pushWatchApplicationContext(args: [String: Any]) {
    guard WCSession.isSupported(), WCSession.default.activationState == .activated else {
      return
    }
    var ctx: [String: Any] = [
      "remainingCount": args["remainingCount"] as? Int ?? 0,
      "takenCount": args["takenCount"] as? Int ?? 0,
      "totalCount": args["totalCount"] as? Int ?? 0,
      "adherenceRate": (args["adherenceRate"] as? NSNumber)?.doubleValue ?? 0.0
    ]
    if let dueNextId = args["dueNextId"] as? String { ctx["dueNextId"] = dueNextId }
    if let dueNextName = args["dueNextName"] as? String { ctx["dueNextName"] = dueNextName }
    if let dueNextDosage = args["dueNextDosage"] as? String { ctx["dueNextDosage"] = dueNextDosage }
    if let dueNextTime = args["dueNextTime"] as? String { ctx["dueNextTime"] = dueNextTime }
    if let dueNextColor = args["dueNextColor"] as? String { ctx["dueNextColor"] = dueNextColor }
    if let meds = args["medications"] as? [[String: Any]] {
      ctx["medications"] = Array(meds.prefix(12))
    }
    try? WCSession.default.updateApplicationContext(ctx)
  }

  private static func updateDoseLiveActivity(
    medicationId: String?,
    medicationName: String?,
    dosage: String,
    colorHex: String,
    maskOnLockScreen: Bool
  ) {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
      guard let medId = medicationId, !medId.isEmpty,
            let medName = medicationName, !medName.isEmpty else {
        Task {
          for activity in Activity<MedDayDoseAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
          }
        }
        return
      }

      let state = MedDayDoseAttributes.ContentState(
        medicationName: medName,
        dosage: dosage,
        dueDate: Date().addingTimeInterval(30 * 60),
        isTaken: false,
        maskOnLockScreen: maskOnLockScreen
      )

      Task {
        if let existing = Activity<MedDayDoseAttributes>.activities.first {
          await existing.update(ActivityContent(state: state, staleDate: nil))
        } else {
          let attributes = MedDayDoseAttributes(medicationId: medId, pillColorHex: colorHex)
          _ = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
          )
        }
      }
    }
    #endif
  }

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {}

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    WCSession.default.activate()
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    if let vitalType = userInfo["vitalType"] as? String, !vitalType.isEmpty {
      handleWatchVitalUserInfo(vitalType: vitalType, userInfo: userInfo)
      return
    }
    guard let medId = userInfo["medicationId"] as? String, !medId.isEmpty else { return }
    let actionType = userInfo["actionType"] as? String ?? "take"
    let defaults = UserDefaults.standard
    var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
    pending.append([
      "actionType": actionType,
      "medicationId": medId,
      "timestamp": Date().timeIntervalSince1970 * 1000.0
    ])
    defaults.set(pending, forKey: "siri_pending_actions")

    DispatchQueue.main.async { [weak self] in
      _ = self?.logDoseActionViaMethodChannel(medicationId: medId, action: actionType)
    }
  }

  // MARK: - Biometric HealthKit Vitals Bridge (Guideline 2.5.1 Compliant)

  private func handleWatchVitalUserInfo(vitalType: String, userInfo: [String: Any]) {
    #if canImport(HealthKit)
    guard HKHealthStore.isHealthDataAvailable() else { return }
    let timestampMs = (userInfo["timestamp"] as? NSNumber)?.doubleValue ?? (Date().timeIntervalSince1970 * 1000.0)
    let date = Date(timeIntervalSince1970: timestampMs / 1000.0)
    if vitalType == "heartRate", let bpm = (userInfo["bpm"] as? NSNumber)?.doubleValue, bpm > 0 {
      saveHeartRateToHealthKit(bpm: bpm, date: date) { _ in }
    } else if vitalType == "bloodPressure",
              let sys = (userInfo["systolic"] as? NSNumber)?.doubleValue,
              let dia = (userInfo["diastolic"] as? NSNumber)?.doubleValue,
              sys > 0, dia > 0 {
      saveBloodPressureToHealthKit(systolic: sys, diastolic: dia, date: date) { _ in }
    }
    #endif
  }

  private func handleVitalsHealthCalls(call: FlutterMethodCall, result: @escaping FlutterResult) {
    #if canImport(HealthKit)
    switch call.method {
    case "checkAvailability":
      DispatchQueue.main.async {
        result(HKHealthStore.isHealthDataAvailable())
      }

    case "requestVitalsPermissions":
      guard HKHealthStore.isHealthDataAvailable() else {
        DispatchQueue.main.async { result(false) }
        return
      }
      let readTypes = healthKitReadTypes()
      let writeTypes = healthKitWriteTypes()
      healthStore.requestAuthorization(toShare: writeTypes, read: readTypes) { success, _ in
        DispatchQueue.main.async {
          result(success)
        }
      }

    case "fetchWatchVitalsSummary":
      guard HKHealthStore.isHealthDataAvailable() else {
        DispatchQueue.main.async {
          result([
            "connectedSourceName": "Phone / Manual",
            "supportedCapabilities": [String](),
            "steps": 0,
            "activeCalories": 0.0,
            "lastUpdatedMs": Int64(Date().timeIntervalSince1970 * 1000.0)
          ])
        }
        return
      }
      let args = call.arguments as? [String: Any]
      let wakingDayStartMs = (args?["wakingDayStartMs"] as? NSNumber)?.doubleValue
      let wakingDayStart = wakingDayStartMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
      fetchHealthKitVitalsSummary(wakingDayStart: wakingDayStart) { summary in
        DispatchQueue.main.async {
          result(summary)
        }
      }

    case "writeVitalReading":
      guard HKHealthStore.isHealthDataAvailable() else {
        DispatchQueue.main.async { result(false) }
        return
      }
      guard let args = call.arguments as? [String: Any],
            let type = args["type"] as? String else {
        DispatchQueue.main.async {
          result(FlutterError(code: "INVALID_ARGS", message: "type is required", details: nil))
        }
        return
      }
      let timestampMs = (args["timestampMs"] as? NSNumber)?.doubleValue
        ?? (Date().timeIntervalSince1970 * 1000.0)
      let sampleDate = Date(timeIntervalSince1970: timestampMs / 1000.0)

      if type == "bloodPressure" {
        guard let systolic = (args["systolic"] as? NSNumber)?.doubleValue,
              let diastolic = (args["diastolic"] as? NSNumber)?.doubleValue,
              systolic > 0, diastolic > 0 else {
          DispatchQueue.main.async {
            result(FlutterError(code: "INVALID_ARGS", message: "systolic and diastolic are required", details: nil))
          }
          return
        }
        saveBloodPressureToHealthKit(systolic: systolic, diastolic: diastolic, date: sampleDate) { ok in
          DispatchQueue.main.async { result(ok) }
        }
      } else if type == "heartRate" {
        guard let bpm = (args["bpm"] as? NSNumber)?.doubleValue, bpm > 0 else {
          DispatchQueue.main.async {
            result(FlutterError(code: "INVALID_ARGS", message: "bpm is required", details: nil))
          }
          return
        }
        saveHeartRateToHealthKit(bpm: bpm, date: sampleDate) { ok in
          DispatchQueue.main.async { result(ok) }
        }
      } else {
        DispatchQueue.main.async {
          result(FlutterError(code: "UNSUPPORTED_TYPE", message: "Unsupported vital type", details: nil))
        }
      }

    default:
      DispatchQueue.main.async {
        result(FlutterMethodNotImplemented)
      }
    }
    #else
    DispatchQueue.main.async {
      result(false)
    }
    #endif
  }

  #if canImport(HealthKit)
  private func healthKitReadTypes() -> Set<HKObjectType> {
    var types = Set<HKObjectType>()
    let quantityIds: [HKQuantityTypeIdentifier] = [
      .stepCount,
      .heartRate,
      .restingHeartRate,
      .heartRateVariabilitySDNN,
      .bloodPressureSystolic,
      .bloodPressureDiastolic,
      .oxygenSaturation,
      .activeEnergyBurned
    ]
    for id in quantityIds {
      if let qType = HKObjectType.quantityType(forIdentifier: id) {
        types.insert(qType)
      }
    }
    if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
      types.insert(sleepType)
    }
    return types
  }

  private func healthKitWriteTypes() -> Set<HKSampleType> {
    var types = Set<HKSampleType>()
    let writeIds: [HKQuantityTypeIdentifier] = [
      .bloodPressureSystolic,
      .bloodPressureDiastolic,
      .heartRate
    ]
    for id in writeIds {
      if let qType = HKObjectType.quantityType(forIdentifier: id) {
        types.insert(qType)
      }
    }
    return types
  }

  private func saveHeartRateToHealthKit(bpm: Double, date: Date, completion: @escaping (Bool) -> Void) {
    guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else {
      completion(false)
      return
    }
    let unit = HKUnit.count().unitDivided(by: HKUnit.minute())
    let quantity = HKQuantity(unit: unit, doubleValue: bpm)
    let sample = HKQuantitySample(type: hrType, quantity: quantity, start: date, end: date)
    healthStore.save(sample) { success, _ in
      completion(success)
    }
  }

  private func saveBloodPressureToHealthKit(
    systolic: Double,
    diastolic: Double,
    date: Date,
    completion: @escaping (Bool) -> Void
  ) {
    guard let bpType = HKCorrelationType.correlationType(forIdentifier: .bloodPressure),
          let sysType = HKQuantityType.quantityType(forIdentifier: .bloodPressureSystolic),
          let diaType = HKQuantityType.quantityType(forIdentifier: .bloodPressureDiastolic) else {
      completion(false)
      return
    }
    let mmHg = HKUnit.millimeterOfMercury()
    let sysCategory: String
    if systolic >= 140 {
      sysCategory = "High Stage 2"
    } else if systolic >= 130 {
      sysCategory = "High Stage 1"
    } else if systolic >= 120 {
      sysCategory = "Elevated"
    } else {
      sysCategory = "Normal"
    }
    let diaCategory: String
    if diastolic >= 90 {
      diaCategory = "High Stage 2"
    } else if diastolic >= 80 {
      diaCategory = "High Stage 1"
    } else {
      diaCategory = "Normal"
    }
    let sysMetadata: [String: Any] = [
      HKMetadataKeyWasUserEntered: true,
      "MedDayFlowBpComponent": "systolic",
      "MedDayFlowBpCategory": sysCategory
    ]
    let diaMetadata: [String: Any] = [
      HKMetadataKeyWasUserEntered: true,
      "MedDayFlowBpComponent": "diastolic",
      "MedDayFlowBpCategory": diaCategory
    ]
    let corrMetadata: [String: Any] = [
      HKMetadataKeyWasUserEntered: true,
      "MedDayFlowSystolicCategory": sysCategory,
      "MedDayFlowDiastolicCategory": diaCategory
    ]
    let sysSample = HKQuantitySample(
      type: sysType,
      quantity: HKQuantity(unit: mmHg, doubleValue: systolic),
      start: date,
      end: date,
      metadata: sysMetadata
    )
    let diaSample = HKQuantitySample(
      type: diaType,
      quantity: HKQuantity(unit: mmHg, doubleValue: diastolic),
      start: date,
      end: date,
      metadata: diaMetadata
    )
    let correlation = HKCorrelation(
      type: bpType,
      start: date,
      end: date,
      objects: [sysSample, diaSample],
      metadata: corrMetadata
    )
    healthStore.save(correlation) { success, _ in
      completion(success)
    }
  }

  private func normalizeWatchSourceName(_ rawName: String?) -> String? {
    guard let raw = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    let lower = raw.lowercased()
    if lower.contains("apple watch") || lower == "watch" {
      return "Apple Watch"
    }
    if lower.contains("co-fit") || lower.contains("cofit") || lower.contains("codingiot") {
      return "CO-FIT"
    }
    if lower.contains("da fit") || lower.contains("dafit") || lower.contains("crrepa") {
      return "Da Fit"
    }
    if lower.contains("fitcloud") {
      return "FitCloudPro"
    }
    if lower.contains("gloryfit") || lower.contains("glory fit") {
      return "GloryFit"
    }
    if lower.contains("veryfit") || lower.contains("very fit") {
      return "VeryFit"
    }
    if lower.contains("hband") || lower.contains("h band") {
      return "H Band"
    }
    if lower.contains("zepp") || lower.contains("amazfit") || lower.contains("huami") {
      return "Amazfit / Zepp"
    }
    if lower.contains("shealth") || lower.contains("samsung") || lower.contains("galaxy watch") {
      return "Samsung Galaxy Watch"
    }
    if lower.contains("wear") || lower.contains("pixel watch") || lower.contains("google fit") {
      return "Wear OS"
    }
    if lower.contains("xiaomi") || lower.contains("mi fitness") || lower.contains("mifit") {
      return "Xiaomi Mi Fitness"
    }
    if lower.contains("huawei") {
      return "Huawei Health"
    }
    if lower.contains("garmin") {
      return "Garmin Connect"
    }
    if lower.contains("fitbit") {
      return "Fitbit"
    }
    if lower.contains("withings") {
      return "Withings"
    }
    return raw
  }

  private func fetchHealthKitVitalsSummary(
    wakingDayStart: Date? = nil,
    completion: @escaping ([String: Any]) -> Void
  ) {
    let calendar = Calendar.current
    let now = Date()
    let startOfDay: Date
    if let wakingDayStart = wakingDayStart {
      startOfDay = wakingDayStart
    } else {
      let todayFourAm = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: now) ?? calendar.startOfDay(for: now)
      startOfDay = now < todayFourAm
        ? (calendar.date(byAdding: .day, value: -1, to: todayFourAm) ?? calendar.startOfDay(for: now))
        : todayFourAm
    }
    let group = DispatchGroup()
    let vitalsSyncQueue = DispatchQueue(label: "com.dartnexuslab.meddayflow.vitals.sync")

    var steps = 0
    var activeCalories = 0.0
    var latestHr: Double?
    var minHr: Double?
    var maxHr: Double?
    var restingHr: Double?
    var hrvMs: Double?
    var hrvTimestampIso: String?
    var hrvSource: String?
    var systolicBp: Int?
    var systolicTimestampMs: Int64?
    var systolicSource: String?
    var diastolicBp: Int?
    var diastolicTimestampMs: Int64?
    var diastolicSource: String?
    var bpTimestampMs: Int64?
    var spo2Percent: Double?
    var sleepHours: Double?
    var detectedSources: [String] = []
    var capabilities = Set<String>()

    func recordSource(_ sample: HKSample?) {
      guard let sample = sample else { return }
      if let mainBundleId = Bundle.main.bundleIdentifier,
         sample.sourceRevision.source.bundleIdentifier == mainBundleId {
        return
      }
      if let normalized = normalizeWatchSourceName(sample.sourceRevision.source.name) {
        vitalsSyncQueue.async {
          detectedSources.append(normalized)
        }
      }
    }

    // 1. Steps today (circadian waking day)
    if let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) {
      let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)
      group.enter()
      let statsQuery = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
        if let sum = stats?.sumQuantity() {
          let val = Int(sum.doubleValue(for: HKUnit.count()))
          vitalsSyncQueue.async {
            steps = val
            if val > 0 { capabilities.insert("steps") }
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(statsQuery)

      group.enter()
      let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
      let sourceQuery = HKSampleQuery(sampleType: stepType, predicate: predicate, limit: 1, sortDescriptors: sort) { _, samples, _ in
        if let first = samples?.first {
          recordSource(first)
          vitalsSyncQueue.async {
            capabilities.insert("steps")
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(sourceQuery)
    }

    // 2. Active Energy today (circadian waking day)
    if let calType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
      let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)
      group.enter()
      let calQuery = HKStatisticsQuery(quantityType: calType, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
        if let sum = stats?.sumQuantity() {
          let val = sum.doubleValue(for: HKUnit.kilocalorie())
          vitalsSyncQueue.async {
            activeCalories = val
            if val > 0 { capabilities.insert("activeCalories") }
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(calQuery)
    }

    // 3. Heart Rate today (latest + min/max)
    if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
      let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)
      let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
      group.enter()
      let hrQuery = HKSampleQuery(sampleType: hrType, predicate: predicate, limit: 200, sortDescriptors: sort) { _, samples, _ in
        if let qSamples = samples as? [HKQuantitySample], !qSamples.isEmpty {
          let unit = HKUnit.count().unitDivided(by: HKUnit.minute())
          let values = qSamples.map { $0.quantity.doubleValue(for: unit) }
          recordSource(qSamples.first)
          vitalsSyncQueue.async {
            latestHr = values.first
            minHr = values.min()
            maxHr = values.max()
            capabilities.insert("heartRate")
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(hrQuery)
    }

    // 4. Resting Heart Rate (last 7 days)
    if let rhrType = HKQuantityType.quantityType(forIdentifier: .restingHeartRate),
       let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) {
      let predicate = HKQuery.predicateForSamples(withStart: weekAgo, end: now, options: .strictStartDate)
      let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
      group.enter()
      let rhrQuery = HKSampleQuery(sampleType: rhrType, predicate: predicate, limit: 1, sortDescriptors: sort) { _, samples, _ in
        if let sample = samples?.first as? HKQuantitySample {
          let unit = HKUnit.count().unitDivided(by: HKUnit.minute())
          recordSource(sample)
          vitalsSyncQueue.async {
            restingHr = sample.quantity.doubleValue(for: unit)
            capabilities.insert("restingHeartRate")
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(rhrQuery)
    }

    // 4b. Heart Rate Variability (SDNN in ms, waking-day window, read-only)
    if let hrvType = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN) {
      let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)
      let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
      let mainBundleId = Bundle.main.bundleIdentifier
      group.enter()
      let hrvQuery = HKSampleQuery(sampleType: hrvType, predicate: predicate, limit: 1, sortDescriptors: sort) { [weak self] _, samples, _ in
        if let sample = samples?.first as? HKQuantitySample {
          let ms = sample.quantity.doubleValue(for: HKUnit.secondUnit(with: .milli))
          recordSource(sample)
          let srcName = (mainBundleId != nil && sample.sourceRevision.source.bundleIdentifier == mainBundleId)
            ? nil
            : self?.normalizeWatchSourceName(sample.sourceRevision.source.name)
          let iso = ISO8601DateFormatter().string(from: sample.endDate)
          vitalsSyncQueue.async {
            hrvMs = ms
            hrvTimestampIso = iso
            hrvSource = srcName
            capabilities.insert("hrv")
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(hrvQuery)
    }

    // 5. Blood Pressure Correlation (with separate-sample fallback for CO-FIT / Da Fit)
    if let bpType = HKCorrelationType.correlationType(forIdentifier: .bloodPressure),
       let sysType = HKQuantityType.quantityType(forIdentifier: .bloodPressureSystolic),
       let diaType = HKQuantityType.quantityType(forIdentifier: .bloodPressureDiastolic),
       let monthAgo = calendar.date(byAdding: .day, value: -30, to: now) {
      let predicate = HKQuery.predicateForSamples(withStart: monthAgo, end: now, options: .strictStartDate)
      let mainBundleId = Bundle.main.bundleIdentifier
      group.enter()
      let bpQuery = HKCorrelationQuery(type: bpType, predicate: predicate, samplePredicates: nil) { [weak self] _, correlations, _ in
        let mmHg = HKUnit.millimeterOfMercury()
        if let latest = correlations?.sorted(by: { $0.endDate > $1.endDate }).first,
           let sysSample = latest.objects(for: sysType).first as? HKQuantitySample,
           let diaSample = latest.objects(for: diaType).first as? HKQuantitySample {
          let s = sysSample.quantity.doubleValue(for: mmHg)
          let d = diaSample.quantity.doubleValue(for: mmHg)
          recordSource(latest)
          let sysSrc = (mainBundleId != nil && sysSample.sourceRevision.source.bundleIdentifier == mainBundleId)
            ? "Manual Entry"
            : (self?.normalizeWatchSourceName(sysSample.sourceRevision.source.name) ?? "Phone / Manual")
          let diaSrc = (mainBundleId != nil && diaSample.sourceRevision.source.bundleIdentifier == mainBundleId)
            ? "Manual Entry"
            : (self?.normalizeWatchSourceName(diaSample.sourceRevision.source.name) ?? "Phone / Manual")
          vitalsSyncQueue.async {
            systolicBp = Int(round(s))
            systolicTimestampMs = Int64(sysSample.endDate.timeIntervalSince1970 * 1000.0)
            systolicSource = sysSrc
            diastolicBp = Int(round(d))
            diastolicTimestampMs = Int64(diaSample.endDate.timeIntervalSince1970 * 1000.0)
            diastolicSource = diaSrc
            bpTimestampMs = Int64(latest.endDate.timeIntervalSince1970 * 1000.0)
            capabilities.insert("bloodPressure")
            group.leave()
          }
          return
        }

        // Fallback: query separate systolic & diastolic HKQuantitySamples (pair within 60s, or return whichever exists)
        guard let self = self else {
          group.leave()
          return
        }
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
        let subGroup = DispatchGroup()
        var latestSys: HKQuantitySample?
        var latestDia: HKQuantitySample?

        subGroup.enter()
        let sysQuery = HKSampleQuery(sampleType: sysType, predicate: predicate, limit: 1, sortDescriptors: sort) { _, samples, _ in
          latestSys = samples?.first as? HKQuantitySample
          subGroup.leave()
        }
        self.healthStore.execute(sysQuery)

        subGroup.enter()
        let diaQuery = HKSampleQuery(sampleType: diaType, predicate: predicate, limit: 1, sortDescriptors: sort) { _, samples, _ in
          latestDia = samples?.first as? HKQuantitySample
          subGroup.leave()
        }
        self.healthStore.execute(diaQuery)

        subGroup.notify(queue: vitalsSyncQueue) {
          if let sysSample = latestSys {
            let s = sysSample.quantity.doubleValue(for: mmHg)
            recordSource(sysSample)
            systolicBp = Int(round(s))
            systolicTimestampMs = Int64(sysSample.endDate.timeIntervalSince1970 * 1000.0)
            systolicSource = (mainBundleId != nil && sysSample.sourceRevision.source.bundleIdentifier == mainBundleId)
              ? "Manual Entry"
              : (self.normalizeWatchSourceName(sysSample.sourceRevision.source.name) ?? "Phone / Manual")
          }
          if let diaSample = latestDia {
            let d = diaSample.quantity.doubleValue(for: mmHg)
            recordSource(diaSample)
            diastolicBp = Int(round(d))
            diastolicTimestampMs = Int64(diaSample.endDate.timeIntervalSince1970 * 1000.0)
            diastolicSource = (mainBundleId != nil && diaSample.sourceRevision.source.bundleIdentifier == mainBundleId)
              ? "Manual Entry"
              : (self.normalizeWatchSourceName(diaSample.sourceRevision.source.name) ?? "Phone / Manual")
          }
          if let sysSample = latestSys,
             let diaSample = latestDia,
             abs(sysSample.endDate.timeIntervalSince(diaSample.endDate)) <= 60.0 {
            bpTimestampMs = Int64(max(sysSample.endDate, diaSample.endDate).timeIntervalSince1970 * 1000.0)
            capabilities.insert("bloodPressure")
          } else if let sysSample = latestSys {
            bpTimestampMs = Int64(sysSample.endDate.timeIntervalSince1970 * 1000.0)
            capabilities.insert("bloodPressure")
          } else if let diaSample = latestDia {
            bpTimestampMs = Int64(diaSample.endDate.timeIntervalSince1970 * 1000.0)
            capabilities.insert("bloodPressure")
          }
          group.leave()
        }
      }
      healthStore.execute(bpQuery)
    }

    // 6. Blood Oxygen SpO2 (last 7 days)
    if let spo2Type = HKQuantityType.quantityType(forIdentifier: .oxygenSaturation),
       let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) {
      let predicate = HKQuery.predicateForSamples(withStart: weekAgo, end: now, options: .strictStartDate)
      let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
      group.enter()
      let spo2Query = HKSampleQuery(sampleType: spo2Type, predicate: predicate, limit: 1, sortDescriptors: sort) { _, samples, _ in
        if let sample = samples?.first as? HKQuantitySample {
          let pct = sample.quantity.doubleValue(for: HKUnit.percent()) * 100.0
          recordSource(sample)
          vitalsSyncQueue.async {
            spo2Percent = pct
            capabilities.insert("spo2")
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(spo2Query)
    }

    // 7. Sleep Analysis (last 24h)
    if let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis),
       let yesterday = calendar.date(byAdding: .hour, value: -24, to: now) {
      let predicate = HKQuery.predicateForSamples(withStart: yesterday, end: now, options: .strictStartDate)
      group.enter()
      let sleepQuery = HKSampleQuery(sampleType: sleepType, predicate: predicate, limit: 100, sortDescriptors: nil) { _, samples, _ in
        if let catSamples = samples as? [HKCategorySample], !catSamples.isEmpty {
          var totalSeconds = 0.0
          for s in catSamples {
            let isAsleep: Bool
            if #available(iOS 16.0, *) {
              isAsleep = s.value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
                || s.value == HKCategoryValueSleepAnalysis.asleepCore.rawValue
                || s.value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue
                || s.value == HKCategoryValueSleepAnalysis.asleepREM.rawValue
            } else {
              isAsleep = s.value == HKCategoryValueSleepAnalysis.asleep.rawValue
            }
            if isAsleep {
              totalSeconds += s.endDate.timeIntervalSince(s.startDate)
            }
          }
          if totalSeconds > 0 {
            recordSource(catSamples.first)
            vitalsSyncQueue.async {
              sleepHours = totalSeconds / 3600.0
              capabilities.insert("sleep")
              group.leave()
            }
          } else {
            group.leave()
          }
        } else {
          group.leave()
        }
      }
      healthStore.execute(sleepQuery)
    }

    group.notify(queue: vitalsSyncQueue) {
      let knownWatchLabels: Set<String> = [
        "Apple Watch", "CO-FIT", "Da Fit", "FitCloudPro", "GloryFit",
        "VeryFit", "H Band", "Amazfit / Zepp", "Samsung Galaxy Watch",
        "Wear OS", "Xiaomi Mi Fitness", "Huawei Health", "Garmin Connect",
        "Fitbit", "Withings"
      ]
      let preferredSource = detectedSources.first(where: { knownWatchLabels.contains($0) })
        ?? detectedSources.first(where: { !$0.lowercased().contains("iphone") })
        ?? detectedSources.first
        ?? "Phone / Manual"

      var payload: [String: Any] = [
        "connectedSourceName": preferredSource,
        "supportedCapabilities": Array(capabilities).sorted(),
        "steps": steps,
        "activeCalories": activeCalories,
        "lastUpdatedMs": Int64(Date().timeIntervalSince1970 * 1000.0)
      ]
      if let latestHr = latestHr { payload["latestHeartRate"] = latestHr }
      if let restingHr = restingHr { payload["restingHeartRate"] = restingHr }
      if let minHr = minHr { payload["minHeartRate"] = minHr }
      if let maxHr = maxHr { payload["maxHeartRate"] = maxHr }
      if let hrvMs = hrvMs { payload["hrvMs"] = hrvMs }
      if let hrvTimestampIso = hrvTimestampIso { payload["hrvTimestamp"] = hrvTimestampIso }
      if let hrvSource = hrvSource { payload["hrvSource"] = hrvSource }
      if let systolicBp = systolicBp { payload["systolicBp"] = systolicBp }
      if let systolicTimestampMs = systolicTimestampMs { payload["systolicTimestamp"] = systolicTimestampMs }
      if let systolicSource = systolicSource { payload["systolicSource"] = systolicSource }
      if let diastolicBp = diastolicBp { payload["diastolicBp"] = diastolicBp }
      if let diastolicTimestampMs = diastolicTimestampMs { payload["diastolicTimestamp"] = diastolicTimestampMs }
      if let diastolicSource = diastolicSource { payload["diastolicSource"] = diastolicSource }
      if let bpTimestampMs = bpTimestampMs { payload["bpTimestampMs"] = bpTimestampMs }
      if let spo2Percent = spo2Percent { payload["spo2Percent"] = spo2Percent }
      if let sleepHours = sleepHours { payload["sleepHours"] = sleepHours }
      DispatchQueue.main.async {
        completion(payload)
      }
    }
  }
  #endif

}