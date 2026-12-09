import Foundation
import SwiftUI
import UserNotifications

/// Posts user notifications. Only works when running as a bundled .app;
/// under a bare `swift run` there is no bundle and UNUserNotificationCenter would crash, so we just log.
enum Notifier {
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    static func requestAuthorization() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard isAvailable else {
            NSLog("NotchPulse alert: \(title): \(body)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}

/// Watches the sampled metrics for sustained high CPU, low battery and a nearly full disk.
/// Pure arithmetic on values that are sampled anyway, so it costs nothing extra.
@MainActor
final class AlertMonitor {
    private let settings: AppSettings
    private let pulse: (Color) -> Void

    private var cpuHighSince: Date?
    private var lastFired: [String: Date] = [:]
    private var batteryArmed = true
    private static let cooldown: TimeInterval = 30 * 60

    init(settings: AppSettings, pulse: @escaping (Color) -> Void) {
        self.settings = settings
        self.pulse = pulse
    }

    func evaluate(cpu: Double, battery: BatteryInfo?, disk: DiskInfo?, topProcess: String?) {
        let now = Date()

        // CPU: above threshold continuously for N seconds.
        if settings.cpuAlertEnabled, cpu * 100 >= settings.cpuAlertPercent {
            if cpuHighSince == nil { cpuHighSince = now }
            if let since = cpuHighSince, now.timeIntervalSince(since) >= settings.cpuAlertSeconds {
                let who = topProcess.map { " (\($0) is the top process)" } ?? ""
                fire("cpu", color: .red, title: "CPU has been above \(Int(settings.cpuAlertPercent))%",
                     body: "For over \(Int(settings.cpuAlertSeconds)) seconds\(who).")
            }
        } else {
            cpuHighSince = nil
        }

        // Battery: fires once per discharge, re-arms when plugged in.
        if let b = battery {
            if b.onAC {
                batteryArmed = true
            } else if settings.batteryAlertEnabled, batteryArmed, Double(b.percent) <= settings.batteryAlertPercent {
                batteryArmed = false
                fire("battery", color: .orange, title: "Battery low: \(b.percent)%",
                     body: b.minutesRemaining.map { "About \(Fmt.duration(minutes: $0)) remaining." } ?? "Plug in soon.",
                     ignoreCooldown: true)
            }
        }

        // Disk: free space below N GB.
        if settings.diskAlertEnabled, let d = disk, Double(d.freeBytes) < settings.diskAlertGB * 1_000_000_000 {
            fire("disk", color: .orange, title: "Disk almost full",
                 body: "Only \(Fmt.disk(d.freeBytes)) free on your startup disk.")
        }
    }

    private func fire(_ key: String, color: Color, title: String, body: String, ignoreCooldown: Bool = false) {
        let now = Date()
        if !ignoreCooldown, let last = lastFired[key], now.timeIntervalSince(last) < Self.cooldown { return }
        lastFired[key] = now
        Notifier.post(title: title, body: body)
        pulse(color)
    }
}
