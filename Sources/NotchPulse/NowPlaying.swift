import AppKit
import SwiftUI

/// Now playing for Spotify and Apple Music.
///
/// Zero polling: both apps broadcast a distributed notification on every track / state change,
/// so we just listen. AppleScript is only used for the controls and for a one-off fetch the first
/// time the panel opens (the notifications only arrive on changes). We never script an app that
/// isn't running, because `tell application` would launch it.
@MainActor
final class NowPlayingStore: ObservableObject {
    enum Player: String {
        case spotify = "Spotify", music = "Music"
        var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
        var notification: String { self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo" }
    }

    @Published private(set) var player: Player?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var isPlaying = false

    private var fetched = false
    private let queue = DispatchQueue(label: "notchpulse.applescript", qos: .userInitiated)

    init() {
        let dnc = DistributedNotificationCenter.default()
        for p in [Player.spotify, Player.music] {
            dnc.addObserver(forName: Notification.Name(p.notification), object: nil, queue: .main) { [weak self] note in
                let info = note.userInfo ?? [:]
                MainActor.assumeIsolated { self?.apply(player: p, info: info) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self, let p = self.player, p.bundleID == id { self.clear() }
            }
        }
    }

    var hasTrack: Bool { player != nil && !title.isEmpty }

    /// Called when the panel opens. Fetches state once if we haven't heard a notification yet.
    func refreshIfNeeded() {
        guard !fetched else { return }
        fetched = true
        for p in [Player.spotify, Player.music] where Self.isRunning(p) {
            run(p, """
                tell application "\(p.rawValue)"
                    if player state is stopped then return ""
                    return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track)
                end tell
                """) { [weak self] out in
                guard let self, let out, !out.isEmpty else { return }
                let parts = out.components(separatedBy: "\n")
                guard parts.count >= 3, self.player == nil || self.player == p else { return }
                self.player = p
                self.isPlaying = parts[0] == "playing"
                self.title = parts[1]
                self.artist = parts[2]
            }
        }
    }

    func playPause() { command("playpause") { $0.isPlaying.toggle() } }
    func next() { command("next track") }
    func previous() { command("previous track") }

    private func command(_ verb: String, optimistic: ((NowPlayingStore) -> Void)? = nil) {
        guard let p = player, Self.isRunning(p) else { return }
        optimistic?(self)
        run(p, "tell application \"\(p.rawValue)\" to \(verb)") { _ in }
    }

    private func apply(player p: Player, info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            if player == p { clear() }
            return
        }
        // Whichever app most recently started playing wins.
        if state == "Playing" || player == nil || player == p {
            player = p
            isPlaying = state == "Playing"
            title = info["Name"] as? String ?? ""
            artist = info["Artist"] as? String ?? ""
        }
    }

    private func clear() {
        player = nil
        title = ""
        artist = ""
        isPlaying = false
    }

    private static func isRunning(_ p: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: p.bundleID).isEmpty
    }

    private func run(_ player: Player, _ source: String, completion: @escaping @MainActor (String?) -> Void) {
        queue.async {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
            if let error { NSLog("NotchPulse AppleScript (\(player.rawValue)): \(error)") }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}
