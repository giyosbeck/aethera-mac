import AVFoundation
import os

/// Microphone → 16 kHz mono Float32 (what tinyasr and the VAD expect).
///
/// Two modes:
/// - Dictation only (Aethera off): the engine runs only between `start()` and `stop()` — no mic indicator and no
///   CPU at idle.
/// - Conversation (Aethera on, `keepRunning = true`): the engine stays up while it lasts, every chunk goes to
///   `onChunk` (VAD, levels), and the last few seconds are kept in a ring buffer so a capture started *after* the
///   VAD hears speech can include its first words.
final class AudioRecorder: @unchecked Sendable {
    static let sampleRate: Double = 16_000
    /// How much recent audio the ring buffer keeps (pre-roll source).
    static let ringSeconds: Double = 2

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate,
                                       channels: 1, interleaved: false)!
    private struct State {
        var capture: [Float] = []
        var capturing = false
        var ring: [Float] = []
        var running = false
        // Diagnostics (owner: "I'm calling but Aethera is not responding" — is audio even arriving?).
        var chunks = 0
        var peak: Float = 0
        var convertErrors = 0
        var inputFormat = ""
    }

    /// Chunks, peak RMS, converter errors and input format since the last call (then reset).
    func takeStats() -> (chunks: Int, peak: Float, convertErrors: Int, inputFormat: String) {
        state.withLock { s in
            defer { s.chunks = 0; s.peak = 0; s.convertErrors = 0 }
            return (s.chunks, s.peak, s.convertErrors, s.inputFormat)
        }
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private var converter: AVAudioConverter?

    /// Called on the audio thread with the raw RMS of each chunk while capturing.
    var onLevel: (@Sendable (Float) -> Void)?
    /// Called on the audio thread with every converted chunk while the engine runs (VAD, levels).
    var onChunk: (@Sendable ([Float]) -> Void)?
    /// Aethera mode: keep the engine running after a capture ends.
    var keepRunning = false

    var isRunning: Bool { state.withLock { $0.running } }
    /// Called (on the main queue) after the engine was rebuilt for a new input device.
    var onDeviceChange: (@Sendable () -> Void)?
    private var configObserver: NSObjectProtocol?
    private var restarting = false

    /// Aethera's voice plays through THIS engine, so macOS voice processing can subtract it from the microphone
    /// (echo cancellation) — that is what lets the user talk over Aethera without Aethera hearing itself.
    private let player = AVAudioPlayerNode()
    private var playerFormat: AVAudioFormat?
    /// Voice processing (echo cancellation + noise suppression) is wanted while Aethera mode is on.
    private(set) var echoCancellation = false

    /// `--selftest-turns`: audio comes from `rehearse(_:)` and the microphone is never opened; switching echo
    /// cancellation blocks this long, as the engine restart does on a real one.
    private let rehearsalSwitch: Double?

    init(rehearsalSwitch: Double? = nil) {
        self.rehearsalSwitch = rehearsalSwitch
        engine.attach(player)
    }

    /// Turns macOS voice processing on/off. Takes effect at the next engine start (restarts if running).
    func setEchoCancellation(_ on: Bool) {
        guard on != echoCancellation else { return }
        echoCancellation = on
        guard isRunning else { return }
        if let rehearsalSwitch { return Thread.sleep(forTimeInterval: rehearsalSwitch) }
        restarting = true
        defer { restarting = false }
        stopEngine()
        try? startEngine()
    }

    func startEngine() throws {
        guard !isRunning else { return }
        if rehearsalSwitch != nil { return state.withLock { $0.running = true } }
        let input = engine.inputNode
        if input.isVoiceProcessingEnabled != echoCancellation {
            try input.setVoiceProcessingEnabled(echoCancellation)
        }
        if echoCancellation {
            // Keep other audio (YouTube, music) at full volume while Aethera listens.
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        playerFormat = nil
        var format = input.outputFormat(forBus: 0)
        state.withLock { $0.inputFormat = "" }
        input.removeTap(onBus: 0)
        do {
            try installTap(on: input, format: format)
        } catch {
            // After voice processing was switched off the node can still report its 9-channel format, and the tap
            // throws "Format mismatch: input hw 1 ch, 48000 Hz" (Talk, owner 2026-11-15 16:06). The hardware's own
            // format is the one to tap then.
            let hardware = input.inputFormat(forBus: 0)
            guard !echoCancellation, hardware.sampleRate > 0, hardware != format else { throw error }
            Log.app.error("microphone tap refused its format — using the hardware format")
            format = hardware
            try installTap(on: input, format: format)
        }
        converter = AVAudioConverter(from: format, to: target)
        // Voice processing on the owner's USB mic delivers 48 kHz × 8 identical channels; the converter's default
        // 8→1 downmix turned that into pure zeros, so Aethera heard nothing (2026-11-13). Take channel 0 explicitly.
        if format.channelCount > 1 { converter?.channelMap = [0] }
        engine.prepare()
        try engine.start()
        state.withLock { $0.running = true }
        observeDeviceChanges()
    }

    /// installTap reports a bad format by raising an Objective-C exception; here it becomes a Swift error.
    private func installTap(on input: AVAudioInputNode, format: AVAudioFormat) throws {
        var failure: NSError?
        let ok = AetheraCatchException({
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] pcm, _ in
                self?.consume(pcm)
            }
        }, &failure)
        if !ok { throw failure ?? NSError(domain: "uz.aethera.objc-exception", code: 1) }
    }

    /// A new microphone (or a changed default input) stops AVAudioEngine and invalidates our converter.
    /// Rebuild the tap with the new device's format so Aethera keeps hearing (owner plugged in a mic).
    private func observeDeviceChanges() {
        guard configObserver == nil else { return }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.isRunning, !self.restarting else { return }
            self.state.withLock { $0.running = false }
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            do {
                try self.startEngine()
                Log.app.notice("input device changed — microphone restarted")
                self.onDeviceChange?()
            } catch {
                Log.app.error("input device changed — restart failed")
            }
        }
    }

    /// Plays one buffer through the microphone's engine; returns when it finished or playback was stopped.
    func play(_ chunk: PCMChunk) async {
        let buffer = chunk.buffer
        guard isRunning, engine.isRunning else { return }  // both: see `enqueue`
        connectPlayer(for: buffer.format)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in c.resume() }
            if !player.started(on: engine) { player.stop() }   // stop() completes what was queued
        }
    }

    /// Queues one buffer after those already queued and returns at once (a voice streamed as it is made).
    func enqueue(_ chunk: PCMChunk) {
        // engine.isRunning too: a device change or waking up stops the engine before `isRunning` follows, and starting the player
        // on a stopped engine raises — this runs every ~0.24 s while a voice streams (review 2026-12-15).
        guard isRunning, engine.isRunning else { return }
        connectPlayer(for: chunk.buffer.format)
        player.scheduleBuffer(chunk.buffer)
        if !player.started(on: engine) { player.stop() }
    }

    private func connectPlayer(for format: AVAudioFormat) {
        if playerFormat != format {
            engine.connect(player, to: engine.mainMixerNode, format: format)
            playerFormat = format
        }
    }

    /// Stops Aethera's voice immediately (pending buffers complete as stopped).
    func stopPlayback() {
        player.stop()
    }

    /// Aethera's volume (ducked while the user may be interrupting).
    func setPlaybackVolume(_ volume: Float) {
        player.volume = volume
    }

    func stopEngine() {
        guard isRunning else { return }
        if rehearsalSwitch == nil {
            player.stop()
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        state.withLock {
            $0.running = false
            $0.ring.removeAll(keepingCapacity: true)
        }
    }

    /// Starts collecting audio, seeded with the last `preRoll` seconds from the ring buffer.
    func beginCapture(preRoll: Double = 0) {
        let keep = Int(preRoll * Self.sampleRate)
        state.withLock {
            $0.capture = keep > 0 ? Array($0.ring.suffix(keep)) : []
            $0.capturing = true
        }
    }

    var isCapturing: Bool { state.withLock { $0.capturing } }

    /// Copy of the audio captured so far, without ending the capture (speculative partial transcripts).
    func captureSnapshot() -> [Float] {
        state.withLock { $0.capture }
    }

    /// Stops collecting and returns what was captured. The engine keeps running.
    func endCapture() -> [Float] {
        state.withLock {
            $0.capturing = false
            return $0.capture
        }
    }

    /// Push-to-talk start: engine up (if needed) + capture.
    func start() throws {
        try startEngine()
        beginCapture()
    }

    /// Push-to-talk stop: capture out; the engine stops unless Aethera keeps it running.
    func stop() -> [Float] {
        let samples = endCapture()
        if !keepRunning { stopEngine() }
        return samples
    }

    private func consume(_ pcm: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = AudioRecorder.sampleRate / pcm.format.sampleRate
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return pcm
        }
        guard error == nil, let ch = out.floatChannelData?[0] else {
            state.withLock { $0.convertErrors += 1 }
            return
        }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        let format = pcm.format
        let needsFormat = state.withLock { $0.inputFormat.isEmpty }
        let formatInfo = needsFormat
            ? "\(Int(format.sampleRate)) Hz \(format.channelCount) ch \(format.commonFormat.rawValue)"
                + " frames \(pcm.frameLength)->\(out.frameLength) chPeaks " + AudioRecorder.channelPeaks(pcm)
            : ""
        deliver(samples, formatInfo: formatInfo)
    }

    /// A chunk of 16 kHz audio as if the microphone had heard it (`--selftest-turns`).
    func rehearse(_ samples: [Float]) {
        guard isRunning else { return }
        deliver(samples, formatInfo: "rehearsal")
    }

    private func deliver(_ samples: [Float], formatInfo: String) {
        let ringMax = Int(Self.ringSeconds * Self.sampleRate)
        let level = AudioRecorder.rms(samples)
        let capturing = state.withLock { s -> Bool in
            s.chunks += 1
            s.peak = max(s.peak, level)
            if s.inputFormat.isEmpty { s.inputFormat = formatInfo }
            s.ring.append(contentsOf: samples)
            if s.ring.count > ringMax { s.ring.removeFirst(s.ring.count - ringMax) }
            if s.capturing { s.capture.append(contentsOf: samples) }
            return s.capturing
        }
        onChunk?(samples)
        if capturing { onLevel?(level) }
    }

    /// Peak per input channel, e.g. "[0.0012, 0, 0, ...]" — shows which channel carries the voice.
    static func channelPeaks(_ pcm: AVAudioPCMBuffer) -> String {
        guard let data = pcm.floatChannelData else { return "n/a" }
        let n = Int(pcm.frameLength)
        let stride = pcm.stride
        let peaks = (0..<Int(pcm.format.channelCount)).map { c -> String in
            var m: Float = 0
            let base = pcm.format.isInterleaved ? data[0] + c : data[c]
            for i in 0..<n { m = max(m, abs(base[i * (pcm.format.isInterleaved ? stride : 1)])) }
            return String(format: "%.5f", m)
        }
        return "[" + peaks.joined(separator: ",") + "]" + (pcm.format.isInterleaved ? " interleaved" : "")
    }

    /// Root-mean-square amplitude of a chunk (0 = silence, 1 = full scale).
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let mean = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        return min(1, sqrt(mean))
    }

    /// Maps RMS to a 0...1 bar height on a decibel scale. A linear scale made normal speech (RMS ≈ 0.01–0.05)
    /// draw 1–4 px bars that looked like no waveform at all (owner report 2026-11-12).
    static func level(fromRMS rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db + 55) / 45))
    }
}
