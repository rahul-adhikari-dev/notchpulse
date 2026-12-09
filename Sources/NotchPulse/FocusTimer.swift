import Foundation
import SwiftUI

/// Pomodoro-style countdown. Driven by an end date (not by counting ticks) so it stays correct across sleep.
/// Its 1 s timer only exists while a countdown is running.
@MainActor
final class FocusTimer: ObservableObject {
    enum Phase: String { case work = "Work", rest = "Break", custom = "Timer" }

    @Published private(set) var phase: Phase = .work
    @Published private(set) var remaining: TimeInterval = 25 * 60
    @Published private(set) var total: TimeInterval = 25 * 60
    @Published private(set) var isRunning = false

    private var endDate: Date?
    private var ticker: Timer?
    private let settings: AppSettings
    private let onFinish: (Phase) -> Void

    init(settings: AppSettings, onFinish: @escaping (Phase) -> Void) {
        self.settings = settings
        self.onFinish = onFinish
        reset(to: .work)
    }

    /// True while there is a countdown worth showing in the closed notch.
    var isActive: Bool { isRunning || remaining < total }
    var progress: Double { total == 0 ? 0 : 1 - remaining / total }

    func start(_ phase: Phase, minutes: Double? = nil) {
        reset(to: phase, minutes: minutes)
        resume()
    }

    func resume() {
        guard !isRunning, remaining > 0 else { return }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func pause() {
        guard isRunning else { return }
        tick()
        stopTicker()
        isRunning = false
        endDate = nil
    }

    func reset(to phase: Phase? = nil, minutes: Double? = nil) {
        stopTicker()
        isRunning = false
        endDate = nil
        let p = phase ?? self.phase
        self.phase = p
        let mins: Double
        switch p {
        case .work: mins = settings.workMinutes
        case .rest: mins = settings.breakMinutes
        case .custom: mins = minutes ?? (total / 60)
        }
        total = max(mins, 1) * 60
        remaining = total
    }

    private func tick() {
        guard let endDate else { return }
        let r = max(endDate.timeIntervalSinceNow.rounded(), 0)
        if r != remaining { remaining = r }
        if r <= 0 {
            stopTicker()
            isRunning = false
            self.endDate = nil
            let finished = phase
            // Queue up the natural next phase, paused, ready to start.
            reset(to: finished == .work ? .rest : .work)
            onFinish(finished)
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    var display: String { Self.format(remaining) }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
