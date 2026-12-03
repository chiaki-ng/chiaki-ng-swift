#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Reports whether the display showing the app can present extended dynamic range content.
public enum DisplayDynamicRange {
    /// Whether the key, main or primary screen offers headroom above standard dynamic range.
    ///
    /// On iOS it reads the screen of the foreground window scene, which on iPhone Duo is whichever display
    /// is in use.
    @MainActor public static var supportsHDR: Bool {
        #if os(macOS)
            let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main
            return (screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
        #else
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            return (scene?.screen.potentialEDRHeadroom ?? 1) > 1
        #endif
    }
}
