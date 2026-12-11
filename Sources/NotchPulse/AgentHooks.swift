import Foundation

/// Optional Claude Code hooks: exact "needs your approval" signals instead of inferring them.
///
/// Claude Code runs `NotchPulse --hook` (asynchronously, so it never slows Claude down) on a few
/// events. That call appends one small line to a file NotchPulse watches, prints nothing and exits.
enum AgentHooks {
    static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let eventsFile = supportDir.appendingPathComponent("hook-events.jsonl")
    static let settingsFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    static let events = ["SessionStart", "UserPromptSubmit", "Notification", "Stop", "SessionEnd"]

    /// `NotchPulse --hook`: called by Claude Code with the event as JSON on stdin.
    static func runHookMode() -> Never {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let o = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] {
            var out: [String: Any] = ["ts": Date().timeIntervalSince1970]
            for k in ["session_id", "hook_event_name", "notification_type", "message", "cwd"] {
                if let v = o[k] as? String { out[k] = String(v.prefix(300)) }
            }
            if var line = try? JSONSerialization.data(withJSONObject: out) {
                line.append(0x0A)
                // Keep the file small: start over once it passes 1 MB.
                let size = (try? FileManager.default.attributesOfItem(atPath: eventsFile.path)[.size] as? NSNumber)?.intValue ?? 0
                if size > 1 << 20 { try? FileManager.default.removeItem(at: eventsFile) }
                if let h = try? FileHandle(forWritingTo: eventsFile) {
                    h.seekToEndOfFile(); h.write(line); try? h.close()
                } else {
                    try? line.write(to: eventsFile)
                }
            }
        }
        exit(0)
    }

    /// The command Claude Code should run: this app's own binary.
    static var command: String {
        let exe = Bundle.main.executableURL?.path ?? "/Applications/NotchPulse.app/Contents/MacOS/NotchPulse"
        return "'\(exe)' --hook"
    }

    static func isOurs(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.contains("NotchPulse") == true && (handler["command"] as? String)?.contains("--hook") == true
    }

    static func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsFile) else { return [:] }   // no file yet
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static var installed: Bool {
        guard let hooks = readSettings()?["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { ev in
            ((hooks[ev] as? [[String: Any]]) ?? []).contains { group in
                ((group["hooks"] as? [[String: Any]]) ?? []).contains(where: isOurs)
            }
        }
    }

    enum SetupError: LocalizedError {
        case unreadable
        var errorDescription: String? { "~/.claude/settings.json isn't valid JSON, so NotchPulse left it alone." }
    }

    /// Adds (or removes) NotchPulse's handler for each event, keeping everything else in the file.
    /// A backup of the previous file is written next to it first.
    static func setInstalled(_ on: Bool) throws {
        guard var settings = readSettings() else { throw SetupError.unreadable }
        if let data = try? Data(contentsOf: settingsFile) {
            try data.write(to: settingsFile.appendingPathExtension("notchpulse-backup"))
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for ev in events {
            var groups = (hooks[ev] as? [[String: Any]]) ?? []
            // Drop our handler from every group, and any group left empty by that.
            groups = groups.compactMap { group in
                var g = group
                let handlers = ((g["hooks"] as? [[String: Any]]) ?? []).filter { !isOurs($0) }
                if handlers.isEmpty, !((g["hooks"] as? [[String: Any]]) ?? []).isEmpty { return nil }
                g["hooks"] = handlers
                return g
            }
            if on {
                groups.append(["hooks": [["type": "command", "command": command, "async": true, "timeout": 10]]])
            }
            hooks[ev] = groups.isEmpty ? nil : groups
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        try FileManager.default.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        try data.write(to: settingsFile, options: .atomic)
    }
}

/// Reads the hook event file and remembers, per session, a prompt that is waiting for the user.
final class HookEvents {
    private let tail = LogTail(url: AgentHooks.eventsFile, wanted: [])
    private var waiting: [String: (message: String, at: Date)] = [:]
    private var loaded = false

    func refresh() {
        if !loaded {
            loaded = true
            tail.readBackwards(limit: 2 << 20) { _ in true }   // skip history; only new events matter
            return
        }
        for o in tail.readNew() {
            guard let sid = o["session_id"] as? String, let ev = o["hook_event_name"] as? String else { continue }
            let at = Date(timeIntervalSince1970: (o["ts"] as? NSNumber)?.doubleValue ?? 0)
            switch ev {
            case "Notification":
                let type = o["notification_type"] as? String ?? ""
                if ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"].contains(type) {
                    waiting[sid] = (AgentText.snippet(o["message"] as? String ?? "Needs your input", max: 90), at)
                }
            case "UserPromptSubmit", "Stop", "SessionEnd", "SessionStart":
                waiting[sid] = nil
            default: break
            }
        }
    }

    /// The pending prompt for a session, unless the transcript has moved on since it was raised.
    func waiting(sessionId: String, after logTime: Date?) -> String? {
        guard let w = waiting[sessionId] else { return nil }
        if let logTime, logTime > w.at.addingTimeInterval(1) { waiting[sessionId] = nil; return nil }
        return w.message
    }
}
