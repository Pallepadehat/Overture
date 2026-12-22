import AppKit
import AudioToolbox
import CoreAudio
import Observation
import os

/// Five filters in series. Plain arithmetic, with no allocation or locks, so it is safe on the audio thread.
struct EqualizerFilter {
    struct Coefficients: Equatable { var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0 }
    enum Shape { case lowShelf, peak, highShelf }

    static let bands: [(name: String, frequency: Double, shape: Shape)] = [
        ("Sub", 60, .lowShelf), ("Low", 200, .peak), ("Mid", 1000, .peak), ("Pres", 4000, .peak), ("Air", 10000, .highShelf),
    ]

    /// Robert Bristow-Johnson's cookbook filters.
    static func coefficients(_ shape: Shape, frequency: Double, gain: Double, sampleRate: Double) -> Coefficients {
        let a = pow(10, gain / 40), w = 2 * .pi * min(frequency, sampleRate * 0.45) / sampleRate
        let c = cos(w), s = sin(w)
        var b0, b1, b2, a0, a1, a2: Double
        switch shape {
        case .peak:
            let alpha = s / (2 * 0.9)
            (b0, b1, b2) = (1 + alpha * a, -2 * c, 1 - alpha * a)
            (a0, a1, a2) = (1 + alpha / a, -2 * c, 1 - alpha / a)
        case .lowShelf, .highShelf:
            let k = 2 * sqrt(a) * s / 2 * sqrt(2), d: Double = shape == .lowShelf ? 1 : -1
            b0 = a * ((a + 1) - d * (a - 1) * c + k)
            b1 = d * 2 * a * ((a - 1) - d * (a + 1) * c)
            b2 = a * ((a + 1) - d * (a - 1) * c - k)
            a0 = (a + 1) + d * (a - 1) * c + k
            a1 = -d * 2 * ((a - 1) + d * (a + 1) * c)
            a2 = (a + 1) + d * (a - 1) * c - k
        }
        return Coefficients(b0: Float(b0 / a0), b1: Float(b1 / a0), b2: Float(b2 / a0), a1: Float(a1 / a0), a2: Float(a2 / a0))
    }

    /// Passes a band an octave or so wide, for measuring rather than listening.
    static func bandpass(_ frequency: Double, sampleRate: Double) -> Coefficients {
        let w = 2 * .pi * min(frequency, sampleRate * 0.45) / sampleRate, alpha = sin(w) / 2
        let a0 = 1 + alpha
        return Coefficients(b0: Float(alpha / a0), b1: 0, b2: Float(-alpha / a0), a1: Float(-2 * cos(w) / a0), a2: Float((1 - alpha) / a0))
    }

    static func chain(gains: [Double], sampleRate: Double) -> [Coefficients] {
        zip(bands, gains).map { coefficients($0.shape, frequency: $0.frequency, gain: $1, sampleRate: sampleRate) }
    }

    /// Lowers the level enough that the loudest boost cannot clip.
    static func headroom(_ gains: [Double]) -> Float { Float(pow(10, -max(0, gains.max() ?? 0) * 0.6 / 20)) }
}

/// Everything the audio callback touches, allocated up front.
private final class EqualizerCore: @unchecked Sendable {
    private struct Shared { var coefficients: [EqualizerFilter.Coefficients]; var level: Float; var version = 0 }
    private let shared: OSAllocatedUnfairLock<Shared>
    private let c = UnsafeMutablePointer<EqualizerFilter.Coefficients>.allocate(capacity: 5)
    private let z = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 10)
    private var level: Float = 1, target: Float = 1, version = -1
    /// False while only listening: the player keeps its own sound and we add none.
    private let isAudible: Bool
    private let meters = UnsafeMutablePointer<EqualizerFilter.Coefficients>.allocate(capacity: SoundLevels.count)
    private let meterState = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: SoundLevels.count)
    private let sums = UnsafeMutablePointer<Float>.allocate(capacity: SoundLevels.count)
    /// Written by the callback, read by the watchdog. A stale read is harmless.
    nonisolated(unsafe) var framesHeard = 0
    nonisolated(unsafe) var framesRun = 0

    init(gains: [Double], sampleRate: Double, isAudible: Bool) {
        self.isAudible = isAudible
        meterState.initialize(repeating: .zero, count: SoundLevels.count)
        sums.initialize(repeating: 0, count: SoundLevels.count)
        for (i, f) in SoundLevels.frequencies.enumerated() { (meters + i).initialize(to: EqualizerFilter.bandpass(f, sampleRate: sampleRate)) }
        shared = OSAllocatedUnfairLock(initialState: Shared(coefficients: EqualizerFilter.chain(gains: gains, sampleRate: sampleRate), level: EqualizerFilter.headroom(gains)))
        c.initialize(repeating: .init(), count: 5)
        z.initialize(repeating: .zero, count: 10)
    }
    deinit { c.deallocate(); z.deallocate(); meters.deallocate(); meterState.deallocate(); sums.deallocate() }

    func set(gains: [Double], sampleRate: Double) {
        let chain = EqualizerFilter.chain(gains: gains, sampleRate: sampleRate), headroom = EqualizerFilter.headroom(gains)
        shared.withLock { $0.coefficients = chain; $0.level = headroom; $0.version += 1 }
    }

    func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        // The tap's stream follows any inputs the output device has of its own.
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let source = ins.last, let samples = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0,
              let first = outs.first, first.mNumberChannels > 0 else { return }

        // Never wait on the main thread: if it is busy writing, keep the old values for one more pass.
        _ = shared.withLockIfAvailable { s in
            guard s.version != version else { return }
            version = s.version
            target = s.level
            for i in 0..<5 { c[i] = s.coefficients[i] }
        }

        let inChannels = Int(source.mNumberChannels), outChannels = Int(first.mNumberChannels)
        let frames = min(Int(source.mDataByteSize) / (4 * inChannels), Int(first.mDataByteSize) / (4 * outChannels))
        var heard = false
        for i in 0..<SoundLevels.count { sums[i] = 0 }
        for frame in 0..<frames {
            let l = samples[frame * inChannels], r = inChannels > 1 ? samples[frame * inChannels + 1] : l
            if l != 0 || r != 0 { heard = true }
            let mono = (l + r) * 0.5
            for i in 0..<SoundLevels.count {
                let k = meters[i], y = k.b0 * mono + meterState[i].x
                meterState[i].x = meterState[i].y - k.a1 * y
                meterState[i].y = k.b2 * mono - k.a2 * y
                sums[i] += y * y
            }
            guard isAudible else { continue }
            level += (target - level) * 0.002
            var x = SIMD2(l, r) * level
            for i in 0..<5 {
                let k = c[i], y = k.b0 * x + z[i * 2]
                z[i * 2] = k.b1 * x - k.a1 * y + z[i * 2 + 1]
                z[i * 2 + 1] = k.b2 * x - k.a2 * y
                x = y
            }
            x = x.clamped(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1))
            if let out = first.mData?.assumingMemoryBound(to: Float.self) {
                out[frame * outChannels] = outChannels > 1 ? x.x : (x.x + x.y) / 2
                if outChannels > 1 { out[frame * outChannels + 1] = x.y }
            }
            if outChannels == 1, outs.count > 1, let right = outs[1].mData?.assumingMemoryBound(to: Float.self) {
                first.mData!.assumingMemoryBound(to: Float.self)[frame] = x.x
                right[frame] = x.y
            }
        }
        if frames > 0 { SoundLevels.shared.publish(sums, frames: frames) }
        framesRun += frames
        if heard { framesHeard += frames }
    }
}

/// Runs the music player's sound, and nothing else on the Mac, through the equalizer.
///
/// Uses a Core Audio process tap: the player is silenced at the source and its filtered sound
/// is played in its place. If anything goes wrong the tap is removed and the original returns.
@MainActor @Observable
final class Equalizer {
    enum State: Equatable { case off, waiting, running, needsPermission, failed(String) }
    private(set) var state = State.off

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var player: String?
    @ObservationIgnored private var isAudible = false
    @ObservationIgnored private var isPlaying = false
    @ObservationIgnored private var tap = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var callback: AudioDeviceIOProcID?
    @ObservationIgnored private var core: EqualizerCore?
    @ObservationIgnored private var sampleRate = 48000.0
    @ObservationIgnored private var watchdog: Timer?
    @ObservationIgnored private var processes: [AudioObjectID] = []
    @ObservationIgnored private let queue = DispatchQueue(label: "overture.equalizer", qos: .userInteractive)

    init(preferences: Preferences) {
        self.preferences = preferences
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            // Headphones came or went: rebuild around the new device.
            MainActor.assumeIsolated { self?.stop(); self?.update() }
        }
    }

    /// Call when the setting, the player or its play state changes.
    func update(player: String?, isPlaying: Bool) {
        if player != self.player { stop() }
        self.player = player
        self.isPlaying = isPlaying
        update()
    }

    /// Tries again after the user has changed the permission.
    func retry() { state = .off; update() }

    func update() {
        let values = preferences.values
        // The glow only needs to listen. That stops while paused, so the recording indicator goes too.
        guard values.equalizer || (values.reactive && values.mediaEnabled) else { stop(); state = .off; return }
        if values.equalizer != isAudible { stop(); isAudible = values.equalizer }
        if !isAudible, !isPlaying { stop(); if state == .running { state = .waiting }; return }
        core?.set(gains: values.equalizerGains, sampleRate: sampleRate)
        guard core == nil else { return }
        switch state { case .needsPermission, .failed: return; default: break }
        guard isPlaying, let player else { state = .waiting; return }
        start(player, gains: values.equalizerGains)
    }

    private func start(_ player: String, gains: [Double]) {
        processes = Self.processes(of: player)
        guard !processes.isEmpty else { state = .waiting; return }
        do {
            let output: AudioObjectID = try Self.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, 0)
            let uid: CFString = try Self.read(output, kAudioDevicePropertyDeviceUID, "" as CFString)
            sampleRate = try Self.read(output, kAudioDevicePropertyNominalSampleRate, 48000.0)

            let description = CATapDescription(stereoMixdownOfProcesses: processes)
            description.isPrivate = true
            description.muteBehavior = isAudible ? .mutedWhenTapped : .unmuted
            description.name = "Overture Equalizer"
            try Self.check(AudioHardwareCreateProcessTap(description, &tap), "tap")

            try Self.check(AudioHardwareCreateAggregateDevice([
                kAudioAggregateDeviceNameKey: "Overture Equalizer",
                kAudioAggregateDeviceUIDKey: "overture.eq." + UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
            ] as CFDictionary, &device), "device")

            let core = EqualizerCore(gains: gains, sampleRate: sampleRate, isAudible: isAudible)
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&callback, device, queue, Self.makeCallback(core)), "callback")
            try Self.check(AudioDeviceStart(device, callback), "start")
            self.core = core
            state = .running
            watch(core)
        } catch {
            stop()
            state = .failed("\(error)")
            log.error("Equalizer: \(String(describing: error), privacy: .public)")
        }
    }

    /// Built outside the main actor, because Core Audio calls it on its own thread.
    private nonisolated static func makeCallback(_ core: EqualizerCore) -> AudioDeviceIOBlock {
        { _, input, _, output, _ in core.render(input, output) }
    }

    /// Without permission macOS hands over silence, and the player is already muted. Give the
    /// sound back rather than leave the user wondering where it went.
    private func watch(_ core: EqualizerCore) {
        var silent = 0
        watchdog = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.core === core else { timer.invalidate(); return }
                if core.framesHeard > 0 { timer.invalidate(); return }
                silent = self.isPlaying ? silent + 1 : 0
                if silent >= 4 { self.stop(); self.state = .needsPermission }
            }
        }
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        if device != kAudioObjectUnknown {
            if let callback { AudioDeviceStop(device, callback); AudioDeviceDestroyIOProcID(device, callback) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        callback = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        core = nil
        if state == .running { state = .waiting }
    }

    // MARK: Core Audio helpers

    private struct AudioError: Error, CustomStringConvertible { var step: String; var code: OSStatus; var description: String { "\(step) \(code)" } }

    private static func check(_ status: OSStatus, _ step: String) throws { if status != noErr { throw AudioError(step: step, code: status) } }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
        try withUnsafeMutablePointer(to: &value) { try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0), "read \(selector)") }
        return value
    }

    /// The player and its helpers: Spotify plays from a helper process on some versions.
    private static func processes(of player: String) -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            guard let bundle: CFString = try? read(id, kAudioProcessPropertyBundleID, "" as CFString) else { return false }
            let name = bundle as String
            // Safari's sound comes from a WebKit helper with a name of its own.
            return !name.isEmpty && (name.hasPrefix(player) || (player == "com.apple.Safari" && name.hasPrefix("com.apple.WebKit")))
        }
    }
}
