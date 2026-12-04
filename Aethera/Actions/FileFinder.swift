import AppKit

/// "Open my downloads folder", "find the tax report" — standard folders by name, anything else via Spotlight.
/// Files are revealed in Finder, never opened or changed.
@MainActor
enum FileFinder {
    private nonisolated static let folderNames: [(words: [String], dir: FileManager.SearchPathDirectory)] = [
        (["downloads", "download", "загрузки", "загрузок", "загрузках", "закачки"], .downloadsDirectory),
        (["documents", "docs", "документы", "документов", "документах"], .documentDirectory),
        (["desktop", "рабочий стол", "рабочем столе", "рабочего стола"], .desktopDirectory),
        (["pictures", "картинки", "изображения"], .picturesDirectory),
        (["movies", "фильмы"], .moviesDirectory),
        (["applications", "программы"], .applicationDirectory),
    ]  // no "music"/"photos": "open music" means the Music app, not ~/Music

    /// A standard folder named in the phrase ("my downloads folder", "папку загрузки").
    nonisolated static func folder(in text: String) -> URL? {
        let s = " " + text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ") + " "
        guard let hit = folderNames.first(where: { entry in entry.words.contains { s.contains(" \($0) ") } }) else {
            return nil
        }
        let domain: FileManager.SearchPathDomainMask = hit.dir == .applicationDirectory ? .localDomainMask : .userDomainMask
        return FileManager.default.urls(for: hit.dir, in: domain).first
    }

    /// Words to look for in file names once filler is removed: "a portrait for myself" → ["portrait"].
    nonisolated static func keywords(_ text: String) -> [String] {
        let filler: Set = ["my", "myself", "me", "i", "the", "a", "an", "of", "for", "in", "on", "at", "to", "it",
                           "that", "this", "had", "have", "can", "you", "just", "please", "file", "files", "folder",
                           "document", "find", "open", "show", "where", "is", "was", "there",
                           "мой", "мою", "мои", "моё", "мне", "я", "в", "на", "для", "файл", "файлы", "папку", "папка",
                           "папке", "найди", "открой", "покажи", "где", "был", "была", "это"]
        let folderWords = Set(folderNames.flatMap(\.words).flatMap { $0.split(separator: " ").map(String.init) })
        return text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !filler.contains($0) && !folderWords.contains($0) }
    }

    nonisolated static func query(_ text: String) -> String { keywords(text).joined(separator: " ") }

    /// Rough stem for matching file names: "invoices" → "invoice", "фотографии" → "фотограф".
    nonisolated static func stem(_ word: String) -> String {
        let cyrillic = word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        if cyrillic { return word.count > 5 ? String(word.dropLast(2)) : word }
        if word.count > 4, word.hasSuffix("es") { return String(word.dropLast(2)) }
        if word.count > 3, word.hasSuffix("s") { return String(word.dropLast()) }
        return word
    }

    /// Spotlight: newest item whose name contains every keyword (the whole phrase "portrait for myself" matched
    /// nothing), inside `folder` when the user named one, else the home folder. ≤ 2 s.
    static func find(_ words: [String], in folder: URL? = nil, extensions: [String] = []) async -> URL? {
        guard !words.isEmpty else { return nil }
        let q = NSMetadataQuery()
        var parts = words.prefix(3).map {
            NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(stem($0))*")
        }
        if !extensions.isEmpty {  // only these kinds of file ("the sales Excel" is not sales.png)
            parts.append(NSCompoundPredicate(orPredicateWithSubpredicates: extensions.map {
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*.\($0)")
            }))
        }
        q.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        q.searchScopes = [folder ?? NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        return await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
            var token: NSObjectProtocol?
            var done = false
            let finish: @MainActor () -> Void = {
                guard !done else { return }
                done = true
                q.stop()
                if let token { NotificationCenter.default.removeObserver(token) }
                let item = q.resultCount > 0 ? q.result(at: 0) as? NSMetadataItem : nil
                let path = item?.value(forAttribute: NSMetadataItemPathKey) as? String
                c.resume(returning: path.map { URL(fileURLWithPath: $0) })
            }
            token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q,
                                                           queue: .main) { _ in
                MainActor.assumeIsolated { finish() }
            }
            q.start()
            Task {
                try? await Task.sleep(for: .seconds(2))
                finish()
            }
        }
    }
}
