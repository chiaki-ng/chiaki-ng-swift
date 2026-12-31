import SwiftUI

/// Gives a scroll view no more height than its content takes, worked out in the same layout pass, so a short
/// panel stays short, and never shows at the height offered first, while a tall one scrolls in the room it has.
///
/// Holds one view, a vertical scroll view.
public struct ContentHeight: Layout {
    /// Makes the layout.
    public init() {}

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let scroll = subviews.first else {
            return .zero
        }
        // Asked for no height, a scroll view gives its content's height
        let content = scroll.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height
        let height = proposal.height.map { min($0, content) } ?? content
        return scroll.sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
