import SwiftUI

/// A word that fills with light from left to right as it's sung, with a soft leading edge.
///
/// Sung words lift a touch, and long, held notes swell and glow — the motion of Apple Music's lyrics.
struct KaraokeWord: View {
    let word: LyricWord
    let time: TimeInterval
    let font: Font
    let fontSize: CGFloat
    /// The opacity of the word before it's sung.
    var dimOpacity: Double = 0.3
    /// The colour the word fills with.
    var fill: Color = .white
    /// How far a sung word lifts, as a fraction of the font size.
    var lift: Double = 0.045

    var body: some View {
        let progress = word.progress(at: time)
        let lifted = Easing.spring(time - word.start, response: 0.6, damping: 0.8)
        let held = word.sustain * Easing.bump(min(max((time - word.start) / (word.heldDuration + 0.5), 0), 1))

        Text(word.text)
            .font(font)
            .foregroundStyle(sweep(progress))
            .shadow(color: fill.opacity(0.55 * held), radius: fontSize * 0.35 * held)
            .scaleEffect(1 + 0.05 * held, anchor: .bottom)
            .offset(y: -fontSize * lift * lifted)
    }

    /// Bright up to the singer's position, dim after, with a feathered edge between.
    private func sweep(_ progress: Double) -> LinearGradient {
        let feather = 0.2
        let edge = -feather + (1 + 2 * feather) * progress
        let lit = min(max(edge - feather, 0), 1)
        let unlit = min(max(edge + feather, 0), 1)
        return LinearGradient(
            stops: [
                .init(color: fill, location: 0),
                .init(color: fill, location: lit),
                .init(color: fill.opacity(dimOpacity), location: unlit),
                .init(color: fill.opacity(dimOpacity), location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}
