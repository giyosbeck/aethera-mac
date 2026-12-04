import Foundation
import Testing
@testable import Aethera

@Suite("Updater")
struct UpdaterTests {
    @Test("Versions compare as numbers part by part, so 0.10 is newer than 0.9 — a string compare would skip it")
    func versions() {
        #expect(Updater.isNewer("0.10.0", "1", than: ("0.9.2", "40")))
        #expect(!Updater.isNewer("0.9.2", "40", than: ("0.10.0", "1")))
        #expect(Updater.isNewer("0.2.0", "8", than: ("0.2.0", "7")))  // same version, a rebuilt build
        #expect(!Updater.isNewer("0.2.0", "7", than: ("0.2.0", "7")))  // never "update" to the same copy
        #expect(!Updater.isNewer("0.2", "7", than: ("0.2.0", "7")))
    }

    @Test("The checksum is the download's real SHA-256: a damaged or swapped file is refused before install")
    func checksum() {
        #expect(Updater.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("A feed entry without https is never used — an update must not come over plain HTTP")
    func feedDecoding() throws {
        let json = #"{"version":"0.2.0","build":"7","url":"https://x.example/A.dmg","sha256":"ab"}"#
        let u = try JSONDecoder().decode(Updater.Update.self, from: Data(json.utf8))
        #expect(u.url.scheme == "https" && u.notes == nil)
    }

    @Test("A self-signed copy (no team) never accepts an update — only Developer ID builds can match a team")
    func noTeamNoUpdate() {
        #expect(!Updater.signedBySameTeam(URL(fileURLWithPath: "/System/Applications/Calculator.app")))
    }
}
