import AppKit
import IOKit.hid
import QuartzCore

/// Reads how far the MacBook's lid is open, in degrees. Desktops simply have no sensor.
final class LidSensor {
    private var device: IOHIDDevice?

    init() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDPrimaryUsagePageKey: 0x20, kIOHIDPrimaryUsageKey: 0x8A] as CFDictionary)
        device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first { candidate in
            IOHIDDeviceOpen(candidate, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess && Self.read(candidate) != nil
        }
    }

    var isAvailable: Bool { device != nil }
    var angle: Double? { device.flatMap(Self.read) }

    private static func read(_ device: IOHIDDevice) -> Double? {
        var report = [UInt8](repeating: 0, count: 8)
        var length = report.count
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &report, &length) == kIOReturnSuccess, length >= 3 else { return nil }
        let value = Int(report[1]) | Int(report[2]) << 8
        return (0...360).contains(value) ? Double(value) : nil
    }
}

/// Turns the pointer and the lid into one smooth offset per screen, in -1...1.
///
/// Looks for movement a few times a second and only runs at full rate while something is
/// actually moving.
@MainActor
final class Parallax {
    static let shared = Parallax()

    private struct Client { weak var view: BackdropView? }
    private var clients: [Client] = []
    private var current: [ObjectIdentifier: SIMD2<Float>] = [:]
    private var timer: Timer?
    private var isMoving = false
    private lazy var lid = LidSensor()
    private var restingAngle: Double?
    private var tilt: Float = 0
    private var tick = 0
    var strength: Float = 0.6

    var hasLidSensor: Bool { lid.isAvailable }

    func add(_ view: BackdropView) {
        guard !clients.contains(where: { $0.view === view }) else { return }
        clients.append(Client(view: view))
        if timer == nil { schedule(moving: false) }
    }

    func remove(_ view: BackdropView) {
        clients.removeAll { $0.view == nil || $0.view === view }
        current[ObjectIdentifier(view)] = nil
        if clients.isEmpty { timer?.invalidate(); timer = nil; isMoving = false }
    }

    private func schedule(moving: Bool) {
        timer?.invalidate()
        isMoving = moving
        let interval = moving ? 1.0 / 60 : 1.0 / 8
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        timer.tolerance = moving ? 0 : 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func readLid() {
        guard let angle = lid.angle else { return }
        // The resting position follows slowly, so any angle becomes "level" after a while.
        let rest = restingAngle ?? angle
        restingAngle = rest + (angle - rest) * 0.012
        tilt = Float(max(-1, min(1, (angle - rest) / 18)))
    }

    private func step() {
        tick += 1
        if !isMoving || tick % 5 == 0 { readLid() }
        let mouse = NSEvent.mouseLocation
        var moving = false
        for client in clients {
            guard let view = client.view, let frame = view.window?.frame, frame.width > 0 else { continue }
            var target = SIMD2<Float>(0, 0)
            if frame.contains(mouse) {
                target = SIMD2(Float((mouse.x - frame.midX) / frame.width * 2), Float((mouse.y - frame.midY) / frame.height * 2))
            }
            target = (target * SIMD2(1, 0.6) + SIMD2(0, tilt * 1.4)) * strength
            let key = ObjectIdentifier(view)
            let now = current[key] ?? .zero
            let delta = target - now
            guard abs(delta.x) + abs(delta.y) > 0.002 else { continue }
            moving = true
            let next = now + delta * (isMoving ? 0.085 : 0.3)
            current[key] = next
            view.setParallax(next)
        }
        if moving != isMoving { schedule(moving: moving) }
    }
}
