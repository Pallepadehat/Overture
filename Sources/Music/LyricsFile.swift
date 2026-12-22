import Foundation

/// Reads LRCLIB's `lyricsfile`: a small, regular YAML document that carries the moment
/// every single word is sung. This handles the subset LRCLIB writes, nothing more.
enum LyricsFile {
    private struct RawWord { var text = ""; var start: Double?; var end: Double? }
    private struct RawLine { var text = ""; var start: Double?; var end: Double?; var words: [RawWord] = [] }

    static func parse(_ source: String) -> Lyrics? {
        var lines: [RawLine] = []
        var inLines = false
        var pending: (text: String, word: Bool)?

        func flush() {
            guard let value = pending, !lines.isEmpty else { pending = nil; return }
            let text = scalar(value.text)
            if value.word {
                if !lines[lines.count - 1].words.isEmpty {
                    lines[lines.count - 1].words[lines[lines.count - 1].words.count - 1].text = text
                }
            } else {
                lines[lines.count - 1].text = text
            }
            pending = nil
        }

        for raw in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let row = String(raw)
            if row == "lines:" { inLines = true; continue }
            guard inLines else { continue }
            let body = row.trimmingCharacters(in: .whitespaces)
            let indent = row.prefix { $0 == " " }.count

            if let first = row.first, first != " ", first != "-" { flush(); break }
            if body.hasPrefix("- text:") {
                flush()
                let isWord = indent >= 2 && !lines.isEmpty
                if isWord { lines[lines.count - 1].words.append(RawWord()) } else { lines.append(RawLine()) }
                pending = (String(body.dropFirst(7)).trimmingCharacters(in: .whitespaces), isWord)
            } else if let match = body.wholeMatch(of: /(start_ms|end_ms):\s*(\d+)/), !lines.isEmpty {
                let isWord = pending?.word ?? (indent >= 4)
                flush()
                let time = (Double(match.2) ?? 0) / 1000
                let isStart = match.1 == "start_ms"
                if isWord, !lines[lines.count - 1].words.isEmpty {
                    let w = lines[lines.count - 1].words.count - 1
                    if isStart { lines[lines.count - 1].words[w].start = time } else { lines[lines.count - 1].words[w].end = time }
                } else {
                    if isStart { lines[lines.count - 1].start = time } else { lines[lines.count - 1].end = time }
                }
            } else if body.hasPrefix("words:") {
                flush()
            } else if pending != nil, !body.isEmpty {
                pending!.text += " " + body // A long value folded over several rows.
            }
        }
        flush()
        return build(lines)
    }

    private static func build(_ raw: [RawLine]) -> Lyrics? {
        let timed = raw.filter { $0.start != nil }.sorted { $0.start! < $1.start! }
        var out: [LyricLine] = []
        var anyWords = false
        for (index, line) in timed.enumerated() {
            let start = line.start!
            let next = index + 1 < timed.count ? timed[index + 1].start! : (line.end ?? start + 5)
            let sungEnd = max(start + 0.1, min(line.end ?? next, max(next, start + 0.1)))
            var words: [LyricWord] = []
            let marks = line.words.filter { $0.start != nil }
            for (i, mark) in marks.enumerated() {
                let text = mark.text.trimmingCharacters(in: .whitespaces)
                let end = mark.end ?? (i + 1 < marks.count ? marks[i + 1].start! : max(sungEnd, mark.start! + 0.2))
                guard !text.isEmpty else { continue }
                // Without a space between them, two marks are syllables of one word.
                let previous = i > 0 ? marks[i - 1].text : " "
                if let last = words.last, !previous.hasSuffix(" "), !mark.text.hasPrefix(" ") {
                    words[words.count - 1] = LyricWord(text: last.text + text, start: last.start, end: end)
                } else {
                    words.append(LyricWord(text: text, start: mark.start!, end: max(end, mark.start!)))
                }
            }
            if words.isEmpty {
                let texts = line.text.split(separator: " ").map(String.init)
                let end = line.end ?? WordTiming.estimatedEnd(start: start, nextLineStart: next, wordCount: texts.count)
                words = WordTiming.spread(texts, from: start, to: end)
            } else {
                anyWords = true
            }
            guard !words.isEmpty else { continue }
            out.append(LyricLine(id: out.count, start: start, end: max(next, start), words: words))
        }
        return out.isEmpty ? nil : Lyrics(lines: out, timing: anyWords ? .word : .line)
    }

    private static func scalar(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return value.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        }
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            // YAML's double-quoted strings are close enough to JSON's for lyrics.
            return (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? String(value.dropFirst().dropLast())
        }
        return value
    }
}
