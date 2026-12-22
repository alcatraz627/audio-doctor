import SwiftUI

/// Lays children out left to right and wraps to a new line when the row is
/// full, like words in a paragraph. Used for chip rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let h = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        let w = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let gap: CGFloat = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += size.width + gap
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// A rounded, compact button used for quick actions and system shortcuts.
/// While `busy` its icon becomes a small spinner, so the chip that is running says so.
struct ChipButton: View {
    let title: String
    let symbol: String
    var tint: Color = .secondary
    /// The hint for the pointer resting here; also the reason when the chip is disabled.
    var help: String?
    var busy = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5.pt) {
                if busy {
                    ProgressView().controlSize(.mini).frame(width: 12.pt, height: 12.pt)
                } else {
                    Image(systemName: symbol)
                }
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.system(size: 11.pt, weight: .medium))
            .padding(.horizontal, 9.pt).padding(.vertical, 5.pt)
            .background(Capsule().fill(Color.secondary.opacity(hover ? 0.2 : 0.1)))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.15)))
            .foregroundStyle(hover ? Color.primary : tint)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        // A plain-styled button with a custom label can show VoiceOver a group and no name,
        // so the chip is one leaf element that is a button and carries its title.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("chip-" + symbol)
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .hint(help)
    }
}
