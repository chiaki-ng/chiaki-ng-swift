/// What a console does when the app launches.
public struct ConsoleLaunchOptions: Equatable, Sendable {
    /// Whether the app connects to this console at launch.
    public var connectAtLaunch: Bool

    /// Whether a login PIN is saved for the console.
    public var loginPINSaved: Bool

    /// The Takion version the console streams with, or ``ConsoleTakionVersions/automatic``.
    public var takionVersion: UInt32

    /// Describes the options.
    ///
    /// - Parameters:
    ///   - connectAtLaunch: Whether to connect at launch.
    ///   - loginPINSaved: Whether a login PIN is saved.
    ///   - takionVersion: The Takion version the console streams with.
    public init(
        connectAtLaunch: Bool = false,
        loginPINSaved: Bool = false,
        takionVersion: UInt32 = ConsoleTakionVersions.automatic
    ) {
        self.connectAtLaunch = connectAtLaunch
        self.loginPINSaved = loginPINSaved
        self.takionVersion = takionVersion
    }
}
