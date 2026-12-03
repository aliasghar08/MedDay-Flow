import Foundation
#if canImport(ActivityKit)
import ActivityKit

@available(iOS 16.1, *)
public struct MedDayDoseAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    public var medicationName: String
    public var dosage: String
    public var dueDate: Date
    public var isTaken: Bool
    public var maskOnLockScreen: Bool

    public init(
      medicationName: String,
      dosage: String,
      dueDate: Date,
      isTaken: Bool = false,
      maskOnLockScreen: Bool = false
    ) {
      self.medicationName = medicationName
      self.dosage = dosage
      self.dueDate = dueDate
      self.isTaken = isTaken
      self.maskOnLockScreen = maskOnLockScreen
    }
  }

  public var medicationId: String
  public var pillColorHex: String

  public init(medicationId: String, pillColorHex: String) {
    self.medicationId = medicationId
    self.pillColorHex = pillColorHex
  }
}

@available(iOS 16.1, *)
public struct MedDayTaskFocusAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    public var taskTitle: String
    public var endTime: Date
    public var isCompleted: Bool

    public init(taskTitle: String, endTime: Date, isCompleted: Bool = false) {
      self.taskTitle = taskTitle
      self.endTime = endTime
      self.isCompleted = isCompleted
    }
  }

  public var taskId: String

  public init(taskId: String) {
    self.taskId = taskId
  }
}
#endif
