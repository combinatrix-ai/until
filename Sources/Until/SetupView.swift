import SwiftUI

struct SetupView: View {
  @ObservedObject var model: AppModel
  @ObservedObject var flow: SetupFlow
  var finish: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      if flow.step == .open {
        SetupOpening()
          .frame(height: 280)
      }
      VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
        VStack(alignment: .leading, spacing: 6) {
          Text(heading.title)
            .font(.title2.weight(.bold))
          Text(heading.detail)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        switch flow.step {
        case .open: EmptyView()
        case .sample: SetupSample(day: $flow.day)
        case .connect: SetupConnections(model: model)
        case .place: loginRow
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, flow.step == .open ? 20 : 44)
      footer
    }
    .frame(width: 430)
    .background(Color(nsColor: .textBackgroundColor))
    .tint(BrandColor.action)
    .ignoresSafeArea()
  }

  private var heading: (title: String, detail: String) {
    switch flow.step {
    case .open:
      return (
        loc("Your next meeting, always in the menubar."),
        loc("Until counts down to it, so you can stop checking the clock.")
      )
    case .sample:
      return (loc("Move through a sample day."), loc("Drag the time and watch the menubar."))
    case .connect:
      return (
        loc("Choose where your meetings come from."),
        loc("One is enough. You can change this later in Settings.")
      )
    case .place where flow.statusItemIsHidden:
      return (
        loc("Your menubar is full."),
        loc("macOS is hiding Until. Quit another menubar app to make room for it.")
      )
    case .place:
      return (
        loc("Until lives up here."),
        loc("Click it any time. There’s no Dock icon and no window to keep open.")
      )
    }
  }

  @ViewBuilder
  private var loginRow: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
      SettingRow(loc("Launch at login"), subtitle: loc("Change this later in Settings.")) {
        Toggle(loc("Launch at login"), isOn: Binding(
          get: { model.launchAtLoginEnabled },
          set: { model.setLaunchAtLogin($0) }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .disabled(!model.launchAtLoginAvailable)
      }
      if let error = model.launchAtLoginError {
        InlineErrorView(message: error)
      }
    }
    .card(.inset, padding: Theme.Spacing.md)
  }

  private var footer: some View {
    HStack(spacing: Theme.Spacing.sm) {
      HStack(spacing: 6) {
        ForEach(SetupStep.allCases, id: \.self) { step in
          Circle()
            .fill(step == flow.step ? BrandColor.action : Color.primary.opacity(0.15))
            .frame(width: 7, height: 7)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(loc("Step %1$d of %2$d", flow.step.rawValue + 1, SetupStep.allCases.count))
      Spacer()
      if flow.step == .open {
        Button(loc("Skip setup")) {
          model.startSamplePreview()
          finish()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
      } else {
        Button(loc("Back")) { flow.goBack() }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
      }
      Button(primaryLabel, action: primaryAction)
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(flow.step == .connect && model.isSigningIn)
    }
    .controlSize(.large)
    .padding(.leading, 24)
    .padding(.trailing, Theme.Spacing.lg)
    .padding(.vertical, Theme.Spacing.lg)
  }

  private var primaryLabel: String {
    switch flow.step {
    case .open, .sample: return loc("Continue")
    case .connect: return model.hasConnectedCalendars ? loc("Continue") : loc("Use the sample day")
    case .place: return loc("Done")
    }
  }

  private func primaryAction() {
    switch flow.step {
    case .open, .sample:
      flow.advance()
    case .connect:
      model.startSamplePreview()
      flow.advance()
    case .place:
      finish()
    }
  }
}

/// The dot travels through the day and stops short of the chevron, forming the
/// app's mark as the countdown lands.
private struct SetupOpening: View {
  private static let duration: TimeInterval = 2.1
  private static let dotSize: CGFloat = 46

  @State private var start = Date()
  @State private var finished = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: finished || reduceMotion)) { context in
      let elapsed = min(1, max(0, context.date.timeIntervalSince(start) / Self.duration))
      scene(progress: finished || reduceMotion ? 1 : 1 - pow(1 - elapsed, 3))
    }
    .background(BrandColor.mark)
    .accessibilityHidden(true)
    .task {
      start = Date()
      try? await Task.sleep(for: .seconds(Self.duration))
      finished = true
    }
  }

  private func scene(progress: Double) -> some View {
    GeometryReader { proxy in
      let rest = proxy.size.width / 2 - 51
      let dotX = -Self.dotSize + (rest + Self.dotSize) * progress
      let midY = proxy.size.height / 2
      ZStack {
        Path { path in
          for tickX in stride(from: CGFloat(0), to: proxy.size.width, by: 24)
          where tickX > dotX + Self.dotSize / 2 {
            path.addRect(CGRect(x: tickX, y: midY - 5, width: 2, height: 10))
          }
        }
        .fill(.white.opacity(0.55))
        Circle()
          .fill(.white)
          .frame(width: Self.dotSize, height: Self.dotSize)
          .position(x: dotX, y: midY)
        Path { path in
          let left = proxy.size.width / 2 + 12
          path.move(to: CGPoint(x: left, y: midY - 42))
          path.addLine(to: CGPoint(x: left + 42, y: midY))
          path.addLine(to: CGPoint(x: left, y: midY + 42))
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round))
        Text(verbatim: countdown(progress))
          .font(.system(size: 19, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(.white)
          .position(x: proxy.size.width / 2, y: midY + 90)
      }
    }
    .clipped()
  }

  private func countdown(_ progress: Double) -> String {
    let minutes = Int((120 - 113 * progress).rounded())
    return "\(loc("in %@", relativeWhen(minutes))) \(loc("Design review"))"
  }
}

private struct SetupSample: View {
  @Binding var day: SampleDay

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
      VStack(spacing: Theme.Spacing.md) {
        ForEach(SampleDay.meetings) { meeting in
          row(meeting)
        }
      }
      .card(.inset, padding: Theme.Spacing.md)
      VStack(spacing: Theme.Spacing.xs) {
        HStack {
          Text(loc("Time"))
          Spacer()
          Text(clock(SampleDay.date(atMinute: day.minute)))
            .monospacedDigit()
        }
        .fontWeight(.medium)
        Slider(
          value: Binding(
            get: { Double(day.minute) },
            set: { day.minute = Int($0.rounded()) }
          ),
          in: Double(SampleDay.range.lowerBound)...Double(SampleDay.range.upperBound)
        )
        .accessibilityLabel(loc("Time"))
        .accessibilityValue(clock(SampleDay.date(atMinute: day.minute)))
      }
    }
  }

  private func row(_ meeting: SampleDay.Meeting) -> some View {
    let isNext = meeting == day.next
    return HStack(spacing: Theme.Spacing.sm) {
      Text(clock(SampleDay.date(atMinute: meeting.minute)))
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .leading)
      Circle()
        .fill(isNext ? BrandColor.mark : Color.primary.opacity(0.2))
        .frame(width: 9, height: 9)
      Text(loc(meeting.title))
        .fontWeight(isNext ? .semibold : .regular)
        .foregroundStyle(meeting.minute <= day.minute ? .secondary : .primary)
      Spacer()
      if isNext {
        Text(day.menubar.when)
          .font(.callout.monospacedDigit().weight(.semibold))
          .foregroundStyle(BrandColor.action)
      }
    }
  }
}

private struct SetupConnections: View {
  @ObservedObject var model: AppModel

  var body: some View {
    VStack(spacing: 0) {
      ConnectionRow(
        title: loc("Calendars on this Mac"),
        detail: loc("iCloud, Google, Outlook and anything else in the Calendar app. No sign-in."),
        status: macStatus
      )
      Divider()
      ConnectionRow(
        title: loc("Google account"),
        detail: loc("Adds one-click meeting notes and Google Meet links."),
        status: googleStatus,
        error: model.signInError
      )
      GoogleDataDisclosureView()
        .padding([.horizontal, .bottom], Theme.Spacing.md)
    }
    .card(.inset, padding: 0)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      model.retryMacCalendarsIfAllowed()
    }
  }

  private var macStatus: ConnectionRow.Status {
    if model.usesMacCalendars { return .connected }
    if let error = model.macCalendarError {
      return .blocked(message: error, openSettings: model.openCalendarPrivacySettings)
    }
    return .available(label: loc("Allow…"), connect: model.enableMacCalendars)
  }

  private var googleStatus: ConnectionRow.Status {
    if !model.state.auth.accounts.isEmpty, !model.isPreviewingSample { return .connected }
    if model.isSigningIn { return .waiting(cancel: model.cancelSignIn) }
    return .available(label: loc("Sign in…"), connect: model.startLogin)
  }
}

/// One thing the app can connect to: what it is for, and where it stands.
private struct ConnectionRow: View {
  enum Status {
    case available(label: String, connect: () -> Void)
    case waiting(cancel: () -> Void)
    case connected
    case blocked(message: String, openSettings: () -> Void)
  }

  var title: String
  var detail: String
  var status: Status
  var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
      HStack(spacing: Theme.Spacing.md) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .fontWeight(.semibold)
          Text(detail)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        control
          .fixedSize()
      }
      if case let .blocked(message, _) = status {
        InlineErrorView(message: message)
      }
      if let error {
        InlineErrorView(message: error)
      }
    }
    .padding(Theme.Spacing.md)
  }

  @ViewBuilder
  private var control: some View {
    switch status {
    case let .available(label, connect):
      Button(label, action: connect)
    case let .waiting(cancel):
      HStack(spacing: Theme.Spacing.sm) {
        ProgressView().controlSize(.small)
        Button(loc("Cancel"), action: cancel)
      }
    case .connected:
      Label(loc("Connected"), systemImage: "checkmark")
        .fontWeight(.medium)
        .foregroundStyle(BrandColor.action)
    case let .blocked(_, openSettings):
      Button(loc("Open System Settings"), action: openSettings)
    }
  }
}
