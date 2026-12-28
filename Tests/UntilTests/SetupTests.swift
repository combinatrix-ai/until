import AppKit
import XCTest
@testable import Until

final class SetupTests: XCTestCase {
  func testFreshInstallNeedsSetup() {
    XCTAssertFalse(AppConfig.default.didFinishSetup)
  }

  func testConfigFromBeforeSetupExistedSkipsIt() throws {
    var object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(AppConfig.default)) as? [String: Any]
    )
    object.removeValue(forKey: "didFinishSetup")
    let data = try JSONSerialization.data(withJSONObject: object)
    XCTAssertTrue(try JSONDecoder().decode(AppConfig.self, from: data).didFinishSetup)
  }

  func testUnfinishedSetupSurvivesRelaunch() throws {
    let data = try JSONEncoder().encode(AppConfig.default)
    XCTAssertFalse(try JSONDecoder().decode(AppConfig.self, from: data).didFinishSetup)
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

  func testStatusItemParkedOffScreenIsNotInTheMenubar() {
    let screen = NSRect(x: 0, y: 0, width: 1496, height: 967)
    let below = NSRect(x: 0, y: -1080, width: 1920, height: 1080)
    let shown = NSRect(x: 857, y: 936, width: 154, height: 33)
    let parked = NSRect(x: 0, y: -33, width: 154, height: 33)
    XCTAssertTrue(MenubarVisibility.isInMenubar(shown, screens: [screen]))
    XCTAssertFalse(MenubarVisibility.isInMenubar(parked, screens: [screen]))
    XCTAssertTrue(MenubarVisibility.isInMenubar(shown, screens: [below, screen]))
  }

  func testDemoFlagSelectsSetup() {
    let options = AppRuntimeOptions.fromProcess(arguments: ["Until", "--demo-setup"], environment: [:])
    XCTAssertTrue(options.demoMode)
    XCTAssertEqual(options.demoScenario, .setup)
  }
}
