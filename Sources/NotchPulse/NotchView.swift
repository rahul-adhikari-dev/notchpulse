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

/// The root only observes the notch state and settings. Metrics, timer, shelf and now playing are
/// observed by the small views that show them, so a metrics tick never re-renders the whole tree.
struct NotchView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var settings: AppSettings
    let metrics: MetricsStore
    let timer: FocusTimer
    let shelf: ShelfStore
    let nowPlaying: NowPlayingStore
    let setExpanded: (Bool) -> Void
    let openSettings: () -> Void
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
                    metrics: metrics, settings: settings, timer: timer, shelf: shelf, nowPlaying: nowPlaying,
                    geometry: g, openSettings: openSettings
                ) { setExpanded(false) }
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.1)))
            } else {
                CollapsedBar(
                    metrics: metrics,
                    timer: timer,
                    geometry: g,
                    showEars: settings.showEars,
                    pulse: state.pulse,
                    acceptsDrops: !settings.hiddenTiles.contains(.shelf),
                    isDropTargeted: $state.isDropTargeted,
                    onDrop: { shelf.add($0) },
                    onOpen: { setExpanded(true) }
                )
                .transition(.opacity)
            }
        }
        .environment(\.notchTheme, theme)
        .frame(width: size.width, height: size.height)
        .clipShape(NotchShape(bottomRadius: radius))
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state.isExpanded)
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
    @ObservedObject var metrics: MetricsStore
    let timer: FocusTimer
    let geometry: NotchGeometry
    let showEars: Bool
    let pulse: Color?
    let acceptsDrops: Bool
    @Binding var isDropTargeted: Bool
    let onDrop: ([URL]) -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                TimerOrEar(timer: timer, showEars: showEars, label: "CPU", value: metrics.cpu, side: .leading)

                // Only the notch itself is clickable.
                Color.clear
                    .frame(width: geometry.notchWidth, height: geometry.notchHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)

                TimerOrEar(timer: timer, showEars: showEars, label: "RAM", value: metrics.memory.fraction, side: .trailing)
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

/// One ear beside the notch. While the focus timer is active the left ear shows the countdown
/// (and the right ear the phase), even when the CPU / RAM ears are turned off.
private struct TimerOrEar: View {
    @ObservedObject var timer: FocusTimer
    let showEars: Bool
    let label: String
    let value: Double
    let side: HorizontalAlignment

    var body: some View {
        Group {
            if timer.isActive {
                if side == .leading {
                    Text(timer.display)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(timerColor(timer.phase).opacity(timer.isRunning ? 1 : 0.55))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                } else if showEars {
                    ear
                } else {
                    Image(systemName: timer.phase == .rest ? "cup.and.saucer.fill" : "timer")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(timerColor(timer.phase).opacity(0.8))
                }
            } else if showEars {
                ear
            }
        }
        .frame(width: NotchGeometry.earWidth)
        .allowsHitTesting(false)
    }

    private var ear: some View {
        VStack(spacing: 0) {
            Text(label)
                .font(.system(size: 7.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.white.opacity(0.45))
            Text(Fmt.percent(value))
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(loadColor(value))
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
    @ObservedObject var metrics: MetricsStore
    @ObservedObject var settings: AppSettings
    let timer: FocusTimer
    let shelf: ShelfStore
    let nowPlaying: NowPlayingStore
    let geometry: NotchGeometry
    let openSettings: () -> Void
    let collapse: () -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let rows = stride(from: 0, to: settings.visibleTiles.count, by: 2).map {
            Array(settings.visibleTiles[$0..<min($0 + 2, settings.visibleTiles.count)])
        }
        VStack(spacing: 0) {
            header
            VStack(spacing: NotchGeometry.tileSpacing) {
                if rows.isEmpty {
                    Text("All tiles are hidden. Right-click the notch › Settings… to choose some.")
                        .captionStyle()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: NotchGeometry.tileSpacing) {
                        ForEach(row) { tile(for: $0) }
                    }
                    .frame(height: NotchGeometry.tileHeight)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard !settings.hiddenTiles.contains(.shelf) else { return false }
            ShelfStore.loadURLs(from: providers) { shelf.add($0) }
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
        case .timer: TimerTile(timer: timer, settings: settings)
        case .nowPlaying: NowPlayingTile(store: nowPlaying)
        case .shelf: ShelfTile(shelf: shelf)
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
    @ObservedObject var shelf: ShelfStore
    @Environment(\.notchTheme) private var theme

    var body: some View {
        Tile(title: "Shelf", systemImage: "tray") {
            if shelf.items.isEmpty {
                Text("Drag files onto the notch to park them here, then drag them out anywhere.")
                    .captionStyle()
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items) { item in
                            ShelfItemView(item: item) { shelf.remove(item) }
                        }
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

    static func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    static func disk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}
