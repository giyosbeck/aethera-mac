// Adapted from Coucou (https://github.com/Louis-CFM/coucou), MIT License, Copyright (c) 2026 Louis Raillé — NotchBuddy/Sources/App/NoteAudio.swift (MicCapture). See THIRD_PARTY_NOTICES.md.
import AVFoundation
import os

/// Any format → 16 kHz mono Float32, across calls (AVAudioConverter keeps the fractional position, so an hour of
/// 48 kHz blocks doesn't drift the way per-block decimation would).
final class NoteResampler: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var from: AVAudioFormat?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: NoteChannel.sampleRate,
                                       channels: 1, interleaved: false)!

    func convert(_ pcm: AVAudioPCMBuffer) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        if from != pcm.format {
            converter = AVAudioConverter(from: pcm.format, to: target)
            // Voice-processing and USB mics deliver several identical channels; a default downmix of those gave zeros
            // in AudioRecorder (2026-11-13) — channel 0 is taken explicitly.
            if pcm.format.channelCount > 1 { converter?.channelMap = [0] }
            from = pcm.format
        }
        guard let converter else { return [] }
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * NoteChannel.sampleRate / pcm.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return pcm
        }
        guard error == nil, let ch = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
    }

    /// Mono samples at `rate` (the system tap's blocks).
    func convert(_ mono: [Float], rate: Double) -> [Float] {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count)),
              let ch = pcm.floatChannelData?[0] else { return [] }
        pcm.frameLength = AVAudioFrameCount(mono.count)
        mono.withUnsafeBufferPointer { if let base = $0.baseAddress { ch.update(from: base, count: mono.count) } }
        return convert(pcm)
    }
}

/// The microphone for a note, on its own engine: the shared AudioRecorder is stopped by dictation's key-up and runs
/// with voice processing while Aethera listens, which changes the levels the echo check measures against.
final class NoteMicCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let resampler = NoteResampler()
    private var observer: NSObjectProtocol?

    func start(sink: @escaping @Sendable ([Float]) -> Void) throws {
        try install(sink: sink)
        // A new microphone (or a changed default input) stops the engine: rebuild the tap with the new format.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: .main) { [weak self] _ in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            if (try? self.install(sink: sink)) == nil { Log.app.error("notes: microphone restart failed") }
        }
    }

    private func install(sink: @escaping @Sendable ([Float]) -> Void) throws {
        let input = engine.inputNode
        var format = input.outputFormat(forBus: 0)
        if format.sampleRate <= 0 { format = input.inputFormat(forBus: 0) }
        let resampler = self.resampler
        var failure: NSError?
        // installTap reports a bad format by raising an Objective-C exception; here it becomes a Swift error.
        let ok = AetheraCatchException({
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { pcm, _ in sink(resampler.convert(pcm)) }
        }, &failure)
        if !ok { throw failure ?? NSError(domain: "uz.aethera.notes.mic", code: 1) }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
