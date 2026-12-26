/// The frame rate video is presented at.
public enum PresentationFrameRate: String, Codable, CaseIterable, Sendable {
    /// The stream's own frame rate.
    case source

    /// Generated frames between the stream's, at the rate chosen with it, or the fastest the screen shows
    /// evenly. Named for the 120 it first meant, which older versions still read.
    case generated120

    /// The most frames shown for each of the stream's while frames are generated: three generated between
    /// each pair.
    public static let mostGeneratedFactor = 4

    /// The fastest generated frames are shown: four times a 60 fps stream, on a 240 Hz screen. Devices too
    /// slow for three generated frames within a frame fall back to one.
    public static let fastestGeneratedRate = 240

    /// The preference holding when frame generation was last turned on, after which step downs remembered
    /// on this device no longer count, so the fastest rate is tried again.
    public static let turnedOnPreference = "frameGenerationTurnedOnAt"

    /// The rates generated frames can be shown at for a stream on a screen: two, three or four times the
    /// stream's rate, where the screen refreshes at a whole multiple of the rate, so every frame is shown
    /// for the same number of refreshes.
    ///
    /// - Parameters:
    ///   - sourceFPS: The stream's frame rate.
    ///   - displayMaximum: The most frames per second the screen shows.
    /// - Returns: The rates, slowest first; empty when the screen cannot show generated frames evenly.
    public static func generatedRates(sourceFPS: Int, displayMaximum: Int) -> [Int] {
        guard sourceFPS > 0, displayMaximum > 0 else {
            return []
        }
        return (2 ... mostGeneratedFactor).map { sourceFPS * $0 }.filter { rate in
            // Screens can report a rate a frame short, such as 59 or 119
            let refreshes = (Double(displayMaximum) / Double(rate)).rounded()
            return rate <= fastestGeneratedRate && refreshes >= 1
                && abs(Int(refreshes) * rate - displayMaximum) <= 1
        }
    }

    /// The rate generated frames are shown at for a stream on a screen.
    ///
    /// - Parameters:
    ///   - choice: The rate chosen, or `nil` for the fastest.
    ///   - sourceFPS: The stream's frame rate.
    ///   - displayMaximum: The most frames per second the screen shows.
    /// - Returns: The chosen rate where the screen shows it, else the fastest rate below it, else the slowest
    ///   the screen shows; `nil` when it shows none.
    public static func generatedRate(choice: Int?, sourceFPS: Int, displayMaximum: Int) -> Int? {
        let rates = generatedRates(sourceFPS: sourceFPS, displayMaximum: displayMaximum)
        guard let choice else {
            return rates.last
        }
        return rates.last { $0 <= choice } ?? rates.first
    }
}
