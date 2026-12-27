import AVFoundation
import CoreImage

/// A source the composer can cut from: its picture, and its voice made ready once per speed (`VoiceMaker`).
struct SourceMedia: Sendable {
    let id: Int
    let url: URL
    let videoTrack: CMPersistentTrackID
    /// How stored frames are turned to stand upright.
    let turn: CGAffineTransform
    var voices: [Int: Voice] = [:]

    struct Voice: Sendable {
        let url: URL
        let track: CMPersistentTrackID
        let seconds: Double
    }

    /// Speeds are kept in thousandths: 1.1 is not a safe key as a Double.
    static func key(_ speed: Double) -> Int { Int((speed * 1000).rounded()) }
}

/// A `VideoEdit` as the three objects AVFoundation plays and saves. The live player and the saved file are given the same
/// ones, so what is seen is what is saved.
struct ComposedEdit: @unchecked Sendable {
    let composition: AVComposition
    let video: AVVideoComposition
    let mix: AVAudioMix
    let plan: EditPlan
}

enum EditComposer {
    enum Failure: Error { case nothing }

    /// Pieces on one track, whole sound samples long, so sound and picture can't drift apart however many cuts there are.
    static let scale = CMTimeScale(VideoEdit.samples)

    private static func time(_ seconds: Double) -> CMTime { CMTime(value: Int64((seconds * VideoEdit.samples).rounded()), timescale: scale) }

    /// `longSide`: the player works in fewer pixels than the file; everything drawn is measured by the frame.
    static func compose(_ edit: VideoEdit, _ context: EditContext, media: [Int: SourceMedia], music: SourceMedia.Voice? = nil,
                        longSide: Double? = nil) throws -> ComposedEdit {
        guard edit.seconds > 0 else { throw Failure.nothing }
        let composition = AVMutableComposition()
        let tracks = try picture(edit, media, in: composition)
        let shown = edit.shownInserts.filter { media[$0.insert.source] != nil }
        let drawings = try self.drawings(shown, media, in: composition)
        let voices = try voice(edit, media, in: composition)
        let mix = AVMutableAudioMix()
        mix.inputParameters = voices.map { faded($0, edit) }
        if let music, let wanted = edit.music { mix.inputParameters += try [self.music(music, wanted, edit, context, in: composition)] }

        let plan = EditPlan(edit, context, turns: media.mapValues(\.turn), inserts: shown)
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = EditCompositor.self
        video.renderSize = size(edit.ratio.pixels, longSide)
        video.frameDuration = CMTime(value: 1, timescale: longSide == nil ? edit.ratio.framesPerSecond : 30)
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        video.instructions = instructions(edit, tracks, drawings, plan)
        return ComposedEdit(composition: composition, video: video, mix: mix, plan: plan)
    }

    static func size(_ full: CGSize, _ longSide: Double?) -> CGSize {
        guard let longSide, longSide < max(full.width, full.height) else { return full }
        let k = longSide / max(full.width, full.height)
        // Even numbers: video is stored in blocks of two.
        return CGSize(width: (full.width * k / 2).rounded() * 2, height: (full.height * k / 2).rounded() * 2)
    }

    // MARK: Tracks

    /// Sources that may lie on one track: a film has forty scenes and a trip as many clips, and forty tracks are too many for
    /// macOS. Many files share two tracks, taking turns.
    static func groups(_ edit: VideoEdit) -> [Set<Int>] {
        let used = Set(edit.clips.map(\.source)), scenes = used.filter { edit.source($0)?.scene != nil }
        let files = used.subtracting(scenes).sorted()
        let apart = files.count <= 4 ? files.map { Set([$0]) }
            : [0, 1].map { turn in Set(files.enumerated().filter { $0.offset % 2 == turn }.map(\.element)) }
        return apart + (scenes.isEmpty ? [] : [scenes])
    }

    /// One picture track per group, with gaps where another one plays.
    private static func picture(_ edit: VideoEdit, _ media: [Int: SourceMedia], in composition: AVMutableComposition) throws -> [Int: CMPersistentTrackID] {
        var tracks: [Int: CMPersistentTrackID] = [:]
        for group in groups(edit) {
            guard group.allSatisfy({ media[$0] != nil }),
                  let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Failure.nothing }
            let segments = pieces(edit, group) { clip, target in
                let m = media[clip.source]!
                return [AVCompositionTrackSegment(url: m.url, trackID: m.videoTrack,
                                                  sourceTimeRange: CMTimeRange(start: time(clip.start), duration: time(clip.end - clip.start)),
                                                  targetTimeRange: target)]
            }
            try track.validateSegments(segments)
            track.segments = segments
            for id in group { tracks[id] = track.trackID }
        }
        return tracks
    }

    /// The drawings on a track of their own, over the footage's.
    private static func drawings(_ shown: [ShownInsert], _ media: [Int: SourceMedia], in composition: AVMutableComposition) throws -> CMPersistentTrackID? {
        guard !shown.isEmpty else { return nil }
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.nothing }
        var at = CMTime.zero
        let segments = shown.flatMap { one -> [AVCompositionTrackSegment] in
            let m = media[one.insert.source]!, target = CMTimeRange(start: max(at, time(one.range.lowerBound)), end: time(one.range.upperBound))
            let gap = target.start > at ? [AVCompositionTrackSegment(timeRange: CMTimeRange(start: at, end: target.start))] : []
            at = target.end
            return gap + [AVCompositionTrackSegment(url: m.url, trackID: m.videoTrack, sourceTimeRange: CMTimeRange(start: .zero, duration: CMTimeMultiplyByFloat64(target.duration, multiplier: one.rate)),
                                                    targetTimeRange: target)]
        }
        try track.validateSegments(segments)
        track.segments = segments
        return track.trackID
    }

    /// The voices, already at the speed of their pieces: AVFoundation's own speeding-up comes 0.2–0.3 ms late at every cut
    /// (measured: 0.2 s after 600 cuts).
    private static func voice(_ edit: VideoEdit, _ media: [Int: SourceMedia], in composition: AVMutableComposition) throws -> [(sources: Set<Int>, track: AVMutableCompositionTrack)] {
        try groups(edit).compactMap { group in
            guard group.contains(where: { media[$0]?.voices.isEmpty == false }),
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let segments = pieces(edit, group) { clip, target in
                guard let v = media[clip.source]?.voices[SourceMedia.key(clip.speed)] else { return [AVCompositionTrackSegment(timeRange: target)] }
                let start = time(clip.start / clip.speed)
                // The sound of most files ends a little before their picture: what there is plays, the rest is silence.
                let left = CMTime(value: Int64(v.seconds * VideoEdit.samples), timescale: scale) - start, length = min(left, target.duration)
                guard length > .zero else { return [AVCompositionTrackSegment(timeRange: target)] }
                let sound = AVCompositionTrackSegment(url: v.url, trackID: v.track, sourceTimeRange: CMTimeRange(start: start, duration: length),
                                                      targetTimeRange: CMTimeRange(start: target.start, duration: length))
                return [sound] + (length < target.duration ? [AVCompositionTrackSegment(timeRange: CMTimeRange(start: target.start + length, end: target.end))] : [])
            }
            try track.validateSegments(segments)
            track.segments = segments
            return (group, track)
        }
    }

    private static func pieces(_ edit: VideoEdit, _ sources: Set<Int>,
                               _ make: (VideoEdit.Clip, CMTimeRange) -> [AVCompositionTrackSegment]) -> [AVCompositionTrackSegment] {
        edit.placed.flatMap { p in
            let target = CMTimeRange(start: time(p.at), duration: time(p.clip.length))
            return sources.contains(p.clip.source) ? make(p.clip, target) : [AVCompositionTrackSegment(timeRange: target)]
        }
    }

    /// 8 ms in and out at every cut (two rooms' noise meeting is a click), and each piece's own volume.
    private static func faded(_ voice: (sources: Set<Int>, track: AVMutableCompositionTrack), _ edit: VideoEdit) -> AVAudioMixInputParameters {
        let p = AVMutableAudioMixInputParameters(track: voice.track)
        let fade = 0.008
        for piece in edit.placed where voice.sources.contains(piece.clip.source) && piece.clip.length > 4 * fade {
            let v = Float(piece.clip.volume), end = piece.at + piece.clip.length
            p.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: time(piece.at), end: time(piece.at + fade)))
            p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: time(end - fade), end: time(end)))
        }
        return p
    }

    // MARK: Music

    /// Under speech the music goes down by 9 dB.
    static let ducked = 0.35

    private static func music(_ file: SourceMedia.Voice, _ wanted: VideoEdit.Music, _ edit: VideoEdit, _ context: EditContext,
                              in composition: AVMutableComposition) throws -> AVAudioMixInputParameters {
        guard file.seconds > 1, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.nothing }
        let total = edit.seconds
        var segments: [AVCompositionTrackSegment] = [], at = 0.0
        while total - at > 0.001 {
            let length = min(file.seconds - 0.05, total - at)
            segments.append(AVCompositionTrackSegment(url: file.url, trackID: file.track, sourceTimeRange: CMTimeRange(start: .zero, duration: time(length)),
                                                      targetTimeRange: CMTimeRange(start: time(at), duration: time(length))))
            at += length
        }
        try track.validateSegments(segments)
        track.segments = segments
        let p = AVMutableAudioMixInputParameters(track: track)
        let loud = Float(wanted.volume), quiet = Float(wanted.volume * ducked)
        var level: Float = 0, free = 0.0
        /// Ramps may not touch each other.
        func go(_ to: Float, from: Double, seconds: Double) {
            let start = max(from, free), end = min(total, start + seconds)
            guard to != level, end - start > 0.01 else { return }
            p.setVolumeRamp(fromStartVolume: level, toEndVolume: to, timeRange: CMTimeRange(start: time(start), end: time(end)))
            (level, free) = (to, end + 0.001)
        }
        p.setVolume(0, at: .zero)
        let talk = speech(edit, context)
        if talk.first.map({ $0.lowerBound > 0.5 }) ?? true { go(loud, from: 0, seconds: 0.3) }
        for (i, t) in talk.enumerated() {
            go(quiet, from: max(0, t.lowerBound - 0.3), seconds: 0.25)
            if i + 1 < talk.count || total - t.upperBound > 1.5 { go(loud, from: t.upperBound + 0.2, seconds: 0.5) }
        }
        go(0, from: max(0, total - 1.2), seconds: 1.15)
        return p
    }

    /// Stretches with speech; a breath under 1.2 s doesn't bring the music up.
    static func speech(_ edit: VideoEdit, _ context: EditContext) -> [ClosedRange<Double>] {
        CaptionLayout.spoken(edit, context).reduce(into: []) { out, next in
            if let last = out.last, next.word.start - last.upperBound < 1.2 {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, next.word.end)
            } else {
                out.append(next.word.start...max(next.word.start, next.word.end))
            }
        }
    }

    // MARK: Instructions

    /// One per stretch of the same source, with or without a drawing over it.
    private static func instructions(_ edit: VideoEdit, _ tracks: [Int: CMPersistentTrackID], _ drawings: CMPersistentTrackID?, _ plan: EditPlan) -> [EditInstruction] {
        var runs: [(source: Int, from: Double, to: Double)] = []
        for p in edit.placed {
            let end = p.at + p.clip.length
            if let last = runs.last, last.source == p.clip.source { runs[runs.count - 1].to = end } else { runs.append((p.clip.source, p.at, end)) }
        }
        let edges = plan.inserts.flatMap { [time($0.range.lowerBound), time($0.range.upperBound)] }
        return runs.flatMap { run -> [EditInstruction] in
            let (from, to) = (time(run.from), time(run.to))
            let cuts = [from] + Array(Set(edges.filter { $0 > from && $0 < to })).sorted() + [to]
            return zip(cuts, cuts.dropFirst()).map { a, b in
                let drawn = plan.inserts.contains { time($0.range.lowerBound) <= a && b <= time($0.range.upperBound) }
                return EditInstruction(CMTimeRange(start: a, end: b), track: tracks[run.source]!, drawings: drawn ? drawings : nil, plan: plan)
            }
        }
    }
}

final class EditInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let track: CMPersistentTrackID
    let drawings: CMPersistentTrackID?
    let plan: EditPlan

    init(_ range: CMTimeRange, track: CMPersistentTrackID, drawings: CMPersistentTrackID? = nil, plan: EditPlan) {
        timeRange = range
        (self.track, self.drawings, self.plan) = (track, drawings, plan)
        requiredSourceTrackIDs = ([track] + (drawings.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }
}

/// Draws every frame, for the player and the file alike.
final class EditCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    static let context = CIContext(options: [.cacheIntermediates: false, .name: "video"])
    static let space = CGColorSpace(name: CGColorSpace.itur_709)!

    let sourcePixelBufferAttributes: [String: any Sendable]? =
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] =
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]

    func renderContextChanged(_ context: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let i = request.videoCompositionInstruction as? EditInstruction, let out = request.renderContext.newPixelBuffer() else {
            request.finish(with: EditComposer.Failure.nothing)
            return
        }
        let size = request.renderContext.size
        // A source whose last frame ends early leaves its colour, not a stopped export.
        let raw = request.sourceFrame(byTrackID: i.track).map { CIImage(cvPixelBuffer: $0) }
            ?? CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        let drawing = i.drawings.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
        let picture = i.plan.picture(raw, drawing: drawing, at: request.compositionTime.seconds, frame: size)
        Self.context.render(picture, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.space)
        request.finish(withComposedVideoFrame: out)
    }
}
