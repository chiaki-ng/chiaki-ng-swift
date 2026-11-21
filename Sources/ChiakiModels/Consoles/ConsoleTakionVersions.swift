import Foundation

/// The Takion protocol version each console streams with, chosen in its console editor.
///
/// A console left out uses the version the build picks for its generation, as does every console that
/// was given a version a console stream does not accept. The choice is keyed by the console's hardware id,
/// so it stays with the console when it is paired again.
public struct ConsoleTakionVersions: Codable, Equatable, Sendable {
    /// The value meaning "let the build choose".
    public static let automatic: UInt32 = 0

    /// The versions a console editor offers, after Automatic.
    public static let choices: [UInt32] = [12, 15, 19, 20]

    /// The chosen versions, keyed by the console's hardware id in upper-case hex.
    public var versions: [String: UInt32]

    /// Creates the choices.
    ///
    /// - Parameter versions: The chosen versions, keyed by hardware id hex.
    public init(versions: [String: UInt32] = [:]) {
        self.versions = versions
    }

    /// The version chosen for a console.
    ///
    /// - Parameter console: The console's hardware id.
    /// - Returns: The version, or ``automatic`` when none is chosen.
    public func version(for console: HardwareID) -> UInt32 {
        version(forHex: console.hex)
    }

    /// The version chosen for a console.
    ///
    /// - Parameter hex: The console's hardware id as hex, in either case.
    /// - Returns: The version, or ``automatic`` when none is chosen.
    public func version(forHex hex: String) -> UInt32 {
        versions[hex.uppercased()] ?? Self.automatic
    }

    /// The choices with one console's version set; ``automatic`` removes the console.
    ///
    /// - Parameters:
    ///   - version: The version, or ``automatic``.
    ///   - hex: The console's hardware id as hex, in either case.
    /// - Returns: The new choices.
    public func setting(_ version: UInt32, forHex hex: String) -> Self {
        var copy = self
        copy.versions[hex.uppercased()] = Self.choices.contains(version)
            ? version
            : nil
        return copy
    }
}

extension ConsoleTakionVersions: PersistedSettingValue {
    /// Stored under ``SettingKeys/consoleTakion``.
    public static var settingKey: SettingKey<ConsoleTakionVersions> {
        SettingKeys.consoleTakion
    }

    /// The choices with upper-case keys and without versions a console stream does not accept.
    ///
    /// - Returns: The normalised choices.
    public func normalized() -> Self {
        Self(versions: Dictionary(
            versions.filter { Self.choices.contains($0.value) }.map { ($0.key.uppercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        ))
    }
}
