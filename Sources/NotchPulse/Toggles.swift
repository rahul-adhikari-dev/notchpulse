import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Keeps the Mac (and its display) awake using the standard power-management assertion, the same
/// mechanism `caffeinate` uses. Costs nothing while on: there is no loop, just a held assertion.
@MainActor
final class KeepAwake: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var until: Date?

    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?

    /// `minutes == nil` keeps it on until turned off.
    func enable(minutes: Double?) {
        disable()
        let ok = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "NotchPulse: Keep awake" as CFString,
            &assertion
        )
        guard ok == kIOReturnSuccess else { return }
        isOn = true
        if let minutes {
            let end = Date().addingTimeInterval(minutes * 60)
            until = end
            let t = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.disable() }
            }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func disable() {
        timer?.invalidate()
        timer = nil
        if isOn { IOPMAssertionRelease(assertion) }
        assertion = 0
        isOn = false
        until = nil
    }
}

/// One-click system toggles. Nothing runs until a button is pressed.
@MainActor
final class QuickToggles: ObservableObject {
    @Published private(set) var isDark = false
    @Published private(set) var desktopIconsHidden = false
    private let queue = DispatchQueue(label: "notchpulse.toggles", qos: .userInitiated)

    init() { refresh() }

    func refresh() {
        isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let create = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString) as? Bool
        desktopIconsHidden = create == false
    }

    /// Uses System Events, so macOS asks once for permission to control it.
    func toggleDarkMode() {
        isDark.toggle()
        queue.async {
            var error: NSDictionary?
            NSAppleScript(source: """
                tell application "System Events" to tell appearance preferences to set dark mode to not dark mode
                """)?.executeAndReturnError(&error)
            if let error { NSLog("NotchPulse dark mode toggle: \(error)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self.refresh() } }
        }
    }

    /// Finder's own setting; Finder restarts to apply it (its windows reopen).
    func toggleDesktopIcons() {
        let hide = !desktopIconsHidden
        desktopIconsHidden = hide
        queue.async {
            Self.run("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", hide ? "false" : "true"])
            Self.run("/usr/bin/killall", ["Finder"])
        }
    }

    /// Turns the display off now. The Mac locks if it's set to require a password after sleep.
    func sleepDisplay() {
        queue.async { Self.run("/usr/bin/pmset", ["displaysleepnow"]) }
    }

    nonisolated private static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
