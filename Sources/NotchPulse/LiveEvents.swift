import AppKit
import IOBluetooth
import IOKit.ps
import SwiftUI

/// A short-lived moment the closed notch widens to show, like "Charging 82%".
struct LiveEvent: Equatable, Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String
    let color: Color
}

/// Watches for charger, Bluetooth and download events. All event-driven: macOS calls us, nothing polls.
@MainActor
final class LiveEventsStore: NSObject, ObservableObject {
    @Published private(set) var current: LiveEvent?

    private let settings: AppSettings
    private var clearWork: DispatchWorkItem?
    private static let showFor: TimeInterval = 4

    // Charger
    private var powerSource: CFRunLoopSource?
    private var wasOnAC: Bool?

    // Bluetooth
    private var btNotification: IOBluetoothUserNotification?
    private var btStartedAt = Date.distantFuture

    // Downloads
    private var dirSource: DispatchSourceFileSystemObject?
    private var knownFiles: Set<String> = []
    private var dirDebounce: DispatchWorkItem?

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
    }

    func show(_ event: LiveEvent) {
        current = event
        clearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.current = nil }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.showFor, execute: work)
    }

    /// Starts or stops each source to match the settings.
    func apply() {
        settings.eventCharging ? startCharger() : stopCharger()
        settings.eventBluetooth ? startBluetooth() : stopBluetooth()
        settings.eventDownloads ? startDownloads() : stopDownloads()
    }

    // MARK: Charger

    private func startCharger() {
        guard powerSource == nil else { return }
        wasOnAC = BatterySampler.sample()?.onAC
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<LiveEventsStore>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.powerChanged() }
        }, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        powerSource = src
    }

    private func stopCharger() {
        if let src = powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode) }
        powerSource = nil
    }

    private func powerChanged() {
        guard let b = BatterySampler.sample() else { return }
        defer { wasOnAC = b.onAC }
        guard let was = wasOnAC, was != b.onAC else { return }
        if b.onAC {
            show(LiveEvent(icon: "bolt.fill", title: "Charging", detail: "\(b.percent)%",
                           color: Color(red: 0.30, green: 0.85, blue: 0.55)))
        } else {
            show(LiveEvent(icon: "battery.75", title: "On battery", detail: "\(b.percent)%",
                           color: b.percent > 20 ? .white : Color(red: 1.0, green: 0.38, blue: 0.35)))
        }
    }

    // MARK: Bluetooth

    /// Bluetooth access needs a usage string in Info.plist; without one (bare `swift run`) macOS would kill us.
    private var canUseBluetooth: Bool { Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil }

    private func startBluetooth() {
        guard btNotification == nil, canUseBluetooth else { return }
        // macOS reports already-connected devices right after registering; ignore that initial burst.
        btStartedAt = Date()
        btNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    private func stopBluetooth() {
        btNotification?.unregister()
        btNotification = nil
    }

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Date().timeIntervalSince(btStartedAt) > 3 else { return }
        let name = device.name ?? "Bluetooth device"
        let lower = name.lowercased()
        let icon = lower.contains("airpods max") ? "airpodsmax"
            : lower.contains("airpods pro") ? "airpodspro"
            : lower.contains("airpods") ? "airpods"
            : lower.contains("beats") ? "beats.headphones"
            : lower.contains("keyboard") ? "keyboard"
            : lower.contains("mouse") ? "magicmouse"
            : lower.contains("trackpad") ? "rectangle.and.hand.point.up.left"
            : "headphones"
        // Wait a moment: battery levels arrive shortly after the connection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.show(LiveEvent(icon: icon, title: name, detail: Self.battery(of: device) ?? "Connected",
                                 color: Color(red: 0.13, green: 0.83, blue: 0.93)))
        }
    }

    /// Best effort: macOS has no public battery API for Bluetooth devices, but IOBluetoothDevice answers
    /// these (undocumented) keys for AirPods and most Apple accessories. Missing keys just return nil.
    private static func battery(of device: IOBluetoothDevice) -> String? {
        func value(_ key: String) -> Int? {
            guard device.responds(to: NSSelectorFromString(key)),
                  let n = device.value(forKey: key) as? NSNumber, n.intValue > 0 else { return nil }
            return n.intValue
        }
        if let l = value("batteryPercentLeft"), let r = value("batteryPercentRight") {
            return "L \(l)%  R \(r)%"
        }
        if let s = value("batteryPercentSingle") ?? value("batteryPercentCombined") {
            return "\(s)%"
        }
        return nil
    }

    // MARK: Downloads

    private static let partialSuffixes = [".crdownload", ".download", ".part", ".partial", ".tmp", ".opdownload"]
    private var downloadsURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads") }

    private func startDownloads() {
        guard dirSource == nil else { return }
        let fd = open(downloadsURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        knownFiles = listFinished()
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.downloadsChanged() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
    }

    private func stopDownloads() {
        dirSource?.cancel()
        dirSource = nil
    }

    private func downloadsChanged() {
        // Browsers write in bursts; look once things settle.
        dirDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let now = self.listFinished()
            let added = now.subtracting(self.knownFiles)
            self.knownFiles = now
            if let name = added.sorted().first {
                self.show(LiveEvent(icon: "arrow.down.circle.fill", title: "Downloaded", detail: name,
                                    color: Color(red: 0.13, green: 0.83, blue: 0.93)))
            }
        }
        dirDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func listFinished() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: downloadsURL.path)) ?? []
        return Set(names.filter { name in
            !name.hasPrefix(".") && !Self.partialSuffixes.contains { name.lowercased().hasSuffix($0) }
        })
    }
}
