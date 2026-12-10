import SwiftUI
import AppKit
import ServiceManagement
import Combine

@main
struct NotchPulseMain {
    static func main() {
        // Claude Code calls `NotchPulse --hook` for agent events: record it and exit, no UI.
        if CommandLine.arguments.contains("--hook") { AgentHooks.runHookMode() }
        NotchPulseApp.main()
    }
}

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
    private lazy var stores = AppStores(settings: settings) { [weak self] phase in self?.timerFinished(phase) }
    private lazy var settingsWindow = SettingsWindowController(settings: settings)
    private let spaceLock = SpaceLock()
    private var clickMonitor: Any?
    private var panelMonitors: [Any] = []        // only exist while the panel is open
    private var hoverWork: DispatchWorkItem?
    /// Set when the panel closes; hover can't reopen it until the pointer has left the notch once.
    private var hoverSuppressed = false
    private var cancellables: Set<AnyCancellable> = []

    // Carousel swipe tracking
    private var swipeAccum: CGFloat = 0
    private var swipeFired = false
    private var lastWheelStep = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon, no app menu
        Notifier.requestAuthorization()
        NotchGeometry.screenChoice = settings.screenChoice
        state.geometry = NotchGeometry.current()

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
            stores: stores,
            setExpanded: { [weak self] expanded in
                self?.state.openedByHover = false
                self?.setExpanded(expanded)
            },
            openSettings: { [weak self] in
                self?.setExpanded(false)
                self?.settingsWindow.show()
            },
            selectSlide: { [weak self] i in self?.selectSlide(i) }
        )
        let host = NSHostingView(rootView: root)
        if #available(macOS 14.0, *) {
            host.sizingOptions = []             // we size the window ourselves
        }
        host.autoresizingMask = [.width, .height]

        let container = TrackingContainer()
        container.addSubview(host)
        container.trackingRectProvider = { [weak container] in container?.bounds ?? .zero }
        container.onEnter = { [weak self] in self?.pointerEntered() }
        container.onExit = { [weak self] in self?.pointerExited() }
        panel.contentView = container
        host.frame = container.bounds
        self.panel = panel
        self.container = container

        stores.metrics.alerts = AlertMonitor(settings: settings) { [weak self] color in self?.showPulse(color) }
        stores.events.apply()
        stores.clipboard.setEnabled(settings.isVisible(.clipboard))

        recomputeSizes()
        applyFrame(expanded: false)
        panel.orderFrontRegardless()
        // Keep the notch fixed while swiping between desktops (falls back gracefully if unavailable).
        // Hidden escape hatch: `defaults write <bundle id> disableSpaceLock -bool true`.
        if !UserDefaults.standard.bool(forKey: "disableSpaceLock") { spaceLock.pin(panel) }
        stores.metrics.start()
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

    // MARK: Reacting to settings / stores / drags

    private func observeChanges() {
        let resize: () -> Void = { [weak self] in
            // @Published emits before the value is stored, so read the new state on the next turn.
            DispatchQueue.main.async { self?.recomputeSizesAndFrame() }
        }
        settings.$showEars.removeDuplicates().dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$tileOrder.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$tilePages.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$panelWidth.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        settings.$hiddenTiles.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.stores.clipboard.setEnabled(self.settings.isVisible(.clipboard))
                self.syncAgents()
                self.recomputeSizesAndFrame()
            }
        }.store(in: &cancellables)
        settings.$screenChoice.dropFirst().sink { [weak self] choice in
            NotchGeometry.screenChoice = choice
            DispatchQueue.main.async { self?.screensChanged() }
        }.store(in: &cancellables)
        Publishers.MergeMany(settings.$eventCharging, settings.$eventBluetooth, settings.$eventDownloads)
            .dropFirst(3)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.stores.events.apply() } }
            .store(in: &cancellables)

        // Anything that can change what the ears show, or how wide they are.
        Publishers.CombineLatest3(stores.timer.$isRunning, stores.timer.$remaining, stores.timer.$total)
            .map { running, remaining, total in running || remaining < total }
            .removeDuplicates()
            .dropFirst()
            .sink { _ in resize() }
            .store(in: &cancellables)
        stores.events.$current.map { $0 != nil }.removeDuplicates().dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.calendar.$next.map { $0?.id }.removeDuplicates().dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.calendar.$now.sink { _ in resize() }.store(in: &cancellables)
        stores.devices.$cameraOn.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.devices.$micOn.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.keepAwake.$isOn.dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.agents.$agents.map(\.isEmpty).removeDuplicates().dropFirst().sink { _ in resize() }.store(in: &cancellables)
        stores.agents.onFinished = { [weak self] agent in
            guard let self, !self.state.isExpanded else { return }
            self.stores.events.show(LiveEvent(icon: "checkmark.circle.fill", title: "Done",
                                              detail: agent.heading, color: Color(red: 0.45, green: 0.65, blue: 1.0)))
        }
        stores.agents.onNeedsYou = { [weak self] agent in
            guard let self else { return }
            if !self.state.isExpanded {
                self.stores.events.show(LiveEvent(icon: "hand.raised.fill", title: "Needs you",
                                                  detail: agent.heading, color: Color(red: 1.0, green: 0.55, blue: 0.2)))
            }
            // Only worth a banner when you're not already looking at that terminal.
            if !AgentScanner.terminalIsFrontmost(for: agent.pid) {
                var why = ""
                if case .needsYou(let w) = agent.status { why = w }
                Notifier.post(title: "\(agent.name) needs you · \(agent.project)", body: why)
            }
        }
        syncAgents()

        // A file dragged over the closed notch opens the panel on the shelf's page.
        state.$isDropTargeted.removeDuplicates().sink { [weak self] targeted in
            guard let self, targeted, !self.state.isExpanded else { return }
            DispatchQueue.main.async {
                self.state.openedByHover = true
                self.setExpanded(true)
                if let i = self.currentSlides().firstIndex(where: { $0.tiles.contains(.shelf) }) { self.selectSlide(i) }
            }
        }.store(in: &cancellables)
    }

    @objc private func screensChanged() {
        state.geometry = NotchGeometry.current()
        recomputeSizesAndFrame()
        if let panel, !UserDefaults.standard.bool(forKey: "disableSpaceLock") { spaceLock.pin(panel) }
    }

    /// The agent scan runs only while its tile is shown.
    private func syncAgents() {
        if settings.isVisible(.agents) { stores.agents.start() } else { stores.agents.stop() }
    }

    private func currentSlides() -> [Slide] { PanelLayout.slides(settings) }

    private func recomputeSizes() {
        let g = state.geometry
        let ear = EarContent.earWidth(stores)
        if state.earWidth != ear { state.earWidth = ear }
        let agentWidth = stores.agents.agents.isEmpty ? 0 : NotchGeometry.agentWidth
        if state.agentWidth != agentWidth { state.agentWidth = agentWidth }
        var collapsed = g.collapsedSize(earWidth: ear, agentWidth: agentWidth)
        if state.pulse != nil { collapsed.height += NotchGeometry.pulseHeight }
        if state.collapsedSize != collapsed { state.collapsedSize = collapsed }

        // Fixed height whatever the page holds; extra tiles spill onto further slides.
        let slides = PanelLayout.slides(settings)
        let expanded = g.expandedSize(width: settings.panelWidth.points)
        if state.expandedSize != expanded { state.expandedSize = expanded }
        if state.slideIndex >= slides.count { state.slideIndex = max(slides.count - 1, 0) }
    }

    private func recomputeSizesAndFrame() {
        recomputeSizes()
        applyFrame(expanded: state.isExpanded)
    }

    // MARK: Carousel

    private func selectSlide(_ i: Int) {
        let slides = currentSlides()
        guard slides.indices.contains(i), i != state.slideIndex else { return }
        state.slideForward = i > state.slideIndex
        state.slideIndex = i
        settings.lastSlide = slides[i].id
    }

    /// Two-finger horizontal swipe on the open panel: one page per gesture.
    /// Vertical scrolls pass through untouched (the clipboard list scrolls normally).
    private func handleScroll(_ e: NSEvent) -> Bool {
        guard state.isExpanded, e.window === panel else { return false }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if e.phase == .began || e.phase == .mayBegin {
            swipeAccum = 0
            swipeFired = false
        }
        let horizontal = abs(dx) > abs(dy)
        if !e.momentumPhase.isEmpty { return horizontal }
        guard horizontal else { return false }

        // With natural scrolling on, fingers moving left give a negative delta; reversed if it's off.
        func step(_ delta: CGFloat) {
            let fingersLeft = e.isDirectionInvertedFromDevice ? delta < 0 : delta > 0
            let target = state.slideIndex + (fingersLeft ? 1 : -1)
            selectSlide(target)
        }
        if e.phase.isEmpty {
            // A mouse wheel tilt or Shift-scroll: throttle so one notch = one page.
            if Date().timeIntervalSince(lastWheelStep) > 0.35, abs(dx) > 0.5 {
                lastWheelStep = Date()
                step(dx)
            }
            return true
        }
        swipeAccum += dx
        if !swipeFired, abs(swipeAccum) > 30 {
            swipeFired = true
            step(swipeAccum)
        }
        return true
    }

    // MARK: Hover

    /// The closed notch (plus ears) in screen coordinates.
    private func collapsedScreenRect() -> NSRect {
        let screen = NotchGeometry.targetScreen()
        let size = state.collapsedSize
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    private func pointerEntered() {
        hoverWork?.cancel()
        hoverWork = nil
        // Right after closing, the window is still full size for a moment under the pointer; that is
        // not a hover over the notch, so require the pointer to really be on the closed notch.
        guard settings.hoverToExpand, !state.isExpanded, !hoverSuppressed,
              collapsedScreenRect().contains(NSEvent.mouseLocation) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isExpanded,
                  self.collapsedScreenRect().contains(NSEvent.mouseLocation) else { return }
            self.state.openedByHover = true
            self.setExpanded(true)
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.hoverDelay, execute: work)
    }

    private func pointerExited() {
        hoverWork?.cancel()
        hoverWork = nil
        if !state.isExpanded { hoverSuppressed = false }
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
        stores.metrics.setExpanded(expanded)

        if expanded {
            if state.pulse != nil {
                state.pulse = nil
            }
            recomputeSizes()
            // Reopen on the page you were last on.
            if let i = currentSlides().firstIndex(where: { $0.id == settings.lastSlide }) { state.slideIndex = i }
            // Grow the window first, then animate the shape into it.
            applyFrame(expanded: true)
            state.isExpanded = true
            container?.updateTrackingAreas()
            installPanelMonitors()
        } else {
            // Animate the shape back down, then shrink the window so it stops covering other apps.
            state.isExpanded = false
            state.openedByHover = false
            // Don't let the pointer that's still over the shrinking panel reopen it straight away.
            hoverSuppressed = collapsedScreenRect().contains(NSEvent.mouseLocation)
            removePanelMonitors()
            container?.updateTrackingAreas()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, !self.state.isExpanded else { return }
                self.recomputeSizesAndFrame()
            }
        }
    }

    /// Swipe and click-to-pin listeners. Installed on open, removed on close, so they cost nothing otherwise.
    private func installPanelMonitors() {
        removePanelMonitors()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            let consumed = MainActor.assumeIsolated { self?.handleScroll(e) ?? false }
            return consumed ? nil : e
        }) { panelMonitors.append(m) }
        // Clicking inside a hover-opened panel pins it open, so it doesn't vanish while you use a tile.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            MainActor.assumeIsolated {
                if let self, e.window === self.panel { self.state.openedByHover = false }
            }
            return e
        }) { panelMonitors.append(m) }
        // The menu bar either side of the notch stays usable: clicks there go to the app's menus.
        let track: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMenuBarPassThrough() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: track) { panelMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { e in track(e); return e }) {
            panelMonitors.append(m)
        }
    }

    private func removePanelMonitors() {
        panelMonitors.forEach(NSEvent.removeMonitor)
        panelMonitors.removeAll()
        panel?.ignoresMouseEvents = false
        inMenuBarSide = false
    }

    private var inMenuBarSide = false

    /// True when the pointer is in the menu bar but beside the notch, where the open panel is see-through.
    private func pointerInMenuBarSide() -> Bool {
        guard let panel, state.isExpanded else { return false }
        let p = NSEvent.mouseLocation
        let f = panel.frame
        let g = state.geometry
        let stemHalf = g.notchWidth / 2 + NotchGeometry.stemPadding + NotchGeometry.expandedShoulder
        return f.contains(p) && p.y > f.maxY - g.notchHeight && abs(p.x - f.midX) > stemHalf
    }

    private func updateMenuBarPassThrough() {
        let side = pointerInMenuBarSide()
        guard side != inMenuBarSide else { return }
        inMenuBarSide = side
        panel?.ignoresMouseEvents = side
        if side { pointerExited() } else { pointerEntered() }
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
