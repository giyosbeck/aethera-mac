import Foundation

/// Our own kinds of montage: the speaker goes on talking while Aethera draws what they talk about.
extension StyleCard {
    static let drawn = [
        StyleCard("drawn-reel", .own, "Drawn Reel", "Moving pictures come exactly where your words need them.",
                  Recipe(ratio: .tall, pause: 0.4, captions: "glass", titles: [.hook], length: 30...90, draws: .init(often: 5, style: "aethera-night")),
                  "A Reel in which drawings carry the explanation: the speaker opens and closes it, the hard parts are drawn."),
        StyleCard("split-reel", .own, "You below, drawing above", "The screen in two: your face and what you explain.",
                  Recipe(ratio: .tall, pause: 0.35, captions: "marker", look: "clean", accent: .amber, titles: [.hook], length: 30...90,
                         draws: .init(often: 6, place: .beside, style: "aethera-day")),
                  "Split screen: every main point gets a drawing beside the speaker, one after another."),
        StyleCard("figures-reel", .own, "Figures come alive", "Every number you say is drawn and compared.",
                  Recipe(ratio: .tall, pause: 0.35, captions: "bold", look: "punch", accent: .amber, bar: true, titles: [.hook], length: 25...75,
                         draws: .init(often: 6, style: "aethera-blue")),
                  "A data Reel: draw each figure that is said as a number, a comparison or a chart. Only figures that are really said."),
        StyleCard("board-lesson", .own, "Lesson at the board", "You on the left, the blackboard on the right.",
                  Recipe(ratio: .wide, pause: 0.6, speed: 1.05, captions: "classic", titles: [.chapter], draws: .init(often: 3, place: .beside, style: "chalkboard")),
                  "A lesson: on the board stand definitions, lists, steps and comparisons, as a good teacher would write them."),
        StyleCard("drawn-youtube", .own, "YouTube with drawings", "2K, chapters, and pictures for the hard parts.",
                  Recipe(ratio: .wide, pause: 0.5, titles: [.chapter, .end], draws: .init(often: 2.5, style: "aethera-day")),
                  "Long YouTube video. Cut false starts and repeats. Draw what is hard to picture: how a thing works, lists, comparisons, figures."),
        StyleCard("silk-story", .own, "Story in silk", "Warm colour, atlas patterns around the turning points.",
                  Recipe(ratio: .tall, pause: 0.8, speed: 1, captions: "story", look: "warm", accent: .amber, titles: [.hook], length: 40...90,
                         draws: .init(often: 3, style: "atlas")),
                  "A told story: set-up, turn, ending. Draw only its turning points; keep the pauses that build tension."),
        StyleCard("tea-talk", .own, "Tea-house talk", "A conversation, its best thoughts drawn by hand.",
                  Recipe(ratio: .tall, pause: 0.6, speed: 1.05, captions: "paper", look: "film", accent: .paper, titles: [.hook], length: 30...90,
                         draws: .init(often: 3, style: "choyxona")),
                  "One complete exchange of a conversation. Draw the thought it is about and what it leads to."),
        StyleCard("paper-ad", .own, "Folded-paper ad", "What you sell, unfolding on paper.",
                  Recipe(ratio: .tall, pause: 0.3, captions: "bold", look: "clean", accent: .coral, titles: [.hook, .end], length: 15...40,
                         draws: .init(often: 7, style: "origami")),
                  "Ad told by a person: problem, product, result, what to do next. Draw the problem and the result. End title only if a call is said."),
    ]
}
