import Foundation
import Testing
@testable import Aethera

/// "Play something from YouTube" opened a list of results at best (owner, 2026-12-15).
@Suite("A named song or video on YouTube")
struct YouTubeFinderTests {
    @Test("The video DuckDuckGo points at is opened by its own address; nothing else of the page is trusted")
    func target() {
        let page = #"<meta http-equiv="refresh" content="0; url=/l/?uddg=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DdQw4w9WgXcQ%26list%3Dx&amp;rut=1">"#
        #expect(YouTubeFinder.target(inPage: page)?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        #expect(YouTubeFinder.target(inPage: "<html>a list of results</html>") == nil)
    }

    @Test("Videos and playlists play; a channel, another site or a broken id falls back to YouTube's results", arguments: [
        ("https://youtu.be/dQw4w9WgXcQ?t=3", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
        ("https://m.youtube.com/shorts/dQw4w9WgXcQ", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
        ("https://www.youtube.com/playlist?list=PL_a-1", "https://www.youtube.com/playlist?list=PL_a-1"),
        ("https://www.youtube.com/@someone", nil), ("https://www.youtube.com/watch?v=short", nil),
        ("https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ", nil), ("javascript:alert(1)", nil),
    ])
    func playable(_ address: String, _ opened: String?) {
        #expect(YouTubeFinder.playable(address)?.absoluteString == opened)
    }

    @Test("A title is said short: no brackets, channel or hashtags")
    func title() {
        #expect(YouTubeFinder.spoken("Artist - Song (Official Video) [4K] | Channel #shorts") == "Artist - Song")
        #expect((YouTubeFinder.spoken(String(repeating: "long title ", count: 20)) ?? "").count <= 60)
        #expect(YouTubeFinder.spoken("(Official)") == nil)
    }

    @Test("It says what was opened, never that it plays, and says why when Spotify was asked for")
    func facts() {
        let found = YouTubeFinder.facts("Yulduz", found: true, title: "Yulduz - Muhabbat", command: "Yulduzni qo'y")
        #expect(found.contains("Opened on YouTube") && found.contains("Yulduz - Muhabbat") && !found.contains("Spotify"))
        #expect(!found.lowercased().contains("playing"))
        #expect(YouTubeFinder.facts("Yulduz", found: true, title: nil, command: "Spotifyda Yulduzni qo'y").contains("Spotify"))
        #expect(YouTubeFinder.facts("Yulduz", found: false, title: nil, command: "x").contains("list of results"))
    }
}
