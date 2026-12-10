import Foundation

/// Every live data source, bundled so views can reach them without long parameter lists.
/// Not observable itself: each view observes only the store it displays, so one store
/// updating never redraws tiles that don't use it.
@MainActor
final class AppStores {
    let settings: AppSettings
    let metrics: MetricsStore
    let timer: FocusTimer
    let shelf = ShelfStore()
    let nowPlaying = NowPlayingStore()
    let calendar = CalendarStore()
    let clipboard = ClipboardStore()
    let keepAwake = KeepAwake()
    let toggles = QuickToggles()
    let devices = DeviceInUse()
    let agents = AgentMonitor()
    let events: LiveEventsStore

    init(settings: AppSettings, onTimerFinished: @escaping (FocusTimer.Phase) -> Void) {
        self.settings = settings
        metrics = MetricsStore(settings: settings)
        timer = FocusTimer(settings: settings, onFinish: onTimerFinished)
        events = LiveEventsStore(settings: settings)
    }
}
