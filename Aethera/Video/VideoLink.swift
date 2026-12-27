import Foundation

/// A pasted link to one YouTube video, reduced to the video's id: nothing else of what was pasted reaches the downloader.
struct VideoLink: Codable, Equatable, Hashable, Sendable {
    let id: String
    var url: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed), parts.scheme == "https" || parts.scheme == "http",
              parts.user == nil, parts.port == nil, let host = parts.host?.lowercased() else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        let id: String? = switch host {
        case "youtu.be": path.first
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
            if path.first == "watch" { parts.queryItems?.first { $0.name == "v" }?.value }
            else if path.count == 2, ["shorts", "live", "embed"].contains(path[0]) { path[1] }
            else { nil }
        default: nil
        }
        guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        self.id = id
    }
}
