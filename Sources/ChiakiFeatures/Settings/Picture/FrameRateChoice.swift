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
            .settingsPicturePresentationGenerated(fps: rate, factor: rate / max(fps, 1))
        }
    }

    /// The choice saved settings make on this screen.
    ///
    /// - Parameters:
    ///   - presentation: Whether frames are generated.
    ///   - generatedRate: The rate chosen for generated frames, or `nil` for the fastest.
    ///   - fps: The stream's frame rate.
    /// - Returns: The choice.
    @MainActor static func chosen(
        presentation: PresentationFrameRate,
        generatedRate: Int?,
        fps: Int
    ) -> FrameRateChoice {
        guard presentation == .generated120 else {
            return .native
        }
        return .generated(DisplayRefreshRate.generatedRate(choice: generatedRate, sourceFPS: fps) ?? fps * 2)
    }

    /// Saves the choice into settings.
    ///
    /// - Parameters:
    ///   - presentation: Whether frames are generated.
    ///   - generatedRate: The rate chosen for generated frames.
    func apply(to presentation: inout PresentationFrameRate, generatedRate: inout Int?) {
        switch self {
        case .native:
            presentation = .source
        case .generated(let rate):
            presentation = .generated120
            generatedRate = rate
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
                chosen(
                    presentation: presentation.wrappedValue,
                    generatedRate: generatedRate.wrappedValue,
                    fps: fps
                )
            },
            set: { choice in
                var chosenPresentation = presentation.wrappedValue
                var chosenRate = generatedRate.wrappedValue
                choice.apply(to: &chosenPresentation, generatedRate: &chosenRate)
                presentation.wrappedValue = chosenPresentation
                generatedRate.wrappedValue = chosenRate
            }
        )
    }
}
