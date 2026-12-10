import AppKit
import Darwin

/// A terminal coding agent (Claude Code or Codex CLI) running on this Mac.
struct CodingAgent: Identifiable, Equatable {
    enum Kind: String { case claude, codex }
    enum Status: Equatable {
        case working
        /// Finished a turn while NotchPulse was watching: it's waiting for you.
        case yourTurn
        /// Idle since before NotchPulse saw it work.
        case idle
    }

    let pid: pid_t
    let kind: Kind
    let project: String
    let started: Date
    var status: Status

    var id: pid_t { pid }
    var name: String { kind == .claude ? "Claude Code" : "Codex" }
}

/// Finds running Claude Code and Codex CLI sessions and whether each is working.
///
/// Cost: one `proc_listpids` for the user's own processes plus a name lookup each (about 1 ms for
/// ~400 processes), every 5 seconds, on a background queue. Command lines and folders are read only
/// for the handful of processes named `claude` or `codex`. Nothing is published unless the list or a
/// status changes, so an unchanged scan never redraws anything.
@MainActor
final class AgentMonitor: ObservableObject {
    @Published private(set) var agents: [CodingAgent] = []

    /// Called when an agent finishes a turn (working → idle).
    var onFinished: ((CodingAgent) -> Void)?

    private var timer: Timer?
    private let queue = DispatchQueue(label: "notchpulse.agents", qos: .utility)
    private var scanning = false
    /// Per-pid memory for the working/idle decision, so one quiet sample doesn't flip the state.
    private var history: [pid_t: (cpu: UInt64, busy: Bool, quiet: Int, everWorked: Bool)] = [:]

    var isRunning: Bool { timer != nil }

    /// Seconds between scans. 5 s keeps the closed notch at about 0.1% CPU over its baseline.
    static let interval: TimeInterval = 5

    func start() {
        guard timer == nil else { return }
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
        history = [:]
        if !agents.isEmpty { agents = [] }
    }

    private func scan() {
        guard !scanning else { return }
        scanning = true
        let previous = history
        queue.async { [weak self] in
            let found = AgentScanner.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(found, previous: previous) }
            }
        }
    }

    private func apply(_ found: [AgentScanner.Found], previous: [pid_t: (cpu: UInt64, busy: Bool, quiet: Int, everWorked: Bool)]) {
        scanning = false
        guard timer != nil else { return }
        var next: [pid_t: (cpu: UInt64, busy: Bool, quiet: Int, everWorked: Bool)] = [:]
        var list: [CodingAgent] = []

        for f in found {
            let prev = previous[f.pid]
            // 3% of one core since the last scan means it's streaming output or redrawing a spinner.
            let cpuBusy = prev.map { f.cpuNs &- $0.cpu > UInt64(Self.interval * 30_000_000) } ?? false
            let activeNow = f.hasWorkChild || cpuBusy
            // Needs two quiet samples in a row (about 10 s) before it counts as finished.
            let quiet = activeNow ? 0 : (prev?.quiet ?? 2) + 1
            let busy = quiet < 2
            let everWorked = (prev?.everWorked ?? false) || busy
            next[f.pid] = (f.cpuNs, busy, quiet, everWorked)

            let status: CodingAgent.Status = busy ? .working : (everWorked ? .yourTurn : .idle)
            let agent = CodingAgent(pid: f.pid, kind: f.kind, project: f.project, started: f.started, status: status)
            list.append(agent)
            if let prev, prev.busy, !busy { onFinished?(agent) }
        }
        history = next

        // Working first, then waiting for you, then idle; newest first within each.
        let rank: (CodingAgent.Status) -> Int = { $0 == .working ? 0 : $0 == .yourTurn ? 1 : 2 }
        list.sort { rank($0.status) != rank($1.status) ? rank($0.status) < rank($1.status) : $0.started > $1.started }
        if list != agents { agents = list }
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
    struct Found {
        let pid: pid_t
        let kind: CodingAgent.Kind
        let project: String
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
                project: (currentFolder(pid) as NSString).lastPathComponent,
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
