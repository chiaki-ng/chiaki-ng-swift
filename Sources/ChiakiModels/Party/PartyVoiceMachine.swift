import Foundation

/// The state machine of the app's party voice chat: microphone permission, joining, in the party, leaving and
/// ending.
///
/// Every asynchronous completion carries the visit id that started it, so a late report from an abandoned
/// visit changes nothing. ``handle(_:)`` returns the commands the caller must carry out.
public struct PartyVoiceMachine: Equatable, Sendable {
    /// Where the voice chat is.
    public enum Phase: Equatable, Sendable {
        /// Not in any party's voice chat.
        case off

        /// Waiting for microphone access before joining a party.
        case requestingPermission(UUID, partyID: String)

        /// The visit is joining or connecting, with its latest status.
        case joining(UUID, partyID: String, PartyVoiceStatus)

        /// The visit is in the voice chat, with its latest status.
        case live(UUID, partyID: String, PartyVoiceStatus)

        /// The visit is leaving.
        case leaving(UUID, partyID: String)

        /// The last visit ended, with the problem that ended it, if any.
        case ended(PartyVoiceProblem?)

        /// The visit id that holds the voice chat, if any.
        public var visit: UUID? {
            switch self {
            case .requestingPermission(let id, _), .joining(let id, _, _), .live(let id, _, _),
                 .leaving(let id, _):
                id
            case .off, .ended:
                nil
            }
        }

        /// The party the voice chat is for, if any.
        public var partyID: String? {
            switch self {
            case .requestingPermission(_, let party), .joining(_, let party, _), .live(_, let party, _),
                 .leaving(_, let party):
                party
            case .off, .ended:
                nil
            }
        }

        /// The latest status of a running visit.
        public var status: PartyVoiceStatus? {
            switch self {
            case .joining(_, _, let status), .live(_, _, let status):
                status
            case .off, .requestingPermission, .leaving, .ended:
                nil
            }
        }
    }

    /// Something that happened to the voice chat.
    public enum Event: Equatable, Sendable {
        /// The user asked to join a party's voice chat; the id names a new visit.
        case join(UUID, partyID: String)

        /// The microphone permission answer for a visit.
        case permission(UUID, granted: Bool)

        /// A visit reported its status.
        case status(UUID, PartyVoiceStatus)

        /// A visit ended.
        case ended(UUID, PartyVoiceProblem?)

        /// The user asked to leave.
        case leave

        /// The user muted or unmuted the microphone.
        case mute(Bool)

        /// The ended notice was seen; return to off.
        case dismiss
    }

    /// Work the caller must carry out after an event.
    public enum Command: Equatable, Sendable {
        /// Ask for microphone access for a visit.
        case requestPermission(UUID)

        /// Start a visit to a party.
        case start(UUID, partyID: String)

        /// Ask a visit to leave.
        case stop(UUID)

        /// Mute or unmute a visit's microphone.
        case setMuted(UUID, Bool)
    }

    /// The current phase.
    public private(set) var phase = Phase.off

    /// Creates a machine.
    ///
    /// - Parameter phase: The starting phase.
    public init(phase: Phase = .off) {
        self.phase = phase
    }

    /// Applies an event.
    ///
    /// - Parameter event: What happened.
    /// - Returns: The commands to carry out, in order.
    public mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case let .join(id, party):
            join(id, party: party)
        case let .permission(id, granted):
            permission(id, granted: granted)
        case let .status(id, status):
            report(id, status)
        case let .ended(id, problem):
            ended(id, problem)
        case .leave:
            leave()
        case .mute(let muted):
            mute(muted)
        case .dismiss:
            dismiss()
        }
    }

    private mutating func join(_ id: UUID, party: String) -> [Command] {
        switch phase {
        case .off, .ended:
            phase = .requestingPermission(id, partyID: party)
            return [.requestPermission(id)]
        case .requestingPermission, .joining, .live, .leaving:
            return []
        }
    }

    private mutating func permission(_ id: UUID, granted: Bool) -> [Command] {
        guard case .requestingPermission(id, let party) = phase else {
            return []
        }
        guard granted else {
            phase = .ended(.microphoneDenied)
            return []
        }
        phase = .joining(id, partyID: party, PartyVoiceStatus(stage: .joining))
        return [.start(id, partyID: party)]
    }

    private mutating func report(_ id: UUID, _ status: PartyVoiceStatus) -> [Command] {
        guard phase.visit == id, phase.status != nil, let party = phase.partyID else {
            return []
        }
        switch status.stage {
        case .joining, .connecting:
            phase = .joining(id, partyID: party, status)
        case .live:
            phase = .live(id, partyID: party, status)
        case .leaving:
            phase = .leaving(id, partyID: party)
        case .left, .failed:
            break
        }
        return []
    }

    private mutating func ended(_ id: UUID, _ problem: PartyVoiceProblem?) -> [Command] {
        guard phase.visit == id else {
            return []
        }
        phase = .ended(problem)
        return []
    }

    private mutating func leave() -> [Command] {
        switch phase {
        case .requestingPermission:
            phase = .off
            return []
        case .joining(let id, let party, _), .live(let id, let party, _):
            phase = .leaving(id, partyID: party)
            return [.stop(id)]
        case .off, .leaving, .ended:
            return []
        }
    }

    private mutating func mute(_ muted: Bool) -> [Command] {
        switch phase {
        case .joining(let id, _, _), .live(let id, _, _):
            return [.setMuted(id, muted)]
        case .off, .requestingPermission, .leaving, .ended:
            return []
        }
    }

    private mutating func dismiss() -> [Command] {
        if case .ended = phase {
            phase = .off
        }
        return []
    }
}
