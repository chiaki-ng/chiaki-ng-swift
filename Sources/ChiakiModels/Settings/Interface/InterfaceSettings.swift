import Foundation

/// The persisted layout preferences for the main window.
///
/// Decoding tolerates a missing or unknown value and falls back to the default.
public struct InterfaceSettings: Codable, Equatable, Sendable {
    /// The window edge the library rail sits on.
    public var railEdge: LibraryRailEdge

    /// Whether the touch library's menu bar slides away after a quiet spell, leaving a handle that brings it
    /// back.
    public var hidesMenuAutomatically: Bool

    /// Creates settings.
    ///
    /// - Parameters:
    ///   - railEdge: The edge the library rail sits on.
    ///   - hidesMenuAutomatically: Whether the touch library's menu bar hides after a quiet spell.
    public init(railEdge: LibraryRailEdge = .left, hidesMenuAutomatically: Bool = true) {
        self.railEdge = railEdge
        self.hidesMenuAutomatically = hidesMenuAutomatically
    }

    /// Decodes settings, defaulting anything missing or unreadable.
    ///
    /// - Parameter decoder: The decoder holding the stored settings.
    /// - Throws: `DecodingError` when the stored value is not a keyed container.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        railEdge = (try? values.decodeIfPresent(LibraryRailEdge.self, forKey: .railEdge)) ?? .left
        hidesMenuAutomatically = (try? values.decodeIfPresent(Bool.self, forKey: .hidesMenuAutomatically)) ??
            true
    }
}

extension InterfaceSettings: PersistedSettingValue {
    /// The key the interface settings are stored under.
    public static var settingKey: SettingKey<InterfaceSettings> {
        SettingKeys.interface
    }
}
