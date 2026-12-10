import Foundation
import Darwin
import IOKit.ps

// MARK: - Models

struct MemoryInfo {
    var usedBytes: UInt64
    var totalBytes: UInt64
    var fraction: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) }
}

struct BatteryInfo: Equatable {
    var percent: Int
    var isCharging: Bool
    var onAC: Bool
    var minutesRemaining: Int?   // nil when macOS hasn't estimated yet
}

struct DiskInfo: Equatable {
    var usedBytes: Int64
    var totalBytes: Int64
    var freeBytes: Int64 { max(totalBytes - usedBytes, 0) }
    var usedFraction: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) }
}

struct ProcessUsage: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let cpu: Double   // percent, can exceed 100 on multi-core
}

// MARK: - CPU

final class CPUSampler {
    private var previous: [[UInt32]] = []
    /// Cumulative (busy, all) ticks with timestamps, to average over a fixed window.
    private var history: [(time: Date, busy: UInt64, all: UInt64)] = []
    private var cumBusy: UInt64 = 0
    private var cumAll: UInt64 = 0
    /// Average over this many seconds, like Activity Monitor's update interval, so a single
    /// short burst doesn't make the headline number jump around.
    static let window: TimeInterval = 5

    /// Load since the previous call (`overall`, for sparklines), the average over the last
    /// `window` seconds (`smoothed`, the headline number), and per-core load. All in 0...1.
    func sample() -> (overall: Double, smoothed: Double, perCore: [Double]) {
        var numCPU: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0

        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &count)
        guard kr == KERN_SUCCESS, let info else { return (0, 0, []) }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }

        let states = Int(CPU_STATE_MAX)
        var ticks: [[UInt32]] = []
        for i in 0..<Int(numCPU) {
            let b = i * states
            ticks.append([
                UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])
            ])
        }

        var perCore: [Double] = []
        var totalBusy: UInt64 = 0
        var totalAll: UInt64 = 0
        for (i, now) in ticks.enumerated() {
            guard i < previous.count else { perCore.append(0); continue }
            let prev = previous[i]
            let delta = zip(now, prev).map { UInt64($0.0 &- $0.1) }
            let all = delta.reduce(0, +)
            let idle = delta[2]
            let busy = all >= idle ? all - idle : 0
            perCore.append(all == 0 ? 0 : Double(busy) / Double(all))
            totalBusy += busy
            totalAll += all
        }
        previous = ticks
        let overall = totalAll == 0 ? 0 : Double(totalBusy) / Double(totalAll)

        let now = Date()
        cumBusy += totalBusy
        cumAll += totalAll
        history.append((now, cumBusy, cumAll))
        // Keep the newest entry that is at least `window` old as the baseline.
        while history.count > 2, now.timeIntervalSince(history[1].time) >= Self.window {
            history.removeFirst()
        }
        let base = history[0]
        let dAll = cumAll - base.all
        let smoothed = dAll == 0 ? overall : Double(cumBusy - base.busy) / Double(dAll)
        return (overall, smoothed, perCore)
    }
}

// MARK: - Memory

enum MemorySampler {
    static func sample() -> MemoryInfo {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return MemoryInfo(usedBytes: 0, totalBytes: total) }

        let page = UInt64(getpagesize())
        // Activity Monitor's "Memory Used" is everything except free memory and Cached Files
        // (file-backed + purgeable pages, which macOS hands back the moment an app needs them).
        // Checked against Activity Monitor: its App / Compressed / Cached Files match these counters exactly.
        let totalPages = total / page
        let reclaimable = UInt64(stats.free_count) + UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)
        let usedPages = totalPages > reclaimable ? totalPages - reclaimable : 0
        return MemoryInfo(usedBytes: min(usedPages * page, total), totalBytes: total)
    }
}

// MARK: - Network

final class NetworkSampler {
    private var lastRx: UInt64 = 0
    private var lastTx: UInt64 = 0
    private var lastTime: Date?

    /// Bytes per second since the previous call.
    func sample() -> (down: Double, up: Double) {
        let now = Date()
        let cur = Self.totals()
        defer {
            lastRx = cur.rx
            lastTx = cur.tx
            lastTime = now
        }
        guard let t0 = lastTime else { return (0, 0) }
        let dt = now.timeIntervalSince(t0)
        guard dt > 0 else { return (0, 0) }
        let down = cur.rx >= lastRx ? Double(cur.rx - lastRx) / dt : 0
        let up = cur.tx >= lastTx ? Double(cur.tx - lastTx) / dt : 0
        return (down, up)
    }

    private static func totals() -> (rx: UInt64, tx: UInt64) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
        defer { freeifaddrs(head) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            let ifa = p.pointee
            cursor = ifa.ifa_next

            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let flags = Int32(truncatingIfNeeded: ifa.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            // en0, en1... = Wi-Fi / Ethernet / Thunderbolt bridge. Skips VPN tunnels to avoid double counting.
            guard String(cString: ifa.ifa_name).hasPrefix("en") else { continue }
            guard let raw = ifa.ifa_data else { continue }

            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(data.ifi_ibytes)
            tx += UInt64(data.ifi_obytes)
        }
        return (rx, tx)
    }
}

// MARK: - Battery

enum BatterySampler {
    /// nil on Macs without a battery (Mac mini, Studio, iMac...).
    static func sample() -> BatteryInfo? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }

            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            var minutes = desc[key] as? Int
            if let m = minutes, m < 0 { minutes = nil }

            return BatteryInfo(
                percent: max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur,
                isCharging: charging,
                onAC: onAC,
                minutesRemaining: minutes
            )
        }
        return nil
    }
}

// MARK: - Disk

enum DiskSampler {
    static func sample() -> DiskInfo? {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? url.resourceValues(forKeys: keys),
              let total = v.volumeTotalCapacity,
              let free = v.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskInfo(usedBytes: Int64(total) - free, totalBytes: Int64(total))
    }
}

// MARK: - Top processes

enum ProcessSampler {
    /// Top CPU consumers via `ps`. Runs a short-lived child process, so call off the main thread.
    static func topByCPU(limit: Int = 5) -> [ProcessUsage] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-A", "-c", "-r", "-o", "pid=,pcpu=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        var out: [ProcessUsage] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            // "  1234  12.3 name with spaces"
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = pid_t(parts[0]), let cpu = Double(parts[1]) else { continue }
            let name = parts[2].trimmingCharacters(in: .whitespaces)
            if name == "ps" { continue }
            out.append(ProcessUsage(pid: pid, name: name, cpu: cpu))
            if out.count == limit { break }
        }
        return out
    }

    /// Asks a process to quit (SIGTERM, same as Activity Monitor's "Quit").
    /// Fails with EPERM for processes owned by another user or the system.
    static func terminate(_ pid: pid_t) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        return kill(pid, SIGTERM) == 0
    }
}
