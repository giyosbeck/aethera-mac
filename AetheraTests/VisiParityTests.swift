@testable import Aethera
import Foundation
import Testing

/// Aethera's character is a Swift port of visi (`Aethera/Components/Visi/`). The fixture is visi's own render loop driven
/// through a script — every activity, feelings, accents, the voice, the ball, two changes of character — with what it sent
/// its shader (`bench/visi_export.mjs`). A slip anywhere in the port would show as a slightly wrong movement nobody could
/// name; here it shows as the name of the number that is off.
struct VisiParityTests {
    struct Fixture: Decodable {
        struct Did: Decodable {
            var `do`: String
            var name, body, side: String?
            var over, level, size, speed, lead: Double?
            var at: [Double]?
        }
        struct Frame: Decodable {
            var dt: Double
            var does: [Did]?
            var u: [String: [Double]]?
            var table: [Int]?
        }
        var frames: [Frame]
    }

    /// Where the shader finds each uniform: cell, first component, how many, and how many cells for a list.
    static let places: [String: (cell: Int, at: Int, width: Int, count: Int)] = [
        "uRes": (0, 0, 2, 1), "uRange": (0, 2, 2, 1), "uHead": (1, 0, 4, 1), "uDrift": (2, 0, 1, 1), "uPill": (2, 1, 1, 1),
        "uChin": (2, 2, 1, 1), "uSag": (2, 3, 1, 1), "uEye": (3, 0, 4, 1), "uBody": (4, 0, 4, 1), "uBallEye": (5, 0, 2, 1),
        "uShow": (5, 2, 2, 1), "uUnit": (6, 0, 1, 1), "uLift": (6, 1, 1, 1), "uFace": (6, 2, 1, 1), "uEyeSize": (6, 3, 1, 1),
        "uTurn": (7, 0, 3, 1), "uSway": (7, 3, 1, 1), "uOpen": (8, 0, 2, 1), "uGaze": (8, 2, 2, 1), "uEyeForm": (9, 0, 4, 1),
        "uLids": (10, 0, 4, 1), "uFur": (11, 0, 1, 1), "uGlow": (11, 1, 1, 1), "uSoft": (11, 2, 1, 1), "uBreath": (11, 3, 1, 1),
        "uZoom": (12, 0, 1, 1), "uTall": (12, 1, 1, 1), "uWide": (12, 2, 2, 1), "uReach": (13, 0, 2, 1), "uClock": (13, 2, 1, 1),
        "uRag": (13, 3, 1, 1), "uBlobs": (14, 0, 2, 1), "uBall": (14, 2, 1, 1), "uSpin": (14, 3, 1, 1), "uBallR": (15, 0, 1, 1),
        "uWobble": (15, 1, 1, 1), "uSlide": (15, 2, 1, 1), "uWaveA": (16, 0, 4, 1), "uWaveB": (17, 0, 4, 1),
        "uSpike": (18, 0, 3, 1), "uFlowed": (19, 0, 3, 1), "uFlow": (20, 0, 3, 1), "uRamp": (21, 0, 3, 6),
        "uPatch": (27, 0, 4, 10), "uPatchColor": (37, 0, 3, 10), "uBlob": (47, 0, 4, 13), "uBlobFat": (60, 0, 2, 13),
    ]

    static func apply(_ did: Fixture.Did, to engine: inout VisiEngine, seen: inout VisiVec?, framing: inout VisiFraming) {
        switch did.do {
        case "act": engine.act(VisiActivity(rawValue: did.name!)!)
        case "feel": engine.feel(did.name.map { VisiPad(VisiFeeling.Name(rawValue: $0)!) }, over: did.over ?? VisiEasing.over)
        case "seen": seen = did.at.map { VisiVec(x: $0[0], y: $0[1]) }
        case "accent":
            engine.accent(did.name.map { VisiAccent(rawValue: $0)! },
                          .init(size: did.size, speed: did.speed, side: did.side.map { $0 == "left" ? -1 : 1 }), lead: did.lead)
        case "voice": engine.hear(did.level)
        case "form": engine.form(did.name == "ball" ? .ball : .figure)
        case "character": engine.turn(into: ["pebble column": .lantern, "capsule slight": .visitor]["\(did.name!) \(did.body!)"]!)
        case "framing": framing = did.name == "face" ? .face : .bust
        default: Issue.record("the script does \(did.do), which this test doesn't know")
        }
    }

    @Test func movesExactlyLikeTheOriginal() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/visi-parity.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        var engine = VisiEngine(.sprout, random: VisiRandom(seed: 7))
        var seen: VisiVec?
        var framing = VisiFraming.bust
        var compared = 0
        for (i, frame) in fixture.frames.enumerated() {
            for did in frame.does ?? [] { Self.apply(did, to: &engine, seen: &seen, framing: &framing) }
            engine.step(frame.dt, seen: seen)
            guard let uniforms = frame.u else { continue }
            let cells = engine.cells(size: CGSize(width: 200, height: 200), scale: 2, framing: framing)
            for (name, values) in uniforms {
                let place = try #require(Self.places[name], "no place for \(name)")
                #expect(values.count == place.width * place.count, "\(name)")
                for (k, value) in values.enumerated() {
                    let mine = Double(cells[place.cell + k / place.width][place.at + k % place.width])
                    let near = max(2e-5, 1e-4 * abs(value))
                    guard abs(mine - value) > near else { continue }
                    Issue.record("frame \(i): \(name)[\(k)] is \(mine), the original has \(value)")
                    return
                }
                compared += values.count
            }
            if let table = frame.table {
                let mine = engine.figure.outline().values
                for (k, value) in table.enumerated() where abs(Int(mine[k * 31]) - value) > 1 {
                    Issue.record("frame \(i): the outline differs at \(k * 31): \(mine[k * 31]), the original has \(value)")
                    return
                }
            }
        }
        #expect(compared > 20_000)  // the fixture really was read
    }
}
