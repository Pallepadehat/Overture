import Foundation

extension LyricWord {
    /// How long the word is held, never so short that its animations snap.
    var heldDuration: TimeInterval { max(end - start, 0.12) }

    /// How far through singing the word `time` is: 0 before it starts, 1 once it's done.
    func progress(at time: TimeInterval) -> Double { min(max((time - start) / heldDuration, 0), 1) }

    /// How much the word is drawn out: 0 for a quick syllable, approaching 1 for a held note.
    var sustain: Double { Easing.smoothstep((heldDuration - 0.6) / 1.2) }
}

extension LyricLine {
    /// When the singer finishes the line; the next one may start later, after a break.
    var sungEnd: TimeInterval { words.last?.end ?? end }
}
