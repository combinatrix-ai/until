import Foundation

struct AppRuntimeOptions: Hashable {
  /// Pins which state `DemoCalendarData` composes, so a single `--demo-mode`
  /// run can reproduce different popover states on demand for README
  /// screenshots.
  enum DemoScenario: Hashable {
    /// Default: every event re-anchored into the future, half-hour aligned —
    /// nothing is ever in progress.
    case upcoming
    /// `--demo-now` / `UNTIL_DEMO_NOW`: pins the green in-progress hero.
    case inProgress
    /// `--demo-overlap` / `UNTIL_DEMO_OVERLAP`: pins a green NOW rail row
    /// beside the blue "Next" hero.
    case overlap
    /// `--demo-free` / `UNTIL_DEMO_FREE`: pins the free-day hero with an
    /// all-day event today and a timed event tomorrow.
    case freeDay
    /// `--demo-notification` / `UNTIL_DEMO_NOTIFICATION`: the only scenario
    /// that lets demo mode post real system notifications, for screenshots of
    /// the reminder banner. "Design review" is anchored just past the lead
    /// window so the banner fires seconds after launch instead of minutes.
    case notification
    /// `--demo-setup` / `UNTIL_DEMO_SETUP`: the setup window with nothing
    /// connected. Allowing Mac calendars always shows the refused state.
    case setup
  }

  var demoMode: Bool
  var demoScenario: DemoScenario = .upcoming
  /// `--demo-json <path>` / `UNTIL_DEMO_JSON`: a hand-authored day that
  /// overrides the built-in scenario. See `DemoFixture` for why wall-clock
  /// times beat `now`-relative ones for capture work.
  var demoFixturePath: String?

  private struct DemoSwitch {
    var flag: String
    var environmentKey: String
    var scenario: DemoScenario
  }

  /// Priority order matters when several switches are present. Notification
  /// wins because it is the only scenario with an effect outside the app;
  /// overlap is the richest visual state, followed by free-day and now.
  private static let demoSwitches = [
    DemoSwitch(
      flag: "--demo-notification",
      environmentKey: "UNTIL_DEMO_NOTIFICATION",
      scenario: .notification
    ),
    DemoSwitch(flag: "--demo-setup", environmentKey: "UNTIL_DEMO_SETUP", scenario: .setup),
    DemoSwitch(flag: "--demo-overlap", environmentKey: "UNTIL_DEMO_OVERLAP", scenario: .overlap),
    DemoSwitch(flag: "--demo-free", environmentKey: "UNTIL_DEMO_FREE", scenario: .freeDay),
    DemoSwitch(flag: "--demo-now", environmentKey: "UNTIL_DEMO_NOW", scenario: .inProgress),
    DemoSwitch(flag: "--demo-mode", environmentKey: "UNTIL_DEMO_MODE", scenario: .upcoming)
  ]

  private static let truthyEnvironmentValues: Set<String> = ["1", "true", "yes", "on"]

  /// Whether this run may schedule real `UNUserNotificationCenter` reminders.
  /// Demo mode is otherwise silent: a screenshot or dev run must not put
  /// synthetic events into the user's Notification Center.
  ///
  /// A fixture opts in by its own `notifyEnabled`, so letting the sync run is
  /// enough — with notifications off it only clears stale pending requests.
  var allowsNotifications: Bool {
    !demoMode || demoScenario == .notification || demoFixturePath != nil
  }

  static func fromProcess(
    arguments: [String] = CommandLine.arguments,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> AppRuntimeOptions {
    let processArguments = arguments.dropFirst()
    let fixturePath = demoFixturePath(arguments: Array(processArguments), environment: environment)
    let enabledSwitches = demoSwitches.filter { demoSwitch in
      processArguments.contains(demoSwitch.flag)
        || isTruthy(environment[demoSwitch.environmentKey])
    }
    return AppRuntimeOptions(
      demoMode: !enabledSwitches.isEmpty || fixturePath != nil,
      demoScenario: enabledSwitches.first?.scenario ?? .upcoming,
      demoFixturePath: fixturePath
    )
  }

  private static func isTruthy(_ value: String?) -> Bool {
    guard let value else { return false }
    return truthyEnvironmentValues.contains(
      value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    )
  }

  /// `--demo-json <path>`, `--demo-json=<path>`, or `UNTIL_DEMO_JSON`. The flag
  /// wins so a one-off capture can override an exported env var.
  private static func demoFixturePath(
    arguments: [String],
    environment: [String: String]
  ) -> String? {
    var path: String?
    for (index, argument) in arguments.enumerated() {
      if argument == "--demo-json", index + 1 < arguments.count {
        path = arguments[index + 1]
      } else if argument.hasPrefix("--demo-json=") {
        path = String(argument.dropFirst("--demo-json=".count))
      }
    }
    if path == nil {
      let fromEnv = environment["UNTIL_DEMO_JSON"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      path = (fromEnv?.isEmpty == false) ? fromEnv : nil
    }
    return path
  }
}

enum DemoCalendarData {
  static let personalAccountEmail = "personal@example.com"
  static let workAccountEmail = "work@example.com"
  static let accountEmails = [personalAccountEmail, workAccountEmail]

  /// Notification lead used by the `.notification` scenario. `eventDefinitions`
  /// anchors "Design review" this far out plus `notificationFireDelay`, so the
  /// reminder fires seconds after launch rather than minutes.
  static let notificationLeadMinutes = 5
  /// How long after launch the `.notification` banner should appear — long
  /// enough for the app to finish its first refresh and for the authorization
  /// prompt to be answered, short enough not to stall a capture run.
  static let notificationFireDelay: TimeInterval = 25

  static func config(scenario: AppRuntimeOptions.DemoScenario = .upcoming) -> AppConfig {
    var config = AppConfig.default
    config.filterRules = Rule.group(.and, [
      .condition("selfResponse", "is_not", .string("declined")),
      .condition("status", "is_not", .string("cancelled"))
    ])
    config.selectedCalendarIds = []
    config.lookaheadHours = 48
    config.pollIntervalSeconds = 120
    config.maxTitleLength = 48
    config.menubarLeadMinutes = 45
    config.notifyEnabled = scenario == .notification
    config.notifyVideoOnly = false
    if scenario == .notification {
      config.notifyLeadMinutes = notificationLeadMinutes
    }
    return config
  }

  static func accountState() -> AuthState {
    AuthState(
      authenticated: true,
      accounts: accountEmails.map { AccountState(email: $0) }
    )
  }

  static func calendars(selectedIds: [String]) -> [CalendarSummary] {
    return calendarDefinitions.map { definition in
      CalendarSummary(
        id: definition.id,
        googleId: definition.googleId,
        name: definition.name,
        primary: definition.primary,
        backgroundColor: definition.backgroundColor,
        selected: isCalendarSelected(definition.id, selectedIds: selectedIds),
        accountEmail: definition.accountEmail
      )
    }
  }

  static func events(
    now: Date,
    selectedIds: [String],
    scenario: AppRuntimeOptions.DemoScenario
  ) -> [CalendarEvent] {
    let selectedCalendars = calendars(selectedIds: selectedIds).filter(\.selected)
    let selectedCalendarIds = Set(selectedCalendars.map(\.id))
    return eventDefinitions(now: now, scenario: scenario)
      .filter { selectedCalendarIds.contains($0.calendar.id) }
      .sorted { $0.startDate < $1.startDate }
  }

  static func sampleDayEvents(now: Date) -> [CalendarEvent] {
    let work = calendarDefinitions[2]
    return SampleDay.meetings.compactMap { meeting in
      let spec = DemoEventSpec(
        id: "sample-\(meeting.id)",
        title: loc(meeting.title),
        start: SampleDay.date(atMinute: meeting.minute),
        end: SampleDay.date(atMinute: meeting.minute + meeting.duration),
        calendar: calendarRef(for: work),
        accountEmail: workAccountEmail,
        attendees: meeting.isCall
          ? [
            attendee("maya@acme.co", "Maya Chen", "accepted"),
            attendee("ren@acme.co", "Ren Sato", "accepted")
          ]
          : [],
        conferenceUrl: meeting.isCall ? "https://meet.google.com/abc-defg-hij" : "",
        colorId: "",
        transparency: "busy"
      )
      return event(spec, now: now)
    }
  }

  static func noteResult(for event: CalendarEvent) -> MeetingNoteResult {
    MeetingNoteResult(
      webViewLink: "https://docs.google.com/document/d/demo-\(event.id)/edit"
    )
  }

  private static let calendarDefinitions: [CalendarDefinition] = [
    CalendarDefinition(
      accountEmail: personalAccountEmail,
      googleId: "primary",
      name: "Personal",
      primary: true,
      backgroundColor: "#5484ed"
    ),
    CalendarDefinition(
      accountEmail: personalAccountEmail,
      googleId: "family",
      name: "Family",
      primary: false,
      backgroundColor: "#f4511e"
    ),
    CalendarDefinition(
      accountEmail: workAccountEmail,
      googleId: "primary",
      name: "Acme Work",
      primary: true,
      backgroundColor: "#16a765"
    ),
    CalendarDefinition(
      accountEmail: workAccountEmail,
      googleId: "launch",
      name: "Launch Team",
      primary: false,
      backgroundColor: "#8e24aa"
    )
  ]

  /// When "Design review" (the next timed event) starts, per scenario.
  private static func scheduleAnchor(
    now: Date,
    tomorrow: Date,
    scenario: AppRuntimeOptions.DemoScenario
  ) -> Date {
    switch scenario {
    case .upcoming, .setup:
      return nextHalfHour(after: now)
    case .inProgress:
      return nextHalfHour(after: minutes(from: now, 25))
    case .overlap:
      return minutes(from: now, 4)
    case .freeDay:
      return date(on: tomorrow, hour: 10, minute: 0)
    case .notification:
      // Lead window plus a short delay: the reminder fires `notificationFireDelay`
      // after the first refresh, so a capture run waits seconds, not minutes.
      return now.addingTimeInterval(
        TimeInterval(notificationLeadMinutes * 60) + notificationFireDelay
      )
    }
  }

  private static func eventDefinitions(
    now: Date,
    scenario: AppRuntimeOptions.DemoScenario
  ) -> [CalendarEvent] {
    let today = Calendar.current.startOfDay(for: now)
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
    // The schedule anchor decides when "Design review" (the next timed
    // event) starts, relative to `now`:
    // - `.upcoming`: the next half-hour — nothing is ever in progress.
    // - `.inProgress`: pushed 25 min out (then rounded to the next half
    //   hour) so it stays OUTSIDE the imminent-next lead window (5 min)
    //   while "Launch standup" runs — otherwise the hero would immediately
    //   switch away from the in-progress event it's meant to demo.
    // - `.overlap`: pinned to exactly 4 min out, with NO half-hour rounding,
    //   so it lands INSIDE the lead window while the standup is still
    //   running — that is what gives the rail a green NOW row beside the
    //   blue "Next" hero.
    //   Anchoring relative to `now` (rather than wall-clock minutes) means
    //   every demo re-anchor reproduces the same state, unlike the default
    //   mode's :23/:53 half-hour rule.
    let context = DemoContext(
      now: now,
      nextSlot: scheduleAnchor(now: now, tomorrow: tomorrow, scenario: scenario),
      personal: calendarRef(for: calendarDefinitions[0]),
      family: calendarRef(for: calendarDefinitions[1]),
      work: calendarRef(for: calendarDefinitions[2]),
      launch: calendarRef(for: calendarDefinitions[3]),
      today: today,
      tomorrow: tomorrow,
      dayAfterTomorrow: Calendar.current.date(byAdding: .day, value: 2, to: today) ?? tomorrow
    )
    if case .freeDay = scenario {
      return freeDaySpecs(context).compactMap { event($0, now: now) }
    }
    var specs = runAndLaunchSpecs(context)
      + reviewAndCaptureSpecs(context)
      + syncAndFocusSpecs(context)
      + holdAndPickupSpecs(context)
      + tomorrowSpecs(context)
    switch scenario {
    case .upcoming, .setup:
      break
    case .inProgress:
      specs += inProgressSpecs(context, startOffset: -5, endOffset: 25)
    case .overlap:
      specs += inProgressSpecs(context, startOffset: -22, endOffset: 8)
    case .freeDay:
      break
    case .notification:
      break
    }
    return specs.compactMap { event($0, now: now) }
  }

  /// A wall-clock-independent fixture for the free-day hero: the timed
  /// commitments are always already over relative to the supplied `now`, the
  /// all-day event demonstrates that it does not suppress the hero, and the
  /// next timed event is fixed on the next local calendar day.
  private static func freeDaySpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "free-day-focus",
        title: "Focus block",
        description: "A completed focus block for the free-day demo.",
        start: minutes(from: ctx.now, -180),
        end: minutes(from: ctx.now, -120),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        colorId: "4",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "free-day-lunch",
        title: "Lunch",
        start: minutes(from: ctx.now, -90),
        end: minutes(from: ctx.now, -60),
        calendar: ctx.personal,
        accountEmail: personalAccountEmail,
        colorId: "6",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "free-day-all-day",
        title: "Company holiday",
        start: ctx.today,
        end: ctx.tomorrow,
        allDay: true,
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        colorId: "9",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "free-day-tomorrow",
        title: "Standup",
        start: date(on: ctx.tomorrow, hour: 10, minute: 0),
        end: date(on: ctx.tomorrow, hour: 10, minute: 30),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        attendees: [
          attendee("maya@acme.co", "Maya Chen", "accepted"),
          attendee("ren@acme.co", "Ren Sato", "accepted")
        ],
        conferenceUrl: "https://meet.google.com/free-day-demo",
        colorId: "3",
        transparency: "busy"
      )
    ]
  }

  private static func runAndLaunchSpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    // The run sits behind the hero and is always already finished, so the rail
    // opens with a completed event above the now-line. Anchoring it ahead of
    // the hero (as the other specs are) put a "Morning run" after the day's
    // first meeting — and, in the in-progress scenarios, straddling the very
    // event being demoed.
    let runEnd = min(minutes(from: ctx.nextSlot, -20), minutes(from: ctx.now, -10))
    return [
      DemoEventSpec(
        id: "morning-run",
        title: "Morning run",
        description: "Keep the day clear before capture work starts.",
        location: "Riverside Park",
        start: minutes(from: runEnd, -45),
        end: runEnd,
        calendar: ctx.personal,
        accountEmail: personalAccountEmail,
        colorId: "9",
        transparency: "free"
      ),
      DemoEventSpec(
        id: "launch-assets-due",
        title: "Launch assets due",
        description: "Final images, tablet captures, and mobile screenshots for the website.",
        start: ctx.today,
        end: ctx.tomorrow,
        allDay: true,
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        notesUrl: "https://docs.google.com/document/d/demo-launch-assets/edit",
        colorId: "9",
        transparency: "busy"
      )
    ]
  }

  private static func reviewAndCaptureSpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "design-review",
        title: "Design review: website screenshots",
        description: """
        Pick the strongest Until states for the landing page and press kit.
        Brief: https://docs.google.com/document/d/until-launch-brief/edit
        Layouts: https://www.figma.com/design/until-website
        Site PR: https://github.com/combinatrix-ai/until/pull/12
        """,
        location: "Google Meet",
        start: ctx.nextSlot,
        end: minutes(from: ctx.nextSlot, 45),
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        attendees: [
          attendee("maya@acme.co", "Maya Chen", "accepted"),
          attendee("ren@acme.co", "Ren Sato", "tentative")
        ],
        conferenceUrl: "https://meet.google.com/abc-defg-hij",
        notesUrl: "https://docs.google.com/document/d/demo-design-review/edit",
        colorId: "9",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "anka-capture",
        title: "Project work block",
        description: "Protected time for focused follow-up and final details.",
        location: "Desk",
        start: minutes(from: ctx.nextSlot, 90),
        end: minutes(from: ctx.nextSlot, 150),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        attendees: [attendee(workAccountEmail, "John", "accepted", selfUser: true)],
        colorId: "6",
        transparency: "busy"
      )
    ]
  }

  private static func syncAndFocusSpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "product-sync",
        title: "Product sync",
        description: "Review OAuth copy, notification timing, and meeting notes behavior.",
        location: "Google Meet",
        start: minutes(from: ctx.nextSlot, 180),
        end: minutes(from: ctx.nextSlot, 210),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        attendees: [
          attendee("alex@acme.co", "Alex Kim", "accepted"),
          attendee("sam@acme.co", "Sam Rivera", "needsAction"),
          attendee("room-3@example.com", "Room 3", "accepted", resource: true)
        ],
        conferenceUrl: "https://meet.google.com/jkl-mnop-qrs",
        colorId: "10",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "copy-polish",
        title: "Focus: Until copy polish",
        description: "Tighten status text, empty states, and website captions.",
        start: minutes(from: ctx.nextSlot, 270),
        end: minutes(from: ctx.nextSlot, 390),
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        colorId: "4",
        transparency: "free"
      )
    ]
  }

  private static func holdAndPickupSpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "old-declined-hold",
        title: "Declined planning hold",
        description: "Included to exercise filter preview counts.",
        start: minutes(from: ctx.nextSlot, 420),
        end: minutes(from: ctx.nextSlot, 450),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        selfResponse: "declined",
        colorId: "8",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "school-pickup",
        title: "School pickup",
        description: "Leave ten minutes early; traffic is usually slow around the station.",
        location: "Maple Elementary",
        start: minutes(from: ctx.nextSlot, 300),
        end: minutes(from: ctx.nextSlot, 330),
        calendar: ctx.family,
        accountEmail: personalAccountEmail,
        attendees: [attendee("partner@example.com", "Avery", "accepted")],
        colorId: "4",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "website-qa-window",
        title: "Website QA window",
        description: "Check desktop, tablet, and mobile pages before publishing.",
        start: ctx.tomorrow,
        end: ctx.dayAfterTomorrow,
        allDay: true,
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        colorId: "7",
        transparency: "busy"
      )
    ]
  }

  private static func tomorrowSpecs(_ ctx: DemoContext) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "customer-interview",
        title: "Customer interview: onboarding",
        description: "Observe first-run flow and calendar filtering setup.",
        location: "Zoom",
        start: date(on: ctx.tomorrow, hour: 10, minute: 30),
        end: date(on: ctx.tomorrow, hour: 11, minute: 15),
        calendar: ctx.work,
        accountEmail: workAccountEmail,
        attendees: [
          attendee("nora@acme.example", "Nora Patel", "accepted"),
          attendee("maya@acme.co", "Maya Chen", "accepted")
        ],
        conferenceUrl: "https://acme.zoom.us/j/123456789",
        notesUrl: "https://docs.google.com/document/d/demo-customer-interview/edit",
        colorId: "3",
        transparency: "busy"
      ),
      DemoEventSpec(
        id: "dinner-reservation",
        title: "Dinner reservation",
        description: "Table for four.",
        location: "Little Finch",
        start: date(on: ctx.tomorrow, hour: 19, minute: 0),
        end: date(on: ctx.tomorrow, hour: 20, minute: 30),
        calendar: ctx.family,
        accountEmail: personalAccountEmail,
        attendees: [
          attendee("partner@example.com", "Avery", "accepted"),
          attendee("mom@example.com", "Mom", "accepted")
        ],
        colorId: "6",
        transparency: "busy"
      )
    ]
  }

  /// Only included for `.inProgress`/`.overlap` (never `.upcoming`, which
  /// anchors everything into the future so nothing is ever in progress): a
  /// single event straddling "now", `startOffset`/`endOffset` minutes away,
  /// so the popover's in-progress hero or green NOW rail row can be demoed.
  /// - `.inProgress` passes -5/25: comfortably inside its run so the hero
  ///   reads as freshly started.
  /// - `.overlap` passes -22/8 (~73% elapsed, "8m left") so the rail row
  ///   reads as a meeting about to wrap, distinct from the fresh "Design
  ///   review" the hero switches to.
  private static func inProgressSpecs(
    _ ctx: DemoContext,
    startOffset: Int,
    endOffset: Int
  ) -> [DemoEventSpec] {
    [
      DemoEventSpec(
        id: "launch-standup",
        title: "Launch standup",
        description: "Check screenshot capture progress and flag any launch blockers.",
        location: "Google Meet",
        start: minutes(from: ctx.now, startOffset),
        end: minutes(from: ctx.now, endOffset),
        calendar: ctx.launch,
        accountEmail: workAccountEmail,
        attendees: [
          attendee("maya@acme.co", "Maya Chen", "accepted"),
          attendee("ren@acme.co", "Ren Sato", "accepted")
        ],
        conferenceUrl: "https://meet.google.com/uvw-xyza-bcd",
        colorId: "9",
        transparency: "busy"
      )
    ]
  }

  private static func event(_ spec: DemoEventSpec, now: Date) -> CalendarEvent? {
    CalendarEvent(
      id: spec.id,
      title: spec.title,
      description: spec.description,
      location: spec.location,
      startISO: ISO8601DateFormatter.fallback.string(from: spec.start),
      endISO: ISO8601DateFormatter.fallback.string(from: spec.end),
      allDay: spec.allDay,
      status: "confirmed",
      startMinutesFromNow: Int((spec.start.timeIntervalSince(now) / 60).rounded()),
      durationMinutes: max(0, Int((spec.end.timeIntervalSince(spec.start) / 60).rounded())),
      calendar: spec.calendar,
      account: AccountRef(email: spec.accountEmail),
      attendees: normalizedAttendees(spec.attendees, accountEmail: spec.accountEmail),
      organizer: spec.accountEmail,
      selfResponse: spec.selfResponse,
      seriesId: spec.id == "product-sync" ? spec.id : "",
      conferenceUrl: spec.conferenceUrl,
      notesUrl: spec.notesUrl,
      colorId: spec.colorId,
      transparency: spec.transparency,
      htmlLink: "https://calendar.google.com/calendar/event?eid=demo-\(spec.id)",
      links: eventLinks(description: spec.description, excluding: [spec.conferenceUrl, spec.notesUrl])
    )
  }

  private static func normalizedAttendees(_ attendees: [Attendee], accountEmail: String) -> [Attendee] {
    if attendees.contains(where: \.selfUser) { return attendees }
    return [attendee(accountEmail, "You", "accepted", selfUser: true)] + attendees
  }

  private static func attendee(
    _ email: String,
    _ name: String,
    _ responseStatus: String,
    selfUser: Bool = false,
    resource: Bool = false
  ) -> Attendee {
    Attendee(
      email: email,
      name: name,
      responseStatus: responseStatus,
      selfUser: selfUser,
      resource: resource
    )
  }

  private static func calendarRef(for definition: CalendarDefinition) -> CalendarRef {
    CalendarRef(
      id: definition.id,
      googleId: definition.googleId,
      primary: definition.primary,
      backgroundColor: definition.backgroundColor
    )
  }

  private static func minutes(from date: Date, _ minutes: Int) -> Date {
    date.addingTimeInterval(TimeInterval(minutes * 60))
  }

  private static func nextHalfHour(after date: Date) -> Date {
    let calendar = Calendar.current
    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let minute = components.minute ?? 0
    let minutesToAdd = minute < 30 ? 30 - minute : 60 - minute
    let withoutSeconds = calendar.date(from: components) ?? date
    return calendar.date(byAdding: .minute, value: minutesToAdd, to: withoutSeconds) ?? date
  }

  private static func date(on day: Date, hour: Int, minute: Int) -> Date {
    var components = Calendar.current.dateComponents([.year, .month, .day], from: day)
    components.hour = hour
    components.minute = minute
    return Calendar.current.date(from: components) ?? day
  }
}

private struct CalendarDefinition {
  var accountEmail: String
  var googleId: String
  var name: String
  var primary: Bool
  var backgroundColor: String

  var id: String { "\(accountEmail)::\(googleId)" }
}

private struct DemoContext {
  var now: Date
  var nextSlot: Date
  var personal: CalendarRef
  var family: CalendarRef
  var work: CalendarRef
  var launch: CalendarRef
  var today: Date
  var tomorrow: Date
  var dayAfterTomorrow: Date
}

private struct DemoEventSpec {
  var id: String
  var title: String
  var description: String = ""
  var location: String = ""
  var start: Date
  var end: Date
  var allDay: Bool = false
  var calendar: CalendarRef
  var accountEmail: String
  var attendees: [Attendee] = []
  var selfResponse: String = "accepted"
  var conferenceUrl: String = ""
  var notesUrl: String = ""
  var colorId: String
  var transparency: String
}
