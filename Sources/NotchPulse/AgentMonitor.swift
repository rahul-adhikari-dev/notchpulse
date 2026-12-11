import AppKit
import Darwin

/// A terminal coding agent (Claude Code or Codex CLI) running on this Mac.
struct CodingAgent: Identifiable, Equatable {
    enum Kind: String { case claude, codex }
    enum Status: Equatable {
        /// Thinking, streaming or running a tool.
        case working
        /// Stopped on a permission prompt or a question.
        case needsYou(String)
        /// Finished its turn: your move.
        case yourTurn
        /// Finished a while ago, or nothing has happened yet.
        case idle

        var rank: Int {
            switch self {
            case .needsYou: return 0
            case .working: return 1
            case .yourTurn: return 2
            case .idle: return 3
            }
        }
        var label: String {
            switch self {
            case .working: return "Working"
            case .needsYou: return "Needs you"
            case .yourTurn: return "Your turn"
            case .idle: return "Idle"
            }
        }
        var isNeedsYou: Bool { if case .needsYou = self { return true } else { return false } }
    }

    let pid: pid_t
    let kind: Kind
    let cwd: String
    let started: Date
    var status: Status
    /// The session's title, as the agent named it.
    var title: String?
    /// The agent's last message, the tool it's running, or what it's waiting for.
    var detail: String?
    var lastActivity: Date
    var today: Tokens

    var id: pid_t { pid }
    var name: String { kind == .claude ? "Claude Code" : "Codex" }
    var project: String { cwd.isEmpty ? "" : (cwd as NSString).lastPathComponent }
    var heading: String {
        guard let t = title, !t.isEmpty else { return project.isEmpty ? name : project }
        guard !t.contains(" "), t.contains("-") else { return t }
        let words = t.split(separator: "-").map(String.init)
        return ([words[0].prefix(1).uppercased() + words[0].dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}

/// Finds running Claude Code and Codex sessions and reads each one's own session log to know what
/// it's doing: working, waiting on a permission prompt, or finished.
///
/// Cost: a process scan (about 1 ms) and a stat() of each recent log every 5 seconds, on a background
/// queue. A log is parsed only when it grows, and only the new bytes. The first look at a log walks back
/// from its end only as far as today, so even gigabyte-sized transcripts are never read whole.
/// Nothing is published unless something changed.
@MainActor
final class AgentMonitor: ObservableObject {
    @Published private(set) var agents: [CodingAgent] = []
    /// Tokens used today across every session, running or finished, by agent.
    @Published private(set) var todayTokens: [CodingAgent.Kind: Tokens] = [:]
    /// Codex's plan limits, as Codex last reported them.
    @Published private(set) var codexLimits: [UsageLimit] = []

    /// Called when an agent finishes a turn (working → your turn).
    var onFinished: ((CodingAgent) -> Void)?
    /// Called when an agent stops to wait for you (a permission prompt or a question).
    var onNeedsYou: ((CodingAgent) -> Void)?

    private var timer: Timer?
    private let worker = AgentWorker()
    private var scanning = false
    private var previous: [pid_t: CodingAgent.Status] = [:]
    private var firstPass = true

    var isRunning: Bool { timer != nil }

    nonisolated static let interval: TimeInterval = 5

    func start() {
        guard timer == nil else { return }
        firstPass = true
        scan()
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        previous = [:]
        worker.reset()
        if !agents.isEmpty { agents = [] }
    }

    private func scan() {
        guard !scanning else { return }
        scanning = true
        let worker = worker
        Task.detached(priority: .utility) {
            let snap = worker.step()
            await MainActor.run { [weak self] in self?.apply(snap) }
        }
    }

    private func apply(_ s: AgentWorker.Snapshot) {
        scanning = false
        guard timer != nil else { return }
        for a in s.agents {
            if !firstPass, let old = previous[a.pid], old != a.status {
                if a.status.isNeedsYou, !old.isNeedsYou { onNeedsYou?(a) }
                if a.status == .yourTurn, old == .working || old.isNeedsYou { onFinished?(a) }
            }
        }
        previous = Dictionary(uniqueKeysWithValues: s.agents.map { ($0.pid, $0.status) })
        firstPass = false
        if s.agents != agents { agents = s.agents }
        if s.today != todayTokens { todayTokens = s.today }
        if s.limits != codexLimits { codexLimits = s.limits }
    }

    /// Brings the terminal app that hosts this agent to the front, if one can be found.
    static func revealTerminal(for pid: pid_t) {
        var p = pid
        for _ in 0..<12 {
            guard let parent = AgentScanner.parent(of: p), parent > 1 else { return }
            if let app = NSRunningApplication(processIdentifier: parent), app.bundleIdentifier != nil {
                app.activate()
                return
            }
            p = parent
        }
    }
}

// MARK: - Background work

/// Everything that touches the file system or the process table. Used from one task at a time.
final class AgentWorker: @unchecked Sendable {
    struct Snapshot {
        var agents: [CodingAgent] = []
        var today: [CodingAgent.Kind: Tokens] = [:]
        var limits: [UsageLimit] = []
    }

    private var claudeLogs: [URL: ClaudeLog] = [:]
    private var codexLogs: [URL: CodexLog] = [:]
    private var lastDiscovery = Date.distantPast
    private var cpu: [pid_t: (ns: UInt64, quiet: Int)] = [:]
    private let hooks = HookEvents()
    private let lock = NSLock()

    private let claudeRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    private let codexRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")

    func reset() {
        lock.lock(); defer { lock.unlock() }
        claudeLogs = [:]; codexLogs = [:]; cpu = [:]; lastDiscovery = .distantPast
    }

    func step() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if now.timeIntervalSince(lastDiscovery) > 30 { discover(now); lastDiscovery = now }
        for log in claudeLogs.values { refreshIfChanged(log.tail) { log.refresh() } }
        for log in codexLogs.values { refreshIfChanged(log.tail) { log.refresh() } }
        hooks.refresh()

        let procs = AgentScanner.scan()
        var nextCPU: [pid_t: (ns: UInt64, quiet: Int)] = [:]
        var busy: [pid_t: Bool] = [:]
        for p in procs {
            let prev = cpu[p.pid]
            // 3% of one core since the last scan means it's streaming output or redrawing a spinner.
            let cpuBusy = prev.map { p.cpuNs &- $0.ns > UInt64(AgentMonitor.interval * 30_000_000) } ?? false
            let quiet = (p.hasWorkChild || cpuBusy) ? 0 : (prev?.quiet ?? 2) + 1
            nextCPU[p.pid] = (p.cpuNs, quiet)
            busy[p.pid] = quiet < 2
        }
        cpu = nextCPU

        var snap = Snapshot()
        var used = Set<String>()
        // Pair each running process with the most recently written log in its folder.
        for kind in [CodingAgent.Kind.claude, .codex] {
            var byFolder: [String: [AgentScanner.Found]] = [:]
            for p in procs where p.kind == kind { byFolder[p.cwd, default: []].append(p) }
            for (folder, group) in byFolder {
                let logs: [(id: String, state: LogState, modified: Date)] = kind == .claude
                    ? claudeLogs.values.filter { $0.state.cwd == folder }.map { ($0.tail.url.path, $0.state, $0.tail.modified) }
                    : codexLogs.values.filter { $0.state.cwd == folder }.map { ($0.tail.url.path, $0.state, $0.tail.modified) }
                let candidates = logs.filter { !used.contains($0.id) }.sorted { $0.modified > $1.modified }
                for (i, p) in group.sorted(by: { $0.started > $1.started }).enumerated() {
                    let log = i < candidates.count && candidates[i].modified >= p.started.addingTimeInterval(-5) ? candidates[i] : nil
                    if let log { used.insert(log.id) }
                    snap.agents.append(agent(p, log: log?.state, modified: log?.modified, busy: busy[p.pid] ?? false, now: now))
                }
            }
        }
        snap.agents.sort {
            $0.status.rank != $1.status.rank ? $0.status.rank < $1.status.rank : $0.lastActivity > $1.lastActivity
        }

        // Today's tokens, from every log written today (running or not).
        var newestLimits: (Date, [UsageLimit])?
        for log in claudeLogs.values where log.state.today.total > 0 { snap.today[.claude, default: Tokens()] += log.state.today }
        for log in codexLogs.values {
            if log.state.today.total > 0 { snap.today[.codex, default: Tokens()] += log.state.today }
            if let d = log.limitsUpdated, !log.limits.isEmpty, d > (newestLimits?.0 ?? .distantPast) { newestLimits = (d, log.limits) }
        }
        snap.limits = newestLimits?.1 ?? []
        return snap
    }

    private func agent(_ p: AgentScanner.Found, log: LogState?, modified: Date?, busy: Bool, now: Date) -> CodingAgent {
        // The last message, not the file's last write: Claude Code also appends bookkeeping lines.
        let last = log?.lastTimestamp ?? modified ?? p.started
        let quietFor = now.timeIntervalSince(max(last, modified ?? last))
        let sinceMessage = now.timeIntervalSince(last)
        var status: CodingAgent.Status
        var detail = log?.lastText.map { AgentText.snippet($0) }

        if let log {
            if let wait = hooks.waiting(sessionId: log.sessionId, after: log.lastTimestamp) {
                status = .needsYou(wait)
            } else if let tool = log.pendingTools.values.sorted().first {
                // A tool call with no result: running if something is happening, otherwise a prompt is up.
                status = busy || quietFor < 4 ? .working : .needsYou("Waiting to run \(tool)")
                if status == .working { detail = "Running \(tool)" }
            } else if let why = log.waitingReason {
                status = .needsYou(why)
            } else if log.endedTurn {
                status = sinceMessage > 30 * 60 ? .idle : .yourTurn
            } else if log.sawActivity {
                // A turn that went quiet without ending was most likely interrupted.
                status = (!busy && quietFor > 120) ? .yourTurn : .working
            } else {
                status = busy ? .working : .idle
            }
            if case .needsYou(let why) = status { detail = why }
        } else {
            status = busy ? .working : .idle
            if !busy { detail = "New session" }
        }

        return CodingAgent(pid: p.pid, kind: p.kind, cwd: log?.cwd.isEmpty == false ? log!.cwd : p.cwd,
                           started: p.started, status: status, title: log?.title, detail: detail,
                           lastActivity: last, today: log?.today ?? Tokens())
    }

    private func refreshIfChanged(_ tail: LogTail, _ refresh: () -> Void) {
        let before = (tail.size, tail.modified)
        tail.stat()
        if tail.offset == 0 || before != (tail.size, tail.modified) { refresh() }
    }

    /// Finds logs written in the last day and a half; forgets older ones.
    private func discover(_ now: Date) {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-36 * 3600)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        func recent(_ f: URL) -> Bool {
            f.pathExtension == "jsonl" && ((try? f.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) > cutoff
        }

        var seen = Set<URL>()
        for dir in (try? fm.contentsOfDirectory(at: claudeRoot, includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? [] where recent(f) {
                seen.insert(f)
                if claudeLogs[f] == nil { claudeLogs[f] = ClaudeLog(url: f) }
            }
        }
        for k in claudeLogs.keys where !seen.contains(k) { claudeLogs[k] = nil }

        seen = []
        let cal = Calendar.current
        for day in [now, now.addingTimeInterval(-86_400)] {
            let c = cal.dateComponents([.year, .month, .day], from: day)
            let dir = codexRoot.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? [] where recent(f) {
                seen.insert(f)
                if codexLogs[f] == nil { codexLogs[f] = CodexLog(url: f) }
            }
        }
        for k in codexLogs.keys where !seen.contains(k) { codexLogs[k] = nil }
    }
}

// MARK: - Icons

/// Each agent's real icon, borrowed from its installed Mac app (Claude, Codex or ChatGPT) and cached once
/// as a small bitmap. No logos ship with NotchPulse; without the app a terminal symbol is shown instead.
@MainActor
enum AgentIcon {
    private static var cache: [CodingAgent.Kind: NSImage?] = [:]

    static func image(for kind: CodingAgent.Kind) -> NSImage? {
        if let hit = cache[kind] { return hit }
        let ids = kind == .claude
            ? ["com.anthropic.claudefordesktop", "com.anthropic.claude"]
            : ["com.openai.codex", "com.openai.chat"]
        let url = ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        var image = url.map { small(NSWorkspace.shared.icon(forFile: $0.path)) }
        if image == nil, kind == .codex { image = codexMark() }
        cache[kind] = image
        return image
    }

    /// Codex's mark (26 px, black on white), drawn on a white rounded tile so it reads on the black notch.
    private static let codexPNG = "iVBORw0KGgoAAAANSUhEUgAAABoAAAAaCAMAAACelLz8AAAAb1BMVEX///8AAAChoaHg4OAiIiLExMS9vb2AgIAxMTF4eHjd3d3w8PBvb2/4+Pivr6+6urqYmJjn5+cWFhYKCgpfX19AQEDS0tJWVlZ8fHwqKio4ODhmZmalpaVMTEwbGxtsbGyIiIjMzMxGRkaRkZEsLCxXml2+AAABYUlEQVQokW2SiZKCMBBEpyEotxAuF+QQ+P9v3J6Au1rlVJFQPOZId0TO8Je1SQP5EjMwGWD146DNPkiHKOG2QKO6v8EHPN3yCaN381b8lH/INFyePfajWY7+NUHKpGRApalBy6XAw5GC5S9cU3bwO7iutjn6NB7RhkSyK3CvNbuzJFm1S+uyytzC+iwZouknlxRI4NCOfkR44zfPIuRWV3Iiwylygy5mqQGLSGMUBUSxuPpsl6kGpdRQFImH8kD1jKkVH1ce7ybJiL0+kPCvXLXZeWprMicRnkpKpHyIVtcoVAGWSntsFbNiRU47CjBTgHKAMRhP1GIjCvcIFV98g5+LsGCMXEKoST3loA8UqNAxFEU9KSPV2TiHq1pz6JhuOsKysx4oPlyOMrlgSU6/UrZ+maw/jPbf/wF23q402R3NQ/F2a/Kedlp0PusOqD8vW+Incnf3iXN8idJL08drAvkF8ssS1m/CIcsAAAAASUVORK5CYII="

    private static func codexMark() -> NSImage? {
        guard let data = Data(base64Encoded: codexPNG), let mark = NSImage(data: data) else { return nil }
        let px = 64
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let tile = NSRect(x: 0, y: 0, width: px, height: px)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: tile, xRadius: 14, yRadius: 14).fill()
        mark.draw(in: tile.insetBy(dx: 9, dy: 9))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: 32, height: 32))
        out.addRepresentation(rep)
        return out
    }

    /// Redraws the multi-size app icon into one 64 px bitmap, so only that stays in memory.
    private static func small(_ icon: NSImage) -> NSImage {
        let px = 64
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: 32, height: 32))
        out.addRepresentation(rep)
        return out
    }
}

// MARK: - Process scan (background queue)

enum AgentScanner {
    /// True when the terminal hosting this process is the app in front.
    @MainActor
    static func terminalIsFrontmost(for pid: pid_t) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        var p = pid
        for _ in 0..<12 {
            guard let parent = parent(of: p), parent > 1 else { return false }
            if parent == front { return true }
            p = parent
        }
        return false
    }

    struct Found {
        let pid: pid_t
        let kind: CodingAgent.Kind
        let cwd: String
        let started: Date
        let cpuNs: UInt64
        /// A shell (a tool call) or `caffeinate` (Claude Code holds it for the whole turn) is running under it.
        let hasWorkChild: Bool
    }

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(tb.numer), UInt64(tb.denom))
    }()

    /// Background helpers that aren't a session you're talking to.
    private static let helperArgs: Set<String> = [
        "--bg-pty-host", "daemon", "--chrome-native-host", "attach", "app-server", "mcp-server", "mcp", "proto",
    ]
    private static let workChildren: Set<String> = ["caffeinate", "zsh", "bash", "sh", "fish", "dash"]

    static func scan() -> [Found] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<pid_t>.size

        var out: [Found] = []
        for i in 0..<count {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let name = processName(pid)
            let kind: CodingAgent.Kind
            if name == "codex" {
                kind = .codex
            } else if name == "claude" || (name.first?.isNumber == true && path(pid).contains("/claude/versions/")) {
                // Native Claude Code installs name the binary after its version, e.g. "2.1.341".
                kind = .claude
            } else {
                continue
            }

            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
                  info.e_tdev != UInt32.max  // attached to a terminal
            else { continue }

            let args = arguments(pid)
            if args.dropFirst().contains(where: helperArgs.contains) { continue }
            // Claude Code keeps a pre-started spare; until a session claims it, its claim socket exists.
            if let i = args.firstIndex(of: "--bg-spare"), i + 1 < args.count,
               FileManager.default.fileExists(atPath: args[i + 1]) { continue }

            let kids = children(pid).map(processName)
            out.append(Found(
                pid: pid,
                kind: kind,
                cwd: currentFolder(pid),
                started: Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)),
                cpuNs: cpuTime(pid),
                hasWorkChild: kids.contains(where: workChildren.contains)
            ))
        }
        return out
    }

    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private static func processName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 64)
        proc_name(pid, &buf, UInt32(buf.count))
        return String(cString: buf)
    }

    private static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        proc_pidpath(pid, &buf, UInt32(buf.count))
        return String(cString: buf)
    }

    private static func currentFolder(_ pid: pid_t) -> String {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return "" }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    private static func cpuTime(_ pid: pid_t) -> UInt64 {
        var t = proc_taskinfo()
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 else { return 0 }
        return (t.pti_total_user + t.pti_total_system) * timebase.numer / timebase.denom
    }

    private static func children(_ pid: pid_t) -> [pid_t] {
        var buf = [pid_t](repeating: 0, count: 128)
        let n = proc_listchildpids(pid, &buf, Int32(buf.count * MemoryLayout<pid_t>.size))
        return n > 0 ? Array(buf.prefix(Int(n))) : []
    }

    /// The process's command line, from KERN_PROCARGS2.
    private static func arguments(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &data, &size, nil, 0) == 0 else { return [] }
        let argc = Int(data.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size && data[i] != 0 { i += 1 }  // executable path
        while i < size && data[i] == 0 { i += 1 }  // padding
        var args: [String] = []
        while args.count < argc && i < size {
            let start = i
            while i < size && data[i] != 0 { i += 1 }
            args.append(String(decoding: data[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}
