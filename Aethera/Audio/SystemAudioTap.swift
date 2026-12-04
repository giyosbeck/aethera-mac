import AudioToolbox
import CoreAudio
import Foundation

/// What the Mac itself is playing (videos, music, calls), so a "Aethera" or a sentence that came out of the speakers
/// isn't taken for the user (2026-11-12 23:17: a YouTube clip woke a session). Core Audio process tap (macOS 14.2+)
/// over every app except Aethera, mono. The audio stays in RAM — the last 15 s, never written anywhere. The first
/// start shows the macOS "record system audio" prompt; if it is refused the tap hears silence and nothing is filtered.
final class SystemAudioTap: @unchecked Sendable {
    static let keepSeconds = 15.0
    /// Block RMS above this counts as "the Mac is playing something" (≈ −50 dBFS).
    static let playingRMS: Float = 0.003

    private let lock = NSLock()
    private var ring: [Float] = []
    private var writeAt = 0
    private var filled = 0
    private var rate: Double = 48_000
    private var lastLoud = Date.distantPast
    private let queue = DispatchQueue(label: "uz.aethera.systemaudio", qos: .userInitiated)
    /// Start/stop/rebuild run here, one at a time and never on the main thread: the first AudioDeviceStart waits until
    /// the owner answers the macOS "record system audio" prompt — on the main thread that froze the whole app
    /// (2026-11-13 09:47, notch and Aethera hung at launch).
    private let control = DispatchQueue(label: "uz.aethera.systemaudio.control", qos: .utility)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var outputListener: AudioObjectPropertyListenerBlock?
    /// Notes (call recording) gets every block too: mono samples at the device rate. Set before `start`.
    private var sink: (@Sendable ([Float], Double) -> Void)?

    /// A tap whose audio also goes to `sink` (Notes keeps its own instance; Aethera's echo tap has none).
    convenience init(sink: @escaping @Sendable ([Float], Double) -> Void) {
        self.init()
        self.sink = sink
    }

    /// Starts the tap in the background; `done(false)` = unavailable (older macOS, no output device, refused).
    func start(_ done: @escaping @Sendable (Bool) -> Void) {
        control.async { [self] in
            guard #available(macOS 14.2, *), build() else {
                teardown()
                done(false)
                return
            }
            // Headphones plugged in or out: the aggregate device is bound to the old output, so rebuild it.
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self else { return }
                self.teardown()
                if #available(macOS 14.2, *) { _ = self.build() }
            }
            var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, control, block) == noErr {
                outputListener = block
            }
            done(true)
        }
    }

    /// Stops after any start still in progress (never blocks the caller).
    func stop() {
        control.async { [self] in
            if let block = outputListener {
                var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, control, block)
                outputListener = nil
            }
            teardown()
        }
    }

    /// The last `seconds` of system audio as 16 kHz mono — nil when nothing was playing in that time (the usual case:
    /// then the caller skips the extra transcription).
    func recentIfPlaying(seconds: Double) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard Date.now.timeIntervalSince(lastLoud) <= seconds, filled > 0 else { return nil }
        let n = min(filled, Int(seconds * rate))
        var out = [Float](repeating: 0, count: n)
        let start = (writeAt - n + ring.count) % ring.count
        for i in 0..<n { out[i] = ring[(start + i) % ring.count] }
        return Self.downsample(out, from: rate, to: 16_000)
    }

    /// Box-filter decimation (average of each output sample's input span) — enough for speech recognition.
    nonisolated static func downsample(_ x: [Float], from: Double, to: Double) -> [Float] {
        guard from > to, !x.isEmpty else { return x }
        let ratio = from / to
        let count = Int(Double(x.count) / ratio)
        return (0..<count).map { i in
            let a = Int(Double(i) * ratio), b = min(x.count, max(a + 1, Int(Double(i + 1) * ratio)))
            var s: Float = 0
            for j in a..<b { s += x[j] }
            return s / Float(b - a)
        }
    }

    // MARK: - Core Audio

    @available(macOS 14.2, *)
    private func build() -> Bool {
        let me = Self.processObject(pid: getpid())
        let desc = CATapDescription(monoGlobalTapButExcludeProcesses: me.map { [$0] } ?? [])
        desc.name = "Aethera system audio"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else { return false }
        tapID = tap
        guard let output = Self.defaultOutputUID() else { return false }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aethera system audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate) == noErr else { return false }
        aggregateID = aggregate
        // ~85 ms blocks instead of the default ~10 ms: about 12 wake-ups a second instead of ~90 (idle CPU, profile
        // 2026-11-13). The block size is per process — other apps' audio is not affected.
        var frames: UInt32 = 4096
        var sizeAddr = Self.address(kAudioDevicePropertyBufferFrameSize)
        AudioObjectSetPropertyData(aggregate, &sizeAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = Self.address(kAudioTapPropertyFormat)
        guard AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mSampleRate > 0 else { return false }
        lock.lock()
        rate = format.mSampleRate
        ring = [Float](repeating: 0, count: Int(rate * Self.keepSeconds))
        writeAt = 0
        filled = 0
        lock.unlock()

        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, queue) { [weak self] _, input, _, _, _ in
            self?.receive(input)
        }
        guard status == noErr, let proc else { return false }
        procID = proc
        return AudioDeviceStart(aggregate, proc) == noErr
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Mixes the tap's channels to mono and appends it to the ring.
    private func receive(_ input: UnsafePointer<AudioBufferList>) {
        let all = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // When the output device has inputs of its own (a headset's microphone) the aggregate brings them first and the
        // (mono) tap last — only the tap is the Mac's sound; the headset mic would make the owner's own voice look
        // like something the Mac plays (Coucou NoteAudio.swift, same finding).
        let buffers = all.count > 1 ? Array(all.suffix(1)) : Array(all)
        guard let first = buffers.first, first.mData != nil else { return }
        let channels = max(1, Int(first.mNumberChannels))
        let frames = Int(first.mDataByteSize) / 4 / channels
        guard frames > 0 else { return }
        var mono = [Float](repeating: 0, count: frames)
        var mixed = 0
        for b in buffers {
            guard let data = b.mData else { continue }
            let ch = max(1, Int(b.mNumberChannels))
            let p = data.assumingMemoryBound(to: Float.self)
            let n = min(frames, Int(b.mDataByteSize) / 4 / ch)
            for i in 0..<n {
                for c in 0..<ch { mono[i] += p[i * ch + c] }
            }
            mixed += ch
        }
        let scale = 1 / Float(max(1, mixed))
        var energy: Float = 0
        for i in 0..<frames {
            mono[i] *= scale
            energy += mono[i] * mono[i]
        }
        let rms = (energy / Float(frames)).squareRoot()
        sink?(mono, rate)
        lock.lock()
        defer { lock.unlock() }
        guard !ring.isEmpty else { return }
        for s in mono {
            ring[writeAt] = s
            writeAt = (writeAt + 1) % ring.count
        }
        filled = min(ring.count, filled + frames)
        if rms > Self.playingRMS { lastLoud = .now }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Aethera's own Core Audio process object, so Aethera's own voice isn't in the tap (nil before it has any audio I/O).
    private static func processObject(pid: pid_t) -> AudioObjectID? {
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        addr = address(kAudioDevicePropertyDeviceUID)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}
