import AppKit

/// Keeps a window where it is while desktops are swiped. No window level or collection behaviour
/// does this: the window vanishes while two full-screen spaces slide past each other. Putting it in
/// a window-server space of the app's own, just above the ones that slide, does.
///
/// Apple does not document these calls. They are looked up by name, so on a macOS without them the
/// window keeps its ordinary behaviour: on every space, but not during the swipe itself.
@MainActor
enum HoldStill {
    private typealias Connect = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Void
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Add = @convention(c) (Int32, CFArray, CFArray) -> Void

    private static func find<T>(_ name: String, as type: T.Type) -> T? {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)          // RTLD_DEFAULT
        return dlsym(everywhere, name).map { unsafeBitCast($0, to: type) }
    }

    /// Made once; the window server removes it when the app ends.
    private static let space: (connection: Int32, id: UInt64, add: Add)? = {
        guard let connect = find("_CGSDefaultConnection", as: Connect.self),
              let create = find("CGSSpaceCreate", as: Create.self),
              let setLevel = find("CGSSpaceSetAbsoluteLevel", as: SetLevel.self),
              let show = find("CGSShowSpaces", as: Show.self),
              let add = find("CGSAddWindowsToSpaces", as: Add.self) else { return nil }
        let connection = connect()
        let id = create(connection, 1, nil)
        guard id != 0 else { return nil }
        setLevel(connection, id, 1)         // the lowest that is above the sliding spaces
        show(connection, [NSNumber(value: id)] as CFArray)
        return (connection, id, add)
    }()

    /// Call after the window is on screen. Asking again does no harm.
    static func hold(_ window: NSWindow) {
        guard let space, window.windowNumber > 0 else { return }
        space.add(space.connection, [NSNumber(value: window.windowNumber)] as CFArray,
                  [NSNumber(value: space.id)] as CFArray)
    }
}
