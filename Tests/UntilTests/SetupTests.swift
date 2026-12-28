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

  @MainActor
  func testScrubbingTheSampleDayMovesTheMenubarEvent() {
    let model = AppModel(options: AppRuntimeOptions(demoMode: true, demoScenario: .setup))
    var day = SampleDay()
    model.showSampleDay(day)
    XCTAssertEqual(model.menubarEvent?.title, loc("Design review"))
    XCTAssertEqual(model.menubarEvent?.startMinutesFromNow, 7)

    day.minute = 11 * 60
    model.showSampleDay(day)
    XCTAssertEqual(model.menubarEvent?.title, loc("Project work block"))
    XCTAssertEqual(model.menubarEvent?.startMinutesFromNow, 30)
  }

  @MainActor
  func testSampleDayAlwaysHasAMenubarEvent() {
    let model = AppModel(options: AppRuntimeOptions(demoMode: true, demoScenario: .setup))
    var day = SampleDay()
    for minute in SampleDay.range {
      day.minute = minute
      model.showSampleDay(day)
      XCTAssertNotNil(model.menubarEvent, "minute \(minute)")
    }
  }

  @MainActor
  func testRefreshKeepsTheSampleDay() async {
    let model = AppModel(options: AppRuntimeOptions(demoMode: true, demoScenario: .setup))
    model.showSampleDay(SampleDay())
    await model.refresh()
    XCTAssertEqual(model.menubarEvent?.title, loc("Design review"))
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
