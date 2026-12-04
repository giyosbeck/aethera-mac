import AVFoundation
import Foundation
@preconcurrency import TDLibKit

/// F4 of Aethera CRM (owner 2026-11-17: "audio serverga yuklanmaydi — Aethera Mac oladi va matnga aylantiradi"): the CRM
/// keeps only Telegram references to the group's voice messages. Here they are downloaded with the owner's own
/// Telegram, turned into text on this Mac (tinyasr's uz model) and only the text goes back to the CRM.
/// The audio never leaves this Mac; downloaded files stay in TDLib's own cache.
enum CRMVoice {
    /// The app's Uzbek instance (AetheraApp sets it), so the model is loaded once for dictation and for this.
    @MainActor static var engine: UzbekTranscriber?
    /// The app's Russian/English engine (AetheraApp sets it): Russian voice notes come back in Cyrillic.
    @MainActor static var russian: Transcriber?

    /// Owner 2026-11-19: Russian voice notes should reach the CRM in Cyrillic. The Uzbek model writes every voice in
    /// Uzbek Latin, Russian too ("koroche, ya khochu, chto…"), so the Russian engine hears the same audio when the Uzbek
    /// text does not read as Uzbek or is empty. Uzbek with a few Russian words ("karochi", "davay") stays Uzbek.
    nonisolated static func asksRussian(uzbek: String?) -> Bool {
        let u = uzbek?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return u.isEmpty || !UzbekText.mostlyUzbek(u)
    }

    /// The text for the CRM: the Russian engine's when it wrote Russian letters, else the Uzbek one; nil when neither
    /// heard words (the CRM then marks the voice failed). tinyasr has no confidence: its en-ru model writing Russian
    /// letters is the decision (it is asked only when the uz text does not read as Uzbek, `asksRussian`), except over a
    /// one-word Uzbek reply ("mayli", "ha") — the en-ru model writes those in Cyrillic too.
    nonisolated static func text(uzbek: String?, russian: Transcriber.Output?) -> String? {
        if let p = russian, !UzbekText.uzbekWord(uzbek ?? "") {
            let t = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.range(of: "[а-яё]", options: [.regularExpression, .caseInsensitive]) != nil { return t }
        }
        let u = uzbek?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return u.isEmpty ? nil : u
    }

    nonisolated static let remoteTrigger = Notification.Name("uz.aethera.mac.crm-voice")

    struct Outcome: Equatable, Sendable {
        var done = 0
        var failed = 0
        var error: String?
    }

    struct Page: Decodable { let items: [Item] }
    struct Item: Decodable, Sendable {
        let id: String
        let chatId: Int64
        let messageId: Int64
    }

    /// TDLib's id for a supergroup message is the server id shifted left 20 bits (CRMSync.serverId undoes it).
    nonisolated static func tdMessageId(_ serverId: Int64) -> Int64 { serverId << 20 }

    /// Any audio file as 16 kHz mono floats, the input the speech models take. Telegram voice notes are Ogg Opus, which
    /// AVFoundation reads on this macOS.
    nonisolated static func samples(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw URLError(.cannotDecodeContentData) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? URLError(.cannotDecodeContentData) }
        var out: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            out += chunk
        }
        if reader.status == .failed { throw reader.error ?? URLError(.cannotDecodeContentData) }
        return out
    }

    nonisolated static func request(_ config: CRMSync.Config, _ method: String, _ path: String, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: config.url.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }
}

extension TelegramService {
    /// Works through the CRM's pending voice messages, oldest first, up to `limit` in one run. A message that cannot
    /// be fetched, read or heard is reported as failed so the queue moves on (the CRM may retry failed ones).
    func transcribeCRMVoice(limit: Int = 300, progress: @escaping @MainActor (String) -> Void) async -> CRMVoice.Outcome {
        guard let config = CRMSync.builtIn else { return .init(error: "This build has no CRM settings.") }
        guard let client, isReady else { return .init(error: "Connect Telegram first.") }
        guard let engine = CRMVoice.engine else { return .init(error: "The Uzbek speech model is not available.") }
        let russian = CRMVoice.russian
        var outcome = CRMVoice.Outcome()
        while outcome.done + outcome.failed < limit {
            let page: CRMVoice.Page
            do {
                let (data, response) = try await URLSession.shared.data(for: CRMVoice.request(config, "GET", "v1/voice/pending"))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                page = try JSONDecoder().decode(CRMVoice.Page.self, from: data)
            } catch {
                outcome.error = "The CRM's voice queue could not be read: \(error.localizedDescription)"
                return outcome
            }
            if page.items.isEmpty { break }
            for item in page.items {
                // Only the AETHERA group: a CRM that names another chat gets nothing from the owner's Telegram.
                let text = item.chatId == config.groupId
                    ? await transcript(of: item, client: client, engine: engine, russian: russian) : nil
                let body: [String: String] = text.map { ["status": "done", "transcript": $0] } ?? ["status": "failed"]
                guard let json = try? JSONEncoder().encode(body),
                      let (_, response) = try? await URLSession.shared.data(for: CRMVoice.request(config, "POST", "v1/voice/\(item.id)/transcript", body: json)),
                      (response as? HTTPURLResponse)?.statusCode == 200 else {
                    outcome.error = "The CRM did not take a transcript."
                    return outcome
                }
                if text == nil { outcome.failed += 1 } else { outcome.done += 1 }
                progress("Voice messages: \(outcome.done) done, \(outcome.failed) failed")
            }
        }
        return outcome
    }

    private func transcript(of item: CRMVoice.Item, client: TDLibClient, engine: UzbekTranscriber,
                            russian: Transcriber?) async -> String? {
        guard let message = try? await client.getMessage(chatId: item.chatId, messageId: CRMVoice.tdMessageId(item.messageId)) else { return nil }
        let fileId: Int? = switch message.content {
        case .messageVoiceNote(let v): v.voiceNote.voice.id
        case .messageAudio(let a): a.audio.audio.id
        case .messageVideoNote(let v): v.videoNote.video.id
        default: nil
        }
        guard let fileId,
              let file = try? await client.downloadFile(fileId: fileId, limit: 0, offset: 0, priority: 1, synchronous: true),
              file.local.isDownloadingCompleted, !file.local.path.isEmpty,
              let samples = try? await CRMVoice.samples(URL(fileURLWithPath: file.local.path)), !samples.isEmpty else { return nil }
        return await CRMDialogue.transcribe(samples, engine: engine, russian: russian)
    }
}
