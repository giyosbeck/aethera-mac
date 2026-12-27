import SwiftUI

/// The Create side of the Video page: a topic becomes a drawn, spoken video.
struct FilmDesk: View {
    @Bindable var state: AppWindowState
    @State private var filter: Filter = .all
    @State private var search = ""

    var body: some View {
        FilmOrderCard(order: $state.film, connected: LLMConfig.current() != nil, start: start) {
            state.settingsTab = .aethera
            state.section = .settings
        }
        if !state.videos.projects.isEmpty { VideoList(videos: state.videos) }
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Looks").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary).accessibilityAddTraits(.isHeader)
                Text("\(FilmStyle.all.count) looks. Pick several to get one video in each.").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                Spacer(minLength: Tokens.Space.m)
                GlassField.search("Search looks", text: $search).frame(width: Tokens.Video.search)
            }
            ScrollView(.horizontal) { GlassTabs(tabs: Filter.each, selection: $filter, title: \.title) }
                .scrollIndicators(.never).scrollClipDisabled()
        }
        if found.isEmpty {
            Text("Nothing found.").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Tokens.Video.card.width), spacing: Tokens.Space.l, alignment: .top)], spacing: Tokens.Space.l) {
            ForEach(found) { style in
                FilmStyleCard(style: style, chosen: state.film.styles.contains(style.id)) { state.film.toggle(style) }
            }
        }
    }

    private var found: [FilmStyle] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return FilmStyle.all.filter { filter.takes($0) && (words.isEmpty || ($0.name + " " + $0.about).localizedStandardContains(words)) }
    }

    /// The next topic is often made the same way: only the words go, and only once they are a script (`onScript`).
    private func start() { state.videos.start(state.film) }

    /// "All" and the groups of looks.
    private enum Filter: Hashable, Identifiable {
        case all
        case group(FilmStyle.Group)
        var id: Self { self }

        static let each: [Filter] = [.all] + FilmStyle.Group.allCases.map { .group($0) }

        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .group(let group): group.title
            }
        }

        func takes(_ style: FilmStyle) -> Bool {
            switch self {
            case .all: true
            case .group(let group): style.group == group
            }
        }
    }
}

extension FilmOrder {
    mutating func toggle(_ style: FilmStyle) {
        if styles.contains(style.id) { styles.removeAll { $0 == style.id } } else { styles.append(style.id) }
    }
}

/// Tier 3 — what the video is about and how it is made.
private struct FilmOrderCard: View {
    @Binding var order: FilmOrder
    let connected: Bool
    let start: () -> Void
    let connect: () -> Void

    var body: some View {
        GlassCard(spacing: Tokens.Space.m) {
            GlassEditor("What is the video about? A topic, or your whole text", text: $order.topic)
            looks
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Tokens.Video.question), spacing: Tokens.Space.xl, alignment: .leading)],
                      alignment: .leading, spacing: Tokens.Space.m) {
                SettingRow("How long?") { GlassTabs(tabs: FilmOrder.Length.allCases, selection: $order.length, title: \.title) }
                SettingRow("Shape") { GlassTabs(tabs: [.tall, .wide, .square], selection: $order.shape, title: \.rawValue) }
                SettingPicker("Language", selection: $order.language) {
                    Text("Same as the text").tag(FilmLanguage?.none)
                    ForEach(FilmLanguage.allCases) { Text(verbatim: $0.title).tag(FilmLanguage?.some($0)) }
                }
                SettingToggle("Aethera tells the story aloud", isOn: $order.voiced)
                SettingToggle("Captions", isOn: $order.captions).disabled(!order.voiced)
                SettingToggle("The AI draws every scene itself", isOn: $order.drawnByAI)
            }
            HStack(spacing: Tokens.Space.m) {
                MusicButton(music: $order.music)
                Spacer()
                Button(order.styles.count > 1 ? "Make \(order.styles.count) videos" : "Make the video", action: start)
                    .buttonStyle(.glassPrimary).controlSize(.extraLarge).disabled(!order.ready).keyboardShortcut(.return, modifiers: .command)
            }
            note
        }
    }

    private var looks: some View {
        FlowRow {
            if order.styles.isEmpty, let first = FilmStyle.usual {
                Chip(text: first.name, symbol: "paintpalette")
            }
            ForEach(order.styles.compactMap(FilmStyle.named)) { style in
                Chip(text: style.name, symbol: "paintpalette") { order.toggle(style) }
            }
        }
    }

    @ViewBuilder private var note: some View {
        if connected {
            SettingNote(order.drawnByAI ? "The AI you connected writes the script and draws the scenes: about \(order.requests) requests. The voice and the video are made on this Mac."
                                        : "The AI you connected writes the script in one request. The voice, the drawings and the video are made on this Mac.")
        } else {
            HStack(spacing: Tokens.Space.s) {
                SettingNote("No AI is connected: write the whole text yourself and it becomes the video. With an AI a topic is enough.")
                Button("Connect an AI", action: connect).buttonStyle(.glassSecondary)
            }
        }
    }
}

extension FilmOrder.Length {
    var title: String {
        switch self {
        case .half: String(localized: "30 sec")
        case .one: String(localized: "1 min")
        case .three: String(localized: "3 min")
        case .five: String(localized: "5 min")
        }
    }
}

extension FilmLanguage {
    var title: String {
        switch self {
        case .uzbek: "Oʻzbekcha"
        case .russian: "Русский"
        case .english: "English"
        }
    }
}
