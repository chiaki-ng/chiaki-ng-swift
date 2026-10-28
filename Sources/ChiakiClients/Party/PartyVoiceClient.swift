import ChiakiModels
import Dependencies
import Foundation

/// Joins PSN parties' voice chats on this device through PSN's voice bridge, and runs the microphone and the
/// party's audio while the user is in one.
///
/// The live value, in `ChiakiClientsLive`, talks to PSN and its voice bridge through the core; the test value
/// is unavailable.
public struct PartyVoiceClient: Sendable {
    /// Whether this build and this device can join voice chat.
    public var available: @Sendable () -> Bool

    /// Asks for microphone access, answering whether it was granted.
    public var requestMicrophone: @Sendable () async -> Bool

    /// Starts a visit to a party's voice chat; the stream reports its status and ends with
    /// `ChiakiModels/PartyVoiceEvent/ended(_:)`. Cancelling the stream leaves the party.
    public var start: @Sendable (_ visit: UUID, _ profile: ProfileID, _ partyID: String)
        -> AsyncStream<PartyVoiceEvent>

    /// Asks a running visit to leave.
    public var leave: @Sendable (_ visit: UUID) -> Void

    /// Mutes or unmutes a running visit's microphone.
    public var setMuted: @Sendable (_ visit: UUID, _ muted: Bool) -> Void

    /// Creates a client from its operations.
    ///
    /// - Parameters:
    ///   - available: Whether voice chat can be joined.
    ///   - requestMicrophone: Asks for microphone access.
    ///   - start: Starts a visit.
    ///   - leave: Asks a visit to leave.
    ///   - setMuted: Mutes or unmutes a visit's microphone.
    public init(
        available: @escaping @Sendable () -> Bool,
        requestMicrophone: @escaping @Sendable () async -> Bool,
        start: @escaping @Sendable (UUID, ProfileID, String) -> AsyncStream<PartyVoiceEvent>,
        leave: @escaping @Sendable (UUID) -> Void,
        setMuted: @escaping @Sendable (UUID, Bool) -> Void
    ) {
        self.available = available
        self.requestMicrophone = requestMicrophone
        self.start = start
        self.leave = leave
        self.setMuted = setMuted
    }
}

extension PartyVoiceClient: TestDependencyKey {
    /// Unavailable, so tests never reach PSN or the audio hardware.
    public static let testValue = Self(
        available: {
            false
        },
        requestMicrophone: {
            false
        },
        start: { _, _, _ in
            AsyncStream { continuation in
                continuation.yield(.ended(.unavailable))
                continuation.finish()
            }
        },
        leave: { _ in
        },
        setMuted: { _, _ in
        }
    )
}

extension DependencyValues {
    /// Joins parties' voice chats.
    public var partyVoice: PartyVoiceClient {
        get {
            self[PartyVoiceClient.self]
        }
        set {
            self[PartyVoiceClient.self] = newValue
        }
    }
}
