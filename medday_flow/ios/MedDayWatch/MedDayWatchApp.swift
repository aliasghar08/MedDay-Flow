import Combine
import SwiftUI
import WatchConnectivity

final class WatchSnapshotStore: NSObject, ObservableObject, WCSessionDelegate {
  static let shared = WatchSnapshotStore()

  @Published var dueNextId: String?
  @Published var dueNextName: String = "All Caught Up"
  @Published var dueNextDosage: String = ""
  @Published var dueNextTime: String = ""
  @Published var dueNextColorHex: String = "#2563EB"
  @Published var remainingCount: Int = 0
  @Published var takenCount: Int = 0
  @Published var totalCount: Int = 0
  @Published var medications: [[String: Any]] = []

  // Vitals snapshot fields
  @Published var steps: Int = 0
  @Published var latestHeartRate: Int?
  @Published var systolicBp: Int?
  @Published var diastolicBp: Int?
  @Published var lastQuickLogStatus: String?

  private override init() {
    super.init()
    if WCSession.isSupported() {
      let session = WCSession.default
      session.delegate = self
      session.activate()
    }
  }

  func sendAction(medicationId: String, actionType: String) {
    guard WCSession.isSupported() else { return }
    let payload: [String: Any] = [
      "actionType": actionType,
      "medicationId": medicationId,
      "timestamp": Date().timeIntervalSince1970 * 1000.0
    ]
    WCSession.default.transferUserInfo(payload)
  }

  func sendQuickVitalCheckIn(vitalType: String, bpm: Int? = nil, systolic: Int? = nil, diastolic: Int? = nil) {
    guard WCSession.isSupported() else { return }
    var payload: [String: Any] = [
      "vitalType": vitalType,
      "timestamp": Date().timeIntervalSince1970 * 1000.0
    ]
    if let bpm = bpm {
      payload["bpm"] = bpm
      DispatchQueue.main.async {
        self.latestHeartRate = bpm
        self.lastQuickLogStatus = "Logged \(bpm) BPM"
      }
    }
    if let systolic = systolic, let diastolic = diastolic {
      payload["systolic"] = systolic
      payload["diastolic"] = diastolic
      DispatchQueue.main.async {
        self.systolicBp = systolic
        self.diastolicBp = diastolic
        self.lastQuickLogStatus = "Logged \(systolic)/\(diastolic)"
      }
    }
    WCSession.default.transferUserInfo(payload)
  }

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    applyContext(session.receivedApplicationContext)
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    applyContext(applicationContext)
  }

  private func applyContext(_ ctx: [String: Any]) {
    guard !ctx.isEmpty else { return }
    DispatchQueue.main.async {
      self.dueNextId = ctx["dueNextId"] as? String
      self.dueNextName = ctx["dueNextName"] as? String ?? "All Caught Up"
      self.dueNextDosage = ctx["dueNextDosage"] as? String ?? ""
      self.dueNextTime = ctx["dueNextTime"] as? String ?? ""
      self.dueNextColorHex = ctx["dueNextColorHex"] as? String ?? "#2563EB"
      self.remainingCount = ctx["remainingCount"] as? Int ?? 0
      self.takenCount = ctx["takenCount"] as? Int ?? 0
      self.totalCount = ctx["totalCount"] as? Int ?? 0
      self.medications = ctx["medications"] as? [[String: Any]] ?? []
      if let steps = ctx["steps"] as? Int { self.steps = steps }
      if let hr = ctx["latestHeartRate"] as? Int { self.latestHeartRate = hr }
      if let sys = ctx["systolicBp"] as? Int { self.systolicBp = sys }
      if let dia = ctx["diastolicBp"] as? Int { self.diastolicBp = dia }
    }
  }
}

/// Crown-free horizontal paged Watch UI with oversized 48pt+ tap targets.
struct WatchScheduleView: View {
  @ObservedObject var store = WatchSnapshotStore.shared
  @State private var selectedPage = 0
  @State private var quickHr = 72
  @State private var quickSys = 120
  @State private var quickDia = 80

  var body: some View {
    TabView(selection: $selectedPage) {
      nextDosePage
        .tag(0)
      todaysVitalsPage
        .tag(1)
      quickLogVitalsPage
        .tag(2)
    }
    .tabViewStyle(.page)
  }

  private var nextDosePage: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        Circle()
          .fill(colorFromHex(store.dueNextColorHex))
          .frame(width: 10, height: 10)
        Text("Next Dose (\(store.takenCount)/\(store.totalCount))")
          .font(.caption2)
          .foregroundColor(.secondary)
      }

      Text(store.dueNextName)
        .font(.headline)
        .multilineTextAlignment(.center)
        .lineLimit(2)

      if !store.dueNextDosage.isEmpty || !store.dueNextTime.isEmpty {
        Text("\(store.dueNextDosage) • \(store.dueNextTime)")
          .font(.caption2)
          .foregroundColor(.secondary)
          .lineLimit(1)
      }

      if let medId = store.dueNextId, !medId.isEmpty {
        Button {
          store.sendAction(medicationId: medId, actionType: "take")
        } label: {
          Text("Take Dose")
            .font(.footnote.bold())
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)

        Button {
          store.sendAction(medicationId: medId, actionType: "snooze")
        } label: {
          Text("Snooze 15m")
            .font(.caption.bold())
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
      } else {
        Image(systemName: "checkmark.seal.fill")
          .font(.title2)
          .foregroundColor(.green)
          .padding(.top, 4)
      }
    }
    .padding(.horizontal, 8)
  }

  private var todaysVitalsPage: some View {
    VStack(spacing: 8) {
      Text("Today's Vitals")
        .font(.caption.bold())
        .foregroundColor(.cyan)

      VStack(spacing: 6) {
        vitalRow(title: "Steps", value: "\(store.steps)")
        vitalRow(
          title: "Heart Rate",
          value: store.latestHeartRate != nil ? "\(store.latestHeartRate!) BPM" : "-- BPM"
        )
        vitalRow(
          title: "Blood Pressure",
          value: (store.systolicBp != nil && store.diastolicBp != nil)
            ? "\(store.systolicBp!)/\(store.diastolicBp!)"
            : "--/--"
        )
      }
    }
    .padding(.horizontal, 8)
  }

  private var quickLogVitalsPage: some View {
    VStack(spacing: 8) {
      Text("Quick Log")
        .font(.caption.bold())
        .foregroundColor(.pink)

      Button {
        store.sendQuickVitalCheckIn(vitalType: "heartRate", bpm: quickHr)
      } label: {
        Text("Log HR \(quickHr) BPM")
          .font(.caption.bold())
          .frame(maxWidth: .infinity, minHeight: 48)
      }
      .buttonStyle(.borderedProminent)
      .tint(.pink)

      Button {
        store.sendQuickVitalCheckIn(vitalType: "bloodPressure", systolic: quickSys, diastolic: quickDia)
      } label: {
        Text("Log BP \(quickSys)/\(quickDia)")
          .font(.caption.bold())
          .frame(maxWidth: .infinity, minHeight: 48)
      }
      .buttonStyle(.borderedProminent)
      .tint(.blue)

      if let status = store.lastQuickLogStatus {
        Text(status)
          .font(.caption2)
          .foregroundColor(.green)
      }
    }
    .padding(.horizontal, 8)
  }

  private func vitalRow(title: String, value: String) -> some View {
    HStack {
      Text(title)
        .font(.caption2)
        .foregroundColor(.secondary)
      Spacer()
      Text(value)
        .font(.footnote.bold())
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .background(Color.white.opacity(0.08))
    .cornerRadius(8)
  }

  private func colorFromHex(_ hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var int: UInt64 = 0
    Scanner(string: cleaned).scanHexInt64(&int)
    let r = Double((int >> 16) & 0xFF) / 255.0
    let g = Double((int >> 8) & 0xFF) / 255.0
    let b = Double(int & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
  }
}

@main
struct MedDayWatchApp: App {
  var body: some Scene {
    WindowGroup {
      WatchScheduleView()
    }
  }
}
