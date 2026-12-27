import Foundation
import Observation

/// A video or audio file dropped on the shelf or in the Studio (owner 2026-12-20, for a video editor's subtitles): "with times or text only?",
/// then the work with its progress and Cancel, then the file saved next to the media — and put on the shelf, ready to
/// drag into the video editor. The work runs off the main thread; the notch may close meanwhile.
@MainActor
@Observable
final class ShelfMediaJob {
    enum Phase: Equatable {
        case asking
        /// 0…1 of the whole job.
        case working(Double)
        case failed(String)
    }

    let url: URL
    private(set) var phase: Phase = .asking
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let flag = StopFlag()

    var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    /// `phase`: the notch snapshots show a job under way.
    init(url: URL, phase: Phase = .asking) {
        self.url = url
        self.phase = phase
    }

    /// `done` gets the saved file (the shelf adds it and says so).
    func start(_ format: Subtitles.Format, language: MediaTranscriber.Language = .saved(),
               done: @escaping @MainActor (URL) -> Void) {
        guard phase == .asking else { return }
        phase = .working(0)
        let url = url, flag = flag
        task = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<MediaTranscriber.Output, Error> in
                do {
                    return .success(try await MediaTranscriber.run(url, format: format, language: language,
                                                                   progress: { _, p in
                                                                       Task { @MainActor in self?.advance(p) }
                                                                   }, stop: { flag.isSet }))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !flag.isSet else { return }
            switch outcome {
            case .success(let out):
                WorksLog.add(out.file)
                done(out.file)
            case .failure(let error): self.phase = .failed(Self.message(error))
            }
        }
    }

    func cancel() {
        flag.set()
        task?.cancel()
    }

    private func advance(_ p: Double) {
        guard case .working(let was) = phase, p > was else { return }
        phase = .working(p)
    }

    /// What went wrong, in the interface language.
    nonisolated static func message(_ error: Error) -> String {
        switch error {
        case MediaTranscriber.Failure.unreadable:
            String(localized: "Couldn't read this file — it may be damaged.")
        case MediaTranscriber.Failure.noAudio: String(localized: "This file has no sound.")
        case MediaTranscriber.Failure.tooLong:
            String(localized: "This file is longer than 4 hours. Cut it into parts and drop them one by one.")
        case MediaTranscriber.Failure.noSpeech: String(localized: "No speech was heard in this file.")
        case MediaTranscriber.Failure.modelMissing: String(localized: "Speech model not installed")
        case MediaTranscriber.Failure.cannotWrite: String(localized: "Couldn't save the file.")
        default: String(localized: "Couldn't turn this file into text.")
        }
    }
}
