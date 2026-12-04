import Foundation
import Testing
@testable import Aethera

/// Typing on pauses while fn is held: a piece is typed only after real speech and a real pause.
struct DictationPacerTests {
    private func tone(_ seconds: Double, _ level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { i in i % 2 == 0 ? level : -level }
    }

    @Test("Speech then 0.7 s of quiet ends a piece, cut inside the pause")
    func pieceAfterPause() {
        let audio = tone(1.5, 0.05) + tone(0.8, 0.001)
        let end = DictationPacer.segmentEnd(audio, from: 0)
        #expect(end != nil)
        #expect((end ?? 0) > 24_000 && (end ?? 0) < audio.count)
    }

    @Test("Still speaking, or a pause too short, types nothing yet")
    func noPieceYet() {
        #expect(DictationPacer.segmentEnd(tone(2, 0.05), from: 0) == nil)
        #expect(DictationPacer.segmentEnd(tone(1.5, 0.05) + tone(0.3, 0.001), from: 0) == nil)
    }

    @Test("Silence or a click is not speech")
    func noSpeech() {
        #expect(DictationPacer.segmentEnd(tone(3, 0.001), from: 0) == nil)
        #expect(DictationPacer.segmentEnd(tone(0.1, 0.05) + tone(1, 0.001), from: 0) == nil)
    }

    @Test("After a piece was typed, only the new audio counts")
    func fromLastPiece() {
        let first = tone(1.5, 0.05) + tone(0.8, 0.001)
        let end = DictationPacer.segmentEnd(first, from: 0) ?? 0
        #expect(DictationPacer.segmentEnd(first + tone(0.2, 0.001), from: end) == nil)  // nothing new said
        #expect(DictationPacer.segmentEnd(first + tone(1, 0.05) + tone(0.8, 0.001), from: end) != nil)
    }
}

/// The owner's 17:59–18:01 log: "my daughter" is a Telegram chat named "Nilufar Qizim"; "Telegram" alone = resend there.
struct TelegramPeopleTests {
    @Test("Family words search the names people give such chats", arguments: [
        ("my daughter", "qizim"), ("дочке", "qizim"), ("qizimga", "qizim"), ("my son", "o'g'lim"),
        ("маме", "oyim"), ("my wife", "xotinim"),
    ])
    func family(_ said: String, _ name: String) {
        #expect(TelegramService.queries(for: said).contains(name))
    }

    @Test("Ordinary names are not family words")
    func plainName() {
        #expect(TelegramService.relationNames("Akmal").isEmpty)
        #expect(TelegramService.relationNames("Anvar").isEmpty)
    }

    @Test("'Телеграм' or 'don't call, write him' right after a message sends the same message through Telegram", arguments: [
        "Телеграм.", "in Telegram", "по телеграму", "Не звони, прям пиши его",
    ])
    func viaTelegram(_ said: String) {
        var c = SessionContext()
        c.lastAction = (Intent(tool: .messageSend, args: ["Акмал", "как дела"]), "Отправь Акмалу, как дела")
        #expect(ContextRouter.route(said, context: c) == Intent(tool: .telegramSend, args: ["Акмал", "как дела"]))
    }

    @Test("'Telegram' with no message before it is not a send")
    func notAfterOther() {
        var c = SessionContext()
        c.lastAction = (Intent(tool: .musicControl, args: ["play"]), "play music")
        #expect(ContextRouter.viaTelegram("Телеграм.", context: c) == nil)
    }
}

/// The owner's 18:18 log: the router made up a person ("Сэр" → "Sardor Service"); "Sent my daughter" was chat.
struct SendSafetyTests {
    @Test("A person is used only when the owner named them")
    func namedOnly() {
        #expect(!AssistantController.isNamed("Сэр", in: "Send message send message through telegram how was she?"))
        #expect(AssistantController.isNamed("my daughter", in: "Sent my daughter, how is she?"))
        #expect(AssistantController.isNamed("Акмал", in: "Отправь Акмалу, как дела"))
        #expect(AssistantController.isNamed("Akmal", in: "Отправь Акмалу, как дела"))
    }

    @Test("'Send/Sent my daughter, how is she?' and 'Отправь Акмалу, …' are messages to that person", arguments: [
        ("Sent my daughter, how is she?", "daughter", "how is she?"),
        ("Send my daughter, how is she?", "daughter", "how is she?"),
        ("Отправь Акмалу, как дела", "Акмалу", "как дела"),
    ])
    func plainSend(_ said: String, _ who: String, _ text: String) {
        #expect(RuleRouter.route(said) == Intent(tool: .messageSend, args: [who, text]))
    }

    @Test("'Tell me, …' is not a message to 'me'")
    func notMe() {
        #expect(RuleRouter.route("tell me, what time is it")?.tool != .messageSend)
    }
}

/// The owner's 19:08 log: "Sent a message to my daughter" was sent TO her as the message.
struct SendTextTests {
    @Test("The request itself is never the message text", arguments: [
        ("Send message to my daughter please", "daughter"), ("Sent a message to my daughter", "daughter"),
        ("send it through telegram", "Akmal"), ("отправь сообщение Акмалу", "Акмал"),
    ])
    func echo(_ text: String, _ who: String) {
        #expect(AssistantController.isCommandEcho(text, who: who))
    }

    @Test("Real messages pass", arguments: ["how is she?", "we are waiting for you", "Ertaga soat 3 da kelaman", "как дела?"])
    func real(_ text: String) {
        #expect(!AssistantController.isCommandEcho(text, who: "daughter"))
    }

    @Test("'Uh, sent message to my daughter. How is she?' is a message to her saying 'How is she?'")
    func fillerAndPeriod() {
        #expect(RuleRouter.route("Uh, sent message to my daughter. How is she?") == Intent(tool: .messageSend, args: ["daughter", "How is she?"]))
    }
}

/// The owner's 19:22–19:24 log ("rasvo bo'lib ketdi").
struct Log1922Tests {
    @Test("'Через телеграмм Ботир Саиду, что скажи ему спасибо' — to Botir Said, the message is 'спасибо'")
    func viaTelegramFirst() {
        let i = RuleRouter.route("через телеграмм Ботир Саиду, что скажи его спасибо.")
        #expect(i?.tool == .telegramSend && i?.arg(0) == "Ботир Саиду" && i?.arg(1) == "спасибо")
    }

    @Test("A cut-off sentence that was complete is not glued to the next one; joins never chain")
    func noSnowball() {
        let done = (question: "Не отправь через Телеграм.", at: Date.now)
        #expect(AssistantController.joined("The link?", cutOff: done) == nil)
        let open = (question: "So the safe journey is about", at: Date.now)
        #expect(AssistantController.joined("the bridge over the river", cutOff: open) != nil)
        #expect(AssistantController.joined("and why?", cutOff: done) != nil)  // clearly goes on
    }

    @Test("Background fragments don't run commands; real short commands do", arguments: [
        ("Tua energetica", Tool.systemInfo, false), ("Jim tagues", .weather, false),
        ("quit Chrome", .appControl, true), ("Open Minecraft", .browserOpen, true), ("Закрой Хром", .appControl, true),
    ])
    func noise(_ said: String, _ tool: Tool, _ kept: Bool) {
        let out = AssistantController.unlessNoise(Intent(tool: tool, args: []), said: said, command: said)
        #expect((out.tool == tool) == kept)
    }
}
