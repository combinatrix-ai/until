import XCTest
@testable import Until

final class NotificationPlanTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func content(_ title: String = "Standup", body: String = "Starts at 10:00") -> ReminderContent {
    ReminderContent(title: title, body: body, category: "event-reminder", eventURL: "", joinURL: "")
  }

  private func reminder(_ id: String, firesIn seconds: TimeInterval, _ content: ReminderContent? = nil)
    -> PlannedReminder {
    PlannedReminder(identifier: id, fireDate: now.addingTimeInterval(seconds), content: content ?? self.content())
  }

  func testWithdrawsPendingReminderForDeletedEvent() {
    let plan = NotificationPlan.make(desired: [], pending: ["event-a": content()], issued: ["event-a"], now: now)
    XCTAssertEqual(plan, NotificationPlan(remove: ["event-a"]))
  }

  func testLeavesUnchangedPendingReminderAlone() {
    let plan = NotificationPlan.make(
      desired: [reminder("event-a", firesIn: 600)],
      pending: ["event-a": content()],
      issued: ["event-a"],
      now: now
    )
    XCTAssertEqual(plan, NotificationPlan())
  }

  func testReplacesPendingReminderWhenEventIsRenamed() {
    let renamed = reminder("event-a", firesIn: 600, content("Standup (moved room)"))
    let plan = NotificationPlan.make(
      desired: [renamed],
      pending: ["event-a": content()],
      issued: ["event-a"],
      now: now
    )
    XCTAssertEqual(plan, NotificationPlan(remove: ["event-a"], schedule: [renamed]))
  }

  func testDoesNotRepeatReminderThatAlreadyFired() {
    let plan = NotificationPlan.make(
      desired: [reminder("event-a", firesIn: -60)],
      pending: [:],
      issued: ["event-a"],
      now: now
    )
    XCTAssertEqual(plan, NotificationPlan())
  }

  func testDeliversNowWhenEventIsAlreadyInsideLeadWindow() {
    let inside = reminder("event-a", firesIn: -60)
    let plan = NotificationPlan.make(desired: [inside], pending: [:], issued: [], now: now)
    XCTAssertEqual(plan, NotificationPlan(deliverNow: [inside]))
  }

  func testReschedulesReminderWithdrawnBeforeSleep() {
    // Withdrawn reminders are dropped from `issued`, so after wake the fresh
    // events schedule them again; ones whose time passed during sleep fire now.
    let later = reminder("event-a", firesIn: 600)
    let overdue = reminder("event-b", firesIn: -120)
    let plan = NotificationPlan.make(desired: [later, overdue], pending: [:], issued: [], now: now)
    XCTAssertEqual(plan, NotificationPlan(schedule: [later], deliverNow: [overdue]))
  }
}
