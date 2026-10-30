import ChiakiModels
import Dependencies
import Foundation

/// Joins PSN parties' voice chats on this device through PSN's voice bridge, or starts a new party and joins its
/// voice chat, and runs the microphone and the party's audio while the user is in one.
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

    /// Starts a new invite-only party with the profile's account as its first member, and a visit to its voice
    /// chat; the stream reports its status, naming the party once PSN created it, and ends with
    /// `ChiakiModels/PartyVoiceEvent/ended(_:)`. Cancelling the stream leaves the party, which lives on while
    /// others are in it.
    public var startParty: @Sendable (_ visit: UUID, _ profile: ProfileID) -> AsyncStream<PartyVoiceEvent>

    /// Asks a running visit to leave.
    public var leave: @Sendable (_ visit: UUID) -> Void

    /// Mutes or unmutes a running visit's microphone.
    public var setMuted: @Sendable (_ visit: UUID, _ muted: Bool) -> Void

    /// Mutes or unmutes one member of a running visit, by account id in decimal, for the user only: their audio
    /// stops playing here, they are told, and the other members still hear them. The visit's status reports it.
    public var setMemberMuted: @Sendable (_ visit: UUID, _ member: String, _ muted: Bool) -> Void

    /// Asks every running visit to leave its party and waits until they have ended, for at most `limit`; used when
    /// the app quits, so a visit that has not started yet never joins. Answers whether every visit ended in time.
    public var leaveAll: @Sendable (_ limit: Duration) async -> Bool

    /// Creates a client from its operations.
    ///
    /// - Parameters:
    ///   - available: Whether voice chat can be joined.
    ///   - requestMicrophone: Asks for microphone access.
    ///   - start: Starts a visit.
    ///   - startParty: Starts a new party and a visit to it; ends at once as unavailable unless given.
    ///   - leave: Asks a visit to leave.
    ///   - setMuted: Mutes or unmutes a visit's microphone.
    ///   - setMemberMuted: Mutes or unmutes one member of a visit for the user; does nothing unless given.
    ///   - leaveAll: Leaves every running visit's party, waiting up to a limit; answers at once that nothing ran
    ///     unless given.
    public init(
        available: @escaping @Sendable () -> Bool,
        requestMicrophone: @escaping @Sendable () async -> Bool,
        start: @escaping @Sendable (UUID, ProfileID, String) -> AsyncStream<PartyVoiceEvent>,
        startParty: @escaping @Sendable (UUID, ProfileID) -> AsyncStream<PartyVoiceEvent> = { _, _ in
            PartyVoiceClient.unavailableVisit()
        },
        leave: @escaping @Sendable (UUID) -> Void,
        setMuted: @escaping @Sendable (UUID, Bool) -> Void,
        setMemberMuted: @escaping @Sendable (UUID, String, Bool) -> Void = { _, _, _ in
        },
        leaveAll: @escaping @Sendable (Duration) async -> Bool = { _ in
            true
        }
    ) {
        self.available = available
        self.requestMicrophone = requestMicrophone
        self.start = start
        self.startParty = startParty
        self.leave = leave
        self.setMuted = setMuted
        self.setMemberMuted = setMemberMuted
        self.leaveAll = leaveAll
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
            unavailableVisit()
        },
        startParty: { _, _ in
            unavailableVisit()
        },
        leave: { _ in
        },
        setMuted: { _, _ in
        }
    )
}

extension PartyVoiceClient {
    /// A visit that ends at once because voice chat is unavailable.
    ///
    /// - Returns: A stream that reports only the end.
    public static func unavailableVisit() -> AsyncStream<PartyVoiceEvent> {
        AsyncStream { continuation in
            continuation.yield(.ended(.unavailable))
            continuation.finish()
        }
    }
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
