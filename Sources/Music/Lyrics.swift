import Foundation

/// A single word and the moment it is sung.
nonisolated struct LyricWord: Hashable, Sendable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

/// One line of a song.
nonisolated struct LyricLine: Identifiable, Hashable, Sendable {
    let id: Int
    let start: TimeInterval
    /// When the next line starts.
    let end: TimeInterval
    let words: [LyricWord]

    var text: String {
        words.map(\.text).joined(separator: " ")
    }
}

/// Time-synced lyrics for a whole song.
nonisolated struct Lyrics: Equatable, Sendable {
    enum Timing: Sendable {
        /// The source timed every word.
        case word
        /// The source only timed lines; word timings are estimated.
        case line
    }

    let lines: [LyricLine]
    let timing: Timing

    var duration: TimeInterval {
        lines.last?.end ?? 0
    }

    /// The index of the line being sung at `time`, or `nil` before the first line.
    func lineIndex(at time: TimeInterval) -> Int? {
        lines.lastIndex { $0.start <= time }
    }
}
