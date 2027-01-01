import SwiftUI

public extension Edge {
    /// The arrow edge that opens a popover on the given side of its anchor.
    ///
    /// A Mac reads a popover's arrow edge as the side of the anchor the popover opens on, while iPhone and iPad read
    /// it as the way the arrow points, so the same edge opens the popover on opposite sides: a rail on the left of an
    /// iPad opened its panels off the left of the screen.
    ///
    /// - Parameter side: The side of the anchor the popover opens on.
    /// - Returns: The arrow edge to give the popover on this system.
    static func popover(opening side: Edge) -> Edge {
        #if os(macOS)
            side
        #else
            switch side {
            case .top:
                .bottom
            case .bottom:
                .top
            case .leading:
                .trailing
            case .trailing:
                .leading
            }
        #endif
    }
}
