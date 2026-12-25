import ChiakiModels

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Reports how fast the display showing the app can refresh.
public enum DisplayRefreshRate {
    /// The most frames per second the key, main or primary screen can show; 60 when there is no screen.
    ///
    /// On iOS it reads the screen of the foreground window scene, which on iPhone Duo is whichever display
    /// is in use.
    @MainActor public static var maximum: Int {
        #if os(macOS)
            let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main
            return screen?.maximumFramesPerSecond ?? 60
        #else
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            return scene?.screen.maximumFramesPerSecond ?? 60
        #endif
    }

    /// Whether frames generated between a stream's can be shown here: the device can generate them at the
    /// stream's size, and the screen refreshes at a whole multiple of a rate they can be shown at.
    ///
    /// - Parameters:
    ///   - sourceFPS: The stream's frame rate.
    ///   - height: The stream's height in pixels.
    /// - Returns: `true` when both hold.
    @MainActor public static func showsGeneratedFrames(sourceFPS: Int, height: Int) -> Bool {
        FrameGenerationSupport.available(height: height) && !generatedRates(sourceFPS: sourceFPS).isEmpty
    }

    /// The rates generated frames can be shown at here for a stream, slowest first.
    ///
    /// - Parameter sourceFPS: The stream's frame rate.
    /// - Returns: The rates; empty when this screen cannot show generated frames evenly.
    @MainActor public static func generatedRates(sourceFPS: Int) -> [Int] {
        PresentationFrameRate.generatedRates(sourceFPS: sourceFPS, displayMaximum: maximum)
    }

    /// The rate generated frames are shown at here for a stream.
    ///
    /// - Parameters:
    ///   - choice: The rate chosen, or `nil` for the fastest.
    ///   - sourceFPS: The stream's frame rate.
    /// - Returns: The rate, or `nil` when this screen shows none evenly.
    @MainActor public static func generatedRate(choice: Int?, sourceFPS: Int) -> Int? {
        PresentationFrameRate.generatedRate(choice: choice, sourceFPS: sourceFPS, displayMaximum: maximum)
    }
}
