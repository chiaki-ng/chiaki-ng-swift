import ChiakiModels
import Foundation

/// How far frame generation stepped down before on this device, for each stream frame rate, generated rate,
/// picture size and upscaling, so later streams start there instead of stuttering until they step down again.
///
/// A step down is remembered only once two streams in a row stepped down, so a moment's trouble, as from the
/// network, in one stream does not hold back the next; a stream that keeps up starts the count again.
///
/// Kept in this device's own preferences, apart from the settings that are exported, and keyed by the device
/// model, so preferences copied to another device do not carry it over. A step down is forgotten after a month,
/// with a new build of the app, or when frame generation is turned on again, in settings or during a stream.
struct FrameGenerationMemory {
    /// What a remembered step down applies to.
    struct Key: Hashable {
        /// The stream's frame rate.
        var sourceFPS: Int
        /// The rate generated frames are shown at.
        var rate: Int
        /// The stream's picture height.
        var height: Int
        /// The upscaled output height, or the picture height when not upscaled.
        var outputHeight: Int
        /// The upscaler, or `nil` when not upscaled.
        var upscaler: String?
        /// The slower rate stepping down goes to, or 0 when there is none, which depends on the screen.
        var fallbackRate = 0

        fileprivate var text: String {
            "\(sourceFPS)>\(rate)>\(fallbackRate) \(height)>\(outputHeight) \(upscaler ?? "none")"
        }
    }

    private static let defaultsKey = "frameGenerationStepDowns"
    private static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    private let defaults: UserDefaults
    private let device: String
    private let build: String
    private let now: () -> Date

    /// Creates the memory.
    ///
    /// - Parameters:
    ///   - defaults: Where it is kept.
    ///   - device: The device model.
    ///   - build: The app's build.
    ///   - now: The current time.
    init(
        defaults: UserDefaults = .standard,
        device: String = FrameGenerationMemory.deviceModel,
        build: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.device = device
        self.build = build
        self.now = now
    }

    /// How far frame generation stepped down in two streams in a row, or 0.
    ///
    /// - Parameter key: What it applies to.
    /// - Returns: The step down: 1 for the slower rate, 2 for none.
    func stepDown(for key: Key) -> Int {
        // A month from when it was remembered, however often streams start since
        guard let entry = entry(for: key),
              let date = entry["stepDownDate"] as? Date,
              now().timeIntervalSince(date) < Self.lifetime else {
            return 0
        }
        return min(max(entry["stepDown"] as? Int ?? 0, 0), 2)
    }

    /// Notes that a stream starts with these rates: one before it that never stepped down ends the run of
    /// streams that did.
    ///
    /// - Parameter key: What it applies to.
    func streamStarted(for key: Key) {
        var entry = entry(for: key) ?? [:]
        if entry["open"] as? Bool == true {
            entry["lastStream"] = 0
        }
        entry["open"] = true
        save(entry, for: key)
    }

    /// Notes how far frame generation stepped down in this stream, and remembers it once the stream before
    /// stepped down too, as far as both did.
    ///
    /// - Parameters:
    ///   - stepDown: The step down.
    ///   - key: What it applies to.
    func remember(_ stepDown: Int, for key: Key) {
        var entry = entry(for: key) ?? [:]
        if entry["open"] as? Bool == true {
            // The first step down in this stream: the stream before is what it is compared with
            entry["open"] = false
            entry["before"] = entry["lastStream"] as? Int ?? 0
            entry["lastStream"] = stepDown
        } else {
            entry["lastStream"] = max(entry["lastStream"] as? Int ?? 0, stepDown)
        }
        let before = entry["before"] as? Int ?? 0
        if before > 0 {
            let both = min(before, entry["lastStream"] as? Int ?? 0)
            if both > self.stepDown(for: key) {
                entry["stepDown"] = both
                entry["stepDownDate"] = now()
            }
        }
        save(entry, for: key)
    }

    /// The entry, unless it is from another build, past its time or from before frame generation was turned
    /// on again.
    private func entry(for key: Key) -> [String: Any]? {
        // Turning frame generation on, in settings or during a stream, tries it again
        let turnedOn = defaults
            .object(forKey: PresentationFrameRate.turnedOnPreference) as? Date ?? .distantPast
        guard let entry = entries[storageKey(key)] as? [String: Any],
              entry["build"] as? String == build,
              let date = entry["date"] as? Date,
              date > turnedOn,
              now().timeIntervalSince(date) < Self.lifetime else {
            return nil
        }
        return entry
    }

    private func save(_ entry: [String: Any], for key: Key) {
        var all = entries.filter { _, value in
            // Entries past their time are dropped as others are written
            guard let date = (value as? [String: Any])?["date"] as? Date else {
                return false
            }
            return now().timeIntervalSince(date) < Self.lifetime
        }
        var entry = entry
        entry["build"] = build
        entry["date"] = now()
        all[storageKey(key)] = entry
        defaults.set(all, forKey: Self.defaultsKey)
    }

    /// Forgets the step down, so the fastest rate is tried again.
    ///
    /// - Parameter key: What it applies to.
    func forget(_ key: Key) {
        var all = entries
        guard all.removeValue(forKey: storageKey(key)) != nil else {
            return
        }
        defaults.set(all, forKey: Self.defaultsKey)
    }

    private var entries: [String: Any] {
        defaults.dictionary(forKey: Self.defaultsKey) ?? [:]
    }

    private func storageKey(_ key: Key) -> String {
        "\(device) \(key.text)"
    }

    /// This device's model, such as Mac16,7 or iPhone18,1.
    static var deviceModel: String {
        #if os(iOS)
            var system = utsname()
            uname(&system)
            return withUnsafeBytes(of: &system.machine) { bytes in
                String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) ?? ""
            }
        #else
            var size = 0
            sysctlbyname("hw.model", nil, &size, nil, 0)
            var model = [CChar](repeating: 0, count: max(size, 1))
            sysctlbyname("hw.model", &model, &size, nil, 0)
            return String(bytes: model.prefix { $0 != 0 }.map { UInt8(
                bitPattern: $0
            ) }, encoding: .utf8) ?? ""
        #endif
    }
}
