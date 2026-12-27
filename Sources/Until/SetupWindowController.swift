import AppKit
import Combine
import SwiftUI

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
  private let model: AppModel
  private let flow: SetupFlow
  private let statusButton: NSStatusBarButton?
  private let showSample: (MenubarSample?) -> Void
  private let onClose: (_ finished: Bool) -> Void
  private var window: NSWindow?
  private var arrow: NSPanel?
  private var finished = false
  private var cancellables = Set<AnyCancellable>()

  init(
    model: AppModel,
    step: SetupStep,
    statusButton: NSStatusBarButton?,
    showSample: @escaping (MenubarSample?) -> Void,
    onClose: @escaping (_ finished: Bool) -> Void
  ) {
    self.model = model
    self.statusButton = statusButton
    self.showSample = showSample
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
    flow.$step.combineLatest(flow.$day)
      .sink { [weak self] step, day in
        self?.showSample(step == .sample ? day.menubar : nil)
      }
      .store(in: &cancellables)
    // Its title changes width as the sample day starts, which moves the item.
    let center = NotificationCenter.default
    let itemWindow = statusButton?.window
    center.publisher(for: NSWindow.didResizeNotification, object: itemWindow)
      .merge(with: center.publisher(for: NSWindow.didMoveNotification, object: itemWindow))
      .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, self.flow.step == .place, !self.finished else { return }
        self.pointAtStatusItem()
      }
      .store(in: &cancellables)
    flow.$step
      .removeDuplicates()
      // The window has its new size only after SwiftUI lays the step out.
      .receive(on: DispatchQueue.main)
      .sink { [weak self] step in
        if step == .place {
          self?.pointAtStatusItem()
        } else {
          self?.stopPointing()
        }
      }
      .store(in: &cancellables)
    return window
  }

  private func pointAtStatusItem() {
    guard let window, let itemWindow = statusButton?.window, let screen = itemWindow.screen else { return }
    flow.statusItemIsHidden = !itemWindow.occlusionState.contains(.visible)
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
    window.setFrame(
      NSRect(origin: origin, size: window.frame.size),
      display: true,
      animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    )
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
