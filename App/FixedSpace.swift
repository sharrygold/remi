import AppKit

/// Keeps windows still while you swipe between desktops.
///
/// A window that joins every desktop still slides along with the swipe, and AppKit has no
/// setting to stop it. The window server can, though: a window placed in a space of its own,
/// shown above the desktops, stays put like the Dock does. This uses the window server's
/// private calls, looked up at run time, so if a future macOS drops them nothing breaks:
/// the windows just slide as before.
final class FixedSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int, CFDictionary?) -> UInt64
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Void
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int) -> Void
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Void
    private typealias Windows = @convention(c) (Int32, CFArray, CFArray) -> Void

    private struct Calls {
        let connection: Connection
        let create: Create
        let destroy: Destroy
        let setLevel: SetLevel
        let show: Spaces
        let hide: Spaces
        let add: Windows
        let remove: Windows

        static let shared: Calls? = {
            let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
                ?? dlopen(nil, RTLD_LAZY)
            func find<T>(_ names: String...) -> T? {
                for name in names {
                    if let symbol = dlsym(handle, name) { return unsafeBitCast(symbol, to: T.self) }
                }
                return nil
            }
            guard let connection: Connection = find("SLSMainConnectionID", "_CGSDefaultConnection"),
                  let create: Create = find("SLSSpaceCreate", "CGSSpaceCreate"),
                  let destroy: Destroy = find("SLSSpaceDestroy", "CGSSpaceDestroy"),
                  let setLevel: SetLevel = find("SLSSpaceSetAbsoluteLevel", "CGSSpaceSetAbsoluteLevel"),
                  let show: Spaces = find("SLSShowSpaces", "CGSShowSpaces"),
                  let hide: Spaces = find("SLSHideSpaces", "CGSHideSpaces"),
                  let add: Windows = find("SLSAddWindowsToSpaces", "CGSAddWindowsToSpaces"),
                  let remove: Windows = find("SLSRemoveWindowsFromSpaces", "CGSRemoveWindowsFromSpaces")
            else { return nil }
            return Calls(connection: connection, create: create, destroy: destroy, setLevel: setLevel,
                         show: show, hide: hide, add: add, remove: remove)
        }()
    }

    private let calls: Calls
    private let space: UInt64
    private var members: [Int] = []

    /// Nil when this macOS doesn't offer the calls; the windows then behave as before.
    init?() {
        guard let calls = Calls.shared else { return nil }
        let connection = calls.connection()
        let space = calls.create(connection, 1, nil)
        guard space != 0 else { return nil }
        // Level 0 keeps ordinary window levels working across spaces: menus and alerts still
        // draw over the panel, and other apps' windows stay under it. Above 0, the space covers
        // every menu on screen; below 0, it sits under the desktop and can't be seen.
        calls.setLevel(connection, space, 0)
        calls.show(connection, [NSNumber(value: space)] as CFArray)
        self.calls = calls
        self.space = space
    }

    deinit {
        let connection = calls.connection()
        set([])
        calls.hide(connection, [NSNumber(value: space)] as CFArray)
        calls.destroy(connection, space)
    }

    /// Puts exactly these windows in the still space, returning any others to the desktops.
    func set(_ windows: [NSWindow]) {
        let wanted = windows.map(\.windowNumber).filter { $0 > 0 }
        guard wanted != members else { return }
        let connection = calls.connection()
        let spaces = [NSNumber(value: space)] as CFArray
        let leaving = members.filter { !wanted.contains($0) }
        if !leaving.isEmpty { calls.remove(connection, leaving.map { NSNumber(value: $0) } as CFArray, spaces) }
        let joining = wanted.filter { !members.contains($0) }
        if !joining.isEmpty { calls.add(connection, joining.map { NSNumber(value: $0) } as CFArray, spaces) }
        members = wanted
    }
}
