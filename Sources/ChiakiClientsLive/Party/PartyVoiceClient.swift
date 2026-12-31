import ChiakiClients
import ChiakiCoreBridge
import ChiakiDiagnostics
import ChiakiModels
import Dependencies
import Foundation

extension PartyVoiceClient {
    /// The client over the core and this device's audio, finding each profile's PSN account in the app's
    /// accounts. Each visit reads the saved `ChiakiModels/PartyVoiceSettings` as it starts, and keeps to
    /// PlayStation Network's voice server when they hide the IP address or cannot be read.
    ///
    /// - Parameter accounts: The app's account service.
    /// - Returns: The live client.
    public static func live(_ accounts: AccountService) -> Self {
        let bridge = PartyVoiceBridge()
        let visits = PartyVoiceVisits()
        return Self(
            available: {
                bridge.available
            },
            requestMicrophone: {
                await PartyVoiceAudio.requestPermission()
            },
            start: { visit, profile, partyID in
                run(visit, profile: profile, accounts: accounts,
                    visits: visits) { account, settings, handle, audio in
                        bridge.visit(
                            account: account,
                            partyID: partyID,
                            bridgeOnly: settings.hidesIPAddress,
                            handle: handle
                        ) { samples in
                            audio.play(samples)
                        }
                    }
            },
            startParty: { visit, profile in
                run(visit, profile: profile, accounts: accounts,
                    visits: visits) { account, settings, handle, audio in
                        bridge.startParty(
                            account: account,
                            bridgeOnly: settings.hidesIPAddress,
                            handle: handle
                        ) { samples in
                            audio.play(samples)
                        }
                    }
            },
            leave: { visit in
                if let handle = visits.leave(visit) {
                    bridge.leave(handle: handle)
                }
            },
            setMuted: { visit, muted in
                visits.setMuted(visit, muted) { handle, muted in
                    bridge.setMuted(handle: handle, muted: muted)
                }
            },
            setMemberMuted: { visit, member, muted in
                if let handle = visits.handle(of: visit) {
                    bridge.setMemberMuted(handle: handle, member: member, muted: muted)
                }
            },
            leaveAll: { limit in
                for handle in visits.quit() {
                    bridge.leave(handle: handle)
                }
                return await visits.settle(within: limit)
            }
        )
    }
}

/// Runs one visit: finds the profile's account, reads the party voice settings, waits for an earlier visit that
/// is still leaving, such as one of the account used before a switch, opens the audio and a handle, starts the
/// visit through `open`, starts the microphone once the visit is live, and stops the audio when the visit ends.
///
/// Waiting keeps to one voice-processed audio engine at a time, since a second one beside it can fail to open
/// the microphone or take it from the first.
///
/// Cancelling the returned stream asks the visit to leave rather than cancelling it, so the handle stays in
/// `visits` until the core visit has left its party, and quitting meanwhile still waits for it.
///
/// - Parameters:
///   - visit: The app's visit id.
///   - profile: The profile the visit runs as.
///   - accounts: The app's account service.
///   - visits: The running visits' handles.
///   - open: Starts the core visit for the account, the settings, the handle and the audio.
/// - Returns: The visit's events, ending with `ChiakiModels/PartyVoiceEvent/ended(_:)`.
private func run(
    _ visit: UUID,
    profile: ProfileID,
    accounts: AccountService,
    visits: PartyVoiceVisits,
    open: @escaping @Sendable (AccountID, PartyVoiceSettings, UInt64, PartyVoiceAudio)
        -> AsyncStream<PartyVoiceEvent>
) -> AsyncStream<PartyVoiceEvent> {
    let bridge = PartyVoiceBridge()
    return AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
        Task {
            guard let account = try? await accounts.accountID(of: profile.uuid) else {
                continuation.yield(.ended(.signedOut))
                continuation.finish()
                return
            }
            let settings = await partyVoiceSettings()
            _ = await visits.settle(within: PartyVoiceVisits.leaveWait)
            guard let audio = PartyVoiceAudio() else {
                continuation.yield(.ended(.unavailable))
                continuation.finish()
                return
            }
            guard let handle = visits.open(visit, mute: { handle, muted in
                bridge.setMuted(handle: handle, muted: muted)
            }) else {
                continuation.yield(.ended(nil))
                continuation.finish()
                return
            }
            let events = open(account, settings, handle, audio)
            var audioStarted = false
            var audioRetry: Task<Void, Never>?
            for await event in events {
                if case .status(let status) = event, status.stage == .live, !audioStarted,
                   audioRetry == nil {
                    audioRetry = Task {
                        for _ in 0 ..< 10 {
                            if Task.isCancelled {
                                return
                            }
                            if audio.start(send: { samples in
                                _ = bridge.sendMicrophone(handle: handle, samples: samples)
                            }) {
                                return
                            }
                            try? await Task.sleep(for: .milliseconds(500))
                        }
                        // Given up: the session is no longer held as a call for audio that never started
                        audio.stop()
                    }
                    audioStarted = true
                }
                continuation.yield(event)
            }
            audioRetry?.cancel()
            await audioRetry?.value
            audio.stop()
            visits.close(visit)
            continuation.finish()
        }
        continuation.onTermination = { termination in
            guard case .cancelled = termination else {
                return
            }
            if let handle = visits.leave(visit) {
                bridge.leave(handle: handle)
            }
        }
    }
}

/// The saved party voice settings, or settings that hide the IP address when they cannot be read, so a storage
/// failure never shows the address of someone who chose to hide it.
///
/// - Returns: The settings to start a visit with.
private func partyVoiceSettings() async -> PartyVoiceSettings {
    @Dependency(\.settings) var settings
    do {
        return try await settings.load(PartyVoiceSettings.self)
    } catch {
        @Dependency(\.logger) var logger
        await logger.log(.diagnostic(
            .app, .warning,
            "Saved party voice settings could not be loaded (\(LogFormat.error(error))); the voice chat connects "
                + "through the voice server only"
        ))
        return PartyVoiceSettings(hidesIPAddress: true)
    }
}

/// The running visits' core handles, by the app's visit id.
final class PartyVoiceVisits: @unchecked Sendable {
    private let lock = NSLock()
    private var next: UInt64 = 0
    private var handles: [UUID: UInt64] = [:]
    private var leaving: Set<UUID> = []
    private var muting: [UUID: Bool] = [:]
    private var quitting = false

    /// The longest a visit asked to leave takes to end: the core's wait for its party to confirm, with time to
    /// stop its audio.
    static let leaveWait = Duration.seconds(8)

    /// Gives a visit a new handle, unless it was asked to leave before it started or the app is quitting, and
    /// passes on the microphone mute asked for before it had one.
    ///
    /// - Parameters:
    ///   - visit: The app's visit id.
    ///   - mute: Tells the core of a mute asked for before the handle existed; called with the lock held, so a
    ///     later ``setMuted(_:_:apply:)`` comes after it.
    /// - Returns: The handle, or `nil` when the visit already left or the app is quitting.
    func open(_ visit: UUID, mute: (UInt64, Bool) -> Void) -> UInt64? {
        lock.lock()
        defer {
            lock.unlock()
        }
        let muted = muting.removeValue(forKey: visit)
        guard leaving.remove(visit) == nil, !quitting else {
            return nil
        }
        next &+= 1
        handles[visit] = next
        if let muted {
            mute(next, muted)
        }
        return next
    }

    /// Mutes or unmutes a visit's microphone: at once through its handle, otherwise once ``open(_:mute:)`` gives
    /// it one, so a mute asked for while the visit starts is not lost.
    ///
    /// - Parameters:
    ///   - visit: The app's visit id.
    ///   - muted: Whether to mute.
    ///   - apply: Tells the core; called with the lock held, so the core hears the mutes in the order asked.
    func setMuted(_ visit: UUID, _ muted: Bool, apply: (UInt64, Bool) -> Void) {
        lock.lock()
        defer {
            lock.unlock()
        }
        guard let handle = handles[visit] else {
            muting[visit] = muted
            return
        }
        apply(handle, muted)
    }

    /// Asks a visit to leave: the handle to tell the core when it runs, otherwise remembers the request for
    /// ``open(_:mute:)``.
    ///
    /// - Parameter visit: The app's visit id.
    /// - Returns: The running visit's handle, or `nil` when it has not started.
    func leave(_ visit: UUID) -> UInt64? {
        lock.lock()
        defer {
            lock.unlock()
        }
        guard let handle = handles[visit] else {
            leaving.insert(visit)
            return nil
        }
        return handle
    }

    /// The handle of a running visit.
    ///
    /// - Parameter visit: The app's visit id.
    /// - Returns: The handle, or `nil` when the visit is not running.
    func handle(of visit: UUID) -> UInt64? {
        lock.lock()
        defer {
            lock.unlock()
        }
        return handles[visit]
    }

    /// Stops any visit from opening from now on, so one still waiting to start when the app quits never joins.
    ///
    /// - Returns: The handles of the visits that are running now, to ask to leave.
    func quit() -> [UInt64] {
        lock.lock()
        defer {
            lock.unlock()
        }
        quitting = true
        return Array(handles.values)
    }

    /// The handles of the visits that are running now.
    var running: [UInt64] {
        lock.lock()
        defer {
            lock.unlock()
        }
        return Array(handles.values)
    }

    /// Waits until no visit runs.
    ///
    /// - Parameter limit: The longest to wait.
    /// - Returns: Whether every visit ended in time.
    func settle(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: limit)
        while !running.isEmpty, ContinuousClock.now < deadline {
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else {
                break
            }
        }
        return running.isEmpty
    }

    /// Forgets a finished visit.
    ///
    /// - Parameter visit: The app's visit id.
    func close(_ visit: UUID) {
        lock.lock()
        handles[visit] = nil
        leaving.remove(visit)
        muting[visit] = nil
        lock.unlock()
    }
}
