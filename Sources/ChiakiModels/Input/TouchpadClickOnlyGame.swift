import Foundation

/// The games that take any touch on the touchpad as a click, for which the stream offers touchpad click only.
public enum TouchpadClickOnlyGame {
    /// Whether a game's name is one of them: GTA VI, by either name, but not GTA V.
    ///
    /// - Parameter name: The game's name.
    /// - Returns: `true` for a game that takes any touch as a click.
    public static func matches(_ name: String) -> Bool {
        name.range(
            of: #"\b(grand theft auto|gta) vi\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Whether a stream that started playing offers touchpad click only: once ever, while it is off, for one of
    /// these games.
    ///
    /// - Parameters:
    ///   - configuration: The saved controls settings.
    ///   - launched: The game the stream launched, if it launched one.
    ///   - mostRecent: The console's most recently played game, used when the stream launched none.
    /// - Returns: `true` when the stream asks.
    public static func offers(
        _ configuration: ControlsConfiguration,
        launched: String?,
        mostRecent: String?
    ) -> Bool {
        guard !configuration.touchpadClickOnly, !configuration.touchpadClickOnlyOffered,
              let name = launched ?? mostRecent else {
            return false
        }
        return matches(name)
    }
}
