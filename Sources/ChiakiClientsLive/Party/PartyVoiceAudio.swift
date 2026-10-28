@preconcurrency import AVFoundation
import Foundation

/// The audio of one voice visit: the voice-processed microphone, cut into 20 ms mono blocks at 48 kHz, and a
/// player for the party's mixed voices.
///
/// One engine carries both directions, so voice processing hears the party's audio it must cancel from the
/// microphone. The engine starts in ``start(send:)`` and stops in ``stop()``; ``play(_:)`` may be called from
/// any thread.
final class PartyVoiceAudio: @unchecked Sendable {
    private static let blockSamples = 960
    private static let sampleRate = 48000.0

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let voiceFormat: AVAudioFormat
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var sink: AVAudioSinkNode?
    private var pending = [Int16]()
    private var running = false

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
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetoothHFP, .defaultToSpeaker]
            )
            try? session.setActive(true)
        #endif
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: voiceFormat) else {
            return false
        }
        self.converter = converter
        let sink = AVAudioSinkNode { [weak self] _, frames, list in
            self?.capture(list, frames: frames, format: inputFormat, send: send)
            return noErr
        }
        self.sink = sink
        engine.attach(sink)
        engine.connect(input, to: sink, format: inputFormat)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: voiceFormat)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            return false
        }
        player.play()
        lock.lock()
        running = true
        lock.unlock()
        return true
    }

    /// Plays one block of the party's mixed voices.
    ///
    /// - Parameter samples: 16-bit mono samples at 48 kHz.
    func play(_ samples: UnsafeBufferPointer<Int16>) {
        lock.lock()
        let live = running
        lock.unlock()
        guard live,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: voiceFormat,
                  frameCapacity: AVAudioFrameCount(samples.count)
              ),
              let channel = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for index in 0 ..< samples.count {
            channel[index] = Float(samples[index]) / Float(Int16.max)
        }
        player.scheduleBuffer(buffer)
    }

    /// Stops the microphone and the player.
    func stop() {
        lock.lock()
        running = false
        lock.unlock()
        player.stop()
        engine.stop()
        if let sink {
            engine.disconnectNodeInput(sink)
            engine.detach(sink)
        }
        sink = nil
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func capture(
        _ list: UnsafePointer<AudioBufferList>,
        frames: AVAudioFrameCount,
        format: AVAudioFormat,
        send: @Sendable (UnsafeBufferPointer<Int16>) -> Void
    ) {
        guard let converter,
              let source = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil),
              let output = AVAudioPCMBuffer(
                  pcmFormat: voiceFormat,
                  frameCapacity: AVAudioFrameCount(Double(frames) * Self.sampleRate / format.sampleRate) + 32
              ) else {
            return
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
