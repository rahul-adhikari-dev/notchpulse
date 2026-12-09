import Foundation
import SwiftUI
import Combine

/// Samples system metrics and publishes them to the UI.
///
/// Kept deliberately cheap:
/// - collapsed, it reads only CPU ticks, memory, network counters and (rarely) battery / disk:
///   a few syscalls every couple of seconds, no child processes;
/// - collapsed, it only publishes when a number shown in the ears actually changes,
///   so SwiftUI usually has nothing to redraw;
/// - `ps`, temperature and the history sparklines only run / publish while the panel is open.
@MainActor
final class MetricsStore: ObservableObject {
    static let historyLength = 60

    @Published var cpu: Double = 0
    @Published var cores: [Double] = []
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published var memory = MemoryInfo(usedBytes: 0, totalBytes: ProcessInfo.processInfo.physicalMemory)
    @Published var battery: BatteryInfo?
    @Published var downRate: Double = 0
    @Published var upRate: Double = 0
    @Published var netHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published var disk: DiskInfo?
    @Published var thermal: ProcessInfo.ThermalState = .nominal
    @Published var temperature: Double?
    @Published var topProcesses: [ProcessUsage] = []

    var alerts: AlertMonitor?

    private let settings: AppSettings
    private let cpuSampler = CPUSampler()
    private let netSampler = NetworkSampler()
    private lazy var tempSampler = TemperatureSampler()
    private var cpuBuffer = Array(repeating: 0.0, count: historyLength)
    private var netBuffer = Array(repeating: 0.0, count: historyLength)
    private var timer: Timer?
    private var tick = 0
    private var isExpanded = false
    private var psBusy = false
    private var lastDiskSample = Date.distantPast
    private var lastTopName: String?
    private var cancellables: Set<AnyCancellable> = []

    init(settings: AppSettings) {
        self.settings = settings
        settings.$collapsedInterval.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.schedule() }
        }.store(in: &cancellables)
        settings.$expandedInterval.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.schedule() }
        }.store(in: &cancellables)
    }

    func start() {
        refresh()
        schedule()
    }

    func setExpanded(_ expanded: Bool) {
        isExpanded = expanded
        tick = 0           // forces an immediate full refresh on the next pass
        refresh()
        schedule()
    }

    /// SIGTERM a process, then re-sample the list shortly after.
    @discardableResult
    func terminate(_ proc: ProcessUsage) -> Bool {
        let ok = ProcessSampler.terminate(proc.pid)
        if ok {
            topProcesses.removeAll { $0.pid == proc.pid }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.sampleProcesses() }
        }
        return ok
    }

    private func schedule() {
        timer?.invalidate()
        let interval = isExpanded ? settings.expandedInterval : settings.collapsedInterval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = interval * 0.25      // lets macOS coalesce wakeups
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func refresh() {
        tick += 1

        let c = cpuSampler.sample()
        let mem = MemorySampler.sample()
        let net = netSampler.sample()
        push(&cpuBuffer, c.overall)
        push(&netBuffer, net.down + net.up)

        if tick % 5 == 1 {
            let b = BatterySampler.sample()
            if b != battery { battery = b }
        }
        // Disk is needed for the low-disk alert even when collapsed, but it barely changes: once a minute.
        if isExpanded ? tick % 5 == 1 : Date().timeIntervalSince(lastDiskSample) > 60 {
            lastDiskSample = Date()
            disk = DiskSampler.sample()
        }

        if isExpanded {
            cpu = c.smoothed
            cores = c.perCore
            memory = mem
            downRate = net.down
            upRate = net.up
            cpuHistory = cpuBuffer
            netHistory = netBuffer

            let th = ProcessInfo.processInfo.thermalState
            if th != thermal { thermal = th }
            if tick % 5 == 1, !settings.hiddenTiles.contains(.power) {
                temperature = tempSampler.sample()
            }
            if tick % 3 == 1, !settings.hiddenTiles.contains(.processes) {
                sampleProcesses()
            }
        } else if settings.showEars {
            // Only touch @Published when the rounded figure in the ears changes.
            // With the ears hidden nothing visible depends on these, so publish nothing at all.
            if Self.pct(c.smoothed) != Self.pct(cpu) { cpu = c.smoothed }
            if Self.pct(mem.fraction) != Self.pct(memory.fraction) { memory = mem }
        }

        alerts?.evaluate(cpu: c.overall, battery: battery, disk: disk, topProcess: lastTopName)
    }

    private func sampleProcesses() {
        guard !psBusy else { return }
        psBusy = true
        Task.detached(priority: .utility) { [weak self] in
            let top = ProcessSampler.topByCPU()
            await self?.applyProcesses(top)
        }
    }

    private func applyProcesses(_ top: [ProcessUsage]) {
        topProcesses = top
        lastTopName = top.first?.name
        psBusy = false
    }

    private static func pct(_ v: Double) -> Int { Int((v * 100).rounded()) }

    private func push(_ array: inout [Double], _ value: Double) {
        array.append(value)
        if array.count > Self.historyLength {
            array.removeFirst(array.count - Self.historyLength)
        }
    }
}
