import Foundation
import Testing
@testable import Aethera

/// "Play something from YouTube" opened a list of results at best (owner, 2026-12-15).
@Suite("A named song or video on YouTube")
struct YouTubeFinderTests {
    @Test("The video DuckDuckGo points at is opened by its own address; nothing else of the page is trusted")
    func target() throws {
        let page = #"<meta http-equiv="refresh" content="0; url=/l/?uddg=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DdQw4w9WgXcQ%26list%3Dx&amp;rut=1">"#
        #expect(YouTubeFinder.target(inPage: page) == .video(try #require(URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"))))
        #expect(YouTubeFinder.target(inPage: "<html>a list of results</html>") == .nothing)
        #expect(YouTubeFinder.target(inPage: "uddg=https%3A%2F%2Fexample.com%2F%40someone") == .nothing)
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

    @Test("Someone's latest video: the channel the search names is opened at its videos, the newest first", arguments: [
        ("https://www.youtube.com/@SomeSinger", "https://www.youtube.com/@SomeSinger/videos", "Some Singer"),
        ("https://www.youtube.com/@Some_Singer/featured", "https://www.youtube.com/@Some_Singer/videos", "Some Singer"),
        ("https://www.youtube.com/c/somenews/videos", "https://www.youtube.com/c/somenews/videos", "somenews"),
        ("https://www.youtube.com/channel/UCabc-1_x", "https://www.youtube.com/channel/UCabc-1_x/videos", nil),
        ("https://www.youtube.com/channel/a%2F..%2Fb", "https://www.youtube.com/channel/a/videos", nil),
        ("https://example.com/@SomeSinger", nil, nil), ("https://www.youtube.com/results", nil, nil),
    ])
    func channel(_ address: String, _ opened: String?, _ name: String?) {
        #expect(YouTubeFinder.channel(address) == opened.flatMap(URL.init(string:)).map { .channel($0, name: name) })
    }

    @Test("It says what was opened, never that it plays or is the latest, and says why when Spotify was asked for")
    func facts() throws {
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        let say = { (found: YouTubeFinder.Found, title: String?, said: String) in
            Persona.youTube("Yulduz latest video", found, title: title, command: said, .english)
        }
        let video = say(.video(url), "Yulduz - Muhabbat", "Yulduzni qo'y")
        #expect(video.contains("Opened on YouTube") && video.contains("Yulduz - Muhabbat") && !video.contains("Spotify"))
        #expect(!video.lowercased().contains("playing") && !video.contains("latest"))
        #expect(say(.video(url), nil, "Spotifyda Yulduzni qo'y").contains("Spotify"))
        #expect(say(.nothing, nil, "x").contains("list of results"))
        #expect(say(.channel(url, name: "Yulduz"), nil, "x").contains("no single video was picked"))
    }
}
