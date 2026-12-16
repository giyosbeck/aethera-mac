import Testing
@testable import Aethera

/// The rules answer before the AI is asked, so they may only take a sentence that can mean one thing.
struct WholeSentenceRuleTests {
    @Test("After music, only a sentence about the track skips it",
          arguments: ["Go back to Safari", "Call me back later", "Что дальше по плану", "Next week then"])
    func notATrack(_ said: String) {
        var c = SessionContext()
        c.lastAction = (Intent(tool: .musicControl, args: ["pause"]), "pause the music")
        #expect(ContextRouter.route(said, context: c) == nil)
    }

    @Test("A file, a chat with someone and the song are not a website, our window and the Music app",
          arguments: ["Open report.pdf", "Открой переписку с поддержкой в Телеграме", "Close the music"])
    func notTheRule(_ said: String) { #expect(RuleRouter.route(said) == nil) }

    @Test("Half an hour is thirty minutes however it is said (\"half hour\" was thirty hours)",
          arguments: ["half an hour", "half hour", "half a hour", "for half an hour", "полчаса", "на полчаса"])
    func halfHour(_ said: String) { #expect(TimeParser.duration(said) == 1800) }

    @Test("mail.ru is a website, not the Mail app")
    func address() { #expect(AppLauncher.wantsWebsite("Открой mail.ru")) }

    @Test("A word the player doesn't know does nothing; it used to start or stop the music")
    func playerWords() {
        #expect(MediaControl.action("stop") == "pause")
        #expect(MediaControl.action("resume") == "play")
        #expect(MediaControl.action("minimize") == nil)
    }

    @Test("A comma the recogniser guessed must not turn the Moon (oy) into \"Oh,\"; one inside a number is his")
    func guessedCommas() {
        #expect(AssistantController.withoutGuessedCommas("Oy, yerdan qancha uzoqlikda joylashgan?")
            == "Oy yerdan qancha uzoqlikda joylashgan?")
        #expect(AssistantController.withoutGuessedCommas("Сколько будет 3,5 плюс 2, а потом минус 1?")
            == "Сколько будет 3,5 плюс 2 а потом минус 1?")
    }
}
