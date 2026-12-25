import ChiakiModels
import PlatformUI
import SwiftUI

/// A frame rate the picture settings offer: the stream's own, or a rate generated frames are shown at.
enum FrameRateChoice: Hashable {
    /// The stream's own frame rate.
    case native
    /// Generated frames shown at this many per second.
    case generated(Int)

    /// Whether frames are generated.
    var isGenerated: Bool {
        self != .native
    }

    /// The choices for a stream on this screen: the native rate, then each rate generated frames can be shown
    /// at evenly, or twice the stream's rate when there is none, to show what the screen would need.
    ///
    /// - Parameter fps: The stream's frame rate.
    /// - Returns: The choices, slowest first.
    @MainActor static func choices(fps: Int) -> [FrameRateChoice] {
        var rates = DisplayRefreshRate.generatedRates(sourceFPS: fps)
        if rates.isEmpty {
            rates = [fps * 2]
        }
        return [.native] + rates.map(FrameRateChoice.generated)
    }

    /// The choice's label.
    ///
    /// - Parameter fps: The stream's frame rate.
    /// - Returns: The label.
    func title(fps: Int) -> LocalizedStringResource {
        switch self {
        case .native:
            .settingsPicturePresentationNative(fps: fps)
        case .generated(let rate):
            .settingsPicturePresentationGenerated(fps: rate)
        }
    }

    /// The choice the saved settings make on this screen, and that saves a choice back.
    ///
    /// - Parameters:
    ///   - presentation: Whether frames are generated.
    ///   - generatedRate: The rate chosen for generated frames, or `nil` for the fastest.
    ///   - fps: The stream's frame rate.
    /// - Returns: The binding.
    @MainActor static func binding(
        presentation: Binding<PresentationFrameRate>,
        generatedRate: Binding<Int?>,
        fps: Int
    ) -> Binding<FrameRateChoice> {
        Binding(
            get: {
                guard presentation.wrappedValue == .generated120 else {
                    return .native
                }
                let rate = DisplayRefreshRate.generatedRate(
                    choice: generatedRate.wrappedValue,
                    sourceFPS: fps
                )
                return .generated(rate ?? fps * 2)
            },
            set: { choice in
                switch choice {
                case .native:
                    presentation.wrappedValue = .source
                case .generated(let rate):
                    presentation.wrappedValue = .generated120
                    generatedRate.wrappedValue = rate
                }
            }
        )
    }
}
