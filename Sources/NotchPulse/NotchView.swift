import SwiftUI
import AppKit

// MARK: - Theme (follows the system light / dark appearance)

struct NotchTheme {
    var panel: Color
    var primary: Color
    var secondary: Color
    var tile: Color
    var track: Color
    var border: Color

    static let dark = NotchTheme(
        panel: .black,
        primary: .white,
        secondary: Color.white.opacity(0.5),
        tile: Color.white.opacity(0.07),
        track: Color.white.opacity(0.1),
        border: .clear
    )

    static let light = NotchTheme(
        panel: Color(white: 0.96),
        primary: Color.black.opacity(0.88),
        secondary: Color.black.opacity(0.5),
        tile: Color.black.opacity(0.05),
        track: Color.black.opacity(0.1),
        border: Color.black.opacity(0.12)
    )

    static func forScheme(_ scheme: ColorScheme) -> NotchTheme {
        scheme == .dark ? .dark : .light
    }
}

struct NotchThemeKey: EnvironmentKey {
    static let defaultValue = NotchTheme.dark
}

extension EnvironmentValues {
    var notchTheme: NotchTheme {
        get { self[NotchThemeKey.self] }
        set { self[NotchThemeKey.self] = newValue }
    }
}

// MARK: - Root

/// The root only observes the notch state and settings. Each data source is observed by the small view
/// that shows it, so a metrics tick never re-renders the whole tree.
struct NotchView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var settings: AppSettings
    let stores: AppStores
    let setExpanded: (Bool) -> Void
    let openSettings: () -> Void
    let selectSlide: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let g = state.geometry
        let theme = NotchTheme.forScheme(scheme)
        let size = state.isExpanded ? state.expandedSize : state.collapsedSize
        let radius: CGFloat = state.isExpanded ? 28 : 10

        ZStack(alignment: .top) {
            // Collapsed is always black so it melts into the hardware notch.
            NotchShape(bottomRadius: radius)
                .fill(state.isExpanded ? theme.panel : Color.black)
            NotchShape(bottomRadius: radius)
                .stroke(state.isExpanded ? theme.border : Color.clear, lineWidth: 1)

            if state.isExpanded {
                ExpandedPanel(
                    state: state, settings: settings, metrics: stores.metrics, stores: stores,
                    geometry: g, openSettings: openSettings, selectSlide: selectSlide
                ) { setExpanded(false) }
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.1)))
            } else {
                CollapsedBar(
                    stores: stores,
                    metrics: stores.metrics,
                    geometry: g,
                    earWidth: state.earWidth,
                    agentWidth: state.agentWidth,
                    showEars: settings.showEars,
                    pulse: state.pulse,
                    acceptsDrops: settings.isVisible(.shelf),
                    isDropTargeted: $state.isDropTargeted,
                    onDrop: { stores.shelf.add($0) },
                    onOpen: { setExpanded(true) }
                )
                .transition(.opacity)
            }
        }
        .environment(\.notchTheme, theme)
        .frame(width: size.width, height: size.height)
        .clipShape(NotchShape(bottomRadius: radius))
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state.isExpanded)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: state.earWidth)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: state.agentWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contextMenu {
            Button((settings.showEars ? "✓ " : "") + "Show CPU & RAM beside notch") { settings.showEars.toggle() }
            Button((settings.hoverToExpand ? "✓ " : "") + "Open on Hover") { settings.hoverToExpand.toggle() }
            Button((LoginItem.isEnabled ? "✓ " : "") + "Launch at Login") { LoginItem.toggle() }
            Divider()
            Button("Settings…", action: openSettings)
            Divider()
            Button("Quit NotchPulse") { NSApp.terminate(nil) }
        }
    }
}

/// Flat top (it sits flush with the screen edge), rounded bottom corners.
struct NotchShape: Shape {
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(bottomRadius, rect.height / 2, rect.width / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

// MARK: - Logo

/// The NotchPulse logo: a pulse trace ending in a live dot. Same geometry as the app icon
/// (scripts/make_icon.swift), normalised to the unit square.
struct PulseLine: Shape {
    static let points: [(CGFloat, CGFloat)] = [
        (0, 0.648), (0.291, 0.648), (0.344, 0.555), (0.391, 0.648), (0.434, 0.648),
        (0.523, 0), (0.626, 1), (0.689, 0.648), (0.90, 0.648),
    ]
    static let head = CGPoint(x: 1.0, y: 0.648)

    func path(in rect: CGRect) -> Path {
        var p = Path()
        for (i, pt) in Self.points.enumerated() {
            let point = CGPoint(x: rect.minX + rect.width * pt.0, y: rect.minY + rect.height * pt.1)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        return p
    }
}

struct LogoMark: View {
    static let green = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                PulseLine()
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Self.green.opacity(0), location: 0),
                                .init(color: Self.green.opacity(0.7), location: 0.25),
                                .init(color: Self.cyan, location: 0.6),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                    )
                Circle()
                    .fill(Color(red: 0.90, green: 0.99, blue: 1.0))
                    .frame(width: 3.6, height: 3.6)
                    .shadow(color: Self.cyan.opacity(0.9), radius: 2)
                    .position(x: geo.size.width * PulseLine.head.x, y: geo.size.height * PulseLine.head.y)
            }
        }
    }
}

// MARK: - Collapsed: slim readouts beside the notch, click (or hover) the centre to open

struct CollapsedBar: View {
    let stores: AppStores
    @ObservedObject var metrics: MetricsStore
    let geometry: NotchGeometry
    let earWidth: CGFloat
    let agentWidth: CGFloat
    let showEars: Bool
    let pulse: Color?
    let acceptsDrops: Bool
    @Binding var isDropTargeted: Bool
    let onDrop: ([URL]) -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if agentWidth > 0 {
                    AgentBadge(monitor: stores.agents, side: .left).frame(width: agentWidth)
                }
                if earWidth > 0 {
                    Ears(stores: stores, timer: stores.timer, calendar: stores.calendar, events: stores.events,
                         devices: stores.devices, keepAwake: stores.keepAwake,
                         cpu: metrics.cpu, ram: metrics.memory.fraction, showStats: showEars, side: .left)
                        .frame(width: earWidth)
                }

                // Only the notch itself is clickable.
                Color.clear
                    .frame(width: geometry.notchWidth, height: geometry.notchHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)

                if earWidth > 0 {
                    Ears(stores: stores, timer: stores.timer, calendar: stores.calendar, events: stores.events,
                         devices: stores.devices, keepAwake: stores.keepAwake,
                         cpu: metrics.cpu, ram: metrics.memory.fraction, showStats: showEars, side: .right)
                        .frame(width: earWidth)
                }
                if agentWidth > 0 {
                    AgentBadge(monitor: stores.agents, side: .right).frame(width: agentWidth)
                }
            }
            .frame(height: geometry.notchHeight)

            if let pulse {
                // The hardware notch hides anything drawn inside it, so the alert glows just below it.
                PulseBar(color: pulse)
                    .frame(width: geometry.notchWidth * 0.55, height: NotchGeometry.pulseHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)
            }
        }
        .modifier(DropTarget(enabled: acceptsDrops, isTargeted: $isDropTargeted, onDrop: onDrop))
    }
}

/// Lets a file dragged onto the closed notch open the panel and land on the shelf.
private struct DropTarget: ViewModifier {
    let enabled: Bool
    @Binding var isTargeted: Bool
    let onDrop: ([URL]) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                ShelfStore.loadURLs(from: providers, completion: onDrop)
                return true
            }
        } else {
            content
        }
    }
}

/// A breathing glow that runs a few cycles, then holds still, so it costs nothing once it settles.
struct PulseBar: View {
    let color: Color
    @State private var bright = false

    var body: some View {
        Capsule()
            .fill(color)
            .frame(height: 3)
            .shadow(color: color.opacity(bright ? 0.9 : 0.2), radius: bright ? 5 : 1)
            .opacity(bright ? 1 : 0.45)
            .frame(maxHeight: .infinity, alignment: .center)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatCount(7, autoreverses: true)) { bright = true }
            }
    }
}

/// What the ears show. Exactly one thing at a time, in priority order:
/// live event → meeting within 10 min → running timer → CPU / RAM.
/// Camera / mic / keep-awake show as small indicators and never take the slot.
enum EarContent: Equatable {
    case event, meeting, timer, stats, idle

    @MainActor static func current(_ s: AppStores) -> EarContent {
        if s.events.current != nil { return .event }
        if s.settings.isVisible(.calendar), s.calendar.soon != nil { return .meeting }
        if s.timer.isActive { return .timer }
        if s.settings.showEars { return .stats }
        return .idle
    }

    @MainActor static func earWidth(_ s: AppStores) -> CGFloat {
        let content = current(s)
        if content == .event { return NotchGeometry.eventEarWidth }
        let indicators = s.devices.cameraOn || s.devices.micOn || s.keepAwake.isOn
        return content == .idle && !indicators ? 0 : NotchGeometry.earWidth
    }
}

private struct Ears: View {
    enum Side { case left, right }

    let stores: AppStores
    @ObservedObject var timer: FocusTimer
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var events: LiveEventsStore
    @ObservedObject var devices: DeviceInUse
    @ObservedObject var keepAwake: KeepAwake
    let cpu: Double
    let ram: Double
    let showStats: Bool
    let side: Side

    var body: some View {
        let content = EarContent.current(stores)
        ZStack {
            switch (content, side) {
            case (.event, _):
                if let e = events.current { eventEar(e) }
            case (.meeting, .left):
                if let m = calendar.soon {
                    let mins = calendar.minutesUntil(m)
                    stat(label: "MEET", value: mins == 0 ? "now" : "\(mins)m", color: m.color)
                }
            case (.timer, .left):
                Text(timer.display)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(timerColor(timer.phase).opacity(timer.isRunning ? 1 : 0.55))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            case (.stats, .left):
                stat(label: "CPU", value: Fmt.percent(cpu), color: loadColor(cpu))
            case (_, .right) where showStats:
                stat(label: "RAM", value: Fmt.percent(ram), color: loadColor(ram))
            case (.meeting, .right):
                glyph("calendar", calendar.soon?.color ?? .white)
            case (.timer, .right):
                glyph(timer.phase == .rest ? "cup.and.saucer.fill" : "timer", timerColor(timer.phase))
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: side == .left ? .leading : .trailing) {
            if content != .event { indicators }
        }
        .allowsHitTesting(false)
    }

    /// Camera (green) and mic (orange) dots, like macOS's own privacy colours, plus a keep-awake cup.
    @ViewBuilder private var indicators: some View {
        VStack(spacing: 3) {
            if side == .right {
                if devices.cameraOn { Circle().fill(Color.green).frame(width: 5, height: 5) }
                if devices.micOn { Circle().fill(Color.orange).frame(width: 5, height: 5) }
            } else if keepAwake.isOn {
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(Color(red: 0.13, green: 0.83, blue: 0.93))
            }
        }
        .padding(side == .left ? .leading : .trailing, 3)
    }

    private func stat(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 0) {
            Text(label)
                .font(.system(size: 7.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.white.opacity(0.45))
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func glyph(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color.opacity(0.85))
    }

    @ViewBuilder private func eventEar(_ e: LiveEvent) -> some View {
        if side == .left {
            HStack(spacing: 5) {
                Image(systemName: e.icon).font(.system(size: 12, weight: .semibold))
                Text(e.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(e.color)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(e.detail)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.75)
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

func timerColor(_ phase: FocusTimer.Phase) -> Color {
    switch phase {
    case .work: return Color(red: 1.0, green: 0.45, blue: 0.35)
    case .rest: return Color(red: 0.30, green: 0.85, blue: 0.55)
    case .custom: return Color(red: 0.13, green: 0.83, blue: 0.93)
    }
}

// MARK: - Expanded

struct ExpandedPanel: View {
    @ObservedObject var state: NotchState
    @ObservedObject var settings: AppSettings
    @ObservedObject var metrics: MetricsStore
    let stores: AppStores
    let geometry: NotchGeometry
    let openSettings: () -> Void
    let selectSlide: (Int) -> Void
    let collapse: () -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let slides = PanelLayout.slides(settings, rowLimit: state.rowLimit)
        let index = min(state.slideIndex, max(slides.count - 1, 0))
        let columns = PanelLayout.columns(settings)
        VStack(spacing: 0) {
            header
            if slides.count > 1 {
                TabStrip(slides: slides, index: index, select: selectSlide)
                    .frame(height: PanelLayout.tabStripHeight)
            }
            ZStack(alignment: .top) {
                if slides.isEmpty {
                    Text("All tiles are hidden. Right-click the notch › Settings… to choose some.")
                        .captionStyle()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Only the visible slide is built, so off-screen pages cost nothing.
                    let slide = slides[index]
                    SlideGrid(tiles: slide.tiles, columns: columns) { tile(for: $0) }
                        .id(slide.id)
                        .transition(.asymmetric(
                            insertion: .move(edge: state.slideForward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: state.slideForward ? .leading : .trailing).combined(with: .opacity)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .animation(.spring(response: 0.38, dampingFraction: 0.88), value: index)
            .padding(.horizontal, 14)
            .padding(.top, slides.count > 1 ? 4 : 10)
            .padding(.bottom, 16)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard settings.isVisible(.shelf) else { return false }
            ShelfStore.loadURLs(from: providers) { stores.shelf.add($0) }
            return true
        }
    }

    @ViewBuilder
    private func tile(for kind: TileKind) -> some View {
        switch kind {
        case .cpu: cpuTile
        case .memory: memoryTile
        case .network: networkTile
        case .power: if metrics.battery != nil { batteryTile } else { thermalTile }
        case .disk: diskTile
        case .processes: processTile
        case .timer: TimerTile(timer: stores.timer, settings: settings)
        case .nowPlaying: NowPlayingTile(store: stores.nowPlaying)
        case .shelf: ShelfTile(shelf: stores.shelf)
        case .calendar: CalendarTile(calendar: stores.calendar)
        case .clipboard: ClipboardTile(clipboard: stores.clipboard)
        case .toggles: TogglesTile(keepAwake: stores.keepAwake, toggles: stores.toggles)
        case .agents: AgentsTile(monitor: stores.agents)
        }
    }

    // The header sits in the menu-bar band either side of the physical notch.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                LogoMark().frame(width: 20, height: 13)
                Text("NotchPulse")
                if metrics.thermal != .nominal {
                    Text("· \(thermalName(metrics.thermal))")
                        .foregroundStyle(thermalColor(metrics.thermal))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 22)

            Color.clear.frame(width: geometry.notchWidth)

            HStack(spacing: 2) {
                Spacer(minLength: 0)
                HeaderButton(systemImage: "gearshape", action: openSettings)
                HeaderButton(systemImage: "chevron.up", action: collapse)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 16)
        }
        .frame(height: geometry.notchHeight)
    }

    private var cpuTile: some View {
        let caption = ["\(metrics.cores.count) cores", metrics.temperature.map { settings.temperatureUnit.format($0) }]
            .compactMap { $0 }.joined(separator: " · ")
        return Tile(title: "CPU", systemImage: "cpu") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Fmt.percent(metrics.cpu)).bigValue()
                    Text(caption).captionStyle()
                }
                .fixedSize()
                Sparkline(values: metrics.cpuHistory, maxValue: 1, color: loadColor(metrics.cpu))
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var memoryTile: some View {
        let m = metrics.memory
        return Tile(title: "Memory", systemImage: "memorychip") {
            VStack(alignment: .leading, spacing: 6) {
                Text(Fmt.percent(m.fraction)).bigValue()
                MeterBar(value: m.fraction, color: loadColor(m.fraction))
                Text("\(Fmt.memory(m.usedBytes)) of \(Fmt.memory(m.totalBytes))").captionStyle()
            }
        }
    }

    private var networkTile: some View {
        Tile(title: "Network", systemImage: "arrow.up.arrow.down") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("↓ " + Fmt.rate(metrics.downRate))
                    Text("↑ " + Fmt.rate(metrics.upRate))
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.primary)
                .fixedSize()
                Sparkline(values: metrics.netHistory,
                          maxValue: max(metrics.netHistory.max() ?? 0, 100_000),
                          color: .cyan)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var batteryTile: some View {
        let b = metrics.battery
        let frac = Double(b?.percent ?? 0) / 100
        return Tile(title: "Battery", systemImage: batteryIcon(b)) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(b?.percent ?? 0)%").bigValue()
                MeterBar(value: frac, color: batteryColor(frac, charging: b?.onAC ?? false))
                Text(batteryCaption(b)).captionStyle()
            }
        }
    }

    private var thermalTile: some View {
        Tile(title: "Thermal", systemImage: "thermometer.medium") {
            VStack(alignment: .leading, spacing: 4) {
                if let t = metrics.temperature {
                    Text(settings.temperatureUnit.format(t)).bigValue(size: 24, color: thermalColor(metrics.thermal))
                    Text("CPU · \(thermalName(metrics.thermal))").captionStyle()
                } else {
                    Text(thermalName(metrics.thermal)).bigValue(size: 22, color: thermalColor(metrics.thermal))
                    Text("System thermal state").captionStyle()
                }
            }
        }
    }

    private var diskTile: some View {
        let d = metrics.disk
        return Tile(title: "Disk", systemImage: "internaldrive") {
            VStack(alignment: .leading, spacing: 6) {
                Text(d.map { Fmt.disk($0.freeBytes) + " free" } ?? "—").bigValue(size: 20)
                MeterBar(value: d?.usedFraction ?? 0, color: loadColor(d?.usedFraction ?? 0))
                Text(d.map { "\(Fmt.disk($0.usedBytes)) of \(Fmt.disk($0.totalBytes)) used" } ?? "").captionStyle()
            }
        }
    }

    private var processTile: some View {
        Tile(title: "Top processes", systemImage: "list.number") {
            VStack(alignment: .leading, spacing: 2) {
                if metrics.topProcesses.isEmpty {
                    Text("Sampling…").captionStyle()
                }
                ForEach(metrics.topProcesses) { proc in
                    ProcessRow(proc: proc) { metrics.terminate(proc) }
                }
            }
        }
    }

    // MARK: helpers

    private func batteryIcon(_ b: BatteryInfo?) -> String {
        guard let b else { return "battery.0" }
        if b.isCharging { return "battery.100.bolt" }
        switch b.percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    private func batteryColor(_ frac: Double, charging: Bool) -> Color {
        if charging { return Color(red: 0.30, green: 0.85, blue: 0.55) }
        return frac > 0.5 ? Color(red: 0.30, green: 0.85, blue: 0.55)
            : frac > 0.2 ? Color(red: 1.0, green: 0.78, blue: 0.25)
            : Color(red: 1.0, green: 0.38, blue: 0.35)
    }

    private func batteryCaption(_ b: BatteryInfo?) -> String {
        guard let b else { return "" }
        let temp = metrics.temperature.map { " · CPU " + settings.temperatureUnit.format($0) } ?? ""
        if b.isCharging {
            return (b.minutesRemaining.map { "Charging · \(Fmt.duration(minutes: $0)) to full" } ?? "Charging") + temp
        }
        if b.onAC { return "On power" + temp }
        return (b.minutesRemaining.map { "\(Fmt.duration(minutes: $0)) left" } ?? "On battery") + temp
    }

    private func thermalName(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    private func thermalColor(_ s: ProcessInfo.ThermalState) -> Color {
        switch s {
        case .nominal: return Color(red: 0.30, green: 0.85, blue: 0.55)
        case .fair: return Color(red: 1.0, green: 0.78, blue: 0.25)
        default: return Color(red: 1.0, green: 0.38, blue: 0.35)
        }
    }
}

private struct HeaderButton: View {
    let systemImage: String
    let action: () -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.secondary)
                .padding(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Process row with a two-step quit button

private struct ProcessRow: View {
    let proc: ProcessUsage
    let quit: () -> Bool
    @State private var stage: Stage = .idle
    @Environment(\.notchTheme) private var theme

    enum Stage { case idle, confirm, denied }

    var body: some View {
        HStack(spacing: 6) {
            Text(proc.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(String(format: "%.0f%%", proc.cpu))
                .monospacedDigit()
            Button(action: tap) {
                switch stage {
                case .idle:
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(theme.secondary)
                case .confirm:
                    Text("Quit?")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .background(Capsule().fill(Color(red: 1.0, green: 0.38, blue: 0.35)))
                case .denied:
                    Text("No access")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.secondary)
                }
            }
            .buttonStyle(.plain)
            .help(stage == .idle ? "Quit \(proc.name)" : "")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(theme.primary)
        .frame(height: 19)
    }

    private func tap() {
        switch stage {
        case .idle:
            stage = .confirm
            resetLater()
        case .confirm:
            stage = quit() ? .idle : .denied
            if stage == .denied { resetLater() }
        case .denied:
            break
        }
    }

    private func resetLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { stage = .idle }
    }
}

// MARK: - Focus timer tile

private struct TimerTile: View {
    @ObservedObject var timer: FocusTimer
    @ObservedObject var settings: AppSettings
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: timer.phase == .custom ? "Timer" : "Pomodoro · \(timer.phase.rawValue)", systemImage: "timer") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(timer.display).bigValue(color: timer.isActive ? timerColor(timer.phase) : nil)
                    MeterBar(value: timer.progress, color: timerColor(timer.phase))
                }
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        RoundButton(systemImage: timer.isRunning ? "pause.fill" : "play.fill") {
                            timer.isRunning ? timer.pause() : timer.resume()
                        }
                        RoundButton(systemImage: "arrow.counterclockwise") { timer.reset() }
                    }
                    Menu {
                        Button("Work · \(Int(settings.workMinutes)) min") { timer.start(.work) }
                        Button("Break · \(Int(settings.breakMinutes)) min") { timer.start(.rest) }
                        Divider()
                        ForEach([1, 5, 10, 15, 30, 45, 60], id: \.self) { m in
                            Button("\(m) min") { timer.start(.custom, minutes: Double(m)) }
                        }
                    } label: {
                        Text("Preset")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Now playing tile

private struct NowPlayingTile: View {
    @ObservedObject var store: NowPlayingStore
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: store.player?.rawValue ?? "Now playing", systemImage: "music.note") {
            if store.hasTrack {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                        Text(store.artist).captionStyle().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 8) {
                    RoundButton(systemImage: "backward.fill", action: store.previous)
                    RoundButton(systemImage: store.isPlaying ? "pause.fill" : "play.fill", action: store.playPause)
                    RoundButton(systemImage: "forward.fill", action: store.next)
                }
            } else {
                Text("Nothing playing in Spotify or Music").captionStyle()
                    .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .onAppear { store.refreshIfNeeded() }
    }
}

// MARK: - File shelf tile

private struct ShelfTile: View {
    static let maxShown = 4
    @ObservedObject var shelf: ShelfStore
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: "Shelf", systemImage: "tray") {
            if shelf.items.isEmpty {
                Text("Drag files onto the notch to park them here, then drag them out anywhere.")
                    .captionStyle()
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                // No horizontal scroll view here: sideways swipes belong to the carousel.
                HStack(spacing: 8) {
                    ForEach(shelf.items.prefix(Self.maxShown)) { item in
                        ShelfItemView(item: item) { shelf.remove(item) }
                    }
                    if shelf.items.count > Self.maxShown {
                        Text("+\(shelf.items.count - Self.maxShown)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.secondary)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !shelf.items.isEmpty {
                Button("Clear") { shelf.clear() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                    .padding(10)
            }
        }
    }
}

private struct ShelfItemView: View {
    let item: ShelfStore.Item
    let remove: () -> Void
    @State private var hovering = false
    @Environment(\.notchTheme) private var theme

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 34, height: 34)
            Text(item.url.lastPathComponent)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 52)
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .help(item.url.path)
    }
}

private struct RoundButton: View {
    let systemImage: String
    let action: () -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(theme.primary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(theme.track))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Carousel pieces

/// Page tabs under the header. Click a tab to jump; a page that spilled onto several slides shows dots.
private struct TabStrip: View {
    let slides: [Slide]
    let index: Int
    let select: (Int) -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let current = slides[index]
        let pages = PanelPage.allCases.filter { p in slides.contains { $0.page == p } }
        HStack(spacing: 4) {
            ForEach(pages) { page in
                let parts = slides.indices.filter { slides[$0].page == page }
                let active = current.page == page
                Button {
                    // Tapping the active page steps through its slides; otherwise jump to its first slide.
                    if active, parts.count > 1, let pos = parts.firstIndex(of: index) {
                        select(parts[(pos + 1) % parts.count])
                    } else if let first = parts.first {
                        select(first)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(page.title)
                        if parts.count > 1 {
                            HStack(spacing: 2) {
                                ForEach(parts, id: \.self) { i in
                                    Circle().frame(width: 3.5, height: 3.5).opacity(i == index ? 1 : 0.35)
                                }
                            }
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? theme.primary : theme.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(active ? theme.tile : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tiles in rows of `columns`; a lone last tile fills its row.
private struct SlideGrid<TileView: View>: View {
    let tiles: [TileKind]
    let columns: Int
    @ViewBuilder let tile: (TileKind) -> TileView

    var body: some View {
        let rows = stride(from: 0, to: tiles.count, by: columns).map { Array(tiles[$0..<min($0 + columns, tiles.count)]) }
        VStack(spacing: NotchGeometry.tileSpacing) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: NotchGeometry.tileSpacing) {
                    ForEach(row) { tile($0) }
                }
                .frame(height: NotchGeometry.tileHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Calendar tile

private struct CalendarTile: View {
    @ObservedObject var calendar: CalendarStore
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: "Next meeting", systemImage: "calendar") {
            switch calendar.access {
            case .unavailable:
                Text("Calendar needs the installed app (not `swift run`).").captionStyle()
            case .unknown:
                VStack(alignment: .leading, spacing: 6) {
                    Text("See your next meeting here, with a Join button.").captionStyle()
                    SmallButton(title: "Allow Calendar access") { calendar.requestAccessIfNeeded() }
                }
            case .denied:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Calendar access is off.").captionStyle()
                    SmallButton(title: "Open Privacy settings") { calendar.openPrivacySettings() }
                }
            case .granted:
                if let m = calendar.next {
                    meeting(m)
                } else if calendar.calendarCount == 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No calendars found. Add Google, Outlook or iCloud in System Settings › Internet Accounts.")
                            .captionStyle()
                        SmallButton(title: "Internet Accounts") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
                        }
                    }
                } else {
                    Text("Nothing else today in your \(calendar.calendarCount) calendar\(calendar.calendarCount == 1 ? "" : "s").")
                        .captionStyle()
                        .frame(maxHeight: .infinity, alignment: .center)
                }
            }
        }
        .onAppear { calendar.requestAccessIfNeeded() }
    }

    private func meeting(_ m: CalendarStore.Meeting) -> some View {
        let mins = calendar.minutesUntil(m)
        let inProgress = m.start <= calendar.now
        let when = inProgress ? "Now · until \(Self.time.string(from: m.end))"
            : mins < 60 ? "In \(mins) min · \(Self.time.string(from: m.start))"
            : Self.time.string(from: m.start) + "–" + Self.time.string(from: m.end)
        let later = calendar.upcoming.filter { $0.id != m.id && !$0.isAllDay }.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5).fill(m.color).frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.primary)
                        .lineLimit(1)
                    Text(when).captionStyle()
                }
            }
            HStack {
                if m.joinURL != nil {
                    SmallButton(title: "Join", systemImage: "video.fill", prominent: true) { calendar.join(m) }
                }
                Spacer(minLength: 0)
                if later > 0 { Text("+\(later) later today").captionStyle() }
            }
        }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()
}

// MARK: - Coding agents

/// Colour for an agent's state: teal while it works, amber when it's your turn.
func agentColor(_ status: CodingAgent.Status) -> Color {
    switch status {
    case .working: return Color(red: 0.13, green: 0.83, blue: 0.93)
    case .yourTurn: return Color(red: 1.0, green: 0.72, blue: 0.25)
    case .idle: return Color.white.opacity(0.35)
    }
}

/// The agent's real app icon when its Mac app is installed, otherwise a terminal symbol.
struct AgentIconView: View {
    let kind: CodingAgent.Kind
    let size: CGFloat

    var body: some View {
        if let image = AgentIcon.image(for: kind) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: "terminal.fill")
                .font(.system(size: size * 0.62, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: size, height: size)
        }
    }
}

/// Beside the closed notch: the busiest agent's icon on the left, how many are running on the right.
/// Static on purpose (no looping animation), so it costs nothing between scans.
private struct AgentBadge: View {
    @ObservedObject var monitor: AgentMonitor
    let side: Ears.Side

    var body: some View {
        if let top = monitor.agents.first {
            Group {
                if side == .left {
                    AgentIconView(kind: top.kind, size: 14)
                        .overlay(alignment: .bottomTrailing) {
                            if top.status != .idle {
                                Circle().fill(agentColor(top.status))
                                    .frame(width: 6, height: 6)
                                    .overlay(Circle().stroke(Color.black, lineWidth: 1.2))
                                    .offset(x: 2, y: 2)
                            }
                        }
                } else {
                    Text("\(monitor.agents.count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(agentColor(top.status))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(side == .left ? .leading : .trailing, 4)
            .help(monitor.agents.map { "\($0.name) · \($0.project)" }.joined(separator: "\n"))
        }
    }
}

private struct AgentsTile: View {
    @ObservedObject var monitor: AgentMonitor
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: "Coding agents", systemImage: "terminal") {
            if monitor.agents.isEmpty {
                Text("Start Claude Code or Codex in a terminal and it shows up here.").captionStyle()
            } else {
                // Elapsed times refresh once a minute, and only while the panel is open.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            ForEach(monitor.agents) { row($0, now: context.date) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ a: CodingAgent, now: Date) -> some View {
        Button { AgentMonitor.revealTerminal(for: a.pid) } label: {
            HStack(spacing: 8) {
                AgentIconView(kind: a.kind, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.project.isEmpty ? a.name : a.project)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(a.name) · \(Self.elapsed(from: a.started, to: now))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(a.status == .working ? "Working" : a.status == .yourTurn ? "Your turn" : "Idle")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(agentColor(a.status))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show its terminal")
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(start) / 60))
        if m < 1 { return "now" }
        if m < 60 { return "\(m)m" }
        let h = m / 60
        return h < 24 ? "\(h)h \(m % 60)m" : "\(h / 24)d"
    }
}

// MARK: - Clipboard tile

private struct ClipboardTile: View {
    @ObservedObject var clipboard: ClipboardStore
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let items = clipboard.pinned + clipboard.recent
        Tile(title: "Clipboard", systemImage: "doc.on.clipboard") {
            if items.isEmpty {
                Text("Copy some text and it appears here. Click to copy it again, pin to keep it.")
                    .captionStyle()
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { ClipRow(clip: $0, clipboard: clipboard) }
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let clip: ClipboardStore.Clip
    let clipboard: ClipboardStore
    @State private var hovering = false
    @State private var copied = false
    @Environment(\.notchTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ "))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(copied ? Color.green : theme.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
            if hovering || clip.pinned {
                Button { clipboard.togglePin(clip) } label: {
                    Image(systemName: clip.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 9))
                        .foregroundStyle(clip.pinned ? Color.orange : theme.secondary)
                }
                .buttonStyle(.plain)
                .help(clip.pinned ? "Unpin" : "Pin")
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? theme.tile : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            clipboard.copy(clip)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { copied = false }
        }
        .help("Click to copy")
    }
}

// MARK: - Quick toggles tile

private struct TogglesTile: View {
    @ObservedObject var keepAwake: KeepAwake
    @ObservedObject var toggles: QuickToggles

    var body: some View {
        Tile(title: "Quick toggles", systemImage: "switch.2") {
            HStack(spacing: 0) {
                // A plain button that pops up a native menu: SwiftUI's Menu can't take a custom face on macOS 13.
                Button { showAwakeMenu() } label: {
                    ToggleFace(icon: "cup.and.saucer.fill", label: awakeLabel, on: keepAwake.isOn)
                }
                .buttonStyle(.plain)
                .help("Keep the Mac and display awake")

                Button { toggles.toggleDarkMode() } label: {
                    ToggleFace(icon: toggles.isDark ? "moon.fill" : "sun.max.fill", label: "Dark", on: toggles.isDark)
                }
                .buttonStyle(.plain)
                .help("Switch light / dark mode")

                Button { toggles.toggleDesktopIcons() } label: {
                    ToggleFace(icon: "eye.slash", label: "Hide icons", on: toggles.desktopIconsHidden)
                }
                .buttonStyle(.plain)
                .help("Show or hide desktop icons (Finder restarts)")

                Button { toggles.sleepDisplay() } label: {
                    ToggleFace(icon: "lock.fill", label: "Sleep", on: false)
                }
                .buttonStyle(.plain)
                .help("Turn the display off now. The Mac locks if it asks for a password after sleep.")
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { toggles.refresh() }
    }

    private func showAwakeMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = MenuAction(title: title, action: action)
            menu.addItem(item.menuItem)
        }
        if keepAwake.isOn {
            add("Turn off") { keepAwake.disable() }
            menu.addItem(.separator())
        }
        add("Keep awake for 30 minutes") { keepAwake.enable(minutes: 30) }
        add("Keep awake for 1 hour") { keepAwake.enable(minutes: 60) }
        add("Keep awake for 2 hours") { keepAwake.enable(minutes: 120) }
        add("Keep awake until I turn it off") { keepAwake.enable(minutes: nil) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private var awakeLabel: String {
        guard keepAwake.isOn else { return "Awake" }
        guard let until = keepAwake.until else { return "On" }
        let f = DateFormatter()
        f.timeStyle = .short
        return f.string(from: until)
    }
}

private struct ToggleFace: View {
    let icon: String
    let label: String
    let on: Bool
    @Environment(\.notchTheme) private var theme

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Color.black : theme.primary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(on ? Color(red: 0.13, green: 0.83, blue: 0.93) : theme.track))
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

private struct SmallButton: View {
    let title: String
    var systemImage: String?
    var prominent = false
    let action: () -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : theme.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(prominent ? Color(red: 0.20, green: 0.55, blue: 1.0) : theme.track))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Building blocks

struct Tile<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content
    @Environment(\.notchTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title.uppercased(), systemImage: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.secondary)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.tile)
        )
    }
}

struct MeterBar: View {
    var value: Double
    var color: Color
    @Environment(\.notchTheme) private var theme

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.track)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

struct Sparkline: View {
    var values: [Double]
    var maxValue: Double
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let m = max(maxValue, 0.0001)
            let count = max(values.count - 1, 1)
            let points: [CGPoint] = values.enumerated().map { i, v in
                CGPoint(
                    x: geo.size.width * CGFloat(i) / CGFloat(count),
                    y: geo.size.height * (1 - CGFloat(min(max(v / m, 0), 1)))
                )
            }
            ZStack {
                Path { p in
                    guard let first = points.first, let last = points.last else { return }
                    p.move(to: CGPoint(x: first.x, y: geo.size.height))
                    p.addLine(to: first)
                    for pt in points.dropFirst() { p.addLine(to: pt) }
                    p.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))

                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: first)
                    for pt in points.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

// MARK: - Theme-aware text styles

struct BigValueStyle: ViewModifier {
    @Environment(\.notchTheme) private var theme
    var size: CGFloat
    var color: Color?

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(color ?? theme.primary)
    }
}

struct CaptionStyle: ViewModifier {
    @Environment(\.notchTheme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(theme.secondary)
    }
}

extension View {
    func bigValue(size: CGFloat = 26, color: Color? = nil) -> some View {
        modifier(BigValueStyle(size: size, color: color))
    }

    func captionStyle() -> some View {
        modifier(CaptionStyle())
    }
}

func loadColor(_ v: Double) -> Color {
    v < 0.6 ? Color(red: 0.30, green: 0.85, blue: 0.55)
        : v < 0.85 ? Color(red: 1.0, green: 0.78, blue: 0.25)
        : Color(red: 1.0, green: 0.38, blue: 0.35)
}

enum Fmt {
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private static func bytes(_ n: Int64, _ style: ByteCountFormatter.CountStyle) -> String {
        let f = ByteCountFormatter()
        f.countStyle = style
        f.allowsNonnumericFormatting = false     // "0 KB", never "Zero KB"
        return f.string(fromByteCount: n)
    }

    static func memory(_ b: UInt64) -> String { bytes(Int64(b), .memory) }

    static func disk(_ b: Int64) -> String { bytes(b, .file) }

    static func rate(_ bytesPerSecond: Double) -> String { bytes(Int64(bytesPerSecond), .file) + "/s" }

    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

/// Bridges a closure to an NSMenuItem target/action.
final class MenuAction: NSObject {
    let menuItem: NSMenuItem
    private let action: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.action = action
        menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        super.init()
        menuItem.target = self
        menuItem.action = #selector(fire)
        menuItem.representedObject = self      // the item keeps its target alive
    }

    @objc private func fire() { action() }
}
