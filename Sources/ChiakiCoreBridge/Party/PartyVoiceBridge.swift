import ChiakiBridge
import ChiakiModels
import CxxStdlib
import Foundation

/// Joins a party's voice chat through the open core and carries its audio.
///
/// A visit runs on a core thread for as long as its event stream is read; cancelling the stream leaves the
/// party. Microphone blocks, mute changes and leaving reach the running visit by its handle.
public struct PartyVoiceBridge: Sendable {
    /// Samples in one block of microphone or playback audio (20 ms at 48 kHz, mono).
    public static let samplesPerFrame = 960

    /// Sample rate of microphone and playback audio, in hertz.
    public static let sampleRate = 48000.0

    /// Creates a bridge over the process's open core.
    public init() {}

    /// Whether this build and this core can join voice chat.
    public var available: Bool {
        chiaki_bridge.PartyVoiceBridge.available()
    }

    /// Visits a party's voice chat.
    ///
    /// - Parameters:
    ///   - account: The signed-in account.
    ///   - partyID: The party's session id.
    ///   - bridgeOnly: Whether to connect through PlayStation Network's voice server only, never directly to other
    ///     members, so they never learn this device's IP address.
    ///   - handle: The id later calls name the visit by.
    ///   - playback: Receives each 20 ms block of the party's mixed voices, on a core thread.
    /// - Returns: The visit's status changes, ending with `ChiakiModels/PartyVoiceEvent/ended(_:)`.
    public func visit(
        account: AccountID,
        partyID: String,
        bridgeOnly: Bool = false,
        handle: UInt64,
        playback: @escaping @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) -> AsyncStream<PartyVoiceEvent> {
        run(.join(partyID), account: account, bridgeOnly: bridgeOnly, handle: handle, playback: playback)
    }

    /// Starts a new invite-only party with the account as its first member, and visits its voice chat.
    ///
    /// The statuses name the new party once PSN has created it.
    ///
    /// - Parameters:
    ///   - account: The signed-in account.
    ///   - bridgeOnly: Whether to connect through PlayStation Network's voice server only, never directly to other
    ///     members.
    ///   - handle: The id later calls name the visit by.
    ///   - playback: Receives each 20 ms block of the party's mixed voices, on a core thread.
    /// - Returns: The visit's status changes, ending with `ChiakiModels/PartyVoiceEvent/ended(_:)`.
    public func startParty(
        account: AccountID,
        bridgeOnly: Bool = false,
        handle: UInt64,
        playback: @escaping @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) -> AsyncStream<PartyVoiceEvent> {
        run(.start, account: account, bridgeOnly: bridgeOnly, handle: handle, playback: playback)
    }

    /// Runs a visit on a core thread for as long as its stream is read.
    ///
    /// - Parameters:
    ///   - entry: How the visit becomes a member of its party.
    ///   - account: The signed-in account.
    ///   - bridgeOnly: Whether to connect through the voice server only.
    ///   - handle: The id later calls name the visit by.
    ///   - playback: Receives the party's mixed voices.
    /// - Returns: The visit's status changes.
    private func run(
        _ entry: Entry,
        account: AccountID,
        bridgeOnly: Bool,
        handle: UInt64,
        playback: @escaping @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) -> AsyncStream<PartyVoiceEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
            let task = Task {
                let relay = Relay(continuation, playback: playback)
                let outcome = await CoreCancellation.run(qos: .userInitiated) { request in
                    withExtendedLifetime(relay) {
                        let context = Unmanaged.passUnretained(relay).toOpaque()
                        switch entry {
                        case .join(let partyID):
                            return chiaki_bridge.PartyVoiceBridge.run(
                                request,
                                UsersBridge.vector(account),
                                std.string(partyID),
                                bridgeOnly,
                                handle,
                                relayStatus,
                                relayPlayback,
                                context
                            )
                        case .start:
                            return chiaki_bridge.PartyVoiceBridge.start_party(
                                request,
                                UsersBridge.vector(account),
                                bridgeOnly,
                                handle,
                                relayStatus,
                                relayPlayback,
                                context
                            )
                        }
                    }
                }
                continuation.yield(.ended(Self.problem(of: outcome)))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Asks a running visit to leave.
    ///
    /// - Parameter handle: The visit's handle.
    public func leave(handle: UInt64) {
        chiaki_bridge.PartyVoiceBridge.leave(handle)
    }

    /// Mutes or unmutes a visit's microphone, at once when it runs, otherwise as soon as its core visit starts.
    ///
    /// - Parameters:
    ///   - handle: The visit's handle.
    ///   - muted: Whether to mute.
    public func setMuted(handle: UInt64, muted: Bool) {
        chiaki_bridge.PartyVoiceBridge.set_microphone_muted(handle, muted)
    }

    /// Mutes or unmutes one member of a running visit for the user only.
    ///
    /// - Parameters:
    ///   - handle: The visit's handle.
    ///   - member: The member's account id in decimal.
    ///   - muted: Whether to mute them.
    public func setMemberMuted(handle: UInt64, member: String, muted: Bool) {
        chiaki_bridge.PartyVoiceBridge.set_member_muted(handle, std.string(member), muted)
    }

    /// Hands a running visit one block of microphone audio.
    ///
    /// - Parameters:
    ///   - handle: The visit's handle.
    ///   - samples: ``samplesPerFrame`` mono samples at ``sampleRate``.
    /// - Returns: Whether the block was queued to be sent.
    public func sendMicrophone(handle: UInt64, samples: UnsafeBufferPointer<Int16>) -> Bool {
        guard let base = samples.baseAddress else {
            return false
        }
        return chiaki_bridge.PartyVoiceBridge.send_microphone(handle, base, samples.count)
    }

    /// The model status of the bridge's facts.
    ///
    /// - Parameter facts: The bridge's facts.
    /// - Returns: The status.
    static func status(of facts: chiaki_bridge.VoiceStatusFacts) -> PartyVoiceStatus {
        PartyVoiceStatus(
            stage: stage(of: facts.stage),
            problem: facts.problem.value.map(problem(of:)),
            members: facts.members.map { member in
                PartyVoiceMember(
                    id: String(member.account_id),
                    onlineID: String(member.online_id),
                    isYou: member.you,
                    heard: member.heard,
                    talking: member.talking,
                    muted: member.muted,
                    mutedByYou: member.muted_by_you,
                    mutedYou: member.muted_you
                )
            },
            microphoneMuted: facts.microphone_muted,
            partyID: String(facts.party_id)
        )
    }

    /// The model stage of a core stage.
    ///
    /// - Parameter stage: The core's stage.
    /// - Returns: The stage.
    static func stage(of stage: libchiaking.party.VoiceChatStage) -> PartyVoiceStage {
        switch stage {
        case .joining:
            .joining
        case .connecting:
            .connecting
        case .live:
            .live
        case .leaving:
            .leaving
        case .left:
            .left
        case .failed:
            .failed
        }
    }

    /// The model problem of a core problem.
    ///
    /// - Parameter problem: The core's problem.
    /// - Returns: The problem.
    static func problem(of problem: libchiaking.party.VoiceChatProblem) -> PartyVoiceProblem {
        switch problem {
        case .join_refused:
            .joinRefused
        case .start_refused:
            .startRefused
        case .party_unreadable:
            .partyUnreadable
        case .bridge_refused:
            .bridgeRefused
        case .connection_failed:
            .connectionFailed
        case .connection_lost:
            .connectionLost
        case .timeout:
            .timeout
        case .party_ended:
            .partyEnded
        case .removed:
            .removed
        case .leave_incomplete:
            .leaveIncomplete
        }
    }

    /// The problem a finished visit ended with, if any.
    ///
    /// - Parameter outcome: The bridge's outcome.
    /// - Returns: The problem, or `nil` for a visit that left as asked.
    static func problem(of outcome: chiaki_bridge.VoiceChatOutcome) -> PartyVoiceProblem? {
        if outcome.closed {
            return .unavailable
        }
        if let refusal = outcome.refusal.value {
            switch refusal {
            case .unavailable, .internal:
                return .unavailable
            case .signed_out:
                return .signedOut
            case .invalid_party:
                return .joinRefused
            }
        }
        guard let last = outcome.last.value else {
            return .unavailable
        }
        return last.problem.value.map(problem(of:))
    }
}

/// How a visit becomes a member of its party.
private enum Entry {
    /// Joins the party with this session id.
    case join(String)

    /// Starts a new party.
    case start
}

/// Hands a visit's status to the relay its context names.
///
/// - Parameters:
///   - facts: The status.
///   - context: The relay, unretained.
private func relayStatus(
    _ facts: UnsafePointer<chiaki_bridge.VoiceStatusFacts>?,
    _ context: UnsafeMutableRawPointer?
) {
    guard let facts, let context else {
        return
    }
    Unmanaged<Relay>.fromOpaque(context).takeUnretainedValue().continuation
        .yield(.status(PartyVoiceBridge.status(of: facts.pointee)))
}

/// Hands a block of the party's voices to the relay its context names.
///
/// - Parameters:
///   - samples: The samples.
///   - count: How many there are.
///   - context: The relay, unretained.
private func relayPlayback(
    _ samples: UnsafePointer<Int16>?,
    _ count: Int,
    _ context: UnsafeMutableRawPointer?
) {
    guard let samples, let context else {
        return
    }
    Unmanaged<Relay>.fromOpaque(context).takeUnretainedValue()
        .playback(UnsafeBufferPointer(start: samples, count: count))
}

/// Forwards a running visit's reports to its stream and its playback.
private final class Relay: @unchecked Sendable {
    let continuation: AsyncStream<PartyVoiceEvent>.Continuation
    let playback: @Sendable (UnsafeBufferPointer<Int16>) -> Void

    init(
        _ continuation: AsyncStream<PartyVoiceEvent>.Continuation,
        playback: @escaping @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) {
        self.continuation = continuation
        self.playback = playback
    }
}
