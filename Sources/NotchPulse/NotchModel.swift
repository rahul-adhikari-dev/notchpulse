import AppKit
import SwiftUI

/// Where the notch is and how big the collapsed / expanded shapes should be.
struct NotchGeometry {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasHardwareNotch: Bool

    static let earWidth: CGFloat = 40       // slim CPU / RAM readouts either side of the notch
    static let expandedWidth: CGFloat = 480
    static let tileHeight: CGFloat = 104
    static let tileSpacing: CGFloat = 8
    static let pulseHeight: CGFloat = 9     // glowing strip shown just below the notch when an alert fires

    /// With ears off, the collapsed shape is exactly the notch, so it is invisible until you click it.
    func collapsedSize(showEars: Bool) -> CGSize {
        CGSize(width: notchWidth + (showEars ? 2 * Self.earWidth : 0), height: notchHeight)
    }

    static func rows(forTiles count: Int) -> Int { max(1, (count + 1) / 2) }

    func expandedSize(tileCount: Int) -> CGSize {
        let rows = CGFloat(Self.rows(forTiles: tileCount))
        let body = rows * Self.tileHeight + (rows - 1) * Self.tileSpacing
        return CGSize(width: Self.expandedWidth, height: notchHeight + body + 10 + 16)
    }

    /// The built-in display with the notch, falling back to the main screen.
    static func targetScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    static func current() -> NotchGeometry {
        let s = targetScreen()
        if s.safeAreaInsets.top > 0,
           let left = s.auxiliaryTopLeftArea,
           let right = s.auxiliaryTopRightArea {
            return NotchGeometry(
                notchWidth: s.frame.width - left.width - right.width,
                notchHeight: s.safeAreaInsets.top,
                hasHardwareNotch: true
            )
        }
        // No notch (older Mac or external display): draw a pill at top-centre instead.
        let menuBar = s.frame.maxY - s.visibleFrame.maxY
        return NotchGeometry(notchWidth: 170, notchHeight: max(menuBar, 24), hasHardwareNotch: false)
    }
}

@MainActor
final class NotchState: ObservableObject {
    @Published var isExpanded = false
    @Published var geometry = NotchGeometry.current()
    /// Set by alerts and the timer: the closed notch glows in this colour until it is opened.
    @Published var pulse: Color?
    /// A file is being dragged over the notch.
    @Published var isDropTargeted = false
    /// The panel was opened by hovering, so it should close again when the pointer leaves.
    var openedByHover = false
    /// Window sizes, kept current by AppDelegate from settings, timer and pulse.
    @Published var collapsedSize: CGSize = .zero
    @Published var expandedSize: CGSize = .zero
}
