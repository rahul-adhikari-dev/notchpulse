import SwiftUI
import AppKit
import ServiceManagement
import Combine

@main
struct NotchPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No regular windows; everything lives in the notch panel.
        Settings { EmptyView() }
    }
}

/// Borderless panel that floats over the menu bar without stealing focus from other apps.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func toggle() {
        do {
            if isEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("NotchPulse: login item change failed: \(error.localizedDescription)")
        }
    }
}

/// The panel's content view. Hosts the SwiftUI tree and owns one tracking area for hover:
/// AppKit calls us only when the pointer crosses its edge, so hover costs nothing while idle.
final class TrackingContainer: NSView {
    var trackingRectProvider: (() -> NSRect)?
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let rect = trackingRectProvider?() ?? bounds
        let a = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NotchPanel?
    private var container: TrackingContainer?
    private let state = NotchState()
    private let settings = AppSettings()
    private lazy var metrics = MetricsStore(settings: settings)
    private lazy var timer = FocusTimer(settings: settings) { [weak self] phase in self?.timerFinished(phase) }
    private let shelf = ShelfStore()
    private let nowPlaying = NowPlayingStore()
    private lazy var settingsWindow = SettingsWindowController(settings: settings)
    private var clickMonitor: Any?
    private var hoverWork: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon, no app menu
        Notifier.requestAuthorization()

        let panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .mainMenu + 3             // above the menu bar so it can cover the notch area
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let root = NotchView(
            state: state,
            settings: settings,
            metrics: metrics,
            timer: timer,
            shelf: shelf,
            nowPlaying: nowPlaying,
            setExpanded: { [weak self] expanded in
                self?.state.openedByHover = false
                self?.setExpanded(expanded)
            },
            openSettings: { [weak self] in
                self?.setExpanded(false)
                self?.settingsWindow.show()
            }
        )
        let host = NSHostingView(rootView: root)
        if #available(macOS 14.0, *) {
            host.sizingOptions = []             // we size the window ourselves
        }
        host.autoresizingMask = [.width, .height]

        let container = TrackingContainer()
        container.addSubview(host)
        container.trackingRectProvider = { [weak self, weak container] in
            guard let self, let container else { return .zero }
            return self.hoverRect(in: container.bounds)
        }
        container.onEnter = { [weak self] in self?.pointerEntered() }
        container.onExit = { [weak self] in self?.pointerExited() }
        panel.contentView = container
        host.frame = container.bounds
        self.panel = panel
        self.container = container

        metrics.alerts = AlertMonitor(settings: settings) { [weak self] color in self?.showPulse(color) }

        recomputeSizes()
        applyFrame(expanded: false)
        panel.orderFrontRegardless()
        metrics.start()
        observeChanges()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Click anywhere outside the panel to collapse it.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                if self?.state.isExpanded == true { self?.setExpanded(false) }
            }
        }
    }

    // MARK: Reacting to settings / timer / drags

    private func observeChanges() {
        let resize: () -> Void = { [weak self] in
            // @Published emits before the value is stored, so read the new state on the next turn.
            DispatchQueue.main.async { self?.recomputeSizesAndFrame() }
        }
        settings.$showEars.removeDuplicates().dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$tileOrder.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$hiddenTiles.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        Publishers.CombineLatest3(timer.$isRunning, timer.$remaining, timer.$total)
            .map { running, remaining, total in running || remaining < total }
            .removeDuplicates()
            .dropFirst()
            .sink { _ in resize() }
            .store(in: &cancellables)

        // A file dragged over the closed notch opens the panel so it can be dropped on the shelf.
        state.$isDropTargeted.removeDuplicates().sink { [weak self] targeted in
            guard let self, targeted, !self.state.isExpanded else { return }
            DispatchQueue.main.async {
                self.state.openedByHover = true
                self.setExpanded(true)
            }
        }.store(in: &cancellables)
    }

    @objc private func screensChanged() {
        state.geometry = NotchGeometry.current()
        recomputeSizesAndFrame()
    }

    private func recomputeSizes() {
        let g = state.geometry
        var collapsed = g.collapsedSize(showEars: settings.showEars || timer.isActive)
        if state.pulse != nil { collapsed.height += NotchGeometry.pulseHeight }
        if state.collapsedSize != collapsed { state.collapsedSize = collapsed }
        let expanded = g.expandedSize(tileCount: settings.visibleTiles.count)
        if state.expandedSize != expanded { state.expandedSize = expanded }
    }

    private func recomputeSizesAndFrame() {
        recomputeSizes()
        applyFrame(expanded: state.isExpanded)
    }

    // MARK: Hover

    /// The whole visible shape: the notch and its ears when closed, the panel when open.
    private func hoverRect(in bounds: NSRect) -> NSRect { bounds }

    private func pointerEntered() {
        hoverWork?.cancel()
        hoverWork = nil
        guard settings.hoverToExpand, !state.isExpanded else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isExpanded else { return }
            self.state.openedByHover = true
            self.setExpanded(true)
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.hoverDelay, execute: work)
    }

    private func pointerExited() {
        hoverWork?.cancel()
        hoverWork = nil
        guard state.isExpanded, state.openedByHover else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.openedByHover else { return }
            self.setExpanded(false)
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Pulse / timer

    private func showPulse(_ color: Color) {
        guard !state.isExpanded else { return }
        state.pulse = color
        recomputeSizesAndFrame()
    }

    private func timerFinished(_ phase: FocusTimer.Phase) {
        switch phase {
        case .work: Notifier.post(title: "Work session done", body: "Time for a \(Int(settings.breakMinutes))-minute break.")
        case .rest: Notifier.post(title: "Break's over", body: "Ready for the next work session?")
        case .custom: Notifier.post(title: "Timer finished", body: "Your timer has ended.")
        }
        showPulse(timerColor(phase))
    }

    // MARK: Expand / collapse

    func setExpanded(_ expanded: Bool) {
        guard expanded != state.isExpanded else { return }
        hoverWork?.cancel()
        metrics.setExpanded(expanded)

        if expanded {
            if state.pulse != nil {
                state.pulse = nil
                recomputeSizes()
            }
            // Grow the window first, then animate the shape into it.
            applyFrame(expanded: true)
            state.isExpanded = true
            container?.updateTrackingAreas()
        } else {
            // Animate the shape back down, then shrink the window so it stops covering other apps.
            state.isExpanded = false
            state.openedByHover = false
            container?.updateTrackingAreas()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, !self.state.isExpanded else { return }
                self.applyFrame(expanded: false)
            }
        }
    }

    private func applyFrame(expanded: Bool) {
        guard let panel else { return }
        let screen = NotchGeometry.targetScreen()
        let size = expanded ? state.expandedSize : state.collapsedSize
        let frame = NSRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true)
        container?.updateTrackingAreas()
    }
}
