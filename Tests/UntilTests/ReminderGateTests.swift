import XCTest
@testable import Until

final class ReminderGateTests: XCTestCase {
  private let asleep = Date(timeIntervalSince1970: 1_800_000_000)
  private var woke: Date { asleep.addingTimeInterval(3600) }

  private func event(_ id: String, startsAfterWake minutes: Double, lasting duration: Double = 30) -> CalendarEvent {
    var event = makeEvent(id: id)
    event.startDate = woke.addingTimeInterval(minutes * 60)
    event.endDate = event.startDate.addingTimeInterval(duration * 60)
    return event
  }

  func testHoldsAllRemindersWhileAsleepOrWaitingForFreshEvents() {
    let gate = ReminderGate.open.asleep(at: asleep)
    XCTAssertTrue(gate.isHeld)
    XCTAssertEqual(gate.admit([event("a", startsAfterWake: 30)]), [])
  }

  func testFetchStartedAfterSleepOpensTheGate() {
    let gate = ReminderGate.open.asleep(at: asleep).fetchSucceeded(startedAt: woke)
    XCTAssertEqual(gate, .open)
  }

  func testFetchStartedBeforeSleepKeepsTheGateHeld() {
    let gate = ReminderGate.open.asleep(at: asleep).fetchSucceeded(startedAt: asleep.addingTimeInterval(-5))
    XCTAssertTrue(gate.isHeld)
  }

  func testWithoutFreshEventsOnlyEventsInProgressAtWakeOrLaterAreAdmitted() {
    let gate = ReminderGate.open.asleep(at: asleep).graceElapsed(wokeAt: woke)
    let endedDuringSleep = event("ended", startsAfterWake: -60)
    let inProgress = event("in-progress", startsAfterWake: -10)
    let startingSoon = event("starting-soon", startsAfterWake: 5)
    XCTAssertEqual(
      gate.admit([endedDuringSleep, inProgress, startingSoon]).map(\.id),
      ["in-progress", "starting-soon"]
    )
  }

  func testFreshEventsAfterTheGraceMinuteReopenTheGate() {
    let gate = ReminderGate.cachedOnly(wokeAt: woke).fetchSucceeded(startedAt: woke.addingTimeInterval(90))
    XCTAssertEqual(gate, .open)
  }

  func testGraceTimerDoesNothingOnceFreshEventsArrived() {
    XCTAssertEqual(ReminderGate.open.graceElapsed(wokeAt: woke), .open)
  }

  func testRemindsInProgressEventsOnlyWhenCatchingUpAfterWake() {
    let ended = event("ended", startsAfterWake: -60)
    let inProgress = event("in-progress", startsAfterWake: -10)
    let upcoming = event("upcoming", startsAfterWake: 5)
    let events = [ended, inProgress, upcoming]
    XCTAssertEqual(remindableEvents(events, now: woke, includeInProgress: false).map(\.id), ["upcoming"])
    XCTAssertEqual(
      remindableEvents(events, now: woke, includeInProgress: true).map(\.id),
      ["in-progress", "upcoming"]
    )
  }
}
