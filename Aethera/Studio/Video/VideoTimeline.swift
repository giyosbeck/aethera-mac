import AVFoundation
import SwiftUI

/// The video from left to right: its pieces with their pictures and sound, the titles over them, and where it is now.
/// A click goes there and chooses the piece; the ends of the chosen piece can be dragged.
struct VideoTimeline: View {
    let project: VideoProject
    @State private var film = Filmstrip()
    /// Points a second; nil: everything fits.
    @State private var zoom: Double?
    @State private var dragging: (id: UUID, start: Double, end: Double)?

    var body: some View {
        VStack(spacing: Tokens.Space.xs) {
            GeometryReader { space in
                let seconds = max(project.edit?.seconds ?? 0, 0.1)
                let scale = zoom ?? Double(space.size.width) / seconds
                ScrollView(.horizontal) {
                    ZStack(alignment: .topLeading) {
                        if let edit = project.edit {
                            titles(edit, scale)
                            drawings(edit, scale)
                            pieces(edit, scale).offset(y: Tokens.Video.titles)
                            handles(edit, scale).offset(y: Tokens.Video.titles)
                        }
                        Playhead(project: project, scale: scale)
                    }
                    .frame(width: max(CGFloat(seconds * scale), space.size.width), height: Tokens.Video.titles + Tokens.Video.strip, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { go(Double($0.location.x) / scale) })
                }
                .scrollIndicators(zoom == nil ? .never : .automatic)
            }
            .frame(height: Tokens.Video.titles + Tokens.Video.strip + Tokens.Space.s)
            HStack(spacing: Tokens.Space.s) {
                Text(summary).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                Spacer()
                RowButton(symbol: "minus.magnifyingglass", label: "Zoom out") { change(0.6) }
                RowButton(symbol: "arrow.left.and.right", label: "Show everything") { zoom = nil }
                RowButton(symbol: "plus.magnifyingglass", label: "Zoom in") { change(1.7) }
            }
        }
        .padding(.horizontal, Tokens.Space.m).padding(.top, Tokens.Space.s).padding(.bottom, Tokens.Space.xs)
        .environment(\.onGlass, true)
        .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous))
        .task(id: project.isOpen) { await film.load(project) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
    }

    private var summary: String {
        guard let edit = project.edit else { return "" }
        let played = Set(edit.clips.map(\.source)), whole = edit.sources.filter { $0.scene == nil || played.contains($0.id) }.reduce(0) { $0 + $1.seconds }
        return String(localized: "Pieces: \(edit.clips.count) · \(EditOp.time(edit.seconds)) out of \(EditOp.time(whole))")
    }

    private func change(_ by: Double) {
        let now = zoom ?? 900 / max(project.edit?.seconds ?? 1, 1)
        zoom = min(max(now * by, Tokens.Video.zoom.lowerBound), Tokens.Video.zoom.upperBound)
    }

    private func go(_ seconds: Double) {
        guard let edit = project.edit else { return }
        project.seek(seconds)
        project.selected = edit.under(min(seconds, edit.seconds - 0.001)).map { edit.clips[$0.index].id }
    }

    // MARK: Pieces

    private func pieces(_ edit: VideoEdit, _ scale: Double) -> some View {
        Canvas { canvas, size in
            for (clip, at) in edit.placed {
                let rect = CGRect(x: at * scale, y: 0, width: max(1, clip.length * scale - 1), height: size.height)
                let shape = Path(roundedRect: rect, cornerRadius: min(6, rect.width / 2))
                canvas.fill(shape, with: .color(Tokens.Video.clip))
                canvas.drawLayer { inside in
                    inside.clip(to: shape)
                    let wide = film.width(clip.source, height: size.height)
                    if wide > 0 {
                        for x in stride(from: rect.minX, to: rect.maxX, by: wide) {
                            let moment = clip.start + (x - rect.minX + wide / 2) / scale * clip.speed
                            guard let image = film.picture(clip.source, near: moment) else { continue }
                            inside.draw(Image(decorative: image, scale: 1), in: CGRect(x: x, y: 0, width: wide, height: size.height))
                        }
                    }
                    wave(clip, in: rect, scale, &inside)
                }
                if clip.id == project.selected { canvas.stroke(shape, with: .color(Tokens.AppColor.highlight), lineWidth: 2.5) }
            }
        }
        .frame(width: CGFloat(edit.seconds * scale), height: Tokens.Video.strip)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func wave(_ clip: VideoEdit.Clip, in rect: CGRect, _ scale: Double, _ canvas: inout GraphicsContext) {
        guard let map = project.context.speech[clip.source], !map.levels.isEmpty else { return }
        let height = rect.height * 0.38
        var path = Path()
        for x in stride(from: rect.minX, to: rect.maxX, by: 2) {
            let i = Int((clip.start + (x - rect.minX) / scale * clip.speed) / SpeechMap.step)
            guard map.levels.indices.contains(i) else { continue }
            // −60…−10 dB is what a voice moves between.
            let loud = CGFloat(min(max((map.levels[i] + 60) / 50, 0.03), 1))
            path.addRect(CGRect(x: x, y: rect.maxY - height * loud, width: 1, height: height * loud))
        }
        canvas.fill(path, with: .color(Tokens.Video.wave))
    }

    // MARK: Titles

    private func titles(_ edit: VideoEdit, _ scale: Double) -> some View {
        ForEach(edit.titles) { title in
            if let range = edit.range(of: title) {
                Text(title.text).font(Tokens.Text.caption.weight(.medium)).lineLimit(1).foregroundStyle(Tokens.AppColor.userText)
                    .padding(.horizontal, Tokens.Space.xs)
                    .frame(width: max(18, (range.upperBound - range.lowerBound) * scale), height: Tokens.Video.titles - Tokens.Space.xs, alignment: .leading)
                    .background(Tokens.Glass.tint, in: RoundedRectangle(cornerRadius: Tokens.Space.xs))
                    .offset(x: range.lowerBound * scale)
                    .onTapGesture { project.seek(range.lowerBound + 0.6) }
            }
        }
    }

    private func drawings(_ edit: VideoEdit, _ scale: Double) -> some View {
        ForEach(edit.shownInserts, id: \.insert.id) { shown in
            Label(edit.source(shown.insert.source)?.scene?.name ?? "", systemImage: "paintbrush.pointed.fill")
                .font(Tokens.Text.caption.weight(.medium)).lineLimit(1).foregroundStyle(Tokens.Video.onPicture)
                .padding(.horizontal, Tokens.Space.xs)
                .frame(width: max(18, (shown.range.upperBound - shown.range.lowerBound) * scale - 1), height: Tokens.Video.titles - Tokens.Space.xs, alignment: .leading)
                .background(Tokens.Video.drawing, in: RoundedRectangle(cornerRadius: Tokens.Space.xs))
                .offset(x: shown.range.lowerBound * scale)
                .onTapGesture { project.seek(min(shown.range.lowerBound + 1.5, shown.range.upperBound - 0.4)) }
                .contextMenu { Button("Remove the drawing", role: .destructive) { project.apply([.removeInsert(shown.insert.id)]) }.disabled(project.stage.isWorking || project.asking) }
        }
    }

    // MARK: Ends of the chosen piece

    @ViewBuilder private func handles(_ edit: VideoEdit, _ scale: Double) -> some View {
        if let p = edit.placed.first(where: { $0.clip.id == project.selected }), !project.stage.isWorking, !project.asking {
            let start = dragging?.start ?? p.clip.start, end = dragging?.end ?? p.clip.end
            handle.offset(x: (p.at + (start - p.clip.start) / p.clip.speed) * scale)
                .gesture(pull(p.clip, scale) { clip, by in (clip.start + by, clip.end) })
            handle.offset(x: (p.at + (end - p.clip.start) / p.clip.speed) * scale - Tokens.Video.handle)
                .gesture(pull(p.clip, scale) { clip, by in (clip.start, clip.end + by) })
        }
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 3).fill(Tokens.AppColor.highlight)
            .frame(width: Tokens.Video.handle, height: Tokens.Video.strip)
            .overlay { Capsule().fill(Tokens.Video.onPicture).frame(width: 2, height: 18) }
            .contentShape(Rectangle().inset(by: -4))
            .accessibilityHidden(true)
    }

    private func pull(_ clip: VideoEdit.Clip, _ scale: Double, _ to: @escaping (VideoEdit.Clip, Double) -> (Double, Double)) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { move in
            let new = to(clip, Double(move.translation.width) / scale * clip.speed)
            dragging = (clip.id, new.0, new.1)
        }
        .onEnded { _ in
            if let d = dragging { project.apply([.trimClip(d.id, start: d.start, end: d.end)]) }
            dragging = nil
        }
    }
}

/// Where the video is now; alone, so that only this line is drawn while it plays.
private struct Playhead: View {
    let project: VideoProject
    let scale: Double

    var body: some View {
        Capsule().fill(Tokens.Brand.redline)
            .frame(width: Tokens.Video.playhead, height: Tokens.Video.titles + Tokens.Video.strip)
            .offset(x: project.time * scale - Tokens.Video.playhead / 2)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Small pictures of the footage, a hundred or so per file, taken once.
@MainActor
@Observable
final class Filmstrip {
    private var pictures: [Int: [(time: Double, image: CGImage)]] = [:]

    func load(_ project: VideoProject) async {
        for (id, one) in project.media where pictures[id] == nil {
            guard let source = project.edit?.source(id) else { continue }
            let maker = AVAssetImageGenerator(asset: AVURLAsset(url: one.url))
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: 240, height: 120)
            let step = max(1, source.seconds / 140)
            (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (CMTime(seconds: step, preferredTimescale: 600), CMTime(seconds: step, preferredTimescale: 600))
            let times = stride(from: 0, to: source.seconds, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }
            var got: [(Double, CGImage)] = []
            for await frame in maker.images(for: times) {
                if Task.isCancelled { return }
                if case .success(let asked, let image, _) = frame { got.append((asked.seconds, image)) }
                if got.count % 20 == 0 { pictures[id] = got.sorted { $0.0 < $1.0 } }
            }
            pictures[id] = got.sorted { $0.0 < $1.0 }
        }
    }

    func width(_ source: Int, height: CGFloat) -> CGFloat {
        guard let first = pictures[source]?.first?.image, first.height > 0 else { return 0 }
        return max(12, height * CGFloat(first.width) / CGFloat(first.height))
    }

    func picture(_ source: Int, near time: Double) -> CGImage? {
        guard let list = pictures[source], !list.isEmpty else { return nil }
        var low = 0, high = list.count - 1
        while low < high {
            let mid = (low + high) / 2
            if list[mid].time < time { low = mid + 1 } else { high = mid }
        }
        return low > 0 && time - list[low - 1].time < list[low].time - time ? list[low - 1].image : list[low].image
    }
}
