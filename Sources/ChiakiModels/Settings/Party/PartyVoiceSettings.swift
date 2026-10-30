import Foundation

/// The persisted preferences for party voice chat on this device.
///
/// Decoding tolerates a missing value and falls back to the default.
public struct PartyVoiceSettings: Codable, Equatable, Sendable {
    /// Whether party voice chat connects through PlayStation Network's voice server only, never directly to other
    /// members, so they never learn this device's IP address. Off by default.
    public var hidesIPAddress: Bool

    /// Creates settings.
    ///
    /// - Parameter hidesIPAddress: Whether to connect through the voice server only.
    public init(hidesIPAddress: Bool = false) {
        self.hidesIPAddress = hidesIPAddress
    }

    /// Decodes settings, defaulting anything missing.
    ///
    /// - Parameter decoder: The decoder holding the stored settings.
    /// - Throws: `DecodingError` when a stored flag has the wrong type.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hidesIPAddress = try values.decodeIfPresent(Bool.self, forKey: .hidesIPAddress) ?? false
    }
}

extension PartyVoiceSettings: PersistedSettingValue {
    /// The key the party voice settings are stored under.
    public static var settingKey: SettingKey<PartyVoiceSettings> {
        SettingKeys.partyVoice
    }
}
