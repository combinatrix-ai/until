import AppKit
import Foundation
import UserNotifications

@MainActor
final class EventNotifier: NSObject, UNUserNotificationCenterDelegate {
  private enum Backend {
    case native
    case script
  }

  /// Prefix for all per-event notification identifiers scheduled by the native
  /// backend. Used to scope reconciliation (fetching/removing pending requests)
  /// to notifications we own, without touching test notifications or snoozed
  /// copies (which carry their own "-snooze-" suffix but still start with this
  /// prefix so they're covered by delivered-set bookkeeping, not reconciliation
  /// removal — see `sync` for how snoozed copies are excluded from cleanup).
  private static let eventNotificationPrefix = "event-"

  private let backend: Backend

  /// Mirrors `AppConfig.openMeetingsInApps` for the Join action.
  var prefersDesktopApps = false

  /// Script backend only: fire-once timers, since osascript has no
  /// UNUserNotificationCenter to schedule against.
  private var scriptTimers: [String: Timer] = [:]

  /// Native backend only: identifiers handed to the system this app session,
  /// with the time each fires. One that has left the pending list has fired,
  /// so a later `sync()` must not show it again.
  private var issued: [String: Date] = [:]

  /// Native backend only: monotonic counter to keep repeated snoozes of the
  /// same notification unique.
  private static var snoozeCounter = 0

  override init() {
    if Bundle.main.bundleURL.pathExtension == "app" {
      backend = .native
    } else {
      backend = .script
    }
    super.init()

    if backend == .native {
      let open = UNNotificationAction(identifier: "open", title: loc("Open Event"), options: [.foreground])
      let snooze = UNNotificationAction(identifier: "snooze", title: loc("Snooze 5 min"), options: [])
      let eventCategory = UNNotificationCategory(
        identifier: "event-reminder",
        actions: [open, snooze],
        intentIdentifiers: []
      )
      let center = UNUserNotificationCenter.current()
      center.setNotificationCategories([
        eventCategory,
        Self.videoCategory(
          identifier: "event-reminder-video", title: loc("Open Video Call"), open: open, snooze: snooze
        ),
        Self.videoCategory(
          identifier: "event-reminder-meet", title: loc("Open Google Meet"), open: open, snooze: snooze
        ),
        Self.videoCategory(identifier: "event-reminder-zoom", title: loc("Open Zoom"), open: open, snooze: snooze),
        Self.videoCategory(identifier: "event-reminder-teams", title: loc("Open Teams"), open: open, snooze: snooze),
        Self.videoCategory(identifier: "event-reminder-webex", title: loc("Open Webex"), open: open, snooze: snooze)
      ])
      center.delegate = self
    }
  }

  private static func videoCategory(
    identifier: String,
    title: String,
    open: UNNotificationAction,
    snooze: UNNotificationAction
  ) -> UNNotificationCategory {
    let join = UNNotificationAction(identifier: "join", title: title, options: [.foreground])
    return UNNotificationCategory(
      identifier: identifier,
      actions: [join, open, snooze],
      intentIdentifiers: []
    )
  }

  @discardableResult
  func requestAuthorization() async -> Bool {
    guard backend == .native else { return true }
    return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
  }

  func authorizationState() async -> NotificationAuthorizationState {
    guard backend == .native else { return .unavailable }
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    switch settings.authorizationStatus {
    case .notDetermined:
      return .notDetermined
    case .denied:
      return .denied
    case .authorized:
      return .authorized
    case .provisional:
      return .provisional
    @unknown default:
      return .unknown
    }
  }

  func sendTestNotification() async throws {
    switch backend {
    case .native:
      let authorized = await requestAuthorization()
      guard authorized else {
        throw NSError(
          domain: "Until.Notifications",
          code: 1,
          userInfo: [NSLocalizedDescriptionKey: loc("Notifications are not authorized for Until.")]
        )
      }
      try await deliverNativeTest()
    case .script:
      try deliverScriptTest()
    }
  }

  func sync(events: [CalendarEvent], leadMinutes: Int, enabled: Bool, includeInProgress: Bool = false) async {
    let events = remindableEvents(events, now: Date(), includeInProgress: includeInProgress)
    switch backend {
    case .native:
      await syncNative(events: events, leadMinutes: leadMinutes, enabled: enabled)
    case .script:
      syncScript(events: events, leadMinutes: leadMinutes, enabled: enabled)
    }
  }

  // MARK: - Native backend (UNCalendarNotificationTrigger)

  /// Builds the identifier for an event notification. Encodes the event and
  /// its start time (and lead minutes) so a rescheduled event, or a changed
  /// lead time, naturally produces a new identifier rather than colliding
  /// with a stale pending/delivered one.
  private func nativeIdentifier(for event: CalendarEvent, leadMinutes: Int) -> String {
    "\(Self.eventNotificationPrefix)\(event.account.email)-\(event.id)-" +
      "\(event.startDate.timeIntervalSince1970)-lead\(leadMinutes)"
  }

  /// Our pending event reminders, excluding snoozed copies: those are one-shot
  /// and fire regardless of the current events.
  private func ownedPending() async -> [String: ReminderContent] {
    let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
    var owned: [String: ReminderContent] = [:]
    for request in pending
    where request.identifier.hasPrefix(Self.eventNotificationPrefix) && !request.identifier.contains("-snooze-") {
      owned[request.identifier] = Self.reminderContent(of: request.content)
    }
    return owned
  }

  /// Withdraws every reminder the system would fire on its own. Called before
  /// the Mac sleeps or Until quits: the system would otherwise fire overdue
  /// reminders on wake from what it knew before, for events that may since
  /// have been cancelled, moved, or already started. Synchronous because
  /// neither moment waits for async work.
  func withdrawPending() {
    guard backend == .native else { return }
    let now = Date()
    let unfired = issued.filter { $0.value > now }.map(\.key)
    guard !unfired.isEmpty else { return }
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: unfired)
    for identifier in unfired {
      issued[identifier] = nil
    }
  }

  private func syncNative(events: [CalendarEvent], leadMinutes: Int, enabled: Bool) async {
    let center = UNUserNotificationCenter.current()

    guard enabled else {
      let owned = await ownedPending()
      if !owned.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: Array(owned.keys))
      }
      issued.removeAll()
      return
    }

    await requestAuthorization()

    let now = Date()
    let lead = TimeInterval(max(0, leadMinutes) * 60)
    let desired = events
      .map { event in
        PlannedReminder(
          identifier: nativeIdentifier(for: event, leadMinutes: leadMinutes),
          fireDate: event.startDate.addingTimeInterval(-lead),
          content: reminderContent(for: event)
        )
      }

    let plan = NotificationPlan.make(
      desired: desired,
      pending: await ownedPending(),
      issued: Set(issued.keys),
      now: now
    )
    if !plan.remove.isEmpty {
      center.removePendingNotificationRequests(withIdentifiers: plan.remove)
      for identifier in plan.remove {
        issued[identifier] = nil
      }
    }
    // Forget identifiers no longer wanted, so the map doesn't grow across a
    // long-running session.
    let wanted = Set(desired.map(\.identifier))
    issued = issued.filter { wanted.contains($0.key) }

    for item in plan.schedule {
      let components = Calendar.current.dateComponents(
        [.year, .month, .day, .hour, .minute, .second],
        from: item.fireDate
      )
      await add(item, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
      issued[item.identifier] = item.fireDate
    }
    for item in plan.deliverNow {
      await add(item, trigger: nil)
      issued[item.identifier] = now
    }
  }

  private func add(_ item: PlannedReminder, trigger: UNNotificationTrigger?) async {
    let request = UNNotificationRequest(
      identifier: item.identifier, content: nativeContent(item.content), trigger: trigger
    )
    try? await UNUserNotificationCenter.current().add(request)
  }

  private func reminderContent(for event: CalendarEvent) -> ReminderContent {
    ReminderContent(
      title: event.title,
      body: notificationBody(for: event),
      category: notificationCategoryIdentifier(for: event),
      eventURL: EventLinks.eventURLString(for: event),
      joinURL: EventLinks.conferenceURLString(for: event)
    )
  }

  private static func reminderContent(of content: UNNotificationContent) -> ReminderContent {
    ReminderContent(
      title: content.title,
      body: content.body,
      category: content.categoryIdentifier,
      eventURL: content.userInfo["eventURL"] as? String ?? "",
      joinURL: content.userInfo["joinURL"] as? String ?? ""
    )
  }

  private func nativeContent(_ reminder: ReminderContent) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = reminder.title
    content.body = reminder.body
    content.sound = .default
    content.categoryIdentifier = reminder.category
    content.userInfo = ["eventURL": reminder.eventURL, "joinURL": reminder.joinURL]
    return content
  }

  private func deliverNativeTest() async throws {
    let content = UNMutableNotificationContent()
    content.title = loc("Test Notification")
    content.body = loc("Until notifications are working.")
    content.sound = .default

    let request = UNNotificationRequest(
      identifier: "test-\(UUID().uuidString)",
      content: content,
      trigger: nil
    )

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      UNUserNotificationCenter.current().add(request) { error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume()
        }
      }
    }
  }

  // MARK: - Script backend (osascript, dev/non-.app runs)

  private func syncScript(events: [CalendarEvent], leadMinutes: Int, enabled: Bool) {
    for timer in scriptTimers.values {
      timer.invalidate()
    }
    scriptTimers.removeAll()
    guard enabled else { return }

    let now = Date()
    let lead = TimeInterval(max(0, leadMinutes) * 60)
    for event in events {
      let fireDate = max(event.startDate.addingTimeInterval(-lead), now.addingTimeInterval(1))
      let id = "\(event.account.email)-\(event.id)"
      let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
        Task { @MainActor in
          self?.deliverScript(event)
          self?.scriptTimers[id] = nil
        }
      }
      scriptTimers[id] = timer
      RunLoop.main.add(timer, forMode: .common)
    }
  }

  private func deliverScript(_ event: CalendarEvent) {
    let body = appleScriptString(notificationBody(for: event))
    let title = appleScriptString(event.title)
    let script = """
    display notification \(body) with title \(title) sound name "default"
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script]
    try? process.run()
  }

  private func deliverScriptTest() throws {
    let body = appleScriptString(loc("Until notifications are working."))
    let title = appleScriptString(loc("Test Notification"))
    let script = """
    display notification \(body) with title \(title) sound name "default"
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script]
    try process.run()
  }

  // MARK: - Shared content helpers

  private static let shortTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .none
    formatter.timeStyle = .short
    return formatter
  }()

  private func notificationBody(for event: CalendarEvent) -> String {
    let when = loc("Starts at %@", Self.shortTimeFormatter.string(from: event.startDate))
    let provider = EventLinks.meetingProvider(for: event)?.label ?? ""
    return [when, provider, EventLinks.displayLocation(for: event)].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private func notificationCategoryIdentifier(for event: CalendarEvent) -> String {
    switch EventLinks.meetingProvider(for: event) {
    case .googleMeet:
      return "event-reminder-meet"
    case .zoom:
      return "event-reminder-zoom"
    case .teams:
      return "event-reminder-teams"
    case .webex:
      return "event-reminder-webex"
    case nil:
      return "event-reminder"
    default:
      return "event-reminder-video"
    }
  }

  private func appleScriptString(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    if response.actionIdentifier == "snooze" {
      let original = response.notification.request
      let snoozed = UNMutableNotificationContent()
      let originalContent = original.content
      snoozed.title = originalContent.title
      snoozed.body = originalContent.body
      snoozed.sound = originalContent.sound
      snoozed.categoryIdentifier = originalContent.categoryIdentifier
      snoozed.userInfo = originalContent.userInfo

      let identifier = await MainActor.run { () -> String in
        Self.snoozeCounter += 1
        return "\(original.identifier)-snooze-\(Self.snoozeCounter)"
      }

      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 300, repeats: false)
      let request = UNNotificationRequest(identifier: identifier, content: snoozed, trigger: trigger)
      try? await UNUserNotificationCenter.current().add(request)
      return
    }

    let userInfo = response.notification.request.content.userInfo
    let joinURL = (userInfo["joinURL"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let preferredURL: String?
    switch response.actionIdentifier {
    case "join":
      preferredURL = joinURL
    case "open":
      preferredURL = userInfo["eventURL"] as? String
    case UNNotificationDefaultActionIdentifier:
      preferredURL = joinURL ?? (userInfo["eventURL"] as? String)
    default:
      preferredURL = userInfo["eventURL"] as? String
    }

    guard let urlString = preferredURL,
          !urlString.isEmpty,
          let url = URL(string: urlString)
    else { return }

    await MainActor.run {
      if urlString == joinURL {
        EventLinks.openMeeting(url, preferDesktopApp: prefersDesktopApps)
      } else {
        NSWorkspace.shared.open(url)
      }
    }
  }
}
