import Foundation
import SwiftUI

enum TileKind: String, CaseIterable, Identifiable, Codable {
    case cpu, memory, network, power, disk, processes, timer, nowPlaying, shelf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .network: return "Network"
        case .power: return "Battery / Thermal"
        case .disk: return "Disk"
        case .processes: return "Top processes"
        case .timer: return "Pomodoro timer"
        case .nowPlaying: return "Now playing"
        case .shelf: return "File shelf"
        }
    }

    var systemImage: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .network: return "arrow.up.arrow.down"
        case .power: return "battery.75"
        case .disk: return "internaldrive"
        case .processes: return "list.number"
        case .timer: return "timer"
        case .nowPlaying: return "music.note"
        case .shelf: return "tray"
        }
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit
    var id: String { rawValue }
    var symbol: String { self == .celsius ? "°C" : "°F" }

    func format(_ celsius: Double) -> String {
        let v = self == .celsius ? celsius : celsius * 9 / 5 + 32
        return "\(Int(v.rounded()))\(symbol)"
    }
}

/// Every user preference, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var showEars: Bool { didSet { d.set(showEars, forKey: "showEars") } }
    @Published var hoverToExpand: Bool { didSet { d.set(hoverToExpand, forKey: "hoverToExpand") } }
    @Published var hoverDelay: Double { didSet { d.set(hoverDelay, forKey: "hoverDelay") } }

    @Published var tileOrder: [TileKind] { didSet { d.set(tileOrder.map(\.rawValue), forKey: "tileOrder") } }
    @Published var hiddenTiles: Set<TileKind> { didSet { d.set(hiddenTiles.map(\.rawValue), forKey: "hiddenTiles") } }

    @Published var collapsedInterval: Double { didSet { d.set(collapsedInterval, forKey: "collapsedInterval") } }
    @Published var expandedInterval: Double { didSet { d.set(expandedInterval, forKey: "expandedInterval") } }
    @Published var temperatureUnit: TemperatureUnit { didSet { d.set(temperatureUnit.rawValue, forKey: "temperatureUnit") } }

    @Published var cpuAlertEnabled: Bool { didSet { d.set(cpuAlertEnabled, forKey: "cpuAlertEnabled") } }
    @Published var cpuAlertPercent: Double { didSet { d.set(cpuAlertPercent, forKey: "cpuAlertPercent") } }
    @Published var cpuAlertSeconds: Double { didSet { d.set(cpuAlertSeconds, forKey: "cpuAlertSeconds") } }
    @Published var batteryAlertEnabled: Bool { didSet { d.set(batteryAlertEnabled, forKey: "batteryAlertEnabled") } }
    @Published var batteryAlertPercent: Double { didSet { d.set(batteryAlertPercent, forKey: "batteryAlertPercent") } }
    @Published var diskAlertEnabled: Bool { didSet { d.set(diskAlertEnabled, forKey: "diskAlertEnabled") } }
    @Published var diskAlertGB: Double { didSet { d.set(diskAlertGB, forKey: "diskAlertGB") } }

    @Published var workMinutes: Double { didSet { d.set(workMinutes, forKey: "workMinutes") } }
    @Published var breakMinutes: Double { didSet { d.set(breakMinutes, forKey: "breakMinutes") } }

    init() {
        func bool(_ k: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? def }
        func num(_ k: String, _ def: Double) -> Double { UserDefaults.standard.object(forKey: k) as? Double ?? def }

        showEars = bool("showEars", true)
        hoverToExpand = bool("hoverToExpand", true)
        hoverDelay = num("hoverDelay", 0.3)

        // Keep the saved order, then append any tile kinds added since it was saved.
        var order = (d.stringArray(forKey: "tileOrder") ?? []).compactMap(TileKind.init(rawValue:))
        for k in TileKind.allCases where !order.contains(k) { order.append(k) }
        tileOrder = order
        hiddenTiles = Set((d.stringArray(forKey: "hiddenTiles") ?? []).compactMap(TileKind.init(rawValue:)))

        collapsedInterval = num("collapsedInterval", 2)
        expandedInterval = num("expandedInterval", 1)
        temperatureUnit = TemperatureUnit(rawValue: d.string(forKey: "temperatureUnit") ?? "") ?? .celsius

        cpuAlertEnabled = bool("cpuAlertEnabled", true)
        cpuAlertPercent = num("cpuAlertPercent", 90)
        cpuAlertSeconds = num("cpuAlertSeconds", 60)
        batteryAlertEnabled = bool("batteryAlertEnabled", true)
        batteryAlertPercent = num("batteryAlertPercent", 20)
        diskAlertEnabled = bool("diskAlertEnabled", true)
        diskAlertGB = num("diskAlertGB", 10)

        workMinutes = num("workMinutes", 25)
        breakMinutes = num("breakMinutes", 5)
    }

    var visibleTiles: [TileKind] { tileOrder.filter { !hiddenTiles.contains($0) } }

    func setVisible(_ kind: TileKind, _ visible: Bool) {
        if visible { hiddenTiles.remove(kind) } else { hiddenTiles.insert(kind) }
    }
}
