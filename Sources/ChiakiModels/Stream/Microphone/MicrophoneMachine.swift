import Foundation

/// The stream microphone's state machine: permission, connection, live and muted, and failure, and what party voice
/// on this device asks of it.
///
/// While party voice runs, its channel claims the microphone (``Claim``). Party holds the stream microphone silent and
/// Game turns it on, and either keeps the user's own choice, which presses change while Party holds the microphone and
/// which returns when party voice ends. The saved start setting is only read, never written.
///
/// Every asynchronous completion carries the capture id that started it, so a late answer for an abandoned
/// attempt changes nothing. ``handle(_:)`` returns the commands the caller must carry out.
public struct MicrophoneMachine: Equatable, Sendable {
    /// Where the microphone is.
    public enum Phase: Equatable, Sendable {
        /// Off.
        case off

        /// Waiting for the user to grant microphone access for the capture id.
        case requestingPermission(UUID)

        /// The user refused microphone access.
        case denied

        /// Capture is starting for the id.
        case connecting(UUID)

        /// Capture is running for the id, muted or not.
        case live(UUID, muted: Bool)

        /// The microphone stopped for the reason given.
        case failed(MicrophoneFailure)

        /// The capture id that holds the input device, if any.
        public var capture: UUID? {
            switch self {
            case .connecting(let id), .live(let id, _):
                id
            case .off, .requestingPermission, .denied, .failed:
                nil
            }
        }

        /// Whether audio is being sent to the console.
        public var transmitting: Bool {
            if case .live(_, muted: false) = self {
                return true
            }
            return false
        }
    }

    /// What the user wants the microphone to do, kept while party voice claims it.
    public enum Choice: Equatable, Sendable {
        /// Off.
        case off

        /// On and sending.
        case unmuted

        /// On and muted.
        case muted

        /// The choice one press of the microphone button makes from this one: off and muted unmute, unmuted
        /// mutes.
        var pressed: Self {
            switch self {
            case .off, .muted:
                .unmuted
            case .unmuted:
                .muted
            }
        }
    }

    /// What party voice on this device asks of the microphone.
    public enum Claim: Equatable, Sendable {
        /// No party voice: the microphone follows the user.
        case none

        /// Party voice has the microphone, so nothing reaches the console. Presses change the user's own choice,
        /// which returns when the claim ends.
        case party(own: Choice)

        /// The game has the microphone: it is on, and presses mute and unmute it as usual. The user's own choice
        /// from before returns when the claim ends, as the last press changed it.
        case game(own: Choice)
    }

    /// Something that happened to the microphone.
    public enum Event: Equatable, Sendable {
        /// The user pressed the microphone button; the id names a new attempt.
        case toggle(UUID)

        /// The start setting for the running stream was read; the id names a new attempt.
        case preference(Bool, UUID)

        /// Party voice chose a channel, or `nil` when it ended. The id names a new attempt when a stream can take
        /// the microphone, or is `nil` when none can.
        case claim(VoiceChannel?, UUID?)

        /// The stream reconnected, so a running capture starts again; the id names a new attempt.
        case restart(UUID)

        /// The permission answer for an attempt.
        case permission(UUID, granted: Bool)

        /// Capture started for an attempt.
        case connected(UUID)

        /// Capture failed for an attempt.
        case failed(UUID, MicrophoneFailure)

        /// A mute change was applied, or failed, for an attempt.
        case muteApplied(UUID, muted: Bool, failure: MicrophoneFailure?)

        /// The stream ended; everything stops.
        case reset
    }

    /// Work the caller must carry out after an event.
    public enum Command: Equatable, Sendable {
        /// Ask for microphone access for an attempt.
        case requestPermission(UUID)

        /// Start capture for an attempt.
        case startCapture(UUID)

        /// Stop capture for an attempt.
        case stopCapture(UUID)

        /// Mute or unmute an attempt's capture.
        case setMuted(UUID, Bool)
    }

    /// The current phase, which is always what the capture does, claimed or not.
    public private(set) var phase = Phase.off

    /// What party voice asks of the microphone.
    public private(set) var claim = Claim.none

    /// Creates a machine.
    ///
    /// - Parameters:
    ///   - phase: The starting phase.
    ///   - claim: What party voice asks of the microphone.
    public init(phase: Phase = .off, claim: Claim = .none) {
        self.phase = phase
        self.claim = claim
    }

    /// The user's own choice: the one a claim keeps, or what the microphone does when nothing claims it.
    public var own: Choice {
        switch claim {
        case .party(let own), .game(let own):
            own
        case .none:
            Self.choice(phase)
        }
    }

    /// Whether audio is being sent to the console.
    public var transmitting: Bool {
        phase.transmitting
    }

    /// Applies an event.
    ///
    /// - Parameter event: What happened.
    /// - Returns: The commands to carry out, in order.
    public mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case .toggle(let id):
            toggle(id)
        case let .preference(enabled, id):
            preference(enabled, id)
        case let .claim(channel, attempt):
            claimed(channel, attempt)
        case .restart(let id):
            restart(id)
        case let .permission(id, granted):
            permission(id, granted: granted)
        case .connected(let id):
            connected(id)
        case let .failed(id, failure):
            failed(id, failure)
        case let .muteApplied(id, muted, failure):
            muteApplied(id, muted: muted, failure: failure)
        case .reset:
            reset()
        }
    }

    private mutating func toggle(_ id: UUID) -> [Command] {
        switch claim {
        case .party(let own):
            claim = .party(own: own.pressed)
            return []
        case .game:
            let commands = press(id)
            claim = .game(own: Self.choice(phase))
            return commands
        case .none:
            return press(id)
        }
    }

    private mutating func press(_ id: UUID) -> [Command] {
        switch phase {
        case .off, .denied, .failed:
            phase = .requestingPermission(id)
            return [.requestPermission(id)]
        case .requestingPermission:
            phase = .off
            return []
        case .connecting(let current):
            phase = .off
            return [.stopCapture(current)]
        case let .live(current, muted):
            phase = .live(current, muted: !muted)
            return [.setMuted(current, !muted)]
        }
    }

    private mutating func permission(_ id: UUID, granted: Bool) -> [Command] {
        guard phase == .requestingPermission(id) else {
            return []
        }
        guard granted else {
            phase = .denied
            return []
        }
        phase = .connecting(id)
        return [.startCapture(id)]
    }

    private mutating func connected(_ id: UUID) -> [Command] {
        guard phase == .connecting(id) else {
            return []
        }
        phase = .live(id, muted: false)
        return []
    }

    private mutating func failed(_ id: UUID, _ failure: MicrophoneFailure) -> [Command] {
        guard capturing(id) else {
            return []
        }
        phase = .failed(failure)
        return [.stopCapture(id)]
    }

    private mutating func muteApplied(_ id: UUID, muted: Bool, failure: MicrophoneFailure?) -> [Command] {
        guard let failure, phase == .live(id, muted: muted) else {
            return []
        }
        phase = .failed(failure)
        return [.stopCapture(id)]
    }

    private mutating func preference(_ enabled: Bool, _ id: UUID) -> [Command] {
        let wanted: Choice = enabled
            ? .unmuted
            : .off
        switch claim {
        case .none:
            guard enabled, phase == .off else {
                return []
            }
            return toggle(id)
        case .party(let own):
            claim = .party(own: own == .off
                ? wanted
                : own)
            return []
        case .game(let own):
            claim = .game(own: own == .off
                ? wanted
                : own)
            return phase == .off
                ? apply(.unmuted, attempt: id)
                : []
        }
    }

    private mutating func claimed(_ channel: VoiceChannel?, _ attempt: UUID?) -> [Command] {
        let kept = own
        switch channel {
        case nil:
            claim = .none
            return apply(kept, attempt: attempt)
        case .party:
            claim = .party(own: kept)
            return silence()
        case .game:
            if case .game = claim {
                return []
            }
            claim = .game(own: kept)
            return apply(.unmuted, attempt: attempt)
        }
    }

    private mutating func restart(_ id: UUID) -> [Command] {
        guard let current = phase.capture else {
            return []
        }
        if case .party = claim {
            phase = .off
            return [.stopCapture(current)]
        }
        phase = .requestingPermission(id)
        return [.stopCapture(current), .requestPermission(id)]
    }

    /// Brings the capture to a choice: stops it for off, mutes it for muted, and unmutes or starts it for unmuted.
    /// Muted stops a capture that is still starting, as starting unmutes the console microphone, and leaves a
    /// stopped one off; neither sends anything.
    ///
    /// - Parameters:
    ///   - choice: The choice to bring the capture to.
    ///   - attempt: The id of a new attempt when a stream can take the microphone, or `nil` when none can.
    /// - Returns: The commands to carry out.
    private mutating func apply(_ choice: Choice, attempt: UUID?) -> [Command] {
        switch (choice, phase) {
        case (.off, .connecting(let id)), (.off, .live(let id, _)):
            phase = .off
            return [.stopCapture(id)]
        case (.off, .requestingPermission):
            phase = .off
            return []
        case (.unmuted, .live(let id, muted: true)):
            phase = .live(id, muted: false)
            return [.setMuted(id, false)]
        case (.unmuted, .off), (.unmuted, .denied), (.unmuted, .failed):
            guard let attempt else {
                return []
            }
            phase = .requestingPermission(attempt)
            return [.requestPermission(attempt)]
        case (.muted, .live(let id, muted: false)):
            phase = .live(id, muted: true)
            return [.setMuted(id, true)]
        case (.muted, .connecting(let id)):
            phase = .off
            return [.stopCapture(id)]
        case (.muted, .requestingPermission):
            phase = .off
            return []
        default:
            return []
        }
    }

    /// Keeps anything from reaching the console: mutes a live capture and stops one that is still starting, as
    /// starting unmutes the console microphone.
    private mutating func silence() -> [Command] {
        switch phase {
        case .live(let id, muted: false):
            phase = .live(id, muted: true)
            return [.setMuted(id, true)]
        case .connecting(let id):
            phase = .off
            return [.stopCapture(id)]
        case .requestingPermission:
            phase = .off
            return []
        case .off, .denied, .failed, .live:
            return []
        }
    }

    private static func choice(_ phase: Phase) -> Choice {
        switch phase {
        case .off, .denied, .failed:
            .off
        case .requestingPermission, .connecting, .live(_, muted: false):
            .unmuted
        case .live(_, muted: true):
            .muted
        }
    }

    private mutating func reset() -> [Command] {
        switch claim {
        case .none:
            break
        case .party:
            claim = .party(own: .off)
        case .game:
            claim = .game(own: .off)
        }
        let active = phase.capture
        phase = .off
        return active.map {
            [.stopCapture($0)]
        } ?? []
    }

    private func capturing(_ id: UUID) -> Bool {
        phase.capture == id
    }
}

/// Why the stream microphone stopped or could not start.
public enum MicrophoneFailure: Equatable, Sendable {
    /// No stream is running to send audio to.
    case streamUnavailable

    /// The input device could not be opened, with the explanation shown to the user.
    case captureUnavailable(LocalizedStringResource)

    /// The console refused microphone audio.
    case consoleRejected

    /// Capture stopped unexpectedly, with the explanation shown to the user.
    case interrupted(LocalizedStringResource)

    /// No microphone input exists.
    public static let noInput = MicrophoneFailure.captureUnavailable(.streamMicrophoneNoInput)

    /// The audio encoder for the microphone could not be created.
    public static let encoderFailed = MicrophoneFailure.captureUnavailable(.streamMicrophoneEncoderFailed)

    /// The console never answered the request to open the microphone.
    public static let noAnswer = MicrophoneFailure.interrupted(.streamMicrophoneNoAnswer)

    /// The input device changed or went away while capturing.
    public static let inputChanged = MicrophoneFailure.interrupted(.streamMicrophoneInputChanged)

    /// The capture engine could not start.
    ///
    /// - Parameter reason: The system's reason, in its own words.
    /// - Returns: The failure.
    public static func startFailed(_ reason: String) -> MicrophoneFailure {
        .captureUnavailable(.streamMicrophoneStartFailed(reason: reason))
    }

    /// The capture engine stopped and could not restart.
    ///
    /// - Parameter reason: The system's reason, in its own words.
    /// - Returns: The failure.
    public static func stopped(_ reason: String) -> MicrophoneFailure {
        .interrupted(.streamMicrophoneStopped(reason: reason))
    }
}

/// How captured microphone audio is processed before it is sent.
public enum MicrophoneProcessing: Equatable, Sendable {
    /// Voice processing with echo cancellation and noise suppression.
    case voice

    /// The input unprocessed.
    case raw
}

/// A progress event from a microphone capture operation.
public enum MicrophoneCaptureEvent: Equatable, Sendable {
    /// Capture is running and audio is reaching the stream.
    case started
    /// Capture could not start or stopped with the given failure.
    case failed(MicrophoneFailure)
}
