import SwiftUI

/// Places views left to right, wrapping onto new rows, like words in a paragraph.
///
/// It reports the width it actually uses, so a bubble around it hugs the text.
/// Views in a row share a bottom edge, so a larger word sits on the same baseline as the rest.
struct FlowLayout: Layout {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, maxWidth: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Wrap against the same width we were measured with. `bounds` is rounded to whole pixels,
        // so it can be a hair narrower than the row we measured, which would push the last word
        // onto a row the parent never made room for.
        let arrangement = arrange(subviews, maxWidth: proposal.width ?? .infinity)
        for row in arrangement.rows {
            let indent = (bounds.width - row.width) * alignmentFactor
            for index in row.range {
                let frame = arrangement.frames[index]
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + indent + frame.minX, y: bounds.minY + frame.minY),
                    proposal: ProposedViewSize(frame.size)
                )
            }
        }
    }

    // MARK: - Private

    private struct Row {
        let range: Range<Int>
        let width: CGFloat
    }

    private var alignmentFactor: CGFloat {
        switch alignment {
        case .center: 0.5
        case .trailing: 1
        default: 0
        }
    }

    /// Splits subviews into rows and gives each a frame relative to the start of its row.
    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> (size: CGSize, rows: [Row], frames: [CGRect]) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }

        var ranges: [Range<Int>] = []
        var rowStart = 0
        var rowWidth: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let widthWithWord = rowWidth == 0 ? size.width : rowWidth + spacing + size.width
            if widthWithWord > maxWidth, index > rowStart {
                ranges.append(rowStart..<index)
                rowStart = index
                rowWidth = size.width
            } else {
                rowWidth = widthWithWord
            }
        }
        if rowStart < sizes.count { ranges.append(rowStart..<sizes.count) }

        var rows: [Row] = []
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for range in ranges {
            let rowHeight = sizes[range].map(\.height).max() ?? 0
            var x: CGFloat = 0
            for size in sizes[range] {
                frames.append(CGRect(x: x, y: y + rowHeight - size.height, width: size.width, height: size.height))
                x += size.width + spacing
            }
            rows.append(Row(range: range, width: max(x - spacing, 0)))
            y += rowHeight + lineSpacing
        }

        let width = rows.map(\.width).max() ?? 0
        return (CGSize(width: width, height: max(y - lineSpacing, 0)), rows, frames)
    }
}
