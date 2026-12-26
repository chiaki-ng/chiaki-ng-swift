import ChiakiModels
import SwiftUI

/// The frame generation switch the picture settings and stream menu offer: when on, the app shows generated
/// frames at the fastest rate the screen shows evenly, and generates fewer when the device falls behind.
enum FrameGenerationSwitch {
    /// Whether frames are generated, and that turns it on or off.
    ///
    /// Turning it on forgets a rate chosen before there was a switch, so the app picks the rate.
    ///
    /// - Parameters:
    ///   - presentation: Whether frames are generated.
    ///   - generatedRate: A rate chosen for generated frames before there was a switch.
    /// - Returns: The binding.
    @MainActor static func binding(
        presentation: Binding<PresentationFrameRate>,
        generatedRate: Binding<Int?>
    ) -> Binding<Bool> {
        Binding(
            get: {
                presentation.wrappedValue == .generated120
            },
            set: { enabled in
                if enabled {
                    if presentation.wrappedValue != .generated120 {
                        noteTurnedOn()
                    }
                    presentation.wrappedValue = .generated120
                    generatedRate.wrappedValue = nil
                } else {
                    presentation.wrappedValue = .source
                }
            }
        )
    }

    /// Notes that frame generation was turned on, so step downs remembered on this device before are tried
    /// again.
    static func noteTurnedOn() {
        UserDefaults.standard.set(Date(), forKey: PresentationFrameRate.turnedOnPreference)
    }
}
