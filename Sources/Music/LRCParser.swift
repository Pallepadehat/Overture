import Foundation

/// Parses LRC lyrics — both plain (`[01:02.30]A line`) and "enhanced" with per-word tags
/// (`[01:02.30]<01:02.30>A <01:02.55>line`).
enum LRCParser {
    /// A line tag before it has been turned into words.
    private struct TaggedLine {
        let start: TimeInterval
        let body: String
    }

    static func parse(_ lrc: String) -> Lyrics? {
        let tagged = lrc
            .split(whereSeparator: \.isNewline)
            .flatMap { taggedLines($0) }
            .sorted { $0.start < $1.start }

        var lines: [LyricLine] = []
        var hasWordTimings = false

        for (index, line) in tagged.enumerated() {
            let nextStart = index + 1 < tagged.count ? tagged[index + 1].start : line.start + 5
            let words: [LyricWord]

            if let timed = timedWords(in: line.body, lineEnd: nextStart) {
                words = timed
                hasWordTimings = true
            } else {
                let texts = line.body.split(separator: " ").map(String.init)
                let end = WordTiming.estimatedEnd(start: line.start, nextLineStart: nextStart, wordCount: texts.count)
                words = WordTiming.spread(texts, from: line.start, to: end)
            }

            // Empty lines mark instrumental breaks: they only end the line before them.
            guard !words.isEmpty else { continue }
            lines.append(LyricLine(id: lines.count, start: line.start, end: nextStart, words: words))
        }

        guard !lines.isEmpty else { return nil }
        return Lyrics(lines: lines, timing: hasWordTimings ? .word : .line)
    }

    // MARK: - Private

    /// `[mm:ss.xx]` — a line can start with several of these when it repeats.
    private static let lineTag = /\[(\d+):(\d+(?:[.:]\d+)?)\]/
    /// `<mm:ss.xx>` — the start of a word in enhanced LRC.
    private static let wordTag = /<(\d+):(\d+(?:[.:]\d+)?)>/

    private static func taggedLines(_ raw: Substring) -> [TaggedLine] {
        var rest = raw
        var starts: [TimeInterval] = []
        while let match = rest.prefixMatch(of: lineTag) {
            starts.append(seconds(minutes: match.1, seconds: match.2))
            rest = rest[match.range.upperBound...]
        }
        let body = rest.trimmingCharacters(in: .whitespaces)
        return starts.map { TaggedLine(start: $0, body: body) }
    }

    /// Reads enhanced word tags, or returns `nil` if the line has none.
    private static func timedWords(in body: String, lineEnd: TimeInterval) -> [LyricWord]? {
        let tags = body.matches(of: wordTag)
        guard !tags.isEmpty else { return nil }

        var words: [LyricWord] = []
        for (index, tag) in tags.enumerated() {
            let isLast = index + 1 == tags.count
            let textEnd = isLast ? body.endIndex : tags[index + 1].range.lowerBound
            let texts = body[tag.range.upperBound..<textEnd].split(separator: " ").map(String.init)

            let start = seconds(minutes: tag.1, seconds: tag.2)
            let end = isLast
                ? WordTiming.estimatedEnd(start: start, nextLineStart: lineEnd, wordCount: texts.count)
                : seconds(minutes: tags[index + 1].1, seconds: tags[index + 1].2)
            words += WordTiming.spread(texts, from: start, to: end)
        }
        return words
    }

    private static func seconds(minutes: Substring, seconds: Substring) -> TimeInterval {
        let minutes = Double(minutes) ?? 0
        let seconds = Double(seconds.replacingOccurrences(of: ":", with: ".")) ?? 0
        return minutes * 60 + seconds
    }
}
