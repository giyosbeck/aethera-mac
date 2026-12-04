import Foundation
import Testing
@testable import Aethera

/// Cloud tier (owner 2026-11-15): faster replies from Groq, but messages, mail, memory and the screen never leave
/// the Mac. These tests fail if a private tool or a memory-backed question is ever allowed out.
@Suite("Cloud tier")
struct CloudTests {
    @Test("Only results with nothing private in them may be phrased in the cloud")
    func phraseWhitelist() {
        let neverOut: [Tool] = [.telegramRead, .telegramSend, .mailReadLatest, .mailSend, .messageSend, .memorySave,
                                .memoryRecall, .memoryForget, .screenRead, .clipboardRead, .fileFind, .fileQuery,
                                .calendarQuery, .calendarCreate, .reminderCreate, .notesCreate, .dictationRecall,
                                .documentRead, .browserTabs, .systemInfo, .briefing, .uiClick, .uiType]
        for tool in neverOut { #expect(!CloudPolicy.mayPhrase(tool), "\(tool) must stay local") }
        #expect(CloudPolicy.mayPhrase(.timerSet) && CloudPolicy.mayPhrase(.weather) && CloudPolicy.mayPhrase(.volumeSet))
    }

    @Test("A question goes out only when it needs no memory, history, self-facts or the user's things")
    func answerRule() {
        #expect(CloudPolicy.mayAnswer(relevantMemories: 0, followUp: false, aboutAethera: false, aboutOwnStuff: false))
        #expect(!CloudPolicy.mayAnswer(relevantMemories: 1, followUp: false, aboutAethera: false, aboutOwnStuff: false))
        #expect(!CloudPolicy.mayAnswer(relevantMemories: 0, followUp: true, aboutAethera: false, aboutOwnStuff: false))
        #expect(!CloudPolicy.mayAnswer(relevantMemories: 0, followUp: false, aboutAethera: true, aboutOwnStuff: false))
        #expect(!CloudPolicy.mayAnswer(relevantMemories: 0, followUp: false, aboutAethera: false, aboutOwnStuff: true))
    }

    @Test("Streamed reply pieces are read from Groq's server-sent events; anything else is ignored")
    func sseParsing() {
        #expect(CloudModel.delta(fromSSELine: #"data: {"choices":[{"delta":{"content":"Лев"}}]}"#) == "Лев")
        #expect(CloudModel.delta(fromSSELine: #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#) == "")
        #expect(CloudModel.delta(fromSSELine: "data: [DONE]") == nil)
        #expect(CloudModel.delta(fromSSELine: ": keep-alive") == nil)
        #expect(CloudModel.delta(fromSSELine: "data: not json") == nil)
    }

    @Test("Off by default: nothing goes to the cloud until the user turns it on")
    @MainActor func offByDefault() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).cloudEnabled == false)
        AppSettings(defaults: defaults).cloudEnabled = true
        #expect(AppSettings(defaults: defaults).cloudEnabled)
    }

    @Test("The request asks Groq for a short streamed reply from the measured model")
    func requestBody() {
        let b = CloudModel.body(system: "s", user: "u", maxTokens: 60)
        #expect(b["stream"] as? Bool == true && b["model"] as? String == CloudModel.model && b["max_tokens"] as? Int == 60)
    }
}
