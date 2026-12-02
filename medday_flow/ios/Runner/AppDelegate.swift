import Flutter
import UIKit
import UserNotifications
import LocalAuthentication
import Network

@main
@objc class AppDelegate: FlutterAppDelegate {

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

    UNUserNotificationCenter.current().setNotificationCategories([alarmCategory])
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
      } else {
        result(FlutterMethodNotImplemented)
      }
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

      AppDelegate.workerQueue.async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "DAILY_PLANNER_ALARM"
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .timeSensitive
        }
        content.userInfo = [
          "id": NSNumber(value: id),
          "title": title,
          "body": body,
          "payload": payload,
          "timeInMillis": NSNumber(value: timeInMillis)
        ]

        let trigger: UNNotificationTrigger?
        if timeInMillis > 0 {
          let targetDate = Date(timeIntervalSince1970: Double(timeInMillis) / 1000.0)
          let timeInterval = targetDate.timeIntervalSinceNow
          if timeInterval > 1.0 {
            let calendar = Calendar.current
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: targetDate)
            trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
          } else {
            trigger = nil
          }
        } else {
          trigger = nil
        }

        let request = UNNotificationRequest(identifier: "alarm_\(id)", content: content, trigger: trigger)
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

      AppDelegate.workerQueue.async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "DAILY_PLANNER_ALARM"
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .timeSensitive
        }
        content.userInfo = [
          "id": NSNumber(value: id),
          "title": title,
          "body": body,
          "payload": payload
        ]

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

        group.leave()
      }

      // 3. Coordinate completion on concurrent worker pool
      group.notify(queue: AppDelegate.workerQueue) {
        if #available(iOS 16.0, *) {
          MedDayAppShortcuts.updateAppShortcutParameters()
        }
      }

    case "drainPendingSiriActions", "drainPendingSiriLogs":
      let defaults = UserDefaults.standard
      var allActions: [[String: Any]] = []

      if let actions = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] {
        allActions.append(contentsOf: actions)
        defaults.removeObject(forKey: "siri_pending_actions")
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

    default:
      result(FlutterMethodNotImplemented)
    }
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

}