import Foundation

/// What a reminder says and where its actions lead. Two reminders for the same
/// event slot with different content mean the event was edited.
struct ReminderContent: Equatable {
  var title: String
  var body: String
  var category: String
  var eventURL: String
  var joinURL: String
}

struct PlannedReminder: Equatable {
  var identifier: String
  var fireDate: Date
  var content: ReminderContent
}

/// The changes that bring the system's pending reminders in line with the
/// current events.
struct NotificationPlan: Equatable {
  /// Pending requests to withdraw: the event is gone, moved, or was edited.
  var remove: [String] = []
  /// Requests to add, timed for `fireDate`.
  var schedule: [PlannedReminder] = []
  /// Requests to show now, because the event is already inside the lead window.
  var deliverNow: [PlannedReminder] = []

  /// - Parameters:
  ///   - desired: one reminder per upcoming event, as the latest events want it.
  ///   - pending: the reminders we own that the system still holds, by identifier.
  ///   - issued: identifiers already handed to the system this session; one
  ///     that is no longer pending has fired and must not fire again.
  static func make(
    desired: [PlannedReminder],
    pending: [String: ReminderContent],
    issued: Set<String>,
    now: Date
  ) -> NotificationPlan {
    var plan = NotificationPlan()
    let desiredById = Dictionary(desired.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
    for (identifier, content) in pending.sorted(by: { $0.key < $1.key }) {
      guard let wanted = desiredById[identifier] else {
        plan.remove.append(identifier)
        continue
      }
      if wanted.content != content {
        plan.remove.append(identifier)
      }
    }
    let withdrawn = Set(plan.remove)
    for item in desired {
      let stillPending = pending[item.identifier] != nil && !withdrawn.contains(item.identifier)
      if stillPending { continue }
      let firedAlready = issued.contains(item.identifier) && pending[item.identifier] == nil
      if firedAlready { continue }
      if item.fireDate > now {
        plan.schedule.append(item)
      } else {
        plan.deliverNow.append(item)
      }
    }
    return plan
  }
}
