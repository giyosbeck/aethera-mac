import SwiftUI

/// Everything about how the video looks and sounds, by hand. Each control is one step of the same edit the AI works on.
struct VideoLookPanel: View {
    let project: VideoProject
    @State private var title = ""
    @State private var kind: VideoEdit.Title.Kind = .chapter

    var body: some View {
        ScrollView {
            if let edit = project.edit {
                VStack(alignment: .leading, spacing: Tokens.Space.m) {
                    picture(edit)
                    Divider()
                    captions(edit)
                    Divider()
                    titles(edit)
                    Divider()
                    if !edit.shownInserts.isEmpty {
                        drawings(edit)
                        Divider()
                    }
                    sound(edit)
                }
                .padding(Tokens.Space.m)
                .disabled(project.stage.isWorking || project.asking)
            }
        }
    }

    /// A control's value and what choosing another one does.
    private func choice<Value: Hashable>(_ value: Value, _ op: @escaping (Value) -> EditOp) -> Binding<Value> {
        Binding(get: { value }, set: { project.apply([op($0)]) })
    }

    @ViewBuilder private func picture(_ edit: VideoEdit) -> some View {
        SettingPicker("Frame", selection: choice(edit.ratio) { .frame($0, nil) }) {
            ForEach(VideoEdit.Ratio.allCases) { Text($0.rawValue).tag($0) }
        }
        SettingPicker("Picture", selection: choice(edit.fit) { .fit($0) }) {
            ForEach(VideoEdit.Fit.allCases) { Text($0.title).tag($0) }
        }
        SettingPicker("Colour", selection: choice(edit.look) { .look($0) }) {
            ForEach(VideoLook.all, id: \.name) { Text($0.title).tag($0.name) }
        }
        SettingRow("Accent") {
            HStack(spacing: Tokens.Space.s) { ForEach(VideoAccent.allCases) { swatch($0, chosen: $0 == edit.accent) } }
        }
        SettingToggle("Progress bar", isOn: choice(edit.progressBar) { .progressBar($0) })
    }

    private func swatch(_ accent: VideoAccent, chosen: Bool) -> some View {
        let c = accent.rgb
        return Button { project.apply([.accent(accent)]) } label: {
            Circle().fill(Color(red: c.red, green: c.green, blue: c.blue)).frame(width: 18, height: 18)
                .overlay { Circle().strokeBorder(Tokens.AppColor.textPrimary, lineWidth: chosen ? 2 : 0) }
        }
        .buttonStyle(.plain).help(accent.title).accessibilityLabel(accent.title).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private func captions(_ edit: VideoEdit) -> some View {
        SettingPicker("Captions", selection: choice(edit.captions?.style ?? "") { .captions(style: $0.isEmpty ? nil : $0, words: nil) }) {
            Text("Off").tag("")
            ForEach(CaptionStyle.all, id: \.name) { Text($0.title).tag($0.name) }
        }
        if let now = edit.captions, !now.key.isEmpty {
            SettingToggle("Key words only", isOn: choice(now.words == .key) { .captions(style: now.style, words: $0 ? .key : .all) })
        }
    }

    @ViewBuilder private func titles(_ edit: VideoEdit) -> some View {
        ForEach(edit.titles) { t in
            HStack(spacing: Tokens.Space.xs) {
                Button { if let r = edit.range(of: t) { project.seek(r.lowerBound + 0.6) } } label: {
                    Text(t.text).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                RowButton(symbol: "xmark", label: "Remove the title") { project.apply([.removeTitle(t.id)]) }
            }
        }
        SettingPicker("New title", selection: $kind) { ForEach(VideoEdit.Title.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
        GlassField("Its words, then Return", text: $title).onSubmit { add(edit) }
    }

    @ViewBuilder private func drawings(_ edit: VideoEdit) -> some View {
        Text("Drawings").font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary).accessibilityAddTraits(.isHeader)
        ForEach(edit.shownInserts, id: \.insert.id) { shown in
            HStack(spacing: Tokens.Space.xs) {
                Button { project.seek(shown.range.lowerBound + 1.5) } label: {
                    Text(edit.source(shown.insert.source)?.scene?.name ?? "").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                RowButton(symbol: "xmark", label: "Remove the drawing") { project.apply([.removeInsert(shown.insert.id)]) }
            }
        }
    }

    private func add(_ edit: VideoEdit) {
        let anchor: VideoEdit.Title.Anchor = switch kind {
        case .hook: .opening
        case .end: .ending
        default: edit.under(min(project.time, edit.seconds - 0.001)).map { .source(edit.clips[$0.index].source, $0.source) } ?? .opening
        }
        if project.apply([.title(.init(text: title, kind: kind, anchor: anchor))]) { title = "" }
    }

    @ViewBuilder private func sound(_ edit: VideoEdit) -> some View {
        SettingPicker("Speed", selection: choice(edit.clips.first?.speed ?? 1) { .speed($0, clip: nil) }) {
            ForEach(Array(Set([0.75, 0.9, 1, 1.05, 1.1, 1.15, 1.25, 1.5, 2, edit.clips.first?.speed ?? 1])).sorted(), id: \.self) {
                Text("\($0.formatted(.number.precision(.fractionLength(0...2))))×").tag($0)
            }
        }
        HStack {
            Button(edit.music.map { $0.url.deletingPathExtension().lastPathComponent } ?? String(localized: "Add music…"), systemImage: "music.note") {
                if let url = VideoPanels.music() { project.apply([.music(url, volume: edit.music?.volume ?? 0.5)]) }
            }
            .buttonStyle(.glassSecondary).lineLimit(1)
            if edit.music != nil { RowButton(symbol: "xmark", label: "Remove the music") { project.apply([.music(nil, volume: 0)]) } }
        }
        if let music = edit.music {
            SettingPicker("Music volume", selection: choice((music.volume * 10).rounded() / 10) { .music(music.url, volume: $0) }) {
                ForEach(Array(stride(from: 0.1, through: 1, by: 0.1)).map { ($0 * 10).rounded() / 10 }, id: \.self) { Text("\(Int(($0 * 100).rounded()))%").tag($0) }
            }
        }
    }
}

extension VideoEdit.Title.Kind {
    var title: String {
        switch self {
        case .hook: String(localized: "Opening line")
        case .chapter: String(localized: "Chapter")
        case .name: String(localized: "Name")
        case .number: String(localized: "Number")
        case .end: String(localized: "Last line")
        }
    }
}
