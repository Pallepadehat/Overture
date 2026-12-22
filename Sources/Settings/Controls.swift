import SwiftUI

/// A panel of related rows.
struct Card<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08)) }
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, detail: detail) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(.white.opacity(0.42))
        }
    }
}

struct PickerRow<Value: Hashable & Identifiable>: View {
    let title: String
    var detail: String?
    let options: [Value]
    let label: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        Row(title: title, detail: detail) {
            Picker(title, selection: $selection) { ForEach(options) { Text(label($0)).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
}

struct SliderRow: View {
    let title: String
    var detail: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        Row(title: title, detail: detail) { Slider(value: $value, in: range).frame(width: 190).tint(.white.opacity(0.7)).accessibilityLabel(title) }
    }
}

struct Line: View { var body: some View { Rectangle().fill(.white.opacity(0.07)).frame(height: 1).padding(.leading, 14) } }

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.white.opacity(configuration.isPressed ? 0.2 : 0.11), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
    }
}

/// One equalizer band. Drag anywhere on it; double-click for flat.
struct BandSlider: View {
    let name: String
    @Binding var gain: Double
    private let limit = 12.0

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let knob: CGFloat = 18, travel = proxy.size.height - knob - 6, middle = proxy.size.height / 2
                let y = middle - CGFloat(gain / limit) * travel / 2
                ZStack {
                    Capsule().fill(.black.opacity(0.22))
                    Capsule().strokeBorder(.white.opacity(0.12))
                    Capsule().fill(.white.opacity(0.32)).frame(width: 4, height: abs(y - middle)).position(x: proxy.size.width / 2, y: (y + middle) / 2)
                    Circle().fill(.white).frame(width: knob, height: knob).shadow(color: .black.opacity(0.3), radius: 3, y: 1).position(x: proxy.size.width / 2, y: y)
                }
                .contentShape(.capsule)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let raw = Double((middle - drag.location.y) / (travel / 2)) * limit
                    let step = (min(max(raw, -limit), limit) * 2).rounded() / 2
                    gain = abs(step) < 0.75 ? 0 : step
                })
                .simultaneousGesture(TapGesture(count: 2).onEnded { gain = 0 })
            }
            .frame(width: 26, height: 116)
            Text(gain == 0 ? "0" : String(format: "%+.1f", gain).replacingOccurrences(of: ".0", with: ""))
                .font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
            Text(name).font(.system(size: 11, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(String(format: "%.1f decibels", gain))
        .accessibilityAdjustableAction { gain = min(max(gain + ($0 == .increment ? 1 : -1), -limit), limit) }
    }
}
