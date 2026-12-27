import XCTest
@testable import Until

final class SetupTests: XCTestCase {
  func testFreshInstallNeedsSetup() {
    XCTAssertFalse(AppConfig.default.didShowSetup)
  }

  func testConfigFromBeforeSetupExistedSkipsIt() throws {
    var object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(AppConfig.default)) as? [String: Any]
    )
    object.removeValue(forKey: "didShowSetup")
    let data = try JSONSerialization.data(withJSONObject: object)
    XCTAssertTrue(try JSONDecoder().decode(AppConfig.self, from: data).didShowSetup)
  }

  func testUnfinishedSetupSurvivesRelaunch() throws {
    let data = try JSONEncoder().encode(AppConfig.default)
    XCTAssertFalse(try JSONDecoder().decode(AppConfig.self, from: data).didShowSetup)
  }

  func testSampleDayCountsDownToTheNextMeeting() {
    var day = SampleDay()
    XCTAssertEqual(day.next.title, "Design review")
    XCTAssertEqual(day.menubar.when, loc("in %@", "7m"))

    day.minute = 10 * 60
    XCTAssertEqual(day.next.title, "Project work block")
    XCTAssertEqual(day.menubar.when, loc("in %@", "1h30m"))
  }

  func testSampleDayAlwaysHasAnUpcomingMeeting() {
    var day = SampleDay()
    for minute in [0, SampleDay.range.lowerBound, SampleDay.range.upperBound, 24 * 60] {
      day.minute = minute
      XCTAssertGreaterThan(day.next.minute, day.minute)
    }
  }

  @MainActor
  func testSetupDemoStartsDisconnectedAndCanUseTheSampleDay() {
    let model = AppModel(options: AppRuntimeOptions(demoMode: true, demoScenario: .setup))
    XCTAssertTrue(model.needsSetup)
    XCTAssertFalse(model.hasConnectedCalendars)
    XCTAssertTrue(model.state.events.isEmpty)

    model.startSamplePreview()
    XCTAssertFalse(model.state.events.isEmpty)
    XCTAssertFalse(model.hasConnectedCalendars)
  }

  func testDemoFlagSelectsSetup() {
    let options = AppRuntimeOptions.fromProcess(arguments: ["Until", "--demo-setup"], environment: [:])
    XCTAssertTrue(options.demoMode)
    XCTAssertEqual(options.demoScenario, .setup)
  }
}
