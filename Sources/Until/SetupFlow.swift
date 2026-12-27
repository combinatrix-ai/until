import Foundation

enum SetupStep: Int, CaseIterable {
  case open
  case sample
  case connect
  case place
}

/// Text shown in the status item while the sample day is being tried.
struct MenubarSample: Equatable {
  var when: String
  var title: String
}

/// A made-up day the user can scrub through before connecting a calendar.
struct SampleDay: Equatable {
  struct Meeting: Equatable, Identifiable {
    var minute: Int
    var title: String
    var id: Int { minute }
  }

  static let meetings = [
    Meeting(minute: 9 * 60, title: "Standup"),
    Meeting(minute: 10 * 60, title: "Design review"),
    Meeting(minute: 11 * 60 + 30, title: "Project work block")
  ]
  /// Ends a minute before the last meeting, so there is always a next one.
  static let range = (8 * 60 + 30)...(11 * 60 + 29)

  var minute = 9 * 60 + 53 {
    didSet { minute = min(max(minute, Self.range.lowerBound), Self.range.upperBound) }
  }

  var next: Meeting {
    Self.meetings.first { $0.minute > minute } ?? Self.meetings[Self.meetings.count - 1]
  }

  var menubar: MenubarSample {
    MenubarSample(when: loc("in %@", relativeWhen(next.minute - minute)), title: loc(next.title))
  }

  static func date(atMinute minute: Int) -> Date {
    Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
  }
}

@MainActor
final class SetupFlow: ObservableObject {
  @Published var step: SetupStep
  @Published var day = SampleDay()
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
