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
/// Looks for movement a few times a second. Once something moves it follows the display's own
/// refresh, until everything has come to rest.
@MainActor
final class Parallax: NSObject {
    static let shared = Parallax()

    private struct Client { weak var view: BackdropView? }
    private var clients: [Client] = []
    private var timer: Timer?
    private var link: CADisplayLink?
    private var lastStep = 0.0
    private lazy var lid = LidSensor()
    private var restingAngle: Double?
    private var lastLidReading = 0.0
    private var tilt: Float = 0
    var strength: Float = 0.6

    var hasLidSensor: Bool { lid.isAvailable }

    func add(_ view: BackdropView) {
        guard !clients.contains(where: { $0.view === view }) else { return }
        clients.append(Client(view: view))
        if timer == nil, link == nil { rest() }
    }

    func remove(_ view: BackdropView) {
        guard clients.contains(where: { $0.view === view }) else { return }
        clients.removeAll { $0.view == nil || $0.view === view }
        if link != nil { view.settle() }
        if clients.isEmpty { stop() }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        link?.invalidate()
        link = nil
    }

    private func rest() {
        stop()
        let timer = Timer(timeInterval: 1.0 / 8, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        readLid()
        guard clients.contains(where: { distance($0.view) > 0.004 }), let screen = clients.lazy.compactMap({ $0.view?.displayedOn }).first else { return }
        stop()
        lastStep = CACurrentMediaTime()
        let link = screen.displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func readLid() {
        let now = CACurrentMediaTime()
        guard now - lastLidReading > 0.08 else { return }
        lastLidReading = now
        guard let angle = lid.angle else { return }
        // The resting position follows slowly, so any angle becomes "level" after a while.
        let rest = restingAngle ?? angle
        restingAngle = rest + (angle - rest) * 0.012
        tilt = Float(max(-1, min(1, (angle - rest) / 18)))
    }

    private func target(_ frame: CGRect) -> SIMD2<Float> {
        let mouse = NSEvent.mouseLocation
        var target = SIMD2<Float>(0, 0)
        if frame.contains(mouse) {
            target = SIMD2(Float((mouse.x - frame.midX) / frame.width * 2), Float((mouse.y - frame.midY) / frame.height * 2))
        }
        return (target * SIMD2(1, 0.6) + SIMD2(0, tilt * 1.4)) * strength
    }

    private func distance(_ view: BackdropView?) -> Float {
        guard let view, let frame = view.displayedOn?.frame, frame.width > 0 else { return 0 }
        let delta = target(frame) - view.parallax
        return abs(delta.x) + abs(delta.y)
    }

    @objc private func step() {
        readLid()
        let now = CACurrentMediaTime(), elapsed = min(now - lastStep, 0.05)
        lastStep = now
        // The same glide whatever the display's refresh rate.
        let share = Float(1 - exp(-elapsed / 0.16))
        var moving = false
        for client in clients {
            guard let view = client.view, let frame = view.displayedOn?.frame, distance(view) > 0.002 else { continue }
            moving = true
            view.setParallax(view.parallax + (target(frame) - view.parallax) * share)
        }
        guard !moving else { return }
        clients.forEach { $0.view?.settle() }
        rest()
    }
}
