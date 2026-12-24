import ChiakiModels
import Foundation
import Synchronization

/// Remembers, per console, whether this client's own Remote Play session is playing or ended moments ago.
///
/// A start that follows its own session tells the core so, and the core then waits out a console still
/// closing that session, which reports Remote Play in use or refuses the connection, instead of failing
/// early. A PSN session counts once it closes, whether it streamed or only paired the console; a local
/// session counts only once it reached its first frame. A console that never played here, or whose
/// session ended longer ago than ``window``, starts fresh.
public final class RecentConsoleSessions: Sendable {
    /// Where a console's last session here is.
    enum Standing: Equatable {
        /// A session reached its first frame and has not ended.
        case playing

        /// The session ended at this time.
        case ended(ContinuousClock.Instant)
    }

    /// The record the app's streams and pairings share.
    public static let shared = RecentConsoleSessions()

    /// How long after a session ended a new start still counts as following it.
    ///
    /// A console has been seen refusing a local start for about 30 seconds after a PSN session closed.
    public static let window = Duration.seconds(60)

    private let consoles = Mutex<[HardwareID: Standing]>([:])

    /// Creates an empty record.
    public init() {}

    /// Records that a session with a console reached its first frame.
    ///
    /// - Parameter console: The console.
    public func began(_ console: HardwareID) {
        consoles.withLock { $0[console] = .playing }
    }

    /// Records that a session with a console ended.
    ///
    /// - Parameters:
    ///   - console: The console.
    ///   - overPSN: Whether the session ran over PSN; a local session that never played leaves no record.
    ///   - now: When it ended.
    public func finished(
        _ console: HardwareID,
        overPSN: Bool = false,
        at now: ContinuousClock.Instant = .now
    ) {
        consoles.withLock { consoles in
            guard overPSN || consoles[console] == .playing else {
                return
            }
            consoles[console] = .ended(now)
        }
    }

    /// Whether a start now follows this client's own session with the console.
    ///
    /// - Parameters:
    ///   - console: The console.
    ///   - now: The time of the start.
    /// - Returns: `true` while a session plays or within ``window`` of it ending.
    public func justLeft(_ console: HardwareID, at now: ContinuousClock.Instant = .now) -> Bool {
        switch consoles.withLock({ $0[console] }) {
        case .playing:
            true
        case .ended(let leftAt):
            leftAt.duration(to: now) < Self.window
        case nil:
            false
        }
    }
}
