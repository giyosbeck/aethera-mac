import Foundation

/// A song, artist or video the user named → the first YouTube video for it, opened in their browser (owner 2026-12-15).
/// There is no key and no reading of YouTube's pages: DuckDuckGo's "!ducky" (its "I'm feeling lucky") names the first
/// result on youtube.com, and YouTube's public oEmbed address gives its title. Only the words looked for are sent.
enum YouTubeFinder {
    /// The first video or playlist for `words`; nil when there is none, or no answer in time.
    static func find(_ words: String) async -> URL? {
        var page = URLComponents(string: "https://duckduckgo.com/")
        page?.queryItems = [URLQueryItem(name: "q", value: "!ducky \(words) site:youtube.com")]
        guard let url = page?.url, let html = await get(url, seconds: 4) else { return nil }
        return target(inPage: String(decoding: html, as: UTF8.self))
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

    private static func get(_ url: URL, seconds: TimeInterval) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: seconds)
        request.setValue("Aethera (macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// The address DuckDuckGo would send a browser on to ("…/l/?uddg=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D…").
    static func target(inPage html: String) -> URL? {
        guard let m = html.firstMatch(of: #/uddg=([^&"'\s]+)/#), let address = String(m.output.1).removingPercentEncoding
        else { return nil }
        return playable(address)
    }

    /// A video's or playlist's own address, rebuilt from its id; nil for a channel or any other page or site.
    static func playable(_ address: String) -> URL? {
        guard let c = URLComponents(string: address), c.scheme?.hasPrefix("http") == true, let host = c.host?.lowercased(),
              host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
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

    /// What came of it, for the reply. "Opened", never "playing": whether a browser starts it by itself is not known.
    static func facts(_ words: String, found: Bool, title: String?, command: String) -> String {
        let opened = !found ? "Opened YouTube's list of results for \"\(words)\"; no single video was picked."
            : title.map { "Opened on YouTube: \"\($0)\"." } ?? "Opened the first YouTube video found for \"\(words)\"."
        let spotify = command.range(of: #"(?i)spotif|спотиф"#, options: .regularExpression) != nil
        return opened + (spotify ? " (A song can't be started by its name in Spotify, so it is on YouTube.)" : "")
    }
}
