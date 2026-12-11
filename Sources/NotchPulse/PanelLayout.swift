import AppKit
import SwiftUI

/// The carousel pages of the open panel.
enum PanelPage: String, CaseIterable, Identifiable, Codable {
    case system, today, tools
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .today: return "Today"
        case .tools: return "Tools"
        }
    }
    var systemImage: String {
        switch self {
        case .system: return "speedometer"
        case .today: return "calendar"
        case .tools: return "square.grid.2x2"
        }
    }
}

enum PanelWidth: String, CaseIterable, Identifiable {
    case compact, regular, wide
    var id: String { rawValue }
    var points: CGFloat {
        switch self {
        case .compact: return 560
        case .regular: return 640
        case .wide: return 740
        }
    }
    var title: String { rawValue.capitalized }
}

enum ScreenChoice: String, CaseIterable, Identifiable {
    case builtIn, main
    var id: String { rawValue }
    var title: String { self == .builtIn ? "Built-in display (with the notch)" : "Main display (the one with the menu bar)" }
}

/// How a tile wants to be laid out in the open panel.
enum TileClass {
    /// The page's lead: a wide column with a large value (CPU, now playing, today).
    case hero
    /// A full-height list (top processes, coding agents, clipboard).
    case list
    /// A compact row; up to `PanelLayout.maxMeterRows` share one column.
    case meter
}

extension TileKind {
    var tileClass: TileClass {
        switch self {
        case .cpu, .nowPlaying, .calendar: return .hero
        case .processes, .agents, .clipboard: return .list
        case .memory, .network, .power, .disk, .timer, .shelf, .toggles: return .meter
        }
    }
}

/// One column of a slide.
struct PanelColumn: Hashable {
    let kind: TileClass
    var tiles: [TileKind]

    /// Relative width: the lead column gets a little more room.
    var weight: CGFloat { kind == .hero ? 1.3 : 1 }
}

/// One screenful of the carousel: up to `maxColumns` columns from a single page.
/// A page with more than fits spills onto further slides instead of making the panel bigger.
struct Slide: Identifiable, Equatable {
    let page: PanelPage
    let part: Int          // 0 for the first slide of a page
    let columns: [PanelColumn]
    var tiles: [TileKind] { columns.flatMap(\.tiles) }
    var id: String { "\(page.rawValue)-\(part)" }
}

@MainActor
enum PanelLayout {
    nonisolated static let maxMeterRows = 4
    /// Height of the tile area. Fixed, so switching pages never makes the panel jump.
    nonisolated static let contentHeight: CGFloat = 176
    nonisolated static let headerHeight: CGFloat = 28
    nonisolated static let topGap: CGFloat = 6
    nonisolated static let bottomPadding: CGFloat = 16

    static func maxColumns(_ settings: AppSettings) -> Int {
        settings.panelWidth == .compact ? 2 : 3
    }

    static func slides(_ settings: AppSettings) -> [Slide] {
        let maxColumns = maxColumns(settings)
        var out: [Slide] = []
        for page in PanelPage.allCases {
            let tiles = settings.visibleTiles.filter { settings.page(of: $0) == page }
            var columns: [PanelColumn] = []
            var part = 0
            func flush() {
                out.append(Slide(page: page, part: part, columns: columns))
                part += 1
                columns = []
            }
            for tile in tiles {
                // Meters stack into the column before them while it has room.
                if tile.tileClass == .meter, let last = columns.last, last.kind == .meter,
                   last.tiles.count < maxMeterRows {
                    columns[columns.count - 1].tiles.append(tile)
                    continue
                }
                if columns.count == maxColumns { flush() }
                columns.append(PanelColumn(kind: tile.tileClass, tiles: [tile]))
            }
            if !columns.isEmpty { flush() }
        }
        return out
    }
}
