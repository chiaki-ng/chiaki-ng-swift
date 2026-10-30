import Foundation

/// The state machine of the app's party voice chat: microphone permission, joining an existing party, starting a
/// new one or rejoining the one started last, in the party, leaving and ending.
///
/// The machine remembers the party the user started last, once its visit reports the session id, so it can be
/// rejoined in the same session; a refused rejoin forgets it.
///
/// While a visit joins or is live, the user picks which channel the microphone goes to (``Channel``). Game mutes the
/// microphone in the voice chat, still hearing the party, and keeps the user's own mute to return to when they pick
/// Party again. Each visit starts on Party.
///
/// Every asynchronous completion carries the visit id that started it, so a late report from an abandoned
/// visit changes nothing. ``handle(_:)`` returns the commands the caller must carry out.
public struct PartyVoiceMachine: Equatable, Sendable {
    /// Where the voice chat is.
    public enum Phase: Equatable, Sendable {
        /// Not in any party's voice chat.
        case off

        /// Waiting for microphone access before joining or starting a party.
        case requestingPermission(UUID, party: PartyVoiceParty)

        /// The visit is joining or connecting, with its latest status.
        case joining(UUID, party: PartyVoiceParty, PartyVoiceStatus)

        /// The visit is in the voice chat, with its latest status.
        case live(UUID, party: PartyVoiceParty, PartyVoiceStatus)

        /// The visit is leaving.
        case leaving(UUID, party: PartyVoiceParty)

        /// The last visit ended, with the problem that ended it, if any, and the party it was for.
        case ended(PartyVoiceProblem?, party: PartyVoiceParty)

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

        /// Which party the voice chat is for, if any.
        public var party: PartyVoiceParty? {
            switch self {
            case .requestingPermission(_, let party), .joining(_, let party, _), .live(_, let party, _),
                 .leaving(_, let party):
                party
            case .off, .ended:
                nil
            }
        }

        /// The session id of the party the voice chat is for: the existing party's, or a started party's once
        /// PSN has created it and the visit has reported it.
        public var partyID: String? {
            switch party {
            case .existing(let id), .rejoin(let id):
                id
            case .new:
                status.flatMap { status in
                    status.partyID.isEmpty
                        ? nil
                        : status.partyID
                }
            case nil:
                nil
            }
        }

        /// The party of the running visit, or of the one that ended last.
        public var lastParty: PartyVoiceParty? {
            switch self {
            case .ended(_, let party):
                party
            case .off, .requestingPermission, .joining, .live, .leaving:
                party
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

    /// Which channel the microphone goes to.
    public enum Channel: Equatable, Sendable {
        /// The party hears the user, as the user's own mute allows.
        case party

        /// The game has the microphone, so the voice chat's microphone is held muted; the party is still heard.
        /// The value is the user's own mute, which Mute changes and which returns on Party.
        case game(partyMuted: Bool)
    }

    /// Something that happened to the voice chat.
    public enum Event: Equatable, Sendable {
        /// The user asked to join an existing party's voice chat; the id names a new visit.
        case join(UUID, partyID: String)

        /// The user asked to start a new party and join its voice chat as its first member; the id names a new
        /// visit.
        case startParty(UUID)

        /// The user asked to join the party they started last again, in the same session; the id names a new
        /// visit. Nothing happens when no party was started.
        case rejoin(UUID)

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

        /// The user pressed Mute or Unmute for the microphone: it flips the last state asked for, or the reported
        /// one when nothing is pending, so a quick second press flips it back.
        case toggleMute

        /// The user pressed Mute or Unmute for one member, by account id, for themselves only; it flips like
        /// ``toggleMute``.
        case toggleMemberMute(String)

        /// The user picked which channel the microphone goes to.
        case choose(VoiceChannel)

        /// The ended notice was seen; return to off.
        case dismiss
    }

    /// Work the caller must carry out after an event.
    public enum Command: Equatable, Sendable {
        /// Ask for microphone access for a visit.
        case requestPermission(UUID)

        /// Start a visit to an existing party.
        case start(UUID, partyID: String)

        /// Start a new party and a visit to its voice chat.
        case startParty(UUID)

        /// Ask a visit to leave.
        case stop(UUID)

        /// Mute or unmute a visit's microphone.
        case setMuted(UUID, Bool)

        /// Mute or unmute one member, by account id, in a visit for the user only.
        case setMemberMuted(UUID, member: String, Bool)
    }

    /// The current phase.
    public private(set) var phase = Phase.off

    /// The session id of the party the user started last, offered to rejoin; `nil` before one was started or
    /// after a rejoin was refused.
    public private(set) var startedParty: String?

    /// Which channel the microphone goes to.
    public private(set) var channel = Channel.party

    /// The microphone state last asked for and not yet reported by the running visit.
    private var askedMicrophone: Bool?

    /// Each member's mute last asked for and not yet reported by the running visit, by account id.
    private var askedMembers: [String: Bool] = [:]

    /// Creates a machine.
    ///
    /// - Parameters:
    ///   - phase: The starting phase.
    ///   - startedParty: The party the user started last.
    public init(phase: Phase = .off, startedParty: String? = nil) {
        self.phase = phase
        self.startedParty = startedParty
    }

    /// The channel picked, as a name.
    public var voiceChannel: VoiceChannel {
        switch channel {
        case .party:
            .party
        case .game:
            .game
        }
    }

    /// The channel picked while a visit joins or is live, which the stream microphone follows, or `nil` when no
    /// visit holds the microphone.
    public var streamChannel: VoiceChannel? {
        switch phase {
        case .joining, .live:
            voiceChannel
        case .off, .requestingPermission, .leaving, .ended:
            nil
        }
    }

    /// Whether a home console joining a party takes the voice chat over from this device: true for the party a visit
    /// joins or is live in, so that once the console joins, this device leaves and the voice moves to the console.
    ///
    /// - Parameter partyID: The session id of the party the console joins.
    /// - Returns: Whether this device should leave once the console joined.
    public func handsOver(toConsoleJoining partyID: String) -> Bool {
        streamChannel != nil && phase.partyID == partyID
    }

    /// The user's own mute in the voice chat, the one Mute shows: the reported state on Party, or the one kept
    /// for Party while Game holds the microphone muted.
    public var ownMicrophoneMuted: Bool {
        switch channel {
        case .party:
            phase.status?.microphoneMuted ?? false
        case .game(let partyMuted):
            partyMuted
        }
    }

    /// Applies an event.
    ///
    /// - Parameter event: What happened.
    /// - Returns: The commands to carry out, in order.
    public mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case let .join(id, party):
            ask(id, for: .existing(party))
        case .startParty(let id):
            ask(id, for: .new)
        case .rejoin(let id):
            rejoin(id)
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
        case .toggleMute:
            toggleMute()
        case .toggleMemberMute(let member):
            toggleMemberMute(member)
        case .choose(let picked):
            choose(picked)
        case .dismiss:
            dismiss()
        }
    }

    private mutating func ask(_ id: UUID, for party: PartyVoiceParty) -> [Command] {
        switch phase {
        case .off, .ended:
            phase = .requestingPermission(id, party: party)
            channel = .party
            askedMicrophone = nil
            askedMembers = [:]
            return [.requestPermission(id)]
        case .requestingPermission, .joining, .live, .leaving:
            return []
        }
    }

    private mutating func rejoin(_ id: UUID) -> [Command] {
        guard let startedParty else {
            return []
        }
        return ask(id, for: .rejoin(startedParty))
    }

    private mutating func permission(_ id: UUID, granted: Bool) -> [Command] {
        guard case .requestingPermission(id, let party) = phase else {
            return []
        }
        guard granted else {
            phase = .ended(.microphoneDenied, party: party)
            return []
        }
        phase = .joining(id, party: party, PartyVoiceStatus(stage: .joining))
        switch party {
        case .existing(let partyID), .rejoin(let partyID):
            return [.start(id, partyID: partyID)]
        case .new:
            return [.startParty(id)]
        }
    }

    private mutating func report(_ id: UUID, _ status: PartyVoiceStatus) -> [Command] {
        guard phase.visit == id, phase.status != nil, let party = phase.party else {
            return []
        }
        if party == .new, !status.partyID.isEmpty {
            startedParty = status.partyID
        }
        if askedMicrophone == status.microphoneMuted {
            askedMicrophone = nil
        }
        askedMembers = askedMembers.filter { member, muted in
            status.members.contains { $0.id == member && $0.mutedByYou != muted }
        }
        switch status.stage {
        case .joining, .connecting:
            phase = .joining(id, party: party, status)
        case .live:
            phase = .live(id, party: party, status)
        case .leaving:
            phase = .leaving(id, party: party)
        case .left, .failed:
            break
        }
        return holdForGame()
    }

    /// Keeps the voice chat's microphone muted while Game has the microphone, as when a rejoin reports it
    /// unmuted.
    private mutating func holdForGame() -> [Command] {
        guard case .game = channel, streamChannel != nil, let visit = phase.visit,
              !(askedMicrophone ?? phase.status?.microphoneMuted ?? true) else {
            return []
        }
        askedMicrophone = true
        return [.setMuted(visit, true)]
    }

    private mutating func ended(_ id: UUID, _ problem: PartyVoiceProblem?) -> [Command] {
        guard phase.visit == id, let party = phase.party else {
            return []
        }
        if case .rejoin = party, problem == .joinRefused {
            startedParty = nil
        }
        phase = .ended(problem, party: party)
        channel = .party
        return []
    }

    private mutating func leave() -> [Command] {
        switch phase {
        case .requestingPermission:
            phase = .off
            return []
        case .joining(let id, let party, _), .live(let id, let party, _):
            phase = .leaving(id, party: party)
            return [.stop(id)]
        case .off, .leaving, .ended:
            return []
        }
    }

    private mutating func mute(_ muted: Bool) -> [Command] {
        if case .game = channel {
            channel = .game(partyMuted: muted)
            return []
        }
        switch phase {
        case .joining(let id, _, _), .live(let id, _, _):
            askedMicrophone = muted
            return [.setMuted(id, muted)]
        case .off, .requestingPermission, .leaving, .ended:
            return []
        }
    }

    private mutating func toggleMute() -> [Command] {
        guard let status = phase.status else {
            return []
        }
        if case .game(let partyMuted) = channel {
            return mute(!partyMuted)
        }
        return mute(!(askedMicrophone ?? status.microphoneMuted))
    }

    private mutating func choose(_ picked: VoiceChannel) -> [Command] {
        guard picked != voiceChannel, let status = phase.status, streamChannel != nil else {
            return []
        }
        let muted = askedMicrophone ?? status.microphoneMuted
        switch channel {
        case .party:
            channel = .game(partyMuted: muted)
            return holdForGame()
        case .game(let partyMuted):
            channel = .party
            return muted == partyMuted
                ? []
                : mute(partyMuted)
        }
    }

    private mutating func toggleMemberMute(_ member: String) -> [Command] {
        guard case .live(let id, _, let status) = phase,
              let listed = status.members.first(where: { $0.id == member && !$0.isYou })
        else {
            return []
        }
        let muted = !(askedMembers[member] ?? listed.mutedByYou)
        askedMembers[member] = muted
        return [.setMemberMuted(id, member: member, muted)]
    }

    private mutating func dismiss() -> [Command] {
        if case .ended = phase {
            phase = .off
        }
        return []
    }
}
