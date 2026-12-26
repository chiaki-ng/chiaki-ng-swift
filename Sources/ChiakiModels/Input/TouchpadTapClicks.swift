/// When a tap on the on-screen touchpad clicks it.
public enum TouchpadTapClicks: String, Codable, Equatable, Sendable, CaseIterable {
    /// Only while player one's controller cannot click the touchpad itself, with a touchpad of its own or a
    /// button it has mapped to the click, so a finger resting on the screen does not click by mistake.
    case automatic

    /// Always, as an extra touchpad click beside the controller's.
    case always

    /// Never: the screen only touches.
    case off

    /// Reports whether a screen tap clicks.
    ///
    /// - Parameter controllerClicks: Whether player one's controller can click the touchpad.
    /// - Returns: `true` when screen taps click.
    public func clicks(controllerClicks: Bool) -> Bool {
        switch self {
        case .automatic:
            !controllerClicks
        case .always:
            true
        case .off:
            false
        }
    }
}
