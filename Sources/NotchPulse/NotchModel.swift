import AppKit
import SwiftUI

/// Where the notch is and how big the collapsed / expanded shapes should be.
struct NotchGeometry {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasHardwareNotch: Bool

    static let earWidth: CGFloat = 46       // slim CPU / RAM readouts either side of the notch
    static let agentWidth: CGFloat = 22     // coding-agent icon (left) and count (right), outside the ears
    static let eventEarWidth: CGFloat = 84  // wider while a live event (charging, AirPods...) is shown
    /// Concave curves where the shape meets the menu bar, so it reads as part of the notch.
    static let collapsedShoulder: CGFloat = 6
    static let expandedShoulder: CGFloat = 8
    static let pulseHeight: CGFloat = 9     // glowing strip shown just below the notch when an alert fires

    func collapsedSize(earWidth: CGFloat, agentWidth: CGFloat = 0) -> CGSize {
        let shoulders = earWidth + agentWidth > 0 ? 2 * Self.collapsedShoulder : 0
        return CGSize(width: notchWidth + 2 * (earWidth + agentWidth) + shoulders, height: notchHeight)
    }

    /// Wide and short: the header shares the notch's own band, then one fixed-height row of columns.
    func expandedSize(width: CGFloat) -> CGSize {
        CGSize(width: width,
               height: notchHeight + 4 + PanelLayout.headerHeight + PanelLayout.topGap
                   + PanelLayout.contentHeight + PanelLayout.bottomPadding)
    }

    /// Extra width either side of the camera for the part of the open panel that sits in the menu bar.
    static let stemPadding: CGFloat = 10

    /// Which display to use: set from Settings.
    @MainActor static var screenChoice: ScreenChoice = .builtIn

    /// The built-in display with the notch, falling back to the main screen.
    @MainActor static func targetScreen() -> NSScreen {
        if screenChoice == .main, let main = NSScreen.screens.first { return main }   // screens[0] holds the menu bar
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    @MainActor static func current() -> NotchGeometry {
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
    /// Width of each ear while collapsed (0 = no ears).
    @Published var earWidth: CGFloat = 0
    @Published var agentWidth: CGFloat = 0
    /// Carousel: the visible slide and the direction of the last move (for the slide animation).
    @Published var slideIndex = 0
    @Published var slideForward = true
}
