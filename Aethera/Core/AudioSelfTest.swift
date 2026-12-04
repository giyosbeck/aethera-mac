import AVFoundation
import Foundation

/// Offline run of the Aethera pipeline over WAV files, streamed in mic-sized chunks:
/// wake word → capture (with pre-roll) → endpoint → tinyasr → strip "Aethera" → route. No actions are executed.
/// Prints, per clip: where the wake fired, where speech ended, and how long STT + routing took after that.
enum AudioSelfTest {
    static func run(directory: URL) async {
        let env = ProcessInfo.processInfo.environment
        let speculate = env["AETHERA_SPECULATE"] != "0"
        let threshold = Float(env["AETHERA_KWS_T"] ?? "") ?? 0.15
        let score = Float(env["AETHERA_KWS_S"] ?? "") ?? 1.5
        guard let wake = WakeWordDetector(modelDir: ModelPaths.kws, threshold: threshold, score: score),
              let vad = SpeechEndpointer(model: ModelPaths.vad) else {
            print("{\"error\":\"cannot load wake/VAD models — run scripts/install-models.sh\"}"); return
        }
        let transcriber = Transcriber()
        let brain = CommandBrain()
        do {
            try await transcriber.warmUp()
            try await brain.prepare()
        } catch { print("{\"error\":\"\(error)\"}"); return }

        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            guard let loaded = load(file) else { continue }
            // AETHERA_ATTEN_DB simulates a quiet microphone (owner's measured level ≈ 24 dB below the test clips);
            // AETHERA_AGC=0 disables the automatic gain to compare.
            let atten = Float(env["AETHERA_ATTEN_DB"] ?? "") ?? 0
            let scale = Float(pow(10, -Double(atten) / 20))
            let audio = loaded.map { $0 * scale }
            let agc = env["AETHERA_AGC"] == "0" ? nil : InputGain()
            let padded = audio + [Float](repeating: 0, count: 16_000)  // 1 s of silence so the VAD can close
            let wakeBox = Box<Int?>(nil), endBox = Box<Int?>(nil)
            wake.onWake = { pos in if wakeBox.value == nil { wakeBox.value = pos } }
            vad.onEvent = { event, pos in if case .speechEnded = event, endBox.value == nil { endBox.value = pos } }

            // 1) Wake word over the whole clip (clips are separated by silence → fresh stream, as in the live app).
            wake.reset()
            let agcChunks = chunks(padded).map { agc?.process($0) ?? $0 }
            for chunk in agcChunks { wake.feed(chunk) }
            wake.sync()
            guard let wakeAt = wakeBox.value else {
                // Keyword model missed it — would the transcript wake (live default for quiet/accented voices) catch it?
                let t = (try? await transcriber.transcribe(audio).text) ?? ""
                print(json(["clip": file.lastPathComponent, "wake": false,
                            "transcript_wake": WakePhrase.startsWithWake(t), "text": t,
                            "command": WakePhrase.strip(t)]))
                continue
            }
            // 2) Capture from 0.6 s before the wake (pre-roll) and watch for the end of speech.
            let captureStart = max(0, wakeAt - 9_600)
            vad.reset()
            let startedBox = Box<Bool>(false)
            vad.onEvent = { event, pos in
                switch event {
                case .speechStarted: startedBox.value = true
                case .speechEnded: if endBox.value == nil { endBox.value = pos }
                }
            }
            let fromCapture = Array(Array(agcChunks.joined())[captureStart...])
            // Speculation as in the live app: every 0.4 s of new speech, partial STT + routing (untimed here —
            // live, it overlaps with the user still talking).
            var partialCommand = "", partialCovered = 0
            var partialRouted: CommandBrain.Routed?
            var fed = 0
            for chunk in chunks(fromCapture) {
                vad.feed(chunk)
                vad.sync()
                fed += chunk.count
                if endBox.value != nil { break }
                if speculate, startedBox.value, fed - partialCovered >= 6_400 {
                    let partialAudio = Array(padded[captureStart..<min(captureStart + fed, padded.count)])
                    if let t = try? await transcriber.transcribe(partialAudio).text {
                        let cmd = WakePhrase.strip(t)
                        if Speculator.key(cmd) != Speculator.key(partialCommand) {
                            partialRouted = try? await brain.route(cmd)
                        }
                        partialCommand = cmd
                        partialCovered = fed
                    }
                }
            }
            vad.flush()
            vad.sync()
            let endAt = captureStart + (endBox.value ?? padded.count - captureStart)
            let segment = Array(padded[captureStart..<min(endAt, padded.count)])
            // 3) STT + routing, timed from the moment the endpoint fired.
            let t0 = ContinuousClock.now
            var hits: [String] = []
            let text: String
            if speculate, !partialCommand.isEmpty, partialCovered >= segment.count - 4_800 {
                text = partialCommand
                hits.append("stt")
            } else {
                text = (try? await transcriber.transcribe(segment).text) ?? ""
            }
            let sttMs = SelfTest.ms(t0.duration(to: .now))
            let command = WakePhrase.strip(text)
            let routed: CommandBrain.Routed?
            if speculate, let pr = partialRouted, Speculator.key(command) == Speculator.key(partialCommand) {
                routed = pr
                hits.append("route")
            } else {
                routed = try? await brain.route(command)
            }
            let totalMs = SelfTest.ms(t0.duration(to: .now))
            print(json([
                "clip": file.lastPathComponent, "wake": true,
                "wake_at_s": Double(wakeAt) / 16_000, "speech_end_s": Double(endAt) / 16_000,
                "text": text, "command": command,
                "tool": routed?.intent.tool.rawValue ?? "-", "args": routed?.intent.args ?? [],
                "stt_ms": sttMs, "route_ms": routed?.milliseconds ?? -1, "after_endpoint_ms": totalMs,
                "speculative": speculate, "hits": hits.joined(separator: "+"),
            ]))
        }
        await brain.unload()
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ v: T) { value = v }
    }

    private static func chunks(_ s: [Float], size: Int = 1_600) -> [[Float]] {
        stride(from: 0, to: s.count, by: size).map { Array(s[$0..<min($0 + size, s.count)]) }
    }

    static func load(_ url: URL) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              (try? f.read(into: buf)) != nil, let ch = buf.floatChannelData?[0],
              f.processingFormat.sampleRate == 16_000
        else { return nil }
        return Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
    }

    private static func json(_ d: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
