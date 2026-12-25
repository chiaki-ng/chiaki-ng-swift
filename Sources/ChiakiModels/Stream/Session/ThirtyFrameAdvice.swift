/// What a 30 fps stream would bring a game that runs at 30 fps in a 60 fps stream, as the hint words it.
public enum ThirtyFrameAdvice: Equatable, Sendable {
    /// A sharper picture, and smoother motion with generated frames.
    case sharperAndSmoother

    /// A sharper picture, and smoother motion with generated frames once HDR is off, which they need.
    case sharperAndSmootherWithoutHDR

    /// A sharper picture; frames cannot be generated for it here.
    case sharper
}
