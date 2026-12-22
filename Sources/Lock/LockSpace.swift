import AppKit

/// A WindowServer space drawn above the lock screen; windows moved into it show there.
///
/// macOS has no public API for this. Every function is looked up at runtime, so if an update
/// removes one, `shared` is nil and the ordinary lock screen simply appears instead.
/// WindowServer stacks spaces by absolute level: the lock screen is 300, notifications on it 400.
@MainActor
final class LockSpace {
    static let shared = LockSpace()

    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let connection: Int32
    private let space: UInt64
    private let add: Add

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let main = find("SLSMainConnectionID", Connection.self), let create = find("SLSSpaceCreate", Create.self),
              let setLevel = find("SLSSpaceSetAbsoluteLevel", SetLevel.self), let show = find("SLSShowSpaces", Show.self),
              let add = find("SLSSpaceAddWindowsAndRemoveFromSpaces", Add.self) else {
            log.error("SkyLight functions are missing; the lock screen can't be customised")
            return nil
        }
        connection = main()
        space = create(connection, 1, 0)
        self.add = add
        _ = setLevel(connection, space, 400)
        _ = show(connection, [NSNumber(value: space)] as CFArray)
    }

    func adopt(_ window: NSWindow) {
        _ = add(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
    }

    /// Locks the Mac, like Control-Command-Q.
    static func lockNow() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(library, "SACLockScreenImmediate") else { return }
        _ = unsafeBitCast(symbol, to: Connection.self)()
    }
}
