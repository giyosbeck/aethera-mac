import Foundation

/// Disk usage of Aethera's own data (log + audio), shown in Settings → Data so the owner sees what it costs.
enum DataStats {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera", isDirectory: true)
    }

    struct Snapshot: Equatable, Sendable {
        let bytes: Int64
        let audioClips: Int
    }

    static func snapshot(of root: URL = folder) -> Snapshot {
        let fm = FileManager.default
        guard let it = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else {
            return Snapshot(bytes: 0, audioClips: 0)
        }
        var bytes: Int64 = 0
        var clips = 0
        for case let url as URL in it {
            bytes += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if url.pathExtension == "m4a" { clips += 1 }
        }
        return Snapshot(bytes: bytes, audioClips: clips)
    }

    /// Deletes recorded audio only; the text log stays.
    static func deleteAudio(in root: URL = folder) throws {
        let audio = root.appendingPathComponent("audio", isDirectory: true)
        if FileManager.default.fileExists(atPath: audio.path) {
            try FileManager.default.removeItem(at: audio)
        }
    }
}
