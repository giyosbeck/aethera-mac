import AppKit
import SwiftUI

/// The notch's Research tab (owner 2026-11-14: "add research to the notch, in the top row by the files"): the job
/// running now — topic, step, progress, Stop — and the latest reports, one click to open.
struct NotchResearchView: View {
    let model: NotchModel
    @State private var reports: [URL] = []

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            NotchWidget(fill: true) {
                if let r = model.research {
                    Label(r.topic, systemImage: "magnifyingglass").font(Tokens.Font.title).lineLimit(1)
                    Text(r.step).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(2)
                    ResearchProgressBar(progress: r.progress)
                    HStack {
                        Text(timerInterval: r.started...Date.distantFuture, countsDown: false)
                            .font(Tokens.Font.mono).foregroundStyle(Tokens.Color.textSecondary)
                        Spacer()
                        NotchButton(symbol: "stop.fill", title: String(localized: "Stop"), role: .danger) { model.onStopResearch?() }
                    }
                } else {
                    Label("No research running", systemImage: "doc.text.magnifyingglass").font(Tokens.Font.title)
                    Text("Say “Aethera, research …” — a short summary, or a full report with sources.")
                        .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                }
            }
            NotchWidget(fill: true) {
                Text("Reports").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                if reports.isEmpty {
                    Text("None yet").font(Tokens.Font.body).foregroundStyle(Tokens.Color.textSecondary)
                } else {
                    ForEach(reports.prefix(3), id: \.self) { url in
                        Button { BrowserOpener.open(url, in: .systemDefault) } label: {
                            Label(Self.title(of: url), systemImage: "doc.text").font(Tokens.Font.body).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { reports = AppWindowState.files(in: ResearchReport.folder).filter { $0.pathExtension == "html" } }
        .onChange(of: model.research == nil) { _, ended in
            if ended { reports = AppWindowState.files(in: ResearchReport.folder).filter { $0.pathExtension == "html" } }
        }
    }

    /// "Bridge II — research 2026-11-14 1206.html" → "Bridge II".
    nonisolated static func title(of url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        return name.components(separatedBy: " — research").first ?? name
    }
}

/// A thin bar for the research's progress (the music one seeks; this one only shows).
struct ResearchProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Color.surfaceHover)
                Capsule().fill(Tokens.Color.accent).frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: Tokens.Space.xs)
        .animation(Tokens.Motion.expand, value: progress)
    }
}
