import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model: AppModel
  private var statusController: StatusBarController?
  private var showAgendaOnLaunch = false

  init(options: AppRuntimeOptions = .fromProcess()) {
    model = AppModel(options: options)
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    statusController = StatusBarController(model: model)
    if model.needsSetup {
      statusController?.showSetup()
    } else if showAgendaOnLaunch {
      statusController?.showPopover()
      showAgendaOnLaunch = false
    }
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    guard urls.contains(where: { $0.scheme == "until" && $0.host == "agenda" }) else { return }
    if let statusController {
      statusController.showPopover()
    } else {
      showAgendaOnLaunch = true
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    statusController?.reopen()
    return false
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }
}

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
  private enum StatusContent: Equatable {
    case event(when: String, title: String, maximumTitleCharacters: Int)
    case plain(String)
    case empty
  }

  private struct Sample {
    var model: AppModel
    var popover: NSPopover
    var updates: AnyCancellable
    /// The compression the status item's fixed width was measured at.
    var heldCompression: AutomaticCompression?
  }

  private enum AutomaticCompression: Equatable {
    case expanded
    /// Zero keeps only the event time; positive values keep that many title
    /// characters (including the ellipsis when truncation is needed).
    case titleLimit(Int)
    case iconOnly
  }

  private static let automaticTitleReductionStep = 4
  private static let occlusionCheckDelay: TimeInterval = 0.08
  /// A new status item sits off screen until macOS places it, which is not a full menubar.
  private static let placementGrace: TimeInterval = 1

  /// Trimmed so the title hugs the chevron. Status item windows pack flush
  /// (zero gap), so without a title the trim would only eat the margin to the
  /// neighboring menubar icon — icon-only states use the full canvas instead.
  private static let titledStatusImage = makeStatusImage(trailingCanvasTrim: 2)
  private static let iconOnlyStatusImage = makeStatusImage(trailingCanvasTrim: 0)

  private static func makeStatusImage(trailingCanvasTrim: CGFloat) -> NSImage {
    let image = BrandIcon.menubarImage(trailingCanvasTrim: trailingCanvasTrim)
    image.accessibilityDescription = "Until"
    return image
  }

  private let model: AppModel
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let popover = NSPopover()
  private var cancellables = Set<AnyCancellable>()
  private var settingsWindow: NSWindow?
  private var setup: SetupWindowController?
  /// Stands in for the real model and popover while setup shows the sample day.
  private var sample: Sample?
  private var hotkeyManager: HotkeyManager?
  private var joinHotkeyManager: HotkeyManager?
  /// When true the menubar shows only the icon, hiding the event text. Toggled by
  /// right-clicking the status item; in-memory only (resets on relaunch).
  private var collapsed = false
  private var statusContent = StatusContent.empty
  private var automaticCompression = AutomaticCompression.expanded
  private var occlusionCheckGeneration = 0
  private let createdAt = Date()
  private var wasPlaced = false

  init(model: AppModel) {
    self.model = model
    super.init()
    hotkeyManager = HotkeyManager(id: 1) { [weak self] in
      self?.hotkeyToggle()
    }
    joinHotkeyManager = HotkeyManager(id: 2) { [weak self] in
      guard let self else { return }
      if !self.model.joinNextMeeting() { self.shakeStatusItem() }
    }
    popover.behavior = .transient
    configure(popover, showing: model)

    if let button = item.button {
      button.image = Self.iconOnlyStatusImage
      button.imageHugsTitle = true
      button.action = #selector(togglePopover(_:))
      button.target = self
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    model.$state.combineLatest(model.$config).sink { [weak self] state, config in
      guard let self, self.sample == nil else { return }
      self.updateStatus(state: state, config: config, now: Date())
    }.store(in: &cancellables)
    model.$config
      .map { ($0.hotkeyEnabled, $0.hotkeyPreset) }
      .removeDuplicates { $0 == $1 }
      .sink { [weak self] enabled, preset in
        self?.applyHotkey(enabled: enabled, preset: preset)
      }
      .store(in: &cancellables)
    model.$config
      .map { ($0.joinHotkeyEnabled, $0.joinHotkeyPreset) }
      .removeDuplicates { $0 == $1 }
      .sink { [weak self] enabled, preset in
        if enabled {
          self?.joinHotkeyManager?.register(presetId: preset)
        } else {
          self?.joinHotkeyManager?.unregister()
        }
      }
      .store(in: &cancellables)
    observeMenubarAvailability()
  }

  private func configure(_ popover: NSPopover, showing model: AppModel) {
    popover.delegate = self
    popover.contentSize = NSSize(width: 390, height: 520)
    popover.contentViewController = NSHostingController(rootView: PanelView(
      model: model,
      openSettings: { [weak self] in self?.showSettings() },
      openSetup: { [weak self] in self?.showSetup(at: .connect) }
    ))
  }

  /// Swaps the menubar text and panel over to `sampleModel`; nil restores the real ones.
  private func showSample(_ sampleModel: AppModel?) {
    guard sample?.model !== sampleModel else { return }
    sample?.popover.close()
    sample = nil
    item.length = NSStatusItem.variableLength
    item.button?.alignment = sampleModel == nil ? .center : .left
    guard let sampleModel else {
      refreshStatus()
      return
    }
    automaticCompression = .expanded
    let samplePopover = NSPopover()
    // Stays open while the user drags the time in the setup window.
    samplePopover.behavior = .applicationDefined
    configure(samplePopover, showing: sampleModel)
    let updates = sampleModel.$state.sink { [weak self, weak sampleModel] state in
      guard let self, let sampleModel else { return }
      self.updateStatus(state: state, config: sampleModel.config, now: sampleModel.now)
    }
    sample = Sample(model: sampleModel, popover: samplePopover, updates: updates)
    refreshStatus()
  }

  /// Opens the sample panel without taking the keyboard from the setup window.
  /// Returns nil, with the panel closed, when the menubar has no room for Until.
  private func openSamplePanel() -> NSWindow? {
    guard let button = item.button, let popover = sample?.popover else { return nil }
    guard button.window.map(MenubarVisibility.isShown) == true else {
      popover.close()
      return nil
    }
    if !popover.isShown {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
    let window = popover.contentViewController?.view.window
    window?.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    return window
  }

  private func refreshStatus() {
    let shown = sample?.model ?? model
    updateStatus(state: shown.state, config: shown.config, now: shown.now)
  }

  private func observeMenubarAvailability() {
    NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
      .merge(with: NotificationCenter.default.publisher(for: NSWindow.didMoveNotification))
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notification in
        guard
          let self,
          let window = notification.object as? NSWindow,
          window === self.item.button?.window,
          !MenubarVisibility.isShown(window)
        else { return }
        self.scheduleOcclusionCheck()
      }
      .store(in: &cancellables)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, self.sample == nil || self.automaticCompression == .iconOnly else { return }
        self.retryExpandedStatus()
      }
      .store(in: &cancellables)
    NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.retryExpandedStatus()
      }
      .store(in: &cancellables)
  }

  private func applyHotkey(enabled: Bool, preset: String) {
    if enabled {
      hotkeyManager?.register(presetId: preset)
    } else {
      hotkeyManager?.unregister()
    }
  }

  @objc private func togglePopover(_ sender: NSStatusBarButton) {
    // Right-click hides/reveals the event text, leaving just the icon — a quick
    // way to reclaim menubar width when the next event's title runs long.
    if NSApp.currentEvent?.type == .rightMouseUp {
      collapsed.toggle()
      if !collapsed {
        automaticCompression = .expanded
      }
      refreshStatus()
      return
    }
    // ⌥-click joins the meeting shown in the menubar instead of opening the
    // popover. If it has no conference URL, shake the icon rather than silently
    // opening a different meeting or the popover.
    if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
      if !model.joinMenubarMeeting() { shakeStatusItem() }
      return
    }
    togglePopover(relativeTo: sender)
  }

  /// A quick left-right shake of the status item — feedback for an ⌥-click when
  /// the shown meeting has nothing to join.
  private func shakeStatusItem() {
    guard let button = item.button else { return }
    button.wantsLayer = true
    guard let layer = button.layer else { return }
    let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
    shake.values = [0, -4, 4, -3, 3, -2, 2, 0]
    shake.keyTimes = [0, 0.14, 0.28, 0.42, 0.56, 0.70, 0.85, 1]
    shake.duration = 0.42
    shake.isAdditive = true
    layer.add(shake, forKey: "shake")
  }

  private func togglePopover(relativeTo sender: NSStatusBarButton) {
    let popover = sample?.popover ?? self.popover
    if popover.isShown {
      // Setup's sample panel stays up until its step is over.
      if sample == nil { popover.performClose(sender) }
    } else {
      popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
      popover.contentViewController?.view.window?.makeKey()
    }
  }

  func showPopover() {
    guard let button = item.button else { return }
    NSApp.activate(ignoringOtherApps: true)
    if !popover.isShown {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      popover.contentViewController?.view.window?.makeKey()
    }
  }

  /// Toggle the popover from a source other than a mouse click (global hotkey),
  /// activating the app so the popover receives key focus.
  private func hotkeyToggle() {
    guard let button = item.button else { return }
    NSApp.activate(ignoringOtherApps: true)
    togglePopover(relativeTo: button)
  }

  /// Injects an opaque backdrop behind the popover's frame view so the whole
  /// popover — rounded corners and arrow included — renders solid instead of
  /// NSPopover's default frosted material. `PanelView` paints the same color
  /// behind its own content, but SwiftUI can only cover the content rect, not
  /// the popover chrome, which is why this reaches into the frame view.
  func popoverWillShow(_ notification: Notification) {
    NotificationCenter.default.post(name: .untilPopoverWillShow, object: nil)
    guard
      let popover = notification.object as? NSPopover,
      let frameView = popover.contentViewController?.view.window?.contentView?.superview,
      !frameView.subviews.contains(where: { $0 is OpaquePopoverBackdropView })
    else { return }
    let backdrop = OpaquePopoverBackdropView(frame: frameView.bounds)
    backdrop.wantsLayer = true
    backdrop.autoresizingMask = [.width, .height]
    frameView.addSubview(backdrop, positioned: .below, relativeTo: nil)
  }

  nonisolated func popoverDidClose(_ notification: Notification) {
    Task { @MainActor in
      model.collapseEventDetails()
    }
  }

  private func updateStatus(state: AppState, config: AppConfig, now: Date) {
    let nextContent: StatusContent
    if let next = state.next {
      let when: String
      if next.allDay {
        when = loc("all-day")
      } else if next.startDate <= now && next.endDate > now {
        // Event already underway: show time remaining instead of "now".
        let remaining = roundedMinutes(from: now, to: next.endDate)
        when = loc("%@ left", relativeWhen(remaining))
      } else if next.startMinutesFromNow <= 0 {
        // Starts within the next half minute: "in now" reads wrong.
        when = loc("now")
      } else {
        when = loc("in %@", relativeWhen(next.startMinutesFromNow))
      }
      nextContent = .event(
        when: when,
        title: config.menubarShowsTitle ? next.title : "",
        maximumTitleCharacters: config.maxTitleLength
      )
    } else if state.auth.authenticated && state.events.isEmpty && state.allDayEvents.isEmpty && state.lastError == nil {
      nextContent = .plain(loc("No events"))
    } else {
      nextContent = .empty
    }
    if nextContent != statusContent {
      statusContent = nextContent
      // Retrying the full title on every scrub would make the sample panel jump.
      if sample == nil { automaticCompression = .expanded }
    }
    applyStatusTitle()
    guard let button = item.button else { return }
    button.toolTip = state.lastError
      ?? state.next.map { tooltip(for: $0, state: state, now: now) }
      ?? (
        state.auth.authenticated && state.events.isEmpty && state.allDayEvents.isEmpty
          ? loc("No events to show")
          : loc("No current or imminent events")
      )
    scheduleOcclusionCheck()
  }

  private func applyStatusTitle() {
    guard let button = item.button else { return }
    // A manual collapse always wins over automatic fitting. It is intentionally
    // dimmed; an automatic icon-only fallback stays visually active.
    guard !collapsed else {
      button.title = ""
      button.image = Self.iconOnlyStatusImage
      button.appearsDisabled = true
      return
    }

    button.appearsDisabled = false
    if let sample, sample.heldCompression != automaticCompression { holdStatusWidth(of: button) }
    show(statusTitle(for: statusContent), on: button)
  }

  private func show(_ title: String, on button: NSStatusBarButton) {
    button.title = title
    button.image = title.isEmpty ? Self.iconOnlyStatusImage : Self.titledStatusImage
  }

  private func statusTitle(for content: StatusContent) -> String {
    switch (content, automaticCompression) {
    case (_, .iconOnly), (.empty, _):
      return ""
    case let (.plain(text), _):
      return text
    case let (.event(when, title, maximumTitleCharacters), .expanded):
      let renderedTitle = truncatedMenubarTitle(title, maximumCharacters: maximumTitleCharacters)
      return renderedTitle.isEmpty ? when : "\(when) \(renderedTitle)"
    case let (.event(when, title, maximumTitleCharacters), .titleLimit(limit)):
      let renderedTitle = truncatedMenubarTitle(
        title,
        maximumCharacters: min(maximumTitleCharacters, limit)
      )
      return renderedTitle.isEmpty ? when : "\(when) \(renderedTitle)"
    }
  }

  /// The panel hangs from the status item, so an item that changes width with
  /// every title would drag the panel around while the user scrubs the day.
  private func holdStatusWidth(of button: NSStatusBarButton) {
    guard case let .event(_, _, maximumTitleCharacters) = statusContent else { return }
    sample?.heldCompression = automaticCompression
    guard automaticCompression != .iconOnly else {
      item.length = NSStatusItem.variableLength
      return
    }
    let longestTimes = [loc("%@ left", relativeWhen(59)), loc("in %@", relativeWhen(59))]
    var width: CGFloat = 0
    for meeting in SampleDay.meetings {
      for when in longestTimes {
        show(statusTitle(for: .event(
          when: when,
          title: loc(meeting.title),
          maximumTitleCharacters: maximumTitleCharacters
        )), on: button)
        width = max(width, button.intrinsicContentSize.width.rounded(.up))
      }
    }
    item.length = width
  }

  private func retryExpandedStatus() {
    guard !collapsed else { return }
    automaticCompression = .expanded
    applyStatusTitle()
    scheduleOcclusionCheck()
  }

  private func scheduleOcclusionCheck() {
    guard !collapsed else {
      occlusionCheckGeneration += 1
      return
    }
    occlusionCheckGeneration += 1
    let generation = occlusionCheckGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.occlusionCheckDelay) { [weak self] in
      guard let self, self.occlusionCheckGeneration == generation else { return }
      self.compressIfOccluded()
    }
  }

  private func compressIfOccluded() {
    guard
      !collapsed,
      let button = item.button,
      let window = button.window
    else { return }

    guard !MenubarVisibility.isShown(window) else {
      wasPlaced = true
      return
    }
    guard wasPlaced || Date().timeIntervalSince(createdAt) > Self.placementGrace else {
      scheduleOcclusionCheck()
      return
    }
    guard let nextCompression = nextAutomaticCompression() else { return }

    automaticCompression = nextCompression
    applyStatusTitle()
    scheduleOcclusionCheck()
  }

  private func nextAutomaticCompression() -> AutomaticCompression? {
    switch (statusContent, automaticCompression) {
    case (_, .iconOnly), (.empty, _):
      return nil
    case (.plain, _):
      return .iconOnly
    case let (.event(_, title, maximumTitleCharacters), .expanded):
      let renderedCount = min(title.count, maximumTitleCharacters)
      return .titleLimit(max(0, renderedCount - Self.automaticTitleReductionStep))
    case let (.event, .titleLimit(limit)) where limit > 0:
      return .titleLimit(max(0, limit - Self.automaticTitleReductionStep))
    case (.event, .titleLimit):
      return .iconOnly
    }
  }

  /// Tooltip for the shown event, with a count of other timed events still to
  /// come today appended when there are any.
  private func tooltip(for event: CalendarEvent, state: AppState, now: Date) -> String {
    let base = event.allDay
      ? loc("%@ - all-day", event.title)
      : loc("%1$@ - %2$@", event.title, clock(event.startDate))
    let calendar = Calendar.current
    let moreToday = state.events.filter { other in
      other.startDate > now
        && calendar.isDateInToday(other.startDate)
        && other.actionKey != event.actionKey
    }.count
    return moreToday > 0 ? loc("%1$@ (%2$d more today)", base, moreToday) : base
  }

  func reopen() {
    if let setup {
      setup.show()
    } else {
      showSettings()
    }
  }

  func showSetup(at step: SetupStep = .open) {
    popover.performClose(nil)
    if setup == nil {
      setup = SetupWindowController(
        model: model,
        step: step,
        statusButton: item.button,
        showSample: { [weak self] in self?.showSample($0) },
        openSamplePanel: { [weak self] in self?.openSamplePanel() },
        onClose: { [weak self] finished in
          guard let self else { return }
          self.setup = nil
          guard finished else { return }
          self.model.markSetupFinished()
          self.showPopover()
        }
      )
    }
    setup?.show()
  }

  func showSettings() {
    if let settingsWindow {
      settingsWindow.center()
      settingsWindow.makeKeyAndOrderFront(nil)
      clearInitialTextFocus(in: settingsWindow)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let controller = NSHostingController(
      rootView: SettingsView(model: model, openSetup: { [weak self] in self?.showSetup() })
    )
    let window = NSWindow(contentViewController: controller)
    window.title = loc("Until Settings")
    window.setContentSize(NSSize(width: 780, height: 640))
    window.contentMinSize = NSSize(width: 720, height: 480)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.isReleasedWhenClosed = false
    settingsWindow = window
    window.center()
    window.makeKeyAndOrderFront(nil)
    clearInitialTextFocus(in: window)
    NSApp.activate(ignoringOtherApps: true)
  }

  private func clearInitialTextFocus(in window: NSWindow) {
    DispatchQueue.main.async {
      window.makeFirstResponder(nil)
    }
  }
}

/// Whether macOS found room for a status item.
enum MenubarVisibility {
  @MainActor
  static func isShown(_ itemWindow: NSWindow) -> Bool {
    itemWindow.occlusionState.contains(.visible)
      && isInMenubar(itemWindow.frame, screens: NSScreen.screens.map(\.frame))
  }

  /// macOS 27 reports items that don't fit as visible, but parks them off screen.
  static func isInMenubar(_ item: NSRect, screens: [NSRect]) -> Bool {
    let center = NSPoint(x: item.midX, y: item.midY)
    return screens.contains { $0.contains(center) && center.y > $0.maxY - 60 }
  }
}

/// Truncates by Swift `Character`, so emoji and composed characters are never
/// split. The ellipsis counts toward the requested menubar character limit.
func truncatedMenubarTitle(_ title: String, maximumCharacters: Int) -> String {
  guard maximumCharacters > 0 else { return "" }
  guard title.count > maximumCharacters else { return title }
  guard maximumCharacters > 1 else { return "…" }
  return String(title.prefix(maximumCharacters - 1)) + "…"
}

func relativeWhen(_ minutes: Int) -> String {
  if minutes <= 0 { return loc("now") }
  if minutes < 60 { return "\(minutes)m" }
  let hours = minutes / 60
  let mins = minutes % 60
  return mins == 0 ? "\(hours)h" : "\(hours)h\(mins)m"
}

/// Whole minutes between two instants for countdown UI. Values are rounded to
/// the nearest minute and clamped at zero once the target has passed.
func roundedMinutes(from start: Date, to end: Date) -> Int {
  max(0, Int((end.timeIntervalSince(start) / 60).rounded()))
}

// Cached formatters: `clock` runs per visible row on every render, so a fresh
// `DateFormatter` per call is measurable overhead. Hoisted to file scope.
private let clockFormatter: DateFormatter = {
  let formatter = DateFormatter()
  formatter.timeStyle = .short
  formatter.dateStyle = .none
  return formatter
}()

private let dayHeaderFormatter: DateFormatter = {
  let formatter = DateFormatter()
  formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
  return formatter
}()

func clock(_ date: Date) -> String {
  clockFormatter.string(from: date)
}

/// Width of the time column in the event list, measured from the widest string
/// that can actually appear there in the current locale (a 12-hour "10:00 PM"
/// is far wider than a 24-hour "22:00", and the all-day label shares the same
/// column). Sizing to the real content avoids a fixed width that leaves dead
/// space between the time and the event title in 24-hour locales.
func clockColumnWidth() -> CGFloat {
  // Bold covers the emphasized labels; measuring the AM/PM at full size
  // leaves a little slack where the label shrinks it.
  let font = NSFont.monospacedDigitSystemFont(
    ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize,
    weight: .bold)
  // A morning and an evening time so the widest AM/PM form is covered, plus the
  // all-day label which renders in the same column.
  var candidates = [loc("all-day")]
  var components = DateComponents()
  components.year = 2000; components.month = 1; components.day = 1; components.minute = 0
  for hour in [10, 22] {
    components.hour = hour
    if let date = Calendar.current.date(from: components) {
      candidates.append(clock(date))
    }
  }
  let widest = candidates
    .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
    .max() ?? 0
  return ceil(widest) + Theme.Spacing.xs
}

func dayHeader(_ day: Date, now: Date = Date()) -> String {
  let calendar = Calendar.current
  if calendar.isDate(day, inSameDayAs: now) { return loc("Today") }
  if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
     calendar.isDate(day, inSameDayAs: tomorrow) {
    return loc("Tomorrow")
  }
  return dayHeaderFormatter.string(from: day)
}

/// See `StatusBarController.popoverWillShow`. `updateLayer` (rather than a
/// stored CGColor) keeps the color tracking light/dark appearance switches
/// while the popover stays open.
private final class OpaquePopoverBackdropView: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
  }
}
