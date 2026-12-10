import Foundation

struct Tokens: Equatable {
    var input = 0      // includes cache reads and writes
    var output = 0
    var total: Int { input + output }

    static func + (a: Tokens, b: Tokens) -> Tokens { Tokens(input: a.input + b.input, output: a.output + b.output) }
    static func += (a: inout Tokens, b: Tokens) { a = a + b }
}

/// Codex's plan usage, as Codex itself last reported it.
struct UsageLimit: Equatable {
    var label: String
    var usedPercent: Double
    var resetsAt: Date?
}

enum ISO {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    static func date(_ s: String) -> Date? { withFraction.date(from: s) ?? plain.date(from: s) }

    /// Start of the local day as an ISO string in UTC, to compare against log timestamps as plain strings.
    static func startOfToday() -> String {
        withFraction.string(from: Calendar.current.startOfDay(for: Date()))
    }
}

enum AgentText {
    /// One line, trimmed, without markdown noise.
    static func snippet(_ s: String, max: Int = 160) -> String {
        var t = s.replacingOccurrences(of: "\n", with: " ")
        for mark in ["**", "`", "## ", "# "] { t = t.replacingOccurrences(of: mark, with: "") }
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.count > max ? String(t.prefix(max - 1)) + "…" : t
    }

    static func tokens(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: n < 10_000 ? "%.1fK" : "%.0fK", Double(n) / 1_000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}

/// What one agent session's log says about it. Updated incrementally; never holds the log itself.
struct LogState {
    var sessionId = ""
    var cwd = ""
    var title: String?
    var lastPrompt: String?
    var lastText: String?
    var lastTimestamp: Date?
    var firstTimestamp: Date?
    /// Tool calls the agent made that have no result yet, by call id → tool name.
    var pendingTools: [String: String] = [:]
    /// The newest main-thread entry was the agent ending its turn.
    var endedTurn = false
    /// Something happened after the agent last ended its turn (a prompt, tool result or streaming).
    var sawActivity = false
    var today = Tokens()
    /// Codex: an explicit "needs approval" or similar event is outstanding.
    var waitingReason: String?
}

/// Claude Code transcript (~/.claude/projects/<folder>/<session>.jsonl).
final class ClaudeLog {
    let tail: LogTail
    private(set) var state = LogState()
    /// Today's usage per API message id: one message is logged once per content block.
    private var usageById: [String: Tokens] = [:]
    private var dayStart = ISO.startOfToday()
    private var loaded = false

    init(url: URL) {
        tail = LogTail(url: url, wanted: ["\"type\":\"assistant\"", "\"type\":\"user\"", "\"type\":\"ai-title\""])
    }

    /// Returns true if anything was read.
    @discardableResult
    func refresh() -> Bool {
        let today = ISO.startOfToday()
        if today != dayStart { dayStart = today; usageById = [:]; state.today = Tokens() }
        if !loaded {
            loaded = true
            var recent: [[String: Any]] = []
            tail.readBackwards { o in
                let ts = o["timestamp"] as? String ?? ""
                if recent.count < 400 { recent.append(o) }
                if o["type"] as? String == "ai-title", state.title == nil { state.title = o["aiTitle"] as? String }
                if !ts.isEmpty, ts < dayStart {
                    // Older than today: keep going only until the status window and a title are found.
                    return recent.count < 400
                }
                countUsage(o)
                return true
            }
            for o in recent.reversed() { apply(o) }
            return true
        }
        let lines = tail.readNew()
        for o in lines { countUsage(o); apply(o) }
        return !lines.isEmpty
    }

    private func countUsage(_ o: [String: Any]) {
        guard o["type"] as? String == "assistant",
              let ts = o["timestamp"] as? String, ts >= dayStart,
              let m = o["message"] as? [String: Any], let u = m["usage"] as? [String: Any] else { return }
        let id = m["id"] as? String ?? UUID().uuidString
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        let t = Tokens(input: n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens"),
                       output: n("output_tokens"))
        let old = usageById[id] ?? Tokens()
        let merged = Tokens(input: max(old.input, t.input), output: max(old.output, t.output))
        usageById[id] = merged
        state.today += Tokens(input: merged.input - old.input, output: merged.output - old.output)
    }

    private func apply(_ o: [String: Any]) {
        let type = o["type"] as? String
        if type == "ai-title" { if let t = o["aiTitle"] as? String { state.title = t }; return }
        if let sid = o["sessionId"] as? String { state.sessionId = sid }
        if let cwd = o["cwd"] as? String, !cwd.isEmpty { state.cwd = cwd }
        if let ts = (o["timestamp"] as? String).flatMap(ISO.date) {
            state.lastTimestamp = ts
            if state.firstTimestamp == nil { state.firstTimestamp = ts }
        }
        // Subagents write into the same file; their tool calls aren't the session's own state.
        if o["isSidechain"] as? Bool == true || o["isMeta"] as? Bool == true { return }
        guard let m = o["message"] as? [String: Any] else { return }

        if type == "assistant" {
            let stop = m["stop_reason"] as? String
            for c in m["content"] as? [[String: Any]] ?? [] {
                switch c["type"] as? String {
                case "text":
                    if let t = c["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { state.lastText = t }
                case "tool_use":
                    if let id = c["id"] as? String { state.pendingTools[id] = c["name"] as? String ?? "a tool" }
                default: break
                }
            }
            state.endedTurn = stop == "end_turn" || stop == "stop_sequence"
            state.sawActivity = !state.endedTurn
        } else if type == "user" {
            state.endedTurn = false
            state.sawActivity = true
            if let s = m["content"] as? String {
                if s.hasPrefix("[Request interrupted") { state.endedTurn = true; state.sawActivity = false; return }
                if !s.hasPrefix("<") { state.lastPrompt = s }
            } else {
                let texts = (m["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
                if texts.contains(where: { $0.hasPrefix("[Request interrupted") }) {
                    state.endedTurn = true; state.sawActivity = false; state.pendingTools = [:]; return
                }
                for c in m["content"] as? [[String: Any]] ?? [] {
                    if c["type"] as? String == "tool_result", let id = c["tool_use_id"] as? String {
                        state.pendingTools[id] = nil
                    } else if c["type"] as? String == "text", let t = c["text"] as? String, !t.hasPrefix("<") {
                        state.lastPrompt = t
                    }
                }
            }
        }
    }
}

/// Codex CLI rollout (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl).
final class CodexLog {
    let tail: LogTail
    private(set) var state = LogState()
    private(set) var limits: [UsageLimit] = []
    private(set) var limitsUpdated: Date?
    private var dayStart = ISO.startOfToday()
    private var loaded = false

    init(url: URL) {
        tail = LogTail(url: url, wanted: ["\"session_meta\"", "\"task_started\"", "\"task_complete\"",
                                          "\"token_count\"", "\"turn_aborted\"", "approval", "\"user_message\""])
    }

    @discardableResult
    func refresh() -> Bool {
        let today = ISO.startOfToday()
        if today != dayStart { dayStart = today; state.today = Tokens() }
        if !loaded {
            loaded = true
            var all: [[String: Any]] = []
            // Rollouts are small; read them whole (oldest first) so session_meta is seen.
            tail.readBackwards(limit: 64 << 20) { all.append($0); return true }
            for o in all.reversed() { apply(o) }
            return true
        }
        let lines = tail.readNew()
        for o in lines { apply(o) }
        return !lines.isEmpty
    }

    private func apply(_ o: [String: Any]) {
        let ts = o["timestamp"] as? String ?? ""
        if let d = ISO.date(ts) {
            state.lastTimestamp = d
            if state.firstTimestamp == nil { state.firstTimestamp = d }
        }
        guard let p = o["payload"] as? [String: Any] else { return }
        if o["type"] as? String == "session_meta" {
            state.sessionId = p["id"] as? String ?? state.sessionId
            state.cwd = p["cwd"] as? String ?? state.cwd
            return
        }
        guard o["type"] as? String == "event_msg", let kind = p["type"] as? String else { return }
        switch kind {
        case "task_started":
            state.endedTurn = false; state.sawActivity = true; state.waitingReason = nil
        case "task_complete":
            state.endedTurn = true; state.sawActivity = false; state.waitingReason = nil
            if let m = p["last_agent_message"] as? String, !m.isEmpty { state.lastText = m }
        case "turn_aborted":
            state.endedTurn = true; state.sawActivity = false; state.waitingReason = nil
        case "user_message":
            if let m = p["message"] as? String { state.lastPrompt = m }
        case "token_count":
            if ts >= dayStart, let info = p["info"] as? [String: Any], let u = info["last_token_usage"] as? [String: Any] {
                func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
                state.today += Tokens(input: n("input_tokens"), output: n("output_tokens"))
            }
            if let r = p["rate_limits"] as? [String: Any] {
                var out: [UsageLimit] = []
                for key in ["primary", "secondary"] {
                    guard let l = r[key] as? [String: Any], let used = (l["used_percent"] as? NSNumber)?.doubleValue else { continue }
                    let minutes = (l["window_minutes"] as? NSNumber)?.intValue ?? 0
                    let reset = (l["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                    out.append(UsageLimit(label: Self.window(minutes), usedPercent: used, resetsAt: reset))
                }
                if !out.isEmpty { limits = out; limitsUpdated = ISO.date(ts) }
            }
        default:
            if kind.contains("approval") {
                state.waitingReason = "Waiting for approval"
            }
        }
    }

    private static func window(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Usage"
        case ..<1440: return "\(minutes / 60)-hour limit"
        case 10_080: return "Weekly limit"
        case 40_000...: return "Monthly limit"
        default: return "\(minutes / 1440)-day limit"
        }
    }
}
