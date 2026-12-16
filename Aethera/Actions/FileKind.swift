import UniformTypeIdentifiers

/// "How many images in Downloads?" — the kind of file asked about. Before this every count was of all items: the
/// owner asked for images, got 115 (everything), and then the model invented "32 images" (2026-11-13 09:17).
enum FileKind: String, CaseIterable, Sendable {
    case image, video, pdf, document, audio, archive

    /// Word stems people use, EN + RU.
    private var stems: [String] {
        switch self {
        case .image: ["image", "photo", "picture", "pic", "screenshot", "png", "jpg", "jpeg", "картин", "изображ", "фото",
                      "скрин", "снимк", "рисун"]
        case .video: ["video", "movie", "clip", "recording", "mp4", "mov", "видео", "ролик", "запис", "фильм"]
        case .pdf: ["pdf", "пдф"]
        case .document: ["document", "doc", "word", "excel", "spreadsheet", "документ", "таблиц"]
        case .audio: ["audio", "song", "music", "mp3", "voice memo", "аудио", "песн", "музык", "трек"]
        case .archive: ["zip", "archive", "rar", "архив"]
        }
    }

    /// The noun after a number ("32 images", "изображений: 32", "32 ta rasm"); nil is anything in the folder.
    static func noun(_ kind: FileKind?, _ l: SpokenLanguage) -> String {
        switch kind {
        case .image: Persona.pick(l, ru: "изображений", uz: "rasm", en: "images")
        case .video: Persona.pick(l, ru: "видео", uz: "video", en: "videos")
        case .pdf: Persona.pick(l, ru: "PDF", uz: "PDF", en: "PDFs")
        case .document: Persona.pick(l, ru: "документов", uz: "hujjat", en: "documents")
        case .audio: Persona.pick(l, ru: "аудиофайлов", uz: "audio fayl", en: "audio files")
        case .archive: Persona.pick(l, ru: "архивов", uz: "arxiv", en: "archives")
        case nil: Persona.pick(l, ru: "файлов и папок", uz: "fayl va papka", en: "items")
        }
    }

    /// The kind named in the phrase; PDF wins over "document" ("PDF documents").
    static func detect(_ text: String) -> FileKind? {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
            .filter { !$0.isEmpty }
        let order: [FileKind] = [.pdf, .image, .video, .audio, .archive, .document]
        return order.first { kind in kind.stems.contains { stem in words.contains { $0.hasPrefix(stem) } } }
    }

    func matches(_ type: UTType?) -> Bool {
        guard let type else { return false }
        switch self {
        case .image: return type.conforms(to: .image)
        case .video: return type.conforms(to: .movie) || type.conforms(to: .video)
        case .pdf: return type.conforms(to: .pdf)
        case .document:
            return [UTType.text, .rtf, .spreadsheet, .presentation].contains { type.conforms(to: $0) }
                || ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt"]
                    .contains(type.preferredFilenameExtension ?? "")
        case .audio: return type.conforms(to: .audio)
        case .archive: return type.conforms(to: .archive)
        }
    }
}
