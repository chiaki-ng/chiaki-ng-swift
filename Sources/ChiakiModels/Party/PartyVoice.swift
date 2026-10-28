import Foundation

/// How far a visit to a party's voice chat has got, as the core reports it.
public enum PartyVoiceStage: Equatable, Sendable {
    /// Joining the party and finding its voice bridge.
    case joining

    /// Connecting to the voice bridge.
    case connecting

    /// In the voice chat.
    case live

    /// Leaving the party.
    case leaving

    /// Left as asked.
    case left

    /// Ended by a problem.
    case failed
}

/// Why a visit to a party's voice chat ended without the user asking.
public enum PartyVoiceProblem: Equatable, Sendable {
    /// This build or this Mac cannot join voice chat.
    case unavailable

    /// The account is not signed in to PSN.
    case signedOut

    /// The user did not allow the microphone.
    case microphoneDenied

    /// PSN refused to let the user join, or the party is gone.
    case joinRefused

    /// The party could not be read.
    case partyUnreadable

    /// PSN's voice bridge refused the user a seat.
    case bridgeRefused

    /// The connection to the voice bridge could not be set up.
    case connectionFailed

    /// The connection to the voice bridge was lost.
    case connectionLost

    /// A step did not finish in time.
    case timeout

    /// The party ended.
    case partyEnded

    /// Leaving did not complete; PSN may list the user in the party for a while.
    case leaveIncomplete
}

/// One member of a party as a voice visit sees them.
public struct PartyVoiceMember: Equatable, Identifiable, Sendable {
    /// The member's PSN account id in decimal.
    public let id: String

    /// The member's online id; empty when PSN named none.
    public let onlineID: String

    /// Whether the member is the signed-in user.
    public let isYou: Bool

    /// Whether the member's audio reaches the user.
    public let heard: Bool

    /// Whether the member is speaking now.
    public let talking: Bool

    /// Whether the member muted their microphone.
    public let muted: Bool

    /// Describes a member.
    ///
    /// - Parameters:
    ///   - id: The account id in decimal.
    ///   - onlineID: The online id.
    ///   - isYou: Whether it is the signed-in user.
    ///   - heard: Whether their audio reaches the user.
    ///   - talking: Whether they are speaking.
    ///   - muted: Whether they muted their microphone.
    public init(id: String, onlineID: String, isYou: Bool, heard: Bool, talking: Bool, muted: Bool) {
        self.id = id
        self.onlineID = onlineID
        self.isYou = isYou
        self.heard = heard
        self.talking = talking
        self.muted = muted
    }
}

/// A voice visit's state at one moment.
public struct PartyVoiceStatus: Equatable, Sendable {
    /// How far the visit has got.
    public let stage: PartyVoiceStage

    /// Why it ended, when ``stage`` is ``PartyVoiceStage/failed``.
    public let problem: PartyVoiceProblem?

    /// The party's members, the user first.
    public let members: [PartyVoiceMember]

    /// Whether the user's microphone is muted.
    public let microphoneMuted: Bool

    /// Describes a status.
    ///
    /// - Parameters:
    ///   - stage: How far the visit has got.
    ///   - problem: Why it ended, if it failed.
    ///   - members: The members, the user first.
    ///   - microphoneMuted: Whether the microphone is muted.
    public init(
        stage: PartyVoiceStage,
        problem: PartyVoiceProblem? = nil,
        members: [PartyVoiceMember] = [],
        microphoneMuted: Bool = false
    ) {
        self.stage = stage
        self.problem = problem
        self.members = members
        self.microphoneMuted = microphoneMuted
    }
}

/// Something a running voice visit reports.
public enum PartyVoiceEvent: Equatable, Sendable {
    /// The visit's status changed.
    case status(PartyVoiceStatus)

    /// The visit ended, with the problem that ended it, if any.
    case ended(PartyVoiceProblem?)
}
