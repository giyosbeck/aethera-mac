import Foundation

/// Owner 2026-11-19 (a recorded phone call came to the CRM as one block of text): voice messages with
/// several people are written as a dialogue, "Spiker 1: … / Spiker 2: …". The voice is first split by speaker (the
/// offline diarizer Notes uses) and each turn is transcribed on its own: splitting a finished text afterwards glued
/// short replies ("ha, shunaqa") to the other person's line (the Uzbek model then gave one text per piece, not per word).
enum CRMDialogue {
    /// Shorter voice notes are one person talking: no diarizer run on them.
    nonisolated static let minSeconds = 15.0
    /// A turn shorter than this is noise or a breath, not words.
    nonisolated static let shortestTurn = 0.5
    /// Audio kept on each side of a turn, so a word at its edge is not cut.
    nonisolated static let pad = 0.15
    nonisolated static let sampleRate = 16_000.0

    /// A whole voice message as the CRM gets it: a dialogue when the diarizer hears two or more people who both said
    /// something, otherwise one text. nil when nothing was heard (the CRM marks the voice failed).
    static func transcribe(_ samples: [Float], engine: UzbekTranscriber, russian: Transcriber?,
                           prints: VoicePrints? = VoicePrints.load()) async -> String? {
        if Double(samples.count) / sampleRate >= minSeconds, (try? await engine.waitForForegroundQuiet()) != nil,
           let turns = await NotesPipeline.diarize(samples: samples) {
            let split = blocks(named(turns, prints))
            if Set(split.map(\.speaker)).count >= 2 {
                var parts: [(speaker: String, text: String)] = []
                for block in split {
                    if let text = await heard(Array(slice(samples, block)), engine: engine, russian: russian) {
                        parts.append((speaker: block.speaker, text: text))
                    }
                }
                if let dialogue = labelled(parts) { return dialogue }
            }
        }
        return await heard(samples, engine: engine, russian: russian)
    }

    /// One stretch of speech as text: the Uzbek model's, and the Russian one's Cyrillic when the speech was Russian
    /// (`CRMVoice.text`).
    static func heard(_ samples: [Float], engine: UzbekTranscriber, russian: Transcriber?) async -> String? {
        guard !samples.isEmpty else { return nil }
        let uzbek = try? await engine.transcribeInBackground(samples).text  // dictation goes first
        var heardRussian: Transcriber.Output?
        if let russian, CRMVoice.asksRussian(uzbek: uzbek) { heardRussian = try? await russian.transcribe(samples) }
        return CRMVoice.text(uzbek: uzbek, russian: heardRussian)
    }

    /// Diarizer voices a team member's print recognises carry the name ("@Botir"); others keep the diarizer's id.
    /// Two diarizer voices that are the same person become one — then a "dialogue" of one person is a monologue.
    nonisolated static func named(_ turns: [SpeakerTurn], _ prints: VoicePrints?) -> [SpeakerTurn] {
        guard let prints, !prints.people.isEmpty else { return turns }
        var names: [String: String] = [:]
        for speaker in Set(turns.map(\.speaker)) {
            if let print = VoicePrints.centroid(turns.filter { $0.speaker == speaker }), let name = prints.name(for: print) {
                names[speaker] = "@" + name
            }
        }
        return turns.map { turn in
            var copy = turn
            copy.speaker = names[turn.speaker] ?? turn.speaker
            return copy
        }
    }

    /// Diarizer turns in time order, tiny ones dropped, back-to-back turns of one voice joined into one.
    nonisolated static func blocks(_ turns: [SpeakerTurn]) -> [SpeakerTurn] {
        let kept: [SpeakerTurn] = turns.filter { $0.end - $0.start >= shortestTurn }.sorted { $0.start < $1.start }
        var out: [SpeakerTurn] = []
        for turn in kept {
            if let last = out.last, last.speaker == turn.speaker {
                out[out.count - 1] = SpeakerTurn(speaker: last.speaker, start: last.start, end: max(last.end, turn.end))
            } else {
                out.append(SpeakerTurn(speaker: turn.speaker, start: turn.start, end: turn.end))
            }
        }
        return out
    }

    /// The samples of one turn, with `pad` seconds on each side, clamped to the voice.
    nonisolated static func slice(_ samples: [Float], _ turn: SpeakerTurn) -> ArraySlice<Float> {
        let from = max(0, Int((turn.start - pad) * sampleRate))
        let to = min(samples.count, Int((turn.end + pad) * sampleRate))
        return from < to ? samples[from..<to] : []
    }

    /// The dialogue text: one line per turn, speakers numbered in the order they first speak. Turns with no words
    /// are left out and the turns around them joined when they are the same speaker. nil when fewer than two
    /// speakers said something — then the voice is written as one text, as before.
    nonisolated static func labelled(_ parts: [(speaker: String, text: String)]) -> String? {
        var order: [String] = []
        var lines: [(speaker: String, text: String)] = []
        for part in parts {
            let text = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if !order.contains(part.speaker) { order.append(part.speaker) }
            if let last = lines.last, last.speaker == part.speaker {
                lines[lines.count - 1] = (speaker: last.speaker, text: last.text + " " + text)
            } else {
                lines.append((speaker: part.speaker, text: text))
            }
        }
        guard order.count >= 2 else { return nil }
        // A recognised team member by name; anyone else "Spiker N", numbered among the unnamed in speaking order.
        let unnamed = order.filter { !$0.hasPrefix("@") }
        return lines.map { line in
            let label = line.speaker.hasPrefix("@")
                ? String(line.speaker.dropFirst())
                : "Spiker \((unnamed.firstIndex(of: line.speaker) ?? 0) + 1)"
            return "\(label): \(line.text)"
        }.joined(separator: "\n")
    }
}
