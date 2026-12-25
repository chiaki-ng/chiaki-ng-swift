import VideoToolbox

/// Reports whether this device can generate frames between a stream's.
public enum FrameGenerationSupport {
    /// Whether the low-latency frame interpolator runs here for a stream's frames, as the player's interpolation
    /// client checks before generating: frame generation takes 720p and 1080p streams, within the
    /// interpolator's size limits on this device.
    ///
    /// - Parameter height: The stream's height in pixels.
    /// - Returns: `true` when frames of that size can be generated.
    public static func available(height: Int) -> Bool {
        #if targetEnvironment(simulator)
            return false
        #else
            guard [720, 1080].contains(height), VTLowLatencyFrameInterpolationConfiguration.isSupported else {
                return false
            }
            if #available(macOS 27.0, iOS 27.0, *) {
                let width = height * 16 / 9
                let configuration = VTLowLatencyFrameInterpolationConfiguration.self
                let dimension = configuration.maximumDimension(forSpatialScaleFactor: 1) ?? 0
                let pixels = configuration.maximumPixelCount(forSpatialScaleFactor: 1) ?? 0
                return dimension >= width && pixels >= width * height
            }
            return true
        #endif
    }
}
