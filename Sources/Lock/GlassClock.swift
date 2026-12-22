import AppKit
import CoreText
import SwiftUI

extension ClockFace {
    func font(size: CGFloat) -> CTFont {
        switch self {
        case .serif: return Self.system(size, .black, .serif)
        case .rounded: return Self.system(size, .bold, .rounded)
        case .grotesk: return Self.system(size, .semibold, .default)
        case .tall: return NSFont.systemFont(ofSize: size, weight: .semibold, width: .compressed)
        }
    }

    private static func system(_ size: CGFloat, _ weight: NSFont.Weight, _ design: NSFontDescriptor.SystemDesign) -> CTFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    /// Condensed digits are drawn taller, to fill the same space.
    var naturalStretch: CGFloat { self == .tall ? 1.28 : 1 }
}

/// Digits as one outline, so real glass can be cut to their shape.
struct GlyphShape: Shape {
    let outline: Path
    let size: CGSize

    init(_ text: String, face: ClockFace, size fontSize: CGFloat, stretch: CGFloat) {
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): face.font(size: fontSize)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
            for (glyph, position) in zip(glyphs, positions) {
                guard let shape = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                path.addPath(shape, transform: CGAffineTransform(translationX: position.x, y: position.y))
            }
        }
        let bounds = path.boundingBoxOfPath
        let height = stretch * face.naturalStretch
        guard !bounds.isNull else { outline = Path(); size = .zero; return }
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -height, tx: -bounds.minX, ty: bounds.maxY * height)
        // Variable fonts overlap their strokes; merging them keeps seams out of the glass.
        outline = Path((path.copy(using: &flip) ?? path).normalized(using: .winding))
        size = CGSize(width: bounds.width, height: bounds.height * height)
    }

    func path(in rect: CGRect) -> Path {
        outline.offsetBy(dx: rect.midX - size.width / 2, dy: rect.midY - size.height / 2)
    }
}

/// The time, cut from Liquid Glass.
struct GlassClock: View {
    var face: ClockFace
    var size: CGFloat
    var stretch: CGFloat = 1
    /// Colours the glass, for pictures too dark to give it any of their own.
    var tint: Color?

    static func text(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let shape = GlyphShape(Self.text(context.date), face: face, size: size, stretch: stretch)
            Color.clear
                .frame(width: shape.size.width, height: shape.size.height)
                .glassEffect(.clear, in: shape)
                .overlay {
                    // Light pools toward the top and catches both edges. Kept thin through the
                    // middle, so the picture still bends through the digits.
                    shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.34), location: 0), .init(color: (tint ?? .white).opacity(tint == nil ? 0.1 : 0.42), location: 0.55),
                                                      .init(color: (tint ?? .white).opacity(tint == nil ? 0.24 : 0.7), location: 1)], startPoint: .top, endPoint: .bottom))
                        .blendMode(.plusLighter)
                    shape.stroke(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.12), .white.opacity(0.6)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: max(1, size / 110))
                        .clipShape(shape)
                }
                .shadow(color: .black.opacity(0.22), radius: size * 0.1, y: size * 0.02)
                .accessibilityElement()
                .accessibilityLabel(Text(context.date, style: .time))
        }
    }
}
