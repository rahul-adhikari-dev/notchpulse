import AppKit
import EventKit
import SwiftUI

/// Next meeting from the Mac's Calendar (which includes Google / Outlook / iCloud accounts added there).
///
/// No polling: it reloads when macOS says the calendar changed, on wake, and at the moments that matter
/// (10 min before the next meeting, its start, its end). A 1-minute tick runs only while a meeting is
/// within 10 minutes or in progress, to keep the "in 4m" countdown right.
@MainActor
final class CalendarStore: ObservableObject {
    enum Access { case unknown, granted, denied, unavailable }

    struct Meeting: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let color: Color
        let joinURL: URL?
    }

    @Published private(set) var access: Access = .unknown
    /// Remaining events today (not yet ended), timed first.
    @Published private(set) var upcoming: [Meeting] = []
    /// The current or next timed meeting within 24 h.
    @Published private(set) var next: Meeting?
    @Published private(set) var now = Date()
    /// How many calendars macOS shares with us; 0 means no accounts are set up in Calendar.
    @Published private(set) var calendarCount = 0

    private let store = EKEventStore()
    private var wakeTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    /// Calendar access needs a usage string in Info.plist; a bare `swift run` binary has none and would crash.
    private var canAsk: Bool { Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil }

    init() {
        guard canAsk else { access = .unavailable; return }
        refreshAccess()
        observers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.store.refreshSourcesIfNecessary()
                self?.reload()
            }
        })
        if access == .granted { reload() }
    }

    /// A meeting starting within 10 minutes, or one that started under 5 minutes ago: worth the ear.
    var soon: Meeting? {
        guard let m = next else { return nil }
        let until = m.start.timeIntervalSince(now)
        return until <= 10 * 60 && until > -5 * 60 ? m : nil
    }

    func minutesUntil(_ m: Meeting) -> Int { max(0, Int((m.start.timeIntervalSince(now) / 60).rounded(.up))) }

    func requestAccessIfNeeded() {
        guard canAsk, access == .unknown else { return }
        let done: (Bool) -> Void = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // A store opened before access was granted keeps returning nothing until it's reset.
                    self?.store.reset()
                    self?.refreshAccess()
                    self?.reload()
                }
            }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { granted, _ in done(granted) }
        } else {
            store.requestAccess(to: .event) { granted, _ in done(granted) }
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    func join(_ m: Meeting) {
        if let url = m.joinURL { NSWorkspace.shared.open(url) }
    }

    private func refreshAccess() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            switch status {
            case .fullAccess: access = .granted
            case .notDetermined: access = .unknown
            default: access = .denied
            }
        } else {
            switch status {
            case .authorized: access = .granted
            case .notDetermined: access = .unknown
            default: access = .denied
            }
        }
    }

    private func reload() {
        refreshAccess()
        guard access == .granted else { return }
        now = Date()
        calendarCount = store.calendars(for: .event).count
        let cal = Calendar.current
        let endOfDay = cal.startOfDay(for: now).addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: cal.startOfDay(for: now),
                                                 end: now.addingTimeInterval(86_400), calendars: nil)
        let events = store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map(Self.meeting)

        upcoming = events.filter { $0.start < endOfDay }.sorted { ($0.isAllDay ? 1 : 0, $0.start) < ($1.isAllDay ? 1 : 0, $1.start) }
        next = events.first { !$0.isAllDay }
        scheduleWake()
    }

    /// Wakes at the next moment the display needs to change, and no more often than once a minute.
    private func scheduleWake() {
        wakeTimer?.invalidate()
        wakeTimer = nil
        guard let m = next else { return }
        let n = Date()
        let tenBefore = m.start.addingTimeInterval(-10 * 60)
        let fire: Date
        if n < tenBefore {
            fire = tenBefore
        } else {
            // Countdown / in-progress: tick on the next minute boundary, or at the end of the meeting.
            let nextMinute = Date(timeIntervalSinceReferenceDate: (n.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 + 60)
            fire = min(nextMinute, m.end)
        }
        let t = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        wakeTimer = t
    }

    private static let joinHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                    "webex.com", "facetime.apple.com", "whereby.com", "around.co", "meet.jit.si"]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func meeting(_ e: EKEvent) -> Meeting {
        Meeting(
            id: e.eventIdentifier ?? UUID().uuidString,
            title: e.title?.isEmpty == false ? e.title! : "Untitled event",
            start: e.startDate,
            end: e.endDate,
            isAllDay: e.isAllDay,
            color: Color(cgColor: e.calendar?.cgColor ?? CGColor(gray: 0.6, alpha: 1)),
            joinURL: joinLink(e)
        )
    }

    /// Finds a video-call link in the event's URL, location or notes.
    private static func joinLink(_ e: EKEvent) -> URL? {
        let candidates = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }
        for text in candidates {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector?.matches(in: text, range: range) ?? [] {
                if let url = match.url, let host = url.host?.lowercased(),
                   joinHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                    return url
                }
            }
        }
        return nil
    }
}
