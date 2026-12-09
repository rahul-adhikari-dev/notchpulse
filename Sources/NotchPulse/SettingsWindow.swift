import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            tiles.tabItem { Label("Tiles", systemImage: "square.grid.2x2") }
            alerts.tabItem { Label("Alerts", systemImage: "bell") }
        }
        .padding(16)
        .frame(width: 440, height: 400)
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
            Text("Drag to reorder. Tiles fill the panel two per row.")
                .font(.callout)
                .foregroundStyle(.secondary)
            List {
                ForEach(settings.tileOrder) { kind in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Image(systemName: kind.systemImage).frame(width: 20)
                        Text(kind.title)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { !settings.hiddenTiles.contains(kind) },
                            set: { settings.setVisible(kind, $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
                .onMove { settings.tileOrder.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            Button("Reset to defaults") {
                settings.tileOrder = TileKind.allCases
                settings.hiddenTiles = []
            }
        }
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
                contentRect: NSRect(x: 0, y: 0, width: 472, height: 432),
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
