import AppIntents
import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

private let medDayAppGroupId = "group.com.dartnexuslab.meddayflow"

struct MedDayWidgetSnapshot {
  let dueNextId: String?
  let dueNextName: String
  let dueNextDosage: String
  let dueNextTime: String
  let dueNextColorHex: String
  let dueNextShape: String
  let remainingCount: Int
  let takenCount: Int
  let totalCount: Int
  let adherenceRate: Double
  let maskWidgetMedNames: Bool

  static func load() -> MedDayWidgetSnapshot {
    let defaults = UserDefaults(suiteName: medDayAppGroupId) ?? UserDefaults.standard
    return MedDayWidgetSnapshot(
      dueNextId: defaults.string(forKey: "siri_due_next_id"),
      dueNextName: defaults.string(forKey: "siri_due_next_name") ?? "All Caught Up",
      dueNextDosage: defaults.string(forKey: "siri_due_next_dosage") ?? "",
      dueNextTime: defaults.string(forKey: "siri_due_next_time") ?? "",
      dueNextColorHex: defaults.string(forKey: "siri_due_next_color") ?? "#2563EB",
      dueNextShape: defaults.string(forKey: "siri_due_next_shape") ?? "capsule",
      remainingCount: defaults.integer(forKey: "siri_remaining_count"),
      takenCount: defaults.integer(forKey: "siri_taken_count"),
      totalCount: defaults.integer(forKey: "siri_total_count"),
      adherenceRate: defaults.double(forKey: "siri_adherence_rate"),
      maskWidgetMedNames: defaults.bool(forKey: "mask_widget_med_names")
    )
  }

  var lockScreenDisplayName: String {
    if dueNextId == nil { return "All Caught Up" }
    return maskWidgetMedNames ? "Scheduled Medication" : dueNextName
  }
}

@available(iOS 17.0, *)
struct CompleteTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Complete Task"
  static var description = IntentDescription("Marks a scheduled task completed from your widget.")

  @Parameter(title: "Task ID")
  var taskId: String

  init() {
    self.taskId = ""
  }

  init(taskId: String) {
    self.taskId = taskId
  }

  func perform() async throws -> some IntentResult {
    let defaults = UserDefaults(suiteName: medDayAppGroupId) ?? UserDefaults.standard
    if !taskId.isEmpty {
      var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
      pending.append([
        "actionType": "completeTask",
        "taskId": taskId,
        "timestamp": Date().timeIntervalSince1970 * 1000.0
      ])
      defaults.set(pending, forKey: "siri_pending_actions")
      WidgetCenter.shared.reloadAllTimelines()
    }
    return .result()
  }
}

struct WidgetTaskItem: Identifiable {
  let id: String
  let title: String
  let dueTimeFormatted: String
  let priority: String
}

struct MedDayTaskSnapshot {
  let tasks: [WidgetTaskItem]
  let completedCount: Int
  let totalCount: Int

  static func load() -> MedDayTaskSnapshot {
    let defaults = UserDefaults(suiteName: medDayAppGroupId) ?? UserDefaults.standard
    let completed = defaults.integer(forKey: "siri_completed_task_count")
    let total = defaults.integer(forKey: "siri_total_today_task_count")
    var parsed: [WidgetTaskItem] = []

    if let data = defaults.data(forKey: "siri_top_tasks"),
       let arr = try? JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] {
      for item in arr.prefix(4) {
        let id = item["id"] as? String ?? ""
        let title = item["title"] as? String ?? "Task"
        let due = item["dueTimeFormatted"] as? String ?? ""
        let prio = item["priority"] as? String ?? "normal"
        parsed.append(WidgetTaskItem(id: id, title: title, dueTimeFormatted: due, priority: prio))
      }
    }
    return MedDayTaskSnapshot(tasks: parsed, completedCount: completed, totalCount: total)
  }
}

struct MedDayTaskEntry: TimelineEntry {
  let date: Date
  let snapshot: MedDayTaskSnapshot
}

struct MedDayTaskProvider: TimelineProvider {
  func placeholder(in context: Context) -> MedDayTaskEntry {
    MedDayTaskEntry(
      date: Date(),
      snapshot: MedDayTaskSnapshot(
        tasks: [WidgetTaskItem(id: "t1", title: "Review Q4 slides", dueTimeFormatted: "2:30 PM", priority: "high")],
        completedCount: 2,
        totalCount: 5
      )
    )
  }

  func getSnapshot(in context: Context, completion: @escaping (MedDayTaskEntry) -> Void) {
    completion(MedDayTaskEntry(date: Date(), snapshot: MedDayTaskSnapshot.load()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<MedDayTaskEntry>) -> Void) {
    let entry = MedDayTaskEntry(date: Date(), snapshot: MedDayTaskSnapshot.load())
    let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
    completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
  }
}

struct MedDayTaskWidgetEntryView: View {
  var entry: MedDayTaskProvider.Entry
  @Environment(\.widgetFamily) var family

  var body: some View {
    let snap = entry.snapshot
    switch family {
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 2) {
        Text("Up Next Tasks")
          .font(.caption2.bold())
          .foregroundColor(.secondary)
        if let first = snap.tasks.first {
          Text(first.title)
            .font(.headline)
            .lineLimit(1)
          Text(first.dueTimeFormatted.isEmpty ? "\(snap.completedCount)/\(snap.totalCount) done" : first.dueTimeFormatted)
            .font(.caption2)
        } else {
          Text("All tasks completed")
            .font(.caption)
        }
      }

    default:
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("MedDay Tasks")
            .font(.caption.bold())
            .foregroundColor(.blue)
          Spacer()
          Text("\(snap.completedCount)/\(max(snap.totalCount, snap.completedCount))")
            .font(.caption2.bold())
            .foregroundColor(.secondary)
        }

        if snap.tasks.isEmpty {
          Spacer()
          Text("All caught up for today!")
            .font(.caption)
            .foregroundColor(.secondary)
          Spacer()
        } else {
          ForEach(snap.tasks.prefix(family == .systemSmall ? 2 : 4)) { task in
            HStack(spacing: 6) {
              if #available(iOS 17.0, *), !task.id.isEmpty {
                Button(intent: CompleteTaskIntent(taskId: task.id)) {
                  Image(systemName: "circle")
                    .font(.caption)
                    .foregroundColor(.blue)
                }
                .buttonStyle(.plain)
              } else {
                Image(systemName: "circle")
                  .font(.caption)
                  .foregroundColor(.blue)
              }
              Text(task.title)
                .font(.caption)
                .lineLimit(1)
              Spacer(minLength: 0)
              if !task.dueTimeFormatted.isEmpty {
                Text(task.dueTimeFormatted)
                  .font(.caption2)
                  .foregroundColor(.secondary)
              }
            }
          }
        }
      }
      .padding(12)
    }
  }
}

struct MedDayTaskWidget: Widget {
  let kind: String = "MedDayTaskWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: MedDayTaskProvider()) { entry in
      if #available(iOS 17.0, *) {
        MedDayTaskWidgetEntryView(entry: entry)
          .containerBackground(.fill.tertiary, for: .widget)
      } else {
        MedDayTaskWidgetEntryView(entry: entry)
      }
    }
    .configurationDisplayName("MedDay Tasks")
    .description("View upcoming tasks and check them off from your Home or Lock Screen.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
  }
}

@available(iOS 17.0, *)
struct WidgetLogDoseIntent: AppIntent {
  static var title: LocalizedStringResource = "Take Scheduled Dose"
  static var description = IntentDescription("Logs the due-next medication dose from your widget.")

  @Parameter(title: "Medication ID")
  var medicationId: String

  @Parameter(title: "Action")
  var actionType: String

  init() {
    self.medicationId = ""
    self.actionType = "take"
  }

  init(medicationId: String, actionType: String = "take") {
    self.medicationId = medicationId
    self.actionType = actionType
  }

  func perform() async throws -> some IntentResult {
    let defaults = UserDefaults(suiteName: medDayAppGroupId) ?? UserDefaults.standard
    if !medicationId.isEmpty {
      var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
      pending.append([
        "actionType": actionType,
        "medicationId": medicationId,
        "timestamp": Date().timeIntervalSince1970 * 1000.0
      ])
      defaults.set(pending, forKey: "siri_pending_actions")
      WidgetCenter.shared.reloadAllTimelines()
    }
    return .result()
  }
}

struct MedDayTimelineEntry: TimelineEntry {
  let date: Date
  let snapshot: MedDayWidgetSnapshot
}

struct MedDayTimelineProvider: TimelineProvider {
  func placeholder(in context: Context) -> MedDayTimelineEntry {
    MedDayTimelineEntry(
      date: Date(),
      snapshot: MedDayWidgetSnapshot(
        dueNextId: "demo",
        dueNextName: "Atorvastatin",
        dueNextDosage: "20 mg",
        dueNextTime: "9:00 PM",
        dueNextColorHex: "#2563EB",
        dueNextShape: "oval",
        remainingCount: 2,
        takenCount: 3,
        totalCount: 5,
        adherenceRate: 0.6,
        maskWidgetMedNames: false
      )
    )
  }

  func getSnapshot(in context: Context, completion: @escaping (MedDayTimelineEntry) -> Void) {
    completion(MedDayTimelineEntry(date: Date(), snapshot: MedDayWidgetSnapshot.load()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<MedDayTimelineEntry>) -> Void) {
    let entry = MedDayTimelineEntry(date: Date(), snapshot: MedDayWidgetSnapshot.load())
    let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
    completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
  }
}

struct MedDayWidgetEntryView: View {
  var entry: MedDayTimelineProvider.Entry
  @Environment(\.widgetFamily) var family

  var body: some View {
    let snap = entry.snapshot
    switch family {
    case .accessoryCircular:
      Gauge(value: min(max(snap.adherenceRate, 0.0), 1.0)) {
        Image(systemName: "pills.fill")
      } currentValueLabel: {
        Text("\(Int((snap.adherenceRate * 100).rounded()))%")
          .font(.caption2.bold())
      }
      .gaugeStyle(.accessoryCircular)

    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 2) {
        Text(snap.lockScreenDisplayName)
          .font(.headline)
          .lineLimit(1)
        if !snap.dueNextDosage.isEmpty && !snap.maskWidgetMedNames {
          Text("\(snap.dueNextDosage) • \(snap.dueNextTime)")
            .font(.caption)
            .lineLimit(1)
        } else {
          Text("\(snap.remainingCount) remaining • \(snap.dueNextTime)")
            .font(.caption)
            .lineLimit(1)
        }
      }

    default:
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Circle()
            .fill(colorFromHex(snap.dueNextColorHex))
            .frame(width: 12, height: 12)
          Text(snap.dueNextId == nil ? "Daily Schedule" : "Due Next")
            .font(.caption.bold())
            .foregroundColor(.secondary)
          Spacer()
          Text("\(snap.takenCount)/\(max(snap.totalCount, snap.takenCount))")
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.blue.opacity(0.14))
            .clipShape(Capsule())
        }

        Text(snap.dueNextName)
          .font(.headline)
          .lineLimit(1)

        if !snap.dueNextDosage.isEmpty || !snap.dueNextTime.isEmpty {
          Text("\(snap.dueNextDosage) \(snap.dueNextTime.isEmpty ? "" : "• \(snap.dueNextTime)")")
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 0)

        if #available(iOS 17.0, *), let medId = snap.dueNextId, !medId.isEmpty {
          Button(intent: WidgetLogDoseIntent(medicationId: medId, actionType: "take")) {
            Label("Take", systemImage: "checkmark.circle.fill")
              .font(.caption.bold())
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .tint(.green)
        } else {
          ProgressView(value: min(max(snap.adherenceRate, 0.0), 1.0))
            .tint(.blue)
        }
      }
      .padding(12)
    }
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

struct MedDayHomeWidget: Widget {
  let kind: String = "MedDayHomeWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: MedDayTimelineProvider()) { entry in
      if #available(iOS 17.0, *) {
        MedDayWidgetEntryView(entry: entry)
          .containerBackground(.fill.tertiary, for: .widget)
      } else {
        MedDayWidgetEntryView(entry: entry)
      }
    }
    .configurationDisplayName("MedDay Flow Next Dose")
    .description("View your next scheduled dose, adherence ring, and log directly.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
  }
}

#if canImport(ActivityKit)
@available(iOS 16.2, *)
struct MedDayLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: MedDayDoseAttributes.self) { context in
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(context.state.maskOnLockScreen ? "Scheduled Medication" : context.state.medicationName)
            .font(.headline)
          Text("\(context.state.dosage) • Due \(context.state.dueDate, style: .relative)")
            .font(.caption)
            .foregroundColor(.secondary)
        }
        Spacer()
        if #available(iOS 17.0, *) {
          HStack(spacing: 6) {
            Button(intent: WidgetLogDoseIntent(medicationId: context.attributes.medicationId, actionType: "take")) {
              Text("Take")
                .font(.caption.bold())
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
          }
        }
      }
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label(
            context.state.maskOnLockScreen ? "Dose Due" : context.state.medicationName,
            systemImage: "pills.fill"
          )
          .font(.caption.bold())
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.state.dueDate, style: .timer)
            .font(.caption.monospacedDigit())
        }
        DynamicIslandExpandedRegion(.bottom) {
          if #available(iOS 17.0, *) {
            HStack {
              Button(intent: WidgetLogDoseIntent(medicationId: context.attributes.medicationId, actionType: "take")) {
                Label("Take", systemImage: "checkmark")
              }
              .buttonStyle(.borderedProminent)
              .tint(.green)
              Button(intent: WidgetLogDoseIntent(medicationId: context.attributes.medicationId, actionType: "snooze")) {
                Label("Snooze 15m", systemImage: "clock")
              }
              .buttonStyle(.bordered)
            }
          }
        }
      } compactLeading: {
        Image(systemName: "pills.fill")
          .foregroundColor(.blue)
      } compactTrailing: {
        Text(context.state.dueDate, style: .timer)
          .font(.caption2.monospacedDigit())
      } minimal: {
        Image(systemName: "pills.fill")
      }
    }
  }
}
@available(iOS 16.2, *)
struct MedDayTaskFocusLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: MedDayTaskFocusAttributes.self) { context in
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Focus Sprint")
            .font(.caption2.bold())
            .foregroundColor(.blue)
          Text(context.state.taskTitle)
            .font(.headline)
            .lineLimit(1)
        }
        Spacer()
        Text(context.state.endTime, style: .timer)
          .font(.title3.monospacedDigit().bold())
      }
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label(context.state.taskTitle, systemImage: "timer")
            .font(.caption.bold())
            .lineLimit(1)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.state.endTime, style: .timer)
            .font(.caption.monospacedDigit())
        }
        DynamicIslandExpandedRegion(.bottom) {
          if #available(iOS 17.0, *) {
            HStack {
              Button(intent: CompleteTaskIntent(taskId: context.attributes.taskId)) {
                Label("Done", systemImage: "checkmark")
              }
              .buttonStyle(.borderedProminent)
              .tint(.green)
            }
          }
        }
      } compactLeading: {
        Image(systemName: "timer")
          .foregroundColor(.blue)
      } compactTrailing: {
        Text(context.state.endTime, style: .timer)
          .font(.caption2.monospacedDigit())
      } minimal: {
        Image(systemName: "timer")
      }
    }
  }
}
#endif

@main
struct MedDayWidgetBundle: WidgetBundle {
  var body: some Widget {
    MedDayHomeWidget()
    MedDayTaskWidget()
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      MedDayLiveActivityWidget()
      MedDayTaskFocusLiveActivityWidget()
    }
    #endif
  }
}
