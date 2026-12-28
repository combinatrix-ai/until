import AppKit
import Combine
import SwiftUI

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
  private let model: AppModel
  private let flow: SetupFlow
  private let statusButton: NSStatusBarButton?
  private let showSample: (AppModel?) -> Void
  private let openSamplePanel: () -> NSWindow?
  private let onClose: (_ finished: Bool) -> Void
  private var window: NSWindow?
  private var arrow: NSPanel?
  private weak var samplePanel: NSWindow?
  private var finished = false
  private var cancellables = Set<AnyCancellable>()

  init(
    model: AppModel,
    step: SetupStep,
    statusButton: NSStatusBarButton?,
    showSample: @escaping (AppModel?) -> Void,
    openSamplePanel: @escaping () -> NSWindow?,
    onClose: @escaping (_ finished: Bool) -> Void
  ) {
    self.model = model
    self.statusButton = statusButton
    self.showSample = showSample
    self.openSamplePanel = openSamplePanel
    self.onClose = onClose
    flow = SetupFlow(step: step)
    super.init()
  }

  func show() {
    let window = self.window ?? makeWindow()
    self.window = window
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  private func makeWindow() -> NSWindow {
    let controller = NSHostingController(
      rootView: SetupView(model: model, flow: flow, finish: { [weak self] in self?.finish() })
    )
    controller.sizingOptions = .preferredContentSize
    if #available(macOS 13.3, *) {
      // The hidden title bar would otherwise add its height to the window.
      controller.safeAreaRegions = []
    }
    let window = NSWindow(contentViewController: controller)
    window.title = loc("Set up Until")
    window.styleMask = [.titled, .closable, .fullSizeContentView]
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.layoutIfNeeded()
    window.center()
    flow.$day
      .sink { [flow] day in flow.sample.showSampleDay(day) }
      .store(in: &cancellables)
    // Its title changes width as the sample day starts, which moves the item.
    let center = NotificationCenter.default
    let itemWindow = statusButton?.window
    center.publisher(for: NSWindow.didResizeNotification, object: itemWindow)
      .merge(with: center.publisher(for: NSWindow.didMoveNotification, object: itemWindow))
      .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, !self.finished else { return }
        switch self.flow.step {
        case .sample: self.showSamplePanel()
        case .place: self.pointAtStatusItem()
        case .open, .connect: break
        }
      }
      .store(in: &cancellables)
    flow.$step
      .removeDuplicates()
      // The window has its new size only after SwiftUI lays the step out.
      .receive(on: DispatchQueue.main)
      .sink { [weak self] step in
        guard let self else { return }
        self.showSample(step == .sample ? self.flow.sample : nil)
        self.keepInFront(step == .sample || step == .place)
        if step == .place {
          self.pointAtStatusItem()
        } else {
          self.stopPointing()
        }
        if step == .sample { self.showSamplePanel() }
      }
      .store(in: &cancellables)
    return window
  }

  /// Steps about the menubar stay beside it while the user works in other apps.
  /// The others must let the sign-in page and permission prompts come forward.
  private func keepInFront(_ inFront: Bool) {
    window?.level = inFront ? .floating : .normal
    window?.collectionBehavior = inFront ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
  }

  private func showSamplePanel() {
    // The status item shortens its title until macOS finds room for it.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      guard let self, self.flow.step == .sample, !self.finished, let window = self.window else { return }
      // Moving the window now would pull the time slider from under the pointer.
      guard NSEvent.pressedMouseButtons == 0 else {
        self.showSamplePanel()
        return
      }
      self.flow.statusItemIsHidden = !self.statusItemIsVisible
      let wasOpen = self.samplePanel?.isVisible ?? false
      self.samplePanel = self.openSamplePanel()
      guard let panel = self.samplePanel,
            !wasOpen || panel.frame.intersects(window.frame),
            let visible = panel.screen?.visibleFrame
      else { return }
      let gap: CGFloat = 32
      let size = window.frame.size
      let left = panel.frame.minX - gap - size.width
      let right = min(panel.frame.maxX + gap, visible.maxX - size.width)
      let origin = NSPoint(
        x: left >= visible.minX ? left : right,
        y: panel.frame.maxY - 16 - size.height
      )
      self.move(window, to: origin)
    }
  }

  private var statusItemIsVisible: Bool {
    statusButton?.window.map(MenubarVisibility.isShown) ?? false
  }

  private func move(_ window: NSWindow, to origin: NSPoint) {
    window.setFrame(
      NSRect(origin: origin, size: window.frame.size),
      display: true,
      animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    )
  }

  private func pointAtStatusItem() {
    guard let window, let itemWindow = statusButton?.window, let screen = itemWindow.screen else { return }
    flow.statusItemIsHidden = !statusItemIsVisible
    guard !flow.statusItemIsHidden else { return }
    statusButton?.highlight(true)

    let item = itemWindow.frame
    let panel = arrow ?? makeArrow()
    arrow = panel
    let size = panel.frame.size
    panel.setFrameOrigin(NSPoint(x: item.midX - size.width / 2, y: item.minY - size.height - 4))
    panel.orderFront(nil)

    let visible = screen.visibleFrame
    let rightmost = visible.maxX - window.frame.width - 12
    let left = min(max(item.midX - window.frame.width / 2, visible.minX + 12), rightmost)
    let origin = NSPoint(x: left, y: panel.frame.minY - 6 - window.frame.height)
    move(window, to: origin)
  }

  private func stopPointing() {
    statusButton?.highlight(false)
    arrow?.orderOut(nil)
  }

  private func makeArrow() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 36, height: 40),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .statusBar
    panel.ignoresMouseEvents = true
    panel.isReleasedWhenClosed = false
    panel.contentView = NSHostingView(
      rootView: Image(systemName: "arrow.up")
        .font(.system(size: 34, weight: .heavy))
        .foregroundStyle(BrandColor.mark)
        .accessibilityHidden(true)
    )
    return panel
  }

  private func finish() {
    finished = true
    guard let window else { return }
    stopPointing()
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      window.close()
      return
    }
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.22
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      window.animator().alphaValue = 0
      window.animator().setFrameOrigin(NSPoint(x: window.frame.minX, y: window.frame.minY + 36))
    }, completionHandler: {
      MainActor.assumeIsolated { window.close() }
    })
  }

  func windowWillClose(_ notification: Notification) {
    stopPointing()
    showSample(nil)
    cancellables.removeAll()
    onClose(finished)
  }
}
