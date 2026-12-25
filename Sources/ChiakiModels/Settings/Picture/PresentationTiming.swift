/// When decoded frames reach the screen.
public enum PresentationTiming: Int, Equatable, Sendable {
    /// Each frame is drawn as it arrives and shown without waiting for a refresh, which can tear. Mac only.
    case immediate = 0

    /// Each frame is drawn as it arrives and shown at the next refresh.
    case synced = 1

    /// Frames are shown in order on refresh ticks, a frame that arrives early waiting for the next one.
    case paced = 2

    /// The timing V-Sync and frame pacing choose on this platform.
    ///
    /// - Parameters:
    ///   - vsync: Whether a Mac waits for the refresh; iPhone and iPad always do.
    ///   - framePacing: Whether early frames wait for a refresh tick; a Mac only paces with V-Sync on.
    public init(vsync: Bool, framePacing: Bool) {
        #if os(macOS)
            guard vsync else {
                self = .immediate
                return
            }
        #endif
        self = framePacing
            ? .paced
            : .synced
    }

    /// The words the stream health line uses for it.
    public var logDescription: String {
        switch self {
        case .immediate:
            return "on arrival without V-Sync"
        case .synced:
            return "on arrival at the next refresh"
        case .paced:
            return "paced to refresh ticks"
        }
    }
}
