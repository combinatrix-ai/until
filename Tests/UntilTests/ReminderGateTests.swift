import XCTest
@testable import Until

final class ReminderGateTests: XCTestCase {
  private let asleep = Date(timeIntervalSince1970: 1_800_000_000)
  private var woke: Date { asleep.addingTimeInterval(3600) }

  private func event(_ id: String, startsAfterWake minutes: Double) -> CalendarEvent {
    var event = makeEvent(id: id)
    event.startDate = woke.addingTimeInterval(minutes * 60)
    return event
  }

  func testHoldsAllRemindersWhileAsleepOrWaitingForFreshEvents() {
    let gate = ReminderGate.open.asleep(at: asleep)
    XCTAssertTrue(gate.isHeld)
    XCTAssertEqual(gate.admit([event("a", startsAfterWake: 30)], leadMinutes: 10), [])
  }

  func testFetchStartedAfterSleepOpensTheGate() {
    let gate = ReminderGate.open.asleep(at: asleep).fetchSucceeded(startedAt: woke)
    XCTAssertEqual(gate, .open)
  }

  func testFetchStartedBeforeSleepKeepsTheGateHeld() {
    let gate = ReminderGate.open.asleep(at: asleep).fetchSucceeded(startedAt: asleep.addingTimeInterval(-5))
    XCTAssertTrue(gate.isHeld)
  }

  func testWithoutFreshEventsOnlyRemindersDueAfterWakeAreAdmitted() {
    let gate = ReminderGate.open.asleep(at: asleep).graceElapsed(wokeAt: woke)
    let dueDuringSleep = event("during-sleep", startsAfterWake: 5)
    let dueAfterWake = event("after-wake", startsAfterWake: 30)
    XCTAssertEqual(gate.admit([dueDuringSleep, dueAfterWake], leadMinutes: 10).map(\.id), ["after-wake"])
  }

  func testFreshEventsAfterTheGraceMinuteReopenTheGate() {
    let gate = ReminderGate.cachedOnly(wokeAt: woke).fetchSucceeded(startedAt: woke.addingTimeInterval(90))
    XCTAssertEqual(gate, .open)
  }

  func testGraceTimerDoesNothingOnceFreshEventsArrived() {
    XCTAssertEqual(ReminderGate.open.graceElapsed(wokeAt: woke), .open)
  }
}
