import Foundation
import AppIntents
import SwiftUI
import CoreSpotlight
import UniformTypeIdentifiers

// MARK: - Dynamic Medication App Entity & Entity Query

@available(iOS 16.0, *)
struct MedDayMedicationEntity: AppEntity {
    static var defaultQuery = MedDayMedicationQuery()

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Medication"

    var id: String
    var name: String
    var dosage: String
    var instructions: String
    var colorHex: String
    var safetyNote: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(dosage)"
        )
    }
}

@available(iOS 16.0, *)
struct MedDayMedicationQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [MedDayMedicationEntity] {
        let all = loadAllMedications()
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [MedDayMedicationEntity] {
        return loadAllMedications()
    }

    func entities(matching string: String) async throws -> [MedDayMedicationEntity] {
        let all = loadAllMedications()
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return all }
        return all.filter {
            $0.name.lowercased().contains(query) ||
            $0.dosage.lowercased().contains(query)
        }
    }

    private func loadAllMedications() -> [MedDayMedicationEntity] {
        let defaults = UserDefaults.standard
        guard let list = defaults.array(forKey: "siri_active_medications") as? [[String: Any]] else {
            return []
        }
        return list.compactMap { dict in
            guard let id = dict["id"] as? String,
                  let name = dict["name"] as? String else { return nil }
            return MedDayMedicationEntity(
                id: id,
                name: name,
                dosage: dict["dosage"] as? String ?? "",
                instructions: dict["instructions"] as? String ?? "",
                colorHex: dict["colorHex"] as? String ?? "#2563EB",
                safetyNote: dict["safetyNote"] as? String ?? ""
            )
        }
    }
}

// MARK: - Action Enum for Dose Logging

@available(iOS 16.0, *)
enum DoseActionEnum: String, AppEnum {
    case take
    case skip

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dose Action"

    static var caseDisplayRepresentations: [DoseActionEnum: DisplayRepresentation] = [
        .take: "Log as Taken",
        .skip: "Skip Dose"
    ]
}

// MARK: - Intent 1: Log Specific Medication Intent (with Confirmation & SwiftUI Snippet)

@available(iOS 16.0, *)
struct LogSpecificMedicationIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Medication Dose"
    static var description = IntentDescription("Logs or skips a specific medication dose in MedDay Flow.")

    @Parameter(title: "Medication")
    var medication: MedDayMedicationEntity?

    @Parameter(title: "Action", default: DoseActionEnum.take)
    var action: DoseActionEnum

    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some ProvidesDialog & ShowsSnippetView {
        let defaults = UserDefaults.standard

        // Resolve medication target (passed entity, or fallback to Due Next)
        var targetId = medication?.id
        var targetName = medication?.name
        var targetDosage = medication?.dosage ?? ""
        var targetSafety = medication?.safetyNote ?? ""
        var targetColor = medication?.colorHex ?? "#2563EB"

        if targetId == nil || targetId!.isEmpty {
            targetId = defaults.string(forKey: "siri_due_next_id")
            targetName = defaults.string(forKey: "siri_due_next_name")
            targetDosage = defaults.string(forKey: "siri_due_next_dosage") ?? ""
            targetSafety = defaults.string(forKey: "siri_due_next_safety") ?? ""
            targetColor = defaults.string(forKey: "siri_due_next_color") ?? "#2563EB"
        }

        guard let medId = targetId, let medName = targetName, !medId.isEmpty else {
            let emptyDialog = IntentDialog(stringLiteral: "You have no active medications due right now in MedDay Flow.")
            return .result(
                dialog: emptyDialog,
                view: SiriDoseConfirmationView(
                    medicationName: "No Due Medications",
                    dosage: "",
                    actionText: "All Complete",
                    safetyWarning: nil,
                    colorHex: "#10B981",
                    adherenceRate: defaults.double(forKey: "siri_adherence_rate")
                )
            )
        }

        // Voice safety warning confirmation if clinical interaction or timing note exists
        if !targetSafety.isEmpty && action == .take {
            try await requestConfirmation(
                result: .result(
                    dialog: IntentDialog(stringLiteral: "Clinical safety note for \(medName): \(targetSafety). Would you still like to log this dose?")
                )
            )
        }

        let actionType = action == .skip ? "skip" : "take"
        let isLive = AppDelegate.shared?.logDoseActionViaMethodChannel(medicationId: medId, action: actionType) ?? false

        if !isLive {
            // Queue offline action in UserDefaults for reconciliation
            var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
            let newAction: [String: Any] = [
                "actionType": actionType,
                "medicationId": medId,
                "medicationName": medName,
                "timestamp": ISO8601DateFormatter().string(from: Date()),
                "source": "siri"
            ]
            pending.append(newAction)
            defaults.set(pending, forKey: "siri_pending_actions")

            let curRemaining = defaults.integer(forKey: "siri_remaining_count")
            if curRemaining > 0 {
                defaults.set(curRemaining - 1, forKey: "siri_remaining_count")
            }
        }

        let takenCount = defaults.integer(forKey: "siri_taken_count") + (action == .take ? 1 : 0)
        let totalCount = max(defaults.integer(forKey: "siri_total_count"), 1)
        defaults.set(takenCount, forKey: "siri_taken_count")
        let updatedAdherence = Double(takenCount) / Double(totalCount)
        defaults.set(updatedAdherence, forKey: "siri_adherence_rate")

        let spokenAction = action == .skip ? "Skipped" : "Logged"
        let dialog = IntentDialog(stringLiteral: "\(spokenAction) \(medName) in MedDay Flow.")

        return .result(
            dialog: dialog,
            view: SiriDoseConfirmationView(
                medicationName: medName,
                dosage: targetDosage,
                actionText: action == .skip ? "Skipped Dose" : "Logged as Taken",
                safetyWarning: targetSafety.isEmpty ? nil : targetSafety,
                colorHex: targetColor,
                adherenceRate: updatedAdherence
            )
        )
    }
}

// MARK: - Intent 2: Check Medication Schedule Status Intent (with SwiftUI Snippet)

@available(iOS 16.0, *)
struct CheckMedicationStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Check My Medication Schedule"
    static var description = IntentDescription("Displays today's remaining doses and adherence status in MedDay Flow.")

    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some ProvidesDialog & ShowsSnippetView {
        let defaults = UserDefaults.standard
        let remainingCount = defaults.integer(forKey: "siri_remaining_count")
        let dueNextName = defaults.string(forKey: "siri_due_next_name") ?? ""
        let dueNextDosage = defaults.string(forKey: "siri_due_next_dosage") ?? ""
        let dueNextTime = defaults.string(forKey: "siri_due_next_time") ?? ""
        let adherenceRate = defaults.double(forKey: "siri_adherence_rate")
        let dependentName = defaults.string(forKey: "siri_dependent_name")

        let spoken: String
        if !dueNextName.isEmpty && remainingCount > 0 {
            let depPrefix = (dependentName != nil && !dependentName!.isEmpty) ? "For \(dependentName!), " : ""
            let doseStr = dueNextDosage.isEmpty ? "" : " \(dueNextDosage)"
            let timeStr = dueNextTime.isEmpty ? "" : " at \(dueNextTime)"
            let pluralDose = remainingCount == 1 ? "1 dose remaining today" : "\(remainingCount) doses remaining today"
            spoken = "\(depPrefix)your next due dose is \(dueNextName)\(doseStr)\(timeStr). You have \(pluralDose)."
        } else {
            spoken = "All scheduled medications for today are complete."
        }

        return .result(
            dialog: IntentDialog(stringLiteral: spoken),
            view: SiriScheduleSummaryView(
                dueNextName: dueNextName.isEmpty ? "All Complete" : dueNextName,
                dueNextDosage: dueNextDosage,
                dueNextTime: dueNextTime,
                remainingCount: remainingCount,
                adherenceRate: adherenceRate,
                dependentName: dependentName
            )
        )
    }
}

// MARK: - Intent 3: Quick Add Routine Task Intent

@available(iOS 16.0, *)
struct QuickAddRoutineTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Task to MedDay Flow"
    static var description = IntentDescription("Adds a routine or to-do task to MedDay Flow.")

    @Parameter(title: "Task Title", default: "Routine Task")
    var title: String

    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some ProvidesDialog {
        let defaults = UserDefaults.standard
        let isLive = AppDelegate.shared?.addTaskViaMethodChannel(title: title) ?? false

        if !isLive {
            var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
            let newAction: [String: Any] = [
                "actionType": "addTask",
                "taskTitle": title,
                "timestamp": ISO8601DateFormatter().string(from: Date()),
                "source": "siri"
            ]
            pending.append(newAction)
            defaults.set(pending, forKey: "siri_pending_actions")
        }

        return .result(dialog: IntentDialog(stringLiteral: "Added task \"\(title)\" to MedDay Flow."))
    }
}

// MARK: - Intent 4: Open MedDay Flow Section Intent

@available(iOS 16.0, *)
struct OpenMedDaySectionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open MedDay Flow Schedule"
    static var description = IntentDescription("Opens the MedDay Flow medication schedule.")

    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some ProvidesDialog {
        AppDelegate.shared?.openScheduleViaMethodChannel()
        return .result(dialog: IntentDialog(stringLiteral: "Opening MedDay Flow schedule."))
    }
}

// MARK: - Intent 5: Focus Filter Intent (iOS 16+ SetFocusFilterIntent)

@available(iOS 16.0, *)
struct MedDayFocusFilterIntent: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "MedDay Flow Focus Filter"
    static var description = IntentDescription("Customizes MedDay Flow schedule view and notifications during active Focus modes.")

    @Parameter(title: "Hide Non-Urgent Tasks", default: true)
    var hideNonUrgentTasks: Bool

    @Parameter(title: "Prioritize Bedtime Medications", default: true)
    var prioritizeBedtimeMeds: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "MedDay Focus Filter",
            subtitle: hideNonUrgentTasks ? "Quiet Mode (Meds Only)" : "Standard Schedule"
        )
    }

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults.standard
        defaults.set(hideNonUrgentTasks, forKey: "siri_focus_hide_tasks")
        defaults.set(prioritizeBedtimeMeds, forKey: "siri_focus_prioritize_bedtime")

        AppDelegate.shared?.notifyFocusFilterChanged(
            hideNonUrgentTasks: hideNonUrgentTasks,
            prioritizeBedtimeMeds: prioritizeBedtimeMeds
        )

        return .result()
    }
}

// MARK: - Siri SwiftUI Snippet Views

@available(iOS 16.0, *)
struct SiriDoseConfirmationView: View {
    let medicationName: String
    let dosage: String
    let actionText: String
    let safetyWarning: String?
    let colorHex: String
    let adherenceRate: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(hex: colorHex))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: "pills.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(medicationName)
                        .font(.headline)
                        .fontWeight(.bold)
                        .lineLimit(1)

                    if !dosage.isEmpty {
                        Text(dosage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Text(actionText)
                    .font(.caption2)
                    .fontWeight(.bold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.18))
                    .foregroundColor(.green)
                    .clipShape(Capsule())
            }

            if let warning = safetyWarning, !warning.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)

                    Text(warning)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1))
                .cornerRadius(8)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Today's Adherence")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(adherenceRate * 100))%")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.blue)
                }

                ProgressView(value: min(max(adherenceRate, 0.0), 1.0))
                    .tint(.blue)
            }
        }
        .padding(14)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }
}

@available(iOS 16.0, *)
struct SiriScheduleSummaryView: View {
    let dueNextName: String
    let dueNextDosage: String
    let dueNextTime: String
    let remainingCount: Int
    let adherenceRate: Double
    let dependentName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let dep = dependentName, !dep.isEmpty {
                        Text(dep.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.blue)
                    }

                    Text("Medication Schedule")
                        .font(.headline)
                        .fontWeight(.bold)
                }

                Spacer()

                Text(remainingCount == 0 ? "Complete" : "\(remainingCount) Due")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(remainingCount == 0 ? Color.green.opacity(0.18) : Color.blue.opacity(0.15))
                    .foregroundColor(remainingCount == 0 ? .green : .blue)
                    .clipShape(Capsule())
            }

            if remainingCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "clock.badge.checkmark")
                        .font(.caption)
                        .foregroundColor(.orange)

                    Text("Due Next: \(dueNextName) \(dueNextDosage)")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)

                    if !dueNextTime.isEmpty {
                        Text("• \(dueNextTime)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } else {
                Text("All scheduled doses for today have been taken.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Daily Progress")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(adherenceRate * 100))%")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.green)
                }

                ProgressView(value: min(max(adherenceRate, 0.0), 1.0))
                    .tint(.green)
            }
        }
        .padding(14)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }
}

// MARK: - Color Hex Initializer for SwiftUI

@available(iOS 16.0, *)
extension Color {
    init(hex: String) {
        let cleanHex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleanHex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleanHex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 37, 99, 235) // Default blue
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - CoreSpotlight Medication Indexer

@available(iOS 16.0, *)
enum MedDaySpotlightIndexer {
    static func indexMedications(_ medications: [[String: Any]], group: DispatchGroup? = nil) {
        AppDelegate.workerQueue.async {
            var items: [CSSearchableItem] = []

            for med in medications {
                guard let id = med["id"] as? String,
                      let name = med["name"] as? String else { continue }

                let attributeSet = CSSearchableItemAttributeSet(contentType: .content)
                attributeSet.title = name
                let dosage = med["dosage"] as? String ?? ""
                let formula = med["formula"] as? String ?? ""
                let instructions = med["instructions"] as? String ?? ""

                var descParts: [String] = []
                if !dosage.isEmpty { descParts.append(dosage) }
                if !formula.isEmpty { descParts.append(formula) }
                if !instructions.isEmpty { descParts.append(instructions) }
                attributeSet.contentDescription = descParts.joined(separator: " • ")

                var keywords = [name, "medication", "pill", "dose", "medday", "prescription"]
                if !formula.isEmpty { keywords.append(formula) }
                attributeSet.keywords = keywords

                let item = CSSearchableItem(
                    uniqueIdentifier: "medday://medication/\(id)",
                    domainIdentifier: "com.dartnexuslab.meddayflow.medications",
                    attributeSet: attributeSet
                )
                items.append(item)
            }

            CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: ["com.dartnexuslab.meddayflow.medications"]) { _ in
                if !items.isEmpty {
                    CSSearchableIndex.default().indexSearchableItems(items) { error in
                        if let error = error {
                            print("Spotlight indexing error: \(error)")
                        } else {
                            print("Successfully indexed \(items.count) medications into iOS Spotlight")
                        }
                        group?.leave()
                    }
                } else {
                    group?.leave()
                }
            }
        }
    }
}

// MARK: - Instant Brain Dump Intent (Action Button / Back Tap)

@available(iOS 16.0, *)
struct InstantBrainDumpIntent: AppIntent {
    static var title: LocalizedStringResource = "Instant Brain Dump"
    static var description = IntentDescription("Quickly capture one or multiple tasks from anywhere via Action Button or Back Tap.")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "Tasks",
        requestValueDialog: IntentDialog("What tasks would you like to capture?")
    )
    var rawText: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .result(dialog: IntentDialog("No tasks provided."))
        }

        let normalized = trimmed
            .replacingOccurrences(of: ", and ", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: " and ", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: " then ", with: "\n", options: .caseInsensitive)

        let clauses = normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let defaults = UserDefaults.standard
        var pending = defaults.array(forKey: "siri_pending_actions") as? [[String: Any]] ?? []
        let nowIso = ISO8601DateFormatter().string(from: Date())

        for clause in clauses {
            pending.append([
                "actionType": "addTask",
                "title": clause,
                "timestamp": nowIso
            ])
            _ = AppDelegate.shared?.addTaskViaMethodChannel(title: clause)
        }
        defaults.set(pending, forKey: "siri_pending_actions")

        return .result(dialog: IntentDialog("Captured \(clauses.count) task\(clauses.count == 1 ? "" : "s") in MedDay Flow."))
    }
}

// MARK: - App Shortcuts Provider (Natural Siri Voice Phrases)

@available(iOS 16.0, *)
struct MedDayAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        return [
            AppShortcut(
                intent: LogSpecificMedicationIntent(),
                phrases: [
                    "Log my next dose in \(.applicationName)",
                    "Take my medicine in \(.applicationName)",
                    "Log dose in \(.applicationName)"
                ],
                shortTitle: "Log Next Dose",
                systemImageName: "pills.fill"
            ),
            AppShortcut(
                intent: CheckMedicationStatusIntent(),
                phrases: [
                    "What medications are due in \(.applicationName)",
                    "Check my medications in \(.applicationName)",
                    "Check my schedule in \(.applicationName)"
                ],
                shortTitle: "Check Medications",
                systemImageName: "calendar.badge.clock"
            ),
            AppShortcut(
                intent: QuickAddRoutineTaskIntent(),
                phrases: [
                    "Add a task in \(.applicationName)",
                    "Create a task in \(.applicationName)",
                    "Add new task in \(.applicationName)"
                ],
                shortTitle: "Add Task",
                systemImageName: "checklist"
            ),
            AppShortcut(
                intent: OpenMedDaySectionIntent(),
                phrases: [
                    "Open schedule in \(.applicationName)",
                    "Check my schedule in \(.applicationName)",
                    "Open \(.applicationName)"
                ],
                shortTitle: "Open MedDay Flow",
                systemImageName: "heart.text.square"
            ),
            AppShortcut(
                intent: InstantBrainDumpIntent(),
                phrases: [
                    "Capture tasks in \(.applicationName)",
                    "Brain dump in \(.applicationName)"
                ],
                shortTitle: "Capture Tasks",
                systemImageName: "bolt.fill"
            )
        ]
    }
}
