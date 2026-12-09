import AppKit
import Darwin

/// Pins windows to a private, always-visible Space so they stay put while you swipe between desktops.
///
/// A normal window, even with `.canJoinAllSpaces` + `.stationary`, slides along with the Space-switch
/// animation, so the notch would visibly move sideways. The system menu bar avoids that because it lives
/// in its own top-level Space; this does the same through the private SkyLight Space API (the approach
/// other notch apps use). Symbols are looked up at runtime: if a macOS update removes them, nothing
/// breaks, the window just slides with the Space as before.
@MainActor
final class SpaceLock {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CreateFn = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindowsFn = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private var connection: Int32 = 0
    private var space: UInt64 = 0
    private var addWindows: AddWindowsFn?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let handle, let p = dlsym(handle, name) else { return nil }
            return unsafeBitCast(p, to: type)
        }
        guard let conn = sym("SLSMainConnectionID", ConnFn.self) ?? sym("_CGSDefaultConnection", ConnFn.self),
              let create = sym("SLSSpaceCreate", CreateFn.self) ?? sym("CGSSpaceCreate", CreateFn.self),
              let setLevel = sym("SLSSpaceSetAbsoluteLevel", SetLevelFn.self) ?? sym("CGSSpaceSetAbsoluteLevel", SetLevelFn.self),
              let show = sym("SLSShowSpaces", ShowFn.self) ?? sym("CGSShowSpaces", ShowFn.self),
              let add = sym("SLSAddWindowsToSpaces", AddWindowsFn.self) ?? sym("CGSAddWindowsToSpaces", AddWindowsFn.self)
        else { return }

        connection = conn()
        space = create(connection, 1, nil)
        guard space != 0 else { return }
        _ = setLevel(connection, space, Int32.max)    // above every desktop and full-screen Space
        _ = show(connection, [NSNumber(value: space)] as CFArray)
        addWindows = add
    }

    var isAvailable: Bool { addWindows != nil }

    /// Call after the window has been ordered on screen (it needs a window number).
    func pin(_ window: NSWindow) {
        guard let addWindows, window.windowNumber > 0 else { return }
        _ = addWindows(connection, [NSNumber(value: window.windowNumber)] as CFArray,
                       [NSNumber(value: space)] as CFArray)
    }
}
