import Foundation

/// Where playback was at a known instant, so the position can be computed for any later moment
/// without asking the player again.
nonisolated struct PlaybackClock: Equatable, Sendable {
    var position: TimeInterval
    var timestamp: Date
    var isPlaying: Bool

    static let stopped = PlaybackClock(position: 0, timestamp: .distantPast, isPlaying: false)

    func position(at date: Date) -> TimeInterval {
        guard isPlaying else { return position }
        return position + date.timeIntervalSince(timestamp)
    }

    /// Whether `other` disagrees with this clock enough to be worth replacing it.
    /// Small differences are just polling jitter, and replacing the clock for them would make the lyrics stutter.
    func differsNoticeably(from other: PlaybackClock, tolerance: TimeInterval = 0.25) -> Bool {
        guard isPlaying == other.isPlaying else { return true }
        let now = Date.now
        return abs(position(at: now) - other.position(at: now)) > tolerance
    }
}
