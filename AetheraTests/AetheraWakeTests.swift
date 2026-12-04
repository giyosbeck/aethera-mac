import Foundation
import Testing
@testable import Aethera

/// The wake word is "Aethera" (owner 2026-11-14: "not Jarvis — call it by the project's name"). Spellings below are
/// what Parakeet actually wrote for synthetic English/Russian takes and the owner's own "Ay-se-ra" in his video.
@Suite("Aethera wake word", .serialized)
struct AetheraWakeTests {
    @Test("Every measured spelling wakes at the start: English 'Ethera', Russian 'Айсера/Айтира', the owner's 'Isera'")
    func measuredSpellingsWake() {
        for s in ["Ethera, what time is it?", "Hey Ethera, open Safari.", "Айсера.", "Айтира, открой сафари.",
                  "Isera, Katurai Chas.", "Aethera, open Telegram", "Salom, Aethera, soat necha?"] {
            #expect(WakePhrase.startsWithWake(s), "should wake: \(s)")
        }
    }

    @Test("The name split in two by the recogniser still wakes — only at the start and only as a whole word")
    func splitName() {
        #expect(WakePhrase.startsWithWake("A Syrah"))
        #expect(WakePhrase.startsWithWake("И Сера, который час."))
        #expect(WakePhrase.startsWithWake("A tira, Akroi Safari."))
        #expect(!WakePhrase.startsWithWake("I searched a business"))  // the owner's video: must NOT wake
        #expect(!WakePhrase.startsWithWake("A terabyte is a lot"))
        #expect(!WakePhrase.startsWithWake("We drank a Syrah"))  // not at the start
    }

    @Test("His real voice-lesson spellings wake: accents dropped, near spellings of the name accepted")
    func voiceLessonSpellings() {
        // What Parakeet wrote for the owner's "Ay-se-ra" in one lesson (2026-11-14) — before this, none of his calls woke it.
        for s in ["Aísérá, открой почту", "Aizeras, open mail", "Асера, который час", "Айцера, включи музыку",
                  "Aseta, what time is it", "Ethereum, open Telegram", "Айср."] {
            #expect(WakePhrase.startsWithWake(s), "should wake: \(s)")
        }
        #expect(WakePhrase.strip("Aísérá, открой почту") == "открой почту")
        #expect(WakePhrase.strip("Aizeras, open mail") == "open mail")
    }

    @Test("Real words two letters from the name never wake it: Other, Opera, Esther, Camera, Опера, Сфера")
    func nearWordsDont() {
        for s in ["Other people say so", "Opera is my browser", "Esther called", "Camera is on", "Опера в субботу",
                  "Сфера влияния", "Asked him already", "Hello there", "There is a meeting", "Alert me at five",
                  "Arena tickets please", "Either way works"] {
            #expect(!WakePhrase.startsWithWake(s), "must not wake: \(s)")
        }
    }

    @Test("A near miss is reported as its first word only, and only when it looks like the name")
    func nearMiss() {
        #expect(WakePhrase.nearMiss("Ayzaro, open mail") == "ayzaro")  // 3 edits: logged, not woken
        #expect(WakePhrase.nearMiss("Please open my mail") == nil)
        #expect(WakePhrase.nearMiss("Ethera, open mail") == nil)  // that one woke
    }

    @Test("Aethera no longer wakes it, and the name in the middle of a sentence doesn't either")
    func notAetheraNotMidSentence() {
        #expect(!WakePhrase.startsWithWake("Jarvis, open YouTube"))  // the old name no longer wakes it
        #expect(!WakePhrase.startsWithWake("I told Ethera about it"))
        #expect(!WakePhrase.startsWithWake("Either way, open it"))
    }

    @Test("Stripping leaves the command: greeting, name and punctuation go")
    func strip() {
        #expect(WakePhrase.strip("Hey Ethera, open Safari.") == "open Safari.")
        #expect(WakePhrase.strip("A Syrah, what time is it") == "what time is it")
        #expect(WakePhrase.strip("Привет, Айсера, открой почту") == "открой почту")
    }

    @Test("A bent first word counts only near the name, never a real neighbour like 'either' or 'series'")
    func fuzzy() {
        #expect(WakePhrase.stripFuzzy("Aysiro, open mail").matched)
        #expect(!WakePhrase.stripFuzzy("Either open mail").matched)
        #expect(!WakePhrase.stripFuzzy("Series open mail").matched)
    }

    @Test("Calibration learns the owner's own spelling, a split name joined, and never a real word")
    func learning() {
        #expect(WakePhrase.spellingToLearn(from: "Ayzaro, open Safari") == "ayzaro")  // 3 edits: learned
        #expect(WakePhrase.spellingToLearn(from: "Aysiro, open Safari") == nil)  // 1 edit: already wakes
        #expect(WakePhrase.spellingToLearn(from: "Ay sero, open Safari") == "aysero")
        #expect(WakePhrase.spellingToLearn(from: "Either, open Safari") == nil)
        #expect(WakePhrase.spellingToLearn(from: "Ethera, open Safari") == nil)  // already a wake spelling
        WakePhrase.setLearned(["aysero"])
        defer { WakePhrase.setLearned([]) }
        #expect(WakePhrase.startsWithWake("Ay sero, open Safari"))
        #expect(WakePhrase.strip("Salom, ay sero, soat necha") == "soat necha")
    }

    @Test("The voice lesson is 6 English, 6 Russian, 6 Uzbek phrases, every one starting or ending with the name")
    func script() {
        let takes = WakeCalibrationScript.takes
        #expect(takes.count == 18)
        for language in ["English", "Russian", "Uzbek"] {
            #expect(takes.filter { $0.language == language }.count == 6)
        }
        #expect(takes.allSatisfy { $0.phrase.contains("Aethera") })
        #expect(takes.allSatisfy { $0.seconds >= 2.4 && $0.seconds <= 4.2 })
    }

    @Test("Result per language, and the strictest sensitivity that still catches 90% of the takes")
    func results() {
        let understood = (0..<18).map { $0 != 3 && $0 != 15 }  // one English, one Uzbek miss
        #expect(WakeCalibrationScript.perLanguage(understood) == "English 5 of 6, Russian 6 of 6, Uzbek 5 of 6")
        let r: [(threshold: Float, caught: Int)] = [(0.20, 12), (0.15, 16), (0.10, 17), (0.05, 18)]
        #expect(WakeCalibrationScript.strictest(r, of: 18)?.threshold == 0.10)  // 17 ≥ 16.2
        #expect(WakeCalibrationScript.strictest([(0.05, 10)], of: 18) == nil)
    }
}
