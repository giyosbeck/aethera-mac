import Foundation

/// A song, artist or video the user named → the first YouTube video for it, opened in their browser (owner 2026-12-15).
/// There is no key and no reading of YouTube's pages: DuckDuckGo's "!ducky" (its "I'm feeling lucky") names the first
/// result on youtube.com, and YouTube's public oEmbed address gives its title. Only the words looked for are sent.
enum YouTubeFinder {
    enum Found: Equatable, Sendable {
        /// A video or a playlist.
        case video(URL)
        /// A channel's videos, the newest one first: what "someone's latest video" comes to. Thrown away until 2026-12-16.
        case channel(URL, name: String?)
        /// Nothing of YouTube's, or no answer in time.
        case nothing
    }

    /// The first result for `words`. Asked again after 2 s: a connection that hangs takes 7 to 11 s, a new one 0.8 (3 of 12
    /// searches on 2026-12-16).
    static func find(_ words: String) async -> Found {
        var page = URLComponents(string: "https://duckduckgo.com/")
        page?.queryItems = [URLQueryItem(name: "q", value: "!ducky \(words) site:youtube.com")]
        guard let url = page?.url else { return .nothing }
        for _ in 0..<2 {
            if let html = await get(url, seconds: 2) { return target(inPage: String(decoding: html, as: UTF8.self)) }
        }
        return .nothing
    }

    /// The title YouTube shows for it, short enough to say. Not worth waiting long for: it is only said.
    static func title(of video: URL) async -> String? {
        var page = URLComponents(string: "https://www.youtube.com/oembed")
        page?.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "url", value: video.absoluteString)]
        guard let url = page?.url, let data = await get(url, seconds: 1),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String else { return nil }
        return spoken(title)
    }

    /// `seconds` is all it may take: a request's own timeout starts again with every piece that arrives.
    private static func get(_ url: URL, seconds: TimeInterval) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: seconds)
        request.setValue("Aethera (macOS)", forHTTPHeaderField: "User-Agent")
        let asked = request
        let answer = Task { try await URLSession.shared.data(for: asked) }
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            answer.cancel()
        }
        defer { limit.cancel() }
        guard let (data, response) = try? await answer.value, (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// The address DuckDuckGo would send a browser on to ("…/l/?uddg=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D…").
    static func target(inPage html: String) -> Found {
        guard let m = html.firstMatch(of: #/uddg=([^&"'\s]+)/#), let address = String(m.output.1).removingPercentEncoding
        else { return .nothing }
        return playable(address).map(Found.video) ?? channel(address) ?? .nothing
    }

    /// The address as YouTube's own; nil for any other site.
    private static func youTube(_ address: String) -> (parts: URLComponents, host: String)? {
        guard let c = URLComponents(string: address), c.scheme?.hasPrefix("http") == true, let host = c.host?.lowercased(),
              host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        return (c, host)
    }

    /// A channel's page of videos, rebuilt from its handle, name or id, and what to call it ("@Some_Singer" → "Some Singer").
    static func channel(_ address: String) -> Found? {
        guard let (c, host) = youTube(address), host != "youtu.be" else { return nil }
        let path = c.path.split(separator: "/").map(String.init)
        let named = path.first?.hasPrefix("@") == true ? path.first.map { String($0.dropFirst()) } : nil
        let kind = ["channel", "c", "user"].contains(path.first ?? "") && path.count > 1 ? path[0] : nil
        guard let id = named ?? kind.map({ _ in path[1] }), id.wholeMatch(of: #/[\w.\-·]+/#) != nil else { return nil }
        var page = URLComponents(string: "https://www.youtube.com")
        page?.path = named != nil ? "/@\(id)/videos" : "/\(kind ?? "channel")/\(id)/videos"
        guard let url = page?.url else { return nil }
        let name = id.replacingOccurrences(of: #"(?<=\p{Ll})(?=\p{Lu})|[_.\-·]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return .channel(url, name: kind == "channel" || name.isEmpty ? nil : name)
    }

    /// A video's or playlist's own address, rebuilt from its id; nil for any other page or site.
    static func playable(_ address: String) -> URL? {
        guard let (c, host) = youTube(address) else { return nil }
        let items = c.queryItems ?? [], path = c.path.split(separator: "/").map(String.init)
        let id = items.first { $0.name == "v" }?.value
            ?? (host == "youtu.be" ? path.first : nil)
            ?? (path.count == 2 && ["watch", "shorts", "embed", "live"].contains(path[0].lowercased()) ? path[1] : nil)
        if let id, id.wholeMatch(of: #/[\w-]{11}/#) != nil { return URL(string: "https://www.youtube.com/watch?v=\(id)") }
        if path == ["playlist"], let list = items.first(where: { $0.name == "list" })?.value,
           list.wholeMatch(of: #/[\w-]+/#) != nil { return URL(string: "https://www.youtube.com/playlist?list=\(list)") }
        return nil
    }

    /// "Artist - Song (Official Video) [4K] | Channel #shorts" → "Artist - Song".
    static func spoken(_ title: String) -> String? {
        let plain = title.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]|[|#].*$"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"["“”«»]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
        var short = ""
        for word in plain where short.count + word.count < 60 { short += (short.isEmpty ? "" : " ") + word }
        short = short.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-–—/,:")))
        return short.isEmpty ? nil : short
    }
}
