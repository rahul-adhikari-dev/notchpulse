import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            appearance.tabItem { Label("Appearance", systemImage: "rectangle.topthird.inset.filled") }
            tiles.tabItem { Label("Tiles", systemImage: "square.grid.2x2") }
            alerts.tabItem { Label("Alerts", systemImage: "bell") }
            AgentSettings().tabItem { Label("Agents", systemImage: "terminal") }
        }
        .padding(16)
        .frame(width: 480, height: 470)
    }

    // MARK: General

    private var general: some View {
        Form {
            Section {
                Toggle("Open when the pointer rests on the notch", isOn: $settings.hoverToExpand)
                if settings.hoverToExpand {
                    Picker("Hover delay", selection: $settings.hoverDelay) {
                        Text("Instant").tag(0.0)
                        Text("Short (0.3 s)").tag(0.3)
                        Text("Medium (0.6 s)").tag(0.6)
                        Text("Long (1 s)").tag(1.0)
                    }
                }
                Toggle("Show CPU & RAM beside the notch", isOn: $settings.showEars)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { want in
                        if want != LoginItem.isEnabled { LoginItem.toggle() }
                        launchAtLogin = LoginItem.isEnabled
                    }
            }
            Section("Refresh rate") {
                Picker("While closed", selection: $settings.collapsedInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds (lightest)").tag(5.0)
                }
                Picker("While open", selection: $settings.expandedInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                }
            }
            Section("Units & Pomodoro") {
                Picker("Temperature", selection: $settings.temperatureUnit) {
                    Text("Celsius (°C)").tag(TemperatureUnit.celsius)
                    Text("Fahrenheit (°F)").tag(TemperatureUnit.fahrenheit)
                }
                Stepper("Work session: \(Int(settings.workMinutes)) min", value: $settings.workMinutes, in: 5...120, step: 5)
                Stepper("Break: \(Int(settings.breakMinutes)) min", value: $settings.breakMinutes, in: 1...60, step: 1)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Tiles

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Swipe sideways on the open panel to change page. Each page shows up to 3 rows; extra tiles spill onto another slide.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(PanelPage.allCases) { page in
                    Section(page.title) {
                        ForEach(settings.tileOrder.filter { settings.page(of: $0) == page }) { kind in
                            tileRow(kind)
                        }
                        .onMove { from, to in move(in: page, from: from, to: to) }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            Button("Reset to defaults") {
                settings.tileOrder = TileKind.allCases
                settings.hiddenTiles = []
                settings.tilePages = Dictionary(uniqueKeysWithValues: TileKind.allCases.map { ($0, $0.defaultPage) })
            }
        }
    }

    private func tileRow(_ kind: TileKind) -> some View {
        HStack {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Image(systemName: kind.systemImage).frame(width: 20)
            Text(kind.title)
            Spacer()
            Picker("", selection: Binding(
                get: { settings.page(of: kind) },
                set: { settings.tilePages[kind] = $0 }
            )) {
                ForEach(PanelPage.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            Toggle("", isOn: Binding(
                get: { settings.isVisible(kind) },
                set: { settings.setVisible(kind, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    /// Reorders within one page, keeping every other tile's position in the global order.
    private func move(in page: PanelPage, from: IndexSet, to: Int) {
        var pageTiles = settings.tileOrder.filter { settings.page(of: $0) == page }
        pageTiles.move(fromOffsets: from, toOffset: to)
        var it = pageTiles.makeIterator()
        settings.tileOrder = settings.tileOrder.map { settings.page(of: $0) == page ? it.next()! : $0 }
    }

    // MARK: Appearance

    private var appearance: some View {
        Form {
            Section("Placement") {
                Picker("Show on", selection: $settings.screenChoice) {
                    ForEach(ScreenChoice.allCases) { Text($0.title).tag($0) }
                }
                Text("Screens without a notch get a black pill at the top centre.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Panel size") {
                Picker("Width", selection: $settings.panelWidth) {
                    ForEach(PanelWidth.allCases) { Text("\($0.title) (\(Int($0.points)) pt)").tag($0) }
                }
                Text("The panel is wide and short: a lead column, then lists and compact meters. A page with more tiles than fit continues on the next slide.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Live events in the notch") {
                Toggle("Charger plugged in / unplugged", isOn: $settings.eventCharging)
                Toggle("Bluetooth device connected (AirPods battery when available)", isOn: $settings.eventBluetooth)
                Toggle("Download finished", isOn: $settings.eventDownloads)
                Text("Downloads asks macOS for access to your Downloads folder the first time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Alerts

    private var alerts: some View {
        Form {
            Section {
                Toggle("High CPU", isOn: $settings.cpuAlertEnabled)
                if settings.cpuAlertEnabled {
                    Stepper("Above \(Int(settings.cpuAlertPercent))%", value: $settings.cpuAlertPercent, in: 50...100, step: 5)
                    Stepper("For \(Int(settings.cpuAlertSeconds)) seconds", value: $settings.cpuAlertSeconds, in: 10...600, step: 10)
                }
            }
            Section {
                Toggle("Low battery", isOn: $settings.batteryAlertEnabled)
                if settings.batteryAlertEnabled {
                    Stepper("At \(Int(settings.batteryAlertPercent))% or below",
                            value: $settings.batteryAlertPercent, in: 5...50, step: 5)
                }
            }
            Section {
                Toggle("Disk almost full", isOn: $settings.diskAlertEnabled)
                if settings.diskAlertEnabled {
                    Stepper("Less than \(Int(settings.diskAlertGB)) GB free", value: $settings.diskAlertGB, in: 1...200, step: 1)
                }
            }
            Section {
                Text("Alerts send a notification and make the notch glow until you open it. Each alert repeats at most every 30 minutes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 512, height: 502),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "NotchPulse Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(settings: settings))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Coding agents: what the notch shows, and the optional Claude Code hook for exact approval alerts.
private struct AgentSettings: View {
    @State private var installed = AgentHooks.installed
    @State private var error: String?

    var body: some View {
        Form {
            Section("How it works") {
                Text("NotchPulse finds Claude Code and Codex sessions running in your terminals and reads each one's own session log on this Mac, so it knows whether it is working, needs you, or has finished. Nothing is sent anywhere.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Orange: waiting for your approval or answer. Teal: working. Blue: finished, your turn. Click a session in the Coding agents tile to bring its terminal to the front.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Exact approval alerts for Claude Code") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(installed ? "Installed" : "Not installed").font(.body.weight(.medium))
                        Text("Without it, NotchPulse infers a permission prompt after a few quiet seconds. With it, Claude Code tells NotchPulse the moment it asks.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(installed ? "Remove" : "Install") {
                        do { try AgentHooks.setInstalled(!installed); error = nil } catch { self.error = error.localizedDescription }
                        installed = AgentHooks.installed
                    }
                }
                Text("Adds a small hook to ~/.claude/settings.json (a backup is saved next to it). It runs in the background and only notes the event for NotchPulse. Remove takes it out again.")
                    .font(.callout).foregroundStyle(.secondary)
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
            }
            Section("Codex") {
                Text("Codex doesn't log when it's waiting for approval, so for Codex that state is inferred from a pending command that isn't running.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { installed = AgentHooks.installed }
    }
}
