import AVFoundation
import Testing
@testable import Aethera

/// The Mac slept in the middle of a talk and the sound device was not back yet when the next line was due. play() raised
/// an Objective-C exception then, and the conversation never moved again (three runs of 2026-12-15 19:03–20:09).
@MainActor
struct VoiceAfterSleepTests {
    private var line: PCMChunk { PCMChunk(buffer: SpeechAudio.buffer([Float](repeating: 0, count: 2400), sampleRate: 24_000)!) }

    @Test("A line due while the sound device is gone is skipped, and the turn goes on", .timeLimit(.minutes(1)))
    func lineWithoutDevice() async throws {
        let recorder = AudioRecorder(rehearsalSwitch: 0)
        try recorder.startEngine()  // "running", with no engine behind it: what waking up leaves for a moment
        #expect(recorder.isRunning)
        await recorder.play(line)
        recorder.enqueue(line)
    }

    @Test("Starting the voice on a stopped engine says no instead of raising")
    func startOnStoppedEngine() {
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        engine.attach(node)
        #expect(!node.started(on: engine))
    }
}
