import Foundation

/// Estimates word timings when a source only gives us line timings.
enum WordTiming {
    /// Spreads `words` across `start...end`, giving longer words a little more time.
    static func spread(_ words: [String], from start: TimeInterval, to end: TimeInterval) -> [LyricWord] {
        // The constant keeps short words like "a" from flashing past.
        let weights = words.map { Double($0.count) + 2 }
        let totalWeight = weights.reduce(0, +)
        let span = max(end - start, 0)

        var cursor = start
        return zip(words, weights).map { word, weight in
            let duration = span * weight / totalWeight
            defer { cursor += duration }
            return LyricWord(text: word, start: cursor, end: cursor + duration)
        }
    }

    /// Roughly when a line of `wordCount` words is finished being sung.
    ///
    /// Lines usually end well before the next one starts, so instead of stretching words across the
    /// whole gap we assume a natural singing pace.
    static func estimatedEnd(start: TimeInterval, nextLineStart: TimeInterval, wordCount: Int) -> TimeInterval {
        let naturalPace = Double(wordCount) * 0.4 + 0.5
        let gap = max(nextLineStart - start, 0.2)
        return start + min(gap * 0.9, naturalPace)
    }
}
