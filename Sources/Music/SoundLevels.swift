import Foundation
import QuartzCore
import os

/// How loud six parts of the music are right now, 0...1, low notes first.
///
/// Written from the audio thread and read by whatever is drawing. Without permission to listen
/// it moves gently on its own, so the waveform still shows that something is playing.
final class SoundLevels: @unchecked Sendable {
    static let shared = SoundLevels()
    static let count = 6
    static let frequencies: [Double] = [70, 180, 450, 1100, 2800, 7000]
    typealias Bands = SIMD8<Float>

    private struct State { var bands = Bands(repeating: 0); var at = 0.0 }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Music carries far less energy up high, so each band has a scale of its own.
    private static let floor = Bands(-46, -46, -50, -54, -60, -66, 0, 0)

    func publish(_ sums: UnsafePointer<Float>, frames: Int) {
        var bands = Bands(repeating: 0)
        for i in 0..<Self.count {
            let decibels = 10 * log10(max(sums[i] / Float(frames), 1e-12))
            bands[i] = min(max((decibels - Self.floor[i]) / 36, 0), 1)
        }
        // Skipping one update is better than ever making the audio thread wait.
        _ = state.withLockIfAvailable { s in
            s.bands = bands
            s.at = CACurrentMediaTime()
        }
    }

    func read(isPlaying: Bool, time: Double = CACurrentMediaTime()) -> Bands {
        guard isPlaying else { return Bands(repeating: 0) }
        let s = state.withLock { $0 }
        if time - s.at < 0.35 { return s.bands }
        var bands = Bands(repeating: 0)
        for i in 0..<Self.count {
            let k = Double(i)
            bands[i] = Float(0.42 + 0.24 * sin(time * (2.1 + k * 0.37) + k * 1.9) + 0.16 * sin(time * (3.7 - k * 0.21) + k * 0.7))
        }
        return bands
    }
}
