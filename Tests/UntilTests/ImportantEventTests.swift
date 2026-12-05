import XCTest
@testable import Until

private func utc(_ iso: String) -> Date {
  ISO8601DateFormatter().date(from: iso)!
}

final class ImportantEventTests: XCTestCase {
  private let weekly = makeEvent(id: "weekly-0705", seriesId: "weekly")
  private let nextWeekly = makeEvent(
    id: "weekly-0712",
    startISO: "2026-07-12T10:00:00Z",
    endISO: "2026-07-12T11:00:00Z",
    seriesId: "weekly"
  )

  // MARK: - Marking

  func testUnmarkedEventHasNoImportance() {
    XCTAssertNil(AppConfig.default.importance(of: makeEvent()))
  }

  func testMarkingOneEventLeavesTheRestOfItsSeriesUnmarked() {
    let config = AppConfig.default.markingImportant(weekly, scope: .event)

    XCTAssertEqual(config.importance(of: weekly), .event)
    XCTAssertNil(config.importance(of: nextWeekly))
  }

  func testMarkingASeriesCoversOccurrencesNotYetSeen() {
    let config = AppConfig.default.markingImportant(weekly, scope: .series)

    XCTAssertEqual(config.importance(of: weekly), .series)
    XCTAssertEqual(config.importance(of: nextWeekly), .series)
  }

  func testSeriesMarkOnAOneOffEventMarksJustThatEvent() {
    let oneOff = makeEvent()
    let config = AppConfig.default.markingImportant(oneOff, scope: .series)

    XCTAssertEqual(config.importance(of: oneOff), .event)
    XCTAssertTrue(config.importantSeries.isEmpty)
  }

  func testSeriesWithTheSameIdInAnotherCalendarIsNotMarked() {
    let elsewhere = makeEvent(
      id: "weekly-0705",
      calendar: CalendarRef(id: "cal-2", googleId: "cal-2@example.com", primary: false, backgroundColor: "#888"),
      seriesId: "weekly"
    )
    let config = AppConfig.default.markingImportant(weekly, scope: .series)

    XCTAssertNil(config.importance(of: elsewhere))
  }

  func testUnmarkingRemovesBothTheEventAndItsSeries() {
    let config = AppConfig.default
      .markingImportant(weekly, scope: .event)
      .markingImportant(weekly, scope: .series)
      .unmarkingImportant(nextWeekly)

    XCTAssertEqual(config.importance(of: weekly), .event)
    XCTAssertNil(config.importance(of: nextWeekly))
  }

  // MARK: - Persistence

  @MainActor
  func testEndedEventMarksArePurgedButSeriesMarksStay() {
    let config = AppConfig.default
      .markingImportant(weekly, scope: .event)
      .markingImportant(nextWeekly, scope: .series)
    let afterFirst = utc("2026-07-06T00:00:00Z")

    let purged = AppModel.purgingExpiredMarks(config, now: afterFirst)

    XCTAssertTrue(purged.importantEvents.isEmpty)
    XCTAssertEqual(purged.importance(of: nextWeekly), .series)
  }

  func testImportantMarksAndSettingsRoundTripThroughJSON() throws {
    var config = AppConfig.default
      .markingImportant(weekly, scope: .event)
      .markingImportant(nextWeekly, scope: .series)
    config.importantAlertLeadMinutes = 10
    config.importantAlertPlaysSound = false

    let decoded = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))

    XCTAssertEqual(decoded.importantEvents, config.importantEvents)
    XCTAssertEqual(decoded.importantSeries, config.importantSeries)
    XCTAssertEqual(decoded.importantAlertLeadMinutes, 10)
    XCTAssertFalse(decoded.importantAlertPlaysSound)
  }

  func testConfigWithoutImportantKeysDecodesToDefaults() throws {
    let json = """
    {
      "oauth": { "clientId": "id" },
      "filterRules": { "kind": "group", "groupOperator": "and", "negate": false, "children": [] },
      "selectedCalendarIds": [],
      "lookaheadHours": 24
    }
    """

    let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))

    XCTAssertTrue(decoded.importantEvents.isEmpty)
    XCTAssertTrue(decoded.importantSeries.isEmpty)
    XCTAssertEqual(decoded.importantAlertLeadMinutes, 5)
    XCTAssertTrue(decoded.importantAlertPlaysSound)
  }

  // MARK: - Menu

  func testUpcomingTimedEventOffersMarkAsImportant() {
    let actions = EventActionSet.make(
      event: makeEvent(),
      noteURL: nil,
      isSkipped: false,
      now: utc("2026-07-05T09:00:00Z")
    )

    XCTAssertEqual(actions.importance, .markImportant)
  }

  func testAllDayAndEndedEventsCannotBeMarked() {
    let now = utc("2026-07-05T12:00:00Z")
    let allDay = EventActionSet.make(
      event: makeEvent(startISO: "2026-07-05T00:00:00Z", endISO: "2026-07-06T00:00:00Z", allDay: true),
      noteURL: nil,
      isSkipped: false,
      now: now
    )
    let ended = EventActionSet.make(event: makeEvent(), noteURL: nil, isSkipped: false, now: now)

    XCTAssertNil(allDay.importance)
    XCTAssertNil(ended.importance)
  }

  func testMarkedEventOffersUnmarkEvenAfterItEnds() {
    let actions = EventActionSet.make(
      event: makeEvent(),
      noteURL: nil,
      isSkipped: false,
      importance: .event,
      now: utc("2026-07-05T12:00:00Z")
    )

    XCTAssertEqual(actions.importance, .unmarkImportant)
  }

  // MARK: - Start alert

  private let beforeStart = utc("2026-07-05T09:00:00Z")

  private func rules(
    style: StartAlertStyle = .off,
    videoOnly: Bool = false,
    important: [CalendarEvent] = []
  ) -> StartAlertSchedule.Rules {
    StartAlertSchedule.Rules(
      style: style,
      leadMinutes: 1,
      videoOnly: videoOnly,
      importantKeys: Set(important.map(\.actionKey)),
      importantLeadMinutes: 5,
      importantPlaysSound: true
    )
  }

  func testImportantEventAlertsFullScreenWithSoundEvenWhenStartAlertsAreOff() throws {
    let event = makeEvent()

    let pending = try XCTUnwrap(
      StartAlertSchedule.next(
        events: [event],
        rules: rules(important: [event]),
        handled: [],
        snoozed: [:],
        now: beforeStart
      )
    )

    XCTAssertEqual(pending.alert.style, .fullScreen)
    XCTAssertTrue(pending.alert.isImportant)
    XCTAssertTrue(pending.alert.playsSound)
    XCTAssertEqual(pending.fireDate, event.startDate.addingTimeInterval(-5 * 60))
  }

  func testImportantEventIgnoresTheVideoOnlyLimit() {
    let event = makeEvent()

    let pending = StartAlertSchedule.next(
      events: [event],
      rules: rules(style: .floating, videoOnly: true, important: [event]),
      handled: [],
      snoozed: [:],
      now: beforeStart
    )

    XCTAssertEqual(pending?.alert.style, .fullScreen)
  }

  func testOrdinaryEventKeepsTheStartAlertStyleWithoutSound() throws {
    let event = makeEvent(conferenceUrl: "https://meet.google.com/abc-defg-hij")

    let pending = try XCTUnwrap(
      StartAlertSchedule.next(
        events: [event],
        rules: rules(style: .floating),
        handled: [],
        snoozed: [:],
        now: beforeStart
      )
    )

    XCTAssertEqual(pending.alert.style, .floating)
    XCTAssertFalse(pending.alert.playsSound)
    XCTAssertEqual(pending.fireDate, event.startDate.addingTimeInterval(-60))
  }

  func testNothingAlertsWhenStartAlertsAreOffAndNothingIsImportant() {
    XCTAssertFalse(rules().isActive)
    XCTAssertNil(
      StartAlertSchedule.next(
        events: [makeEvent()],
        rules: rules(),
        handled: [],
        snoozed: [:],
        now: beforeStart
      )
    )
  }
}
