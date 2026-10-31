import Foundation

/// The state machine of having a home PS5 join a party or a game session: Remote Play to the console starts
/// first, and the join command goes to the console once that stream plays, so the player can unlock the console
/// in the stream while the command waits.
///
/// The machine follows what the app's stream does (``Stream``). A join asked for while a Remote Play stream to the
/// same console plays is sent at once; otherwise the machine asks for a stream to the console and waits. A stream
/// that ends, fails or goes to another console before it plays drops the waiting join without sending anything.
///
/// Every asynchronous completion carries the operation id that started the join, so a late answer to a replaced
/// join changes nothing. ``handle(_:)`` returns the commands the caller must carry out.
public struct HomeJoinMachine: Equatable, Sendable {
    /// What a home PS5 joins.
    public enum Kind: Equatable, Sendable {
        /// A party, through the party command.
        case party

        /// A game session, through the game join.
        case game
    }

    /// The session a home PS5 is asked to join, and the console.
    public struct Target: Equatable, Sendable {
        /// The party's or game session's id.
        public let session: String

        /// Whether the session is a party or a game.
        public let kind: Kind

        /// The console that joins.
        public let console: HardwareID

        /// Describes a join.
        ///
        /// - Parameters:
        ///   - session: The party's or game session's id.
        ///   - kind: Whether the session is a party or a game.
        ///   - console: The console that joins.
        public init(session: String, kind: Kind, console: HardwareID) {
            self.session = session
            self.kind = kind
            self.console = console
        }

        /// A party join.
        ///
        /// - Parameters:
        ///   - session: The party's session id.
        ///   - console: The console that joins.
        /// - Returns: The target.
        public static func party(_ session: String, on console: HardwareID) -> Self {
            Self(session: session, kind: .party, console: console)
        }

        /// A game session join.
        ///
        /// - Parameters:
        ///   - session: The game session's id.
        ///   - console: The console that joins.
        /// - Returns: The target.
        public static func game(_ session: String, on console: HardwareID) -> Self {
            Self(session: session, kind: .game, console: console)
        }
    }

    /// What the app's stream is doing, as a join sees it.
    public enum Stream: Equatable, Sendable {
        /// No stream runs, or the last one failed.
        case idle

        /// A stream is starting: Remote Play to the PS5 with this hardware id, or `nil` for a cloud, guest or PS4
        /// stream or a console whose id is unknown.
        case connecting(HardwareID?)

        /// A stream plays: Remote Play to the PS5 with this hardware id, or `nil` for a cloud, guest or PS4 stream
        /// or a console whose id is unknown.
        case playing(HardwareID?)

        /// A stream is closing.
        case closing
    }

    /// Where the join stands.
    public enum Phase: Equatable, Sendable {
        /// No join has been asked for.
        case idle

        /// The operation with this id waits for Remote Play to the target's console to play.
        case awaitingStream(Target, operation: UUID)

        /// The operation with this id sent the join command to the target's console and waits for its answer.
        case sending(Target, operation: UUID)

        /// The console reported that it joined the session.
        case joined(Target)

        /// The console could not join the session.
        case failed(Target, CloudInvitationFailure)

        /// The join the phase is about, or `nil` when idle.
        public var target: Target? {
            switch self {
            case .idle:
                nil
            case .awaitingStream(let target, _), .sending(let target, _), .joined(let target),
                 .failed(let target, _):
                target
            }
        }

        /// Whether the join waits for the stream or for the console's answer.
        public var isPending: Bool {
            switch self {
            case .awaitingStream, .sending:
                true
            case .idle, .joined, .failed:
                false
            }
        }
    }

    /// Something that happened to the join.
    public enum Event: Equatable, Sendable {
        /// The player asked a home PS5 to join a session; the id names a new operation.
        case join(Target, operation: UUID)

        /// The app would not start the stream the operation with this id asked for.
        case streamRefused(UUID)

        /// The app's stream changed.
        case streamChanged(Stream)

        /// The console answered the join command of the operation with this id, with why it failed or `nil`.
        case finished(UUID, CloudInvitationFailure?)

        /// The account changed, so any join is forgotten.
        case reset
    }

    /// Work the caller must carry out after an event.
    public enum Command: Equatable, Sendable {
        /// Start Remote Play to the console for the operation with this id, as Play on would.
        case startStream(UUID, console: HardwareID)

        /// Send the join command for the operation with this id.
        case send(UUID, Target)

        /// Cancel the join command in flight.
        case cancel

        /// Tell the player how the join ended, with why it failed or `nil`.
        case report(Target, CloudInvitationFailure?)
    }

    /// Where the join stands.
    public private(set) var phase = Phase.idle

    /// What the app's stream is doing, as last reported.
    public private(set) var stream = Stream.idle

    /// Creates a machine.
    ///
    /// - Parameters:
    ///   - phase: The starting phase.
    ///   - stream: What the app's stream is doing.
    public init(phase: Phase = .idle, stream: Stream = .idle) {
        self.phase = phase
        self.stream = stream
    }

    /// Applies an event.
    ///
    /// - Parameter event: What happened.
    /// - Returns: The commands to carry out, in order.
    public mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case let .join(target, operation):
            join(target, operation: operation)
        case .streamRefused(let operation):
            refused(operation)
        case .streamChanged(let stream):
            streamChanged(to: stream)
        case let .finished(operation, failure):
            finished(operation, failure)
        case .reset:
            reset()
        }
    }

    private mutating func join(_ target: Target, operation: UUID) -> [Command] {
        if phase.isPending, phase.target == target {
            return []
        }
        let replaced: [Command] = if case .sending = phase {
            [.cancel]
        } else {
            []
        }
        switch stream {
        case .playing(target.console):
            phase = .sending(target, operation: operation)
            return replaced + [.send(operation, target)]
        case .connecting(target.console):
            phase = .awaitingStream(target, operation: operation)
            return replaced
        case .idle, .connecting, .playing, .closing:
            phase = .awaitingStream(target, operation: operation)
            return replaced + [.startStream(operation, console: target.console)]
        }
    }

    private mutating func refused(_ operation: UUID) -> [Command] {
        guard case .awaitingStream(_, operation) = phase else {
            return []
        }
        phase = .idle
        return []
    }

    private mutating func streamChanged(to stream: Stream) -> [Command] {
        self.stream = stream
        guard case let .awaitingStream(target, operation) = phase else {
            return []
        }
        switch stream {
        case .playing(target.console):
            phase = .sending(target, operation: operation)
            return [.send(operation, target)]
        case .connecting(target.console):
            return []
        case .idle, .connecting, .playing, .closing:
            phase = .idle
            return []
        }
    }

    private mutating func finished(_ operation: UUID, _ failure: CloudInvitationFailure?) -> [Command] {
        guard case .sending(let target, operation) = phase else {
            return []
        }
        guard let failure else {
            phase = .joined(target)
            return [.report(target, nil)]
        }
        phase = .failed(target, failure)
        return [.report(target, failure)]
    }

    private mutating func reset() -> [Command] {
        let wasSending: Bool = if case .sending = phase {
            true
        } else {
            false
        }
        phase = .idle
        return wasSending
            ? [.cancel]
            : []
    }
}
