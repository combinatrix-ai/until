import Foundation

enum SetupStep: Int, CaseIterable {
  case open
  case sample
  case connect
  case place
}

/// A made-up day the user can scrub through before connecting a calendar.
struct SampleDay: Equatable {
  struct Meeting: Equatable, Identifiable {
    var minute: Int
    var duration: Int
    var title: String
    var isCall: Bool
    var id: Int { minute }
  }

  static let meetings = [
    Meeting(minute: 9 * 60, duration: 15, title: "Standup", isCall: true),
    Meeting(minute: 10 * 60, duration: 45, title: "Design review", isCall: true),
    Meeting(minute: 11 * 60 + 30, duration: 60, title: "Project work block", isCall: false)
  ]
  /// Ends during the last meeting, so there is always something to show.
  static let range = (8 * 60 + 30)...(12 * 60)

  var minute = 9 * 60 + 53 {
    didSet { minute = min(max(minute, Self.range.lowerBound), Self.range.upperBound) }
  }

  static func date(atMinute minute: Int) -> Date {
    Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
  }
}

@MainActor
final class SetupFlow: ObservableObject {
  @Published var step: SetupStep
  @Published var day = SampleDay()
  /// Drives the menubar and panel during the sample step, apart from the user's own calendars.
  let sample = AppModel(options: AppRuntimeOptions(demoMode: true, demoScenario: .setup))
  /// macOS drops status items that don't fit, so there may be nothing to point at.
  @Published var statusItemIsHidden = false

  init(step: SetupStep) {
    self.step = step
  }

  func advance() {
    step = SetupStep(rawValue: step.rawValue + 1) ?? step
  }

  func goBack() {
    step = SetupStep(rawValue: step.rawValue - 1) ?? step
  }
}
