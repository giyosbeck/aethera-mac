import Foundation

/// Runs the wake-word network only while the mic hears something above the room's own noise. Idle, the network ran
/// on every chunk, silence included — about 20 % of a core on the owner's Mac (profile 2026-11-13, ONNX convolutions).
/// The last `preRoll` seconds are kept and replayed when the gate opens, so the start of "Aethera" is not cut off.
/// Thread-safe: called from the audio thread.
final class WakeGate: @unchecked Sendable {
    static let preRoll = 0.6
    /// Stays open this long after the last loud chunk (the end of a word, short pauses).
    static let hangover = 1.2
    /// Loud = this many times the noise floor (≈ +10 dB) …
    static let overFloor: Float = 3.2
    /// … and never below this level (≈ −58 dBFS), so a silent room's tiny floor doesn't open it on every click.
    static let minimumRMS: Float = 0.0013

    private let lock = NSLock()
    private var floor: Float = 0.002
    private var recent: [[Float]] = []
    private var recentSamples = 0
    private var openFor = 0  // samples left before closing
    private(set) var passed = 0
    private(set) var seen = 0

    /// The audio to give the wake-word detector for this chunk: nothing while quiet; on opening, the pre-roll first
    /// and `opened` — the caller starts a fresh detector stream then (a fresh stream catches better than one that
    /// carried old audio, tests 2026-11-12).
    func gate(_ chunk: [Float], rms: Float) -> (audio: [Float], opened: Bool) {
        lock.lock()
        defer { lock.unlock() }
        seen += chunk.count
        let loud = rms > max(Self.minimumRMS, floor * Self.overFloor)
        // The floor follows quiet chunks quickly and loud ones very slowly (speech must not raise it).
        floor = loud ? floor * 1.002 : (rms < floor ? floor * 0.7 + rms * 0.3 : floor * 0.98 + rms * 0.02)
        floor = max(floor, 0.0001)
        var out: [Float] = []
        let opened = loud && openFor == 0
        if loud {
            if opened { out = recent.flatMap { $0 } }  // just opened: replay what came before the sound
            openFor = Int(Self.hangover * 16_000)
        }
        if openFor > 0 {
            out += chunk
            openFor = max(0, openFor - chunk.count)
            recent = []
            recentSamples = 0
        } else {
            recent.append(chunk)
            recentSamples += chunk.count
            while recentSamples - (recent.first?.count ?? 0) >= Int(Self.preRoll * 16_000), let first = recent.first {
                recent.removeFirst()
                recentSamples -= first.count
            }
        }
        passed += out.count
        return (out, opened)
    }

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return openFor > 0
    }
}
