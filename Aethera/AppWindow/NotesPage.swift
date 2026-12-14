import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Notes of calls and meetings (plan C3): start/stop a recording, transcribe an audio or video file, and every note
/// written — open it, show it in Finder, or move it to the Trash (asked first).
struct NotesPage: View {
    @Bindable var state: AppWindowState
    let notes: NotesController
    @State private var deleting: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                PageHeader(title: "Notes",
                           subtitle: "Record a call or meeting — the transcript is made on this Mac, the summary and action items by your AI.") {
                    Button("Transcribe a file…") { pickFile() }.disabled(notes.phase.isBusy)
                    Button("Show folder") { NSWorkspace.shared.open(state.notesFolder) }
                }
                status
                settings
                if state.notes.isEmpty {
                    AppCard {
                        Text("No notes yet").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        Text("Say “Aethera, take notes” when a call starts, press the notes button beside “Talk to Aethera” in the notch, or drop a recording on the notch.")
                            .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    }
                }
                ForEach(state.notes, id: \.self) { row($0) }
            }
            .padding(Tokens.Space.xl)
            .frame(maxWidth: Tokens.AppSize.pageMaxWidth, alignment: .leading)
        }
        .onChange(of: notes.phase) { _, phase in if phase == .idle { state.loadNotes() } }
        .confirmationDialog("Move this note to the Trash?", isPresented: Binding(get: { deleting != nil },
                                                                                 set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) { if let page = deleting { state.deleteNote(page) } }
        } message: {
            Text("The page, its transcript and any kept audio go to the Trash — you can still put them back from there.")
        }
    }

    @ViewBuilder private var status: some View {
        AppCard {
            switch notes.phase {
            case .idle:
                HStack(alignment: .top, spacing: Tokens.Space.m) {
                    VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                        Text("Ready to take notes").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        Text("Your microphone is you; what the Mac plays is the others. Tell everyone they are being recorded.")
                            .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                        if let problem = notes.problem {
                            StatusPill(text: problem, kind: .needed)
                        }
                    }
                    Spacer()
                    Button("Start recording") { Task { _ = await notes.start() } }
                        .buttonStyle(BrandButtonStyle())
                }
            case .recording(let since):
                HStack(spacing: Tokens.Space.m) {
                    Label { Text(timerInterval: since...Date.distantFuture, countsDown: false).monospacedDigit() } icon: {
                        Image(systemName: "record.circle").foregroundStyle(Tokens.Brand.redline)
                    }
                    .font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    Text("Recording — the transcript is written as you talk.")
                        .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    Spacer()
                    Button("Stop and write the note") { _ = notes.stop() }.buttonStyle(BrandButtonStyle())
                }
            case .processing(let title, let step, let progress):
                VStack(alignment: .leading, spacing: Tokens.Space.s) {
                    Text("Writing “\(NotesPhase.shown(title))”").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    ProgressView(value: progress).tint(Tokens.AppColor.highlight)
                    Text(NotesPhase.shown(step)).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                }
            }
        }
    }

    private var settings: some View {
        AppCard { NotesAudioToggle(settings: state.settings) }
    }

    private func row(_ page: URL) -> some View {
        AppCard {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Label(NoteStore.title(of: page), systemImage: "doc.text")
                        .font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    Text(Self.when(page)).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                }
                Spacer()
                Button("Open") { NSWorkspace.shared.open(page) }
                Button { NSWorkspace.shared.activateFileViewerSelecting([page]) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Show in Finder")
                Button { deleting = page } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Move to Trash")
            }
        }
    }

    /// "2026-11-17 1405 — …" → "17 Nov, 14:05".
    private static func when(_ page: URL) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        let stamp = String(page.lastPathComponent.prefix(15))
        return f.date(from: stamp)?.formatted(.dateTime.day().month(.abbreviated).hour().minute()) ?? ""
    }

    /// Audio or video only; the pipeline reads it offline (no echo filter — one recording for everyone).
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .audiovisualContent]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Pick a recording — a note with its transcript and summary is written from it.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        notes.transcribe(file: url)
    }
}

/// Notes page → keep the audio of recorded calls (off by default; impossible while Data is Minimal).
private struct NotesAudioToggle: View {
    @Bindable var settings: AppSettings

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Space.m) {
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text("Keep the audio of recorded calls").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                Text(detail)
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            Toggle("Keep the audio of recorded calls", isOn: $settings.notesKeepAudio)
                .toggleStyle(.switch).labelsHidden()
        }
        .disabled(!settings.dataLevel.keepsAudio)
    }

    private var detail: LocalizedStringKey {
        if !settings.dataLevel.keepsAudio { return "Settings → Data is Minimal, so audio is never kept." }
        return settings.notesKeepAudio ? "On: kept beside each note as a small audio file."
            : "Off: the recording is deleted once its note is written."
    }
}
