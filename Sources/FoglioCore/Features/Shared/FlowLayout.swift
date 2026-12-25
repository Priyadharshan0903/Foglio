import SwiftUI

/// Lays subviews left-to-right, wrapping to a new line when the next one
/// wouldn't fit.
struct FlowLayout: Layout {
    /// Marks a line between groups. It is not drawn where a row starts or ends.
    struct IsSeparator: LayoutValueKey { static let defaultValue = false }

    var spacing: CGFloat = 0
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = layout(subviews: subviews, maxWidth: maxWidth)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = layout(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let hidden = subviews[index][IsSeparator.self] && (index == row.indices.first || index == row.indices.last)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(width: size.width, height: hidden ? 0 : size.height)
                )
                if !hidden { x += size.width + spacing }
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// A separator that opens a row is not drawn, so it takes no width there.
    private func layout(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let separator = subviews[index][IsSeparator.self]
            let opening = current.indices.allSatisfy { subviews[$0][IsSeparator.self] }
            let candidate = opening ? (separator ? 0 : size.width) : current.width + spacing + size.width

            if candidate > maxWidth, !opening {
                rows.append(current)
                current = Row(indices: [index], width: separator ? 0 : size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = candidate
                current.height = max(current.height, size.height)
            }
        }

        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
