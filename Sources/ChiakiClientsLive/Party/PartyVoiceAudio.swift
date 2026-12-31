@preconcurrency import AVFoundation
import ChiakiBridge
import Foundation

/// The audio of one voice visit: the voice-processed microphone, cut into 20 ms mono blocks at 48 kHz, and a
/// player for the party's mixed voices.
///
/// One engine carries both directions, so voice processing hears the party's audio it must cancel from the
/// microphone. The engine starts in ``start(send:)`` and stops in ``stop()``; ``play(_:)`` may be called from
/// any thread.
///
/// Voice processing delivers its result on the first channel of a discrete multi-channel layout, which a
/// converter cannot mix down to mono, so that channel is taken as it is and only resampled. The party's audio is
/// pulled from a buffer by a source node rather than played with a player node, because a player node raises an
/// exception when the engine stops under it, as it can just after voice processing reconfigures the device.
final class PartyVoiceAudio: @unchecked Sendable {
    private static let blockSamples = 960
    private static let sampleRate = 48000.0
    /// The most party audio held for playing, half a second; older samples are dropped first.
    private static let mostBuffered = 24000

    private let engine = AVAudioEngine()
    private let voiceFormat: AVAudioFormat
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var monoInput: AVAudioFormat?
    private var sink: AVAudioSinkNode?
    private var source: AVAudioSourceNode?
    private var observer: NSObjectProtocol?
    private var pending = [Int16]()
    private var playback = [Float]()
    private var running = false
    /// Whether party voice counts as a use of the audio session it shares with the stream on iPhone and iPad.
    private var holdsSession = false

    /// Creates a stopped engine, or returns `nil` when the voice format cannot be made.
    init?() {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            return nil
        }
        voiceFormat = format
    }

    /// Returns whether the app may record audio, asking the user when it has not been decided.
    ///
    /// - Returns: Whether microphone access is authorised.
    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Opens the microphone and the player.
    ///
    /// - Parameter send: Receives each 20 ms block of microphone audio, on the audio thread.
    /// - Returns: Whether the engine started.
    func start(send: @escaping @Sendable (UnsafeBufferPointer<Int16>) -> Void) -> Bool {
        #if os(iOS)
            // Set up as a call, for the stream's sound too, in the one place the session is set; a retry after
            // a failed start is still the one use
            if !holdsSession {
                holdsSession = true
                _ = nx_audio_session_begin(NX_AUDIO_SESSION_PARTY_VOICE)
            }
        #endif
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        if input.isVoiceProcessingEnabled {
            input
                .voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                    enableAdvancedDucking: false,
                    duckingLevel: .min
                )
        }
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let monoInput = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: inputFormat.sampleRate,
                  channels: 1,
                  interleaved: false
              ),
              let converter = AVAudioConverter(from: monoInput, to: voiceFormat) else {
            return false
        }
        self.monoInput = monoInput
        self.converter = converter
        let sink = AVAudioSinkNode { [weak self] _, frames, list in
            self?.capture(list, frames: frames, format: inputFormat, send: send)
            return noErr
        }
        self.sink = sink
        engine.attach(sink)
        engine.connect(input, to: sink, format: inputFormat)
        let source = AVAudioSourceNode(format: voiceFormat) { [weak self] _, _, frames, list in
            self?.render(list, frames: frames)
            return noErr
        }
        self.source = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: voiceFormat)
        engine.prepare()
        // A failed start keeps the session set up as a call: a retry follows at once, and ending the use
        // in between would switch the stream's sound away and back each time. stop() ends it.
        do {
            try engine.start()
        } catch {
            tearDown()
            return false
        }
        guard engine.isRunning else {
            tearDown()
            return false
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.restart()
        }
        lock.lock()
        running = true
        lock.unlock()
        return true
    }

    private func restart() {
        lock.lock()
        let live = running
        lock.unlock()
        guard live, !engine.isRunning else {
            return
        }
        engine.prepare()
        try? engine.start()
    }

    /// Plays one block of the party's mixed voices.
    ///
    /// - Parameter samples: 16-bit mono samples at 48 kHz.
    func play(_ samples: UnsafeBufferPointer<Int16>) {
        lock.lock()
        defer { lock.unlock() }
        guard running else {
            return
        }
        playback.append(contentsOf: samples.lazy.map { Float($0) / Float(Int16.max) })
        if playback.count > Self.mostBuffered {
            playback.removeFirst(playback.count - Self.mostBuffered)
        }
    }

    /// Stops the microphone and the player, and gives the audio session back.
    func stop() {
        tearDown()
        #if os(iOS)
            // The session goes back to what the stream needs, or off when nothing else uses it
            if holdsSession {
                holdsSession = false
                nx_audio_session_end(NX_AUDIO_SESSION_PARTY_VOICE)
            }
        #endif
    }

    /// Stops the microphone and the player, keeping the audio session set up for party voice.
    private func tearDown() {
        lock.lock()
        running = false
        playback.removeAll()
        lock.unlock()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        engine.stop()
        if let sink {
            engine.disconnectNodeInput(sink)
            engine.detach(sink)
        }
        sink = nil
        if let source {
            engine.disconnectNodeOutput(source)
            engine.detach(source)
        }
        source = nil
        try? engine.inputNode.setVoiceProcessingEnabled(false)
    }

    private func render(_ list: UnsafeMutablePointer<AudioBufferList>, frames: AVAudioFrameCount) {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard let first = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else {
            return
        }
        let wanted = Int(frames)
        lock.lock()
        let taken = min(wanted, playback.count)
        for index in 0 ..< taken {
            first[index] = playback[index]
        }
        playback.removeFirst(taken)
        lock.unlock()
        for index in taken ..< wanted {
            first[index] = 0
        }
    }

    private func capture(
        _ list: UnsafePointer<AudioBufferList>,
        frames: AVAudioFrameCount,
        format: AVAudioFormat,
        send: @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) {
        guard let converter, let monoInput, format.commonFormat == .pcmFormatFloat32,
              let source = AVAudioPCMBuffer(pcmFormat: monoInput, frameCapacity: frames),
              let mono = source.floatChannelData?[0],
              let output = AVAudioPCMBuffer(
                  pcmFormat: voiceFormat,
                  frameCapacity: AVAudioFrameCount(Double(frames) * Self.sampleRate / format.sampleRate) + 32
              ) else {
            return
        }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else {
            return
        }
        let stride = format.isInterleaved
            ? Int(format.channelCount)
            : 1
        for index in 0 ..< Int(frames) {
            mono[index] = first[index * stride]
        }
        source.frameLength = frames
        var consumed = false
        _ = converter.convert(to: output, error: nil) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return source
        }
        guard let channel = output.floatChannelData?[0] else {
            return
        }
        for index in 0 ..< Int(output.frameLength) {
            let value = max(-1, min(1, channel[index]))
            pending.append(Int16(value * Float(Int16.max)))
        }
        while pending.count >= Self.blockSamples {
            pending.withUnsafeBufferPointer { all in
                send(UnsafeBufferPointer(rebasing: all[0 ..< Self.blockSamples]))
            }
            pending.removeFirst(Self.blockSamples)
        }
    }
}
