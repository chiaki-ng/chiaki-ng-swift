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
    /// stream's size, and the screen refreshes at least twice as fast as the stream.
    ///
    /// - Parameters:
    ///   - sourceFPS: The stream's frame rate.
    ///   - height: The stream's height in pixels.
    /// - Returns: `true` when both hold.
    @MainActor public static func showsGeneratedFrames(sourceFPS: Int, height: Int) -> Bool {
        FrameGenerationSupport.available(height: height) && maximum >= sourceFPS * 2
    }
}
