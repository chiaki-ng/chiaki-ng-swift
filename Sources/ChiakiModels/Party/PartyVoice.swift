import Foundation

/// How far a visit to a party's voice chat has got, as the core reports it.
public enum PartyVoiceStage: Equatable, Sendable {
    /// Joining the party, or starting a new one, and finding its voice bridge.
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

    /// PSN refused to start a new party.
    case startRefused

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

    /// PSN stopped listing the user in the party, and joining it again was refused.
    case removed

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

    /// Whether the user muted this member for themselves, so the member's audio is not played; always false for
    /// the user.
    public let mutedByYou: Bool

    /// Whether this member said they muted the user, so the user's audio may not be played on their side; always
    /// false for the user.
    public let mutedYou: Bool

    /// Describes a member.
    ///
    /// - Parameters:
    ///   - id: The account id in decimal.
    ///   - onlineID: The online id.
    ///   - isYou: Whether it is the signed-in user.
    ///   - heard: Whether their audio reaches the user.
    ///   - talking: Whether they are speaking.
    ///   - muted: Whether they muted their microphone.
    ///   - mutedByYou: Whether the user muted them.
    ///   - mutedYou: Whether they muted the user.
    public init(
        id: String,
        onlineID: String,
        isYou: Bool,
        heard: Bool,
        talking: Bool,
        muted: Bool,
        mutedByYou: Bool = false,
        mutedYou: Bool = false
    ) {
        self.id = id
        self.onlineID = onlineID
        self.isYou = isYou
        self.heard = heard
        self.talking = talking
        self.muted = muted
        self.mutedByYou = mutedByYou
        self.mutedYou = mutedYou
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

    /// The party's session id: the one joined, or the one PSN gave a party the user started, which is empty
    /// until PSN has created it. Friends are invited to this party.
    public let partyID: String

    /// Describes a status.
    ///
    /// - Parameters:
    ///   - stage: How far the visit has got.
    ///   - problem: Why it ended, if it failed.
    ///   - members: The members, the user first.
    ///   - microphoneMuted: Whether the microphone is muted.
    ///   - partyID: The party's session id, empty while a started party is being created.
    public init(
        stage: PartyVoiceStage,
        problem: PartyVoiceProblem? = nil,
        members: [PartyVoiceMember] = [],
        microphoneMuted: Bool = false,
        partyID: String = ""
    ) {
        self.stage = stage
        self.problem = problem
        self.members = members
        self.microphoneMuted = microphoneMuted
        self.partyID = partyID
    }
}

/// Which party a voice visit is for.
public enum PartyVoiceParty: Equatable, Sendable {
    /// An existing party the user was invited to, by its session id.
    case existing(String)

    /// A new party the user starts, which PSN creates as the visit begins.
    case new

    /// The party the user started earlier on this device, joined again by its session id without an invitation.
    case rejoin(String)

    /// Whether the user started this party on this device, now or earlier.
    public var isOwn: Bool {
        switch self {
        case .existing:
            false
        case .new, .rejoin:
            true
        }
    }
}

/// Something a running voice visit reports.
public enum PartyVoiceEvent: Equatable, Sendable {
    /// The visit's status changed.
    case status(PartyVoiceStatus)

    /// The visit ended, with the problem that ended it, if any.
    case ended(PartyVoiceProblem?)
}

/// Which channel the microphone goes to while party voice runs on this device.
///
/// Party sends the microphone to the party's voice chat and holds the stream microphone off. Game mutes the
/// microphone in the party's voice chat, while the party is still heard, and sends the stream microphone to the
/// console, so the game's own voice chat hears the user.
public enum VoiceChannel: Equatable, Sendable, CaseIterable {
    /// The party's voice chat hears the user; the console does not.
    case party

    /// The console's game hears the user; the party does not.
    case game

    /// The channel's name in log messages.
    public var name: String {
        switch self {
        case .party:
            "Party"
        case .game:
            "Game"
        }
    }

    /// The channel's name as the user reads it.
    public var title: LocalizedStringResource {
        switch self {
        case .party:
            .partyChannelParty
        case .game:
            .partyChannelGame
        }
    }
}
