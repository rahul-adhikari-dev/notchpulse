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
}

enum PanelWidth: String, CaseIterable, Identifiable {
    case compact, regular, wide
    var id: String { rawValue }
    var points: CGFloat {
        switch self {
        case .compact: return 420
        case .regular: return 480
        case .wide: return 560
        }
    }
    var title: String { rawValue.capitalized }
}

enum ScreenChoice: String, CaseIterable, Identifiable {
    case builtIn, main
    var id: String { rawValue }
    var title: String { self == .builtIn ? "Built-in display (with the notch)" : "Main display (the one with the menu bar)" }
}

/// One screenful of the carousel: up to `rows × columns` tiles from a single page.
/// A page with more tiles than fit spills onto further slides instead of making the panel taller.
struct Slide: Identifiable, Equatable {
    let page: PanelPage
    let part: Int          // 0 for the first slide of a page
    let tiles: [TileKind]
    var id: String { "\(page.rawValue)-\(part)" }
}

@MainActor
enum PanelLayout {
    nonisolated static let maxRows = 3
    nonisolated static let tabStripHeight: CGFloat = 26

    static func columns(_ settings: AppSettings) -> Int {
        settings.panelWidth == .wide && settings.threePerRow ? 3 : 2
    }

    /// Rows that fit on the target screen, never more than `maxRows`.
    static func rowsThatFit(screen: NSScreen, notchHeight: CGFloat) -> Int {
        let chrome = notchHeight + tabStripHeight + 10 + 16
        let usable = screen.frame.height * 0.8 - chrome
        let perRow = NotchGeometry.tileHeight + NotchGeometry.tileSpacing
        return max(1, min(maxRows, Int((usable + NotchGeometry.tileSpacing) / perRow)))
    }

    static func slides(_ settings: AppSettings, rowLimit: Int) -> [Slide] {
        let perSlide = max(1, rowLimit * columns(settings))
        var out: [Slide] = []
        for page in PanelPage.allCases {
            let tiles = settings.visibleTiles.filter { settings.page(of: $0) == page }
            guard !tiles.isEmpty else { continue }
            var part = 0
            var i = 0
            while i < tiles.count {
                out.append(Slide(page: page, part: part, tiles: Array(tiles[i..<min(i + perSlide, tiles.count)])))
                i += perSlide
                part += 1
            }
        }
        return out
    }

    /// Rows the panel needs: the fullest slide, so every slide has the same height.
    static func rowsNeeded(_ slides: [Slide], columns: Int) -> Int {
        let most = slides.map(\.tiles.count).max() ?? 0
        return max(1, (most + columns - 1) / columns)
    }
}
