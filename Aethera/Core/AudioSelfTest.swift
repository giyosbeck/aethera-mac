import AVFoundation
import Foundation

/// Reads 16 kHz WAV clips for the self-tests (the offline wake-word run went with the wake word, 2026-12-14).
enum AudioSelfTest {
    static func load(_ url: URL) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              (try? f.read(into: buf)) != nil, let ch = buf.floatChannelData?[0],
              f.processingFormat.sampleRate == 16_000
        else { return nil }
        return Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
    }
}
