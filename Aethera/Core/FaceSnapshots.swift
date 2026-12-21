import SwiftUI

/// Aethera's character for the eye: every look in every mood (`--selftest-notch DIR`).
@MainActor
enum FaceSnapshots {
    static var sheets: [(String, AnyView)] {
        [("face-moods", AnyView(moods)), ("face-hours", AnyView(hours))]
    }

    private static let side: CGFloat = 110

    private static var moods: some View {
        VStack(spacing: 0) {
            ForEach(VisiCharacter.allCases) { look in
                HStack(spacing: 0) {
                    cell(FaceScene(asleep: true, look: look), "\(look) · asleep")
                    ForEach(FaceMood.allCases, id: \.self) { cell(FaceScene(mood: $0, look: look), "\(look) · \($0)") }
                }
            }
        }
        .background(Tokens.Color.notch)
    }

    private static var hours: some View {
        HStack(spacing: 0) {
            ForEach([8, 14, 23], id: \.self) { cell(FaceScene(hour: $0), "\($0):00") }
            cell(FaceScene(tired: true), "battery low")
            cell(FaceScene(carrying: true), "a file is carried")
            cell(FaceScene(mood: .speaking, tone: .question), "asks")
            cell(FaceScene(mood: .speaking, tone: .joy), "glad")
            cell(FaceScene(mood: .error, broken: true), "broken")
        }
        .background(Tokens.Color.notch)
    }

    private static func cell(_ scene: FaceScene, _ title: String) -> some View {
        VStack(spacing: Tokens.Space.xs) {
            FaceStill(scene: scene, place: .picture(side: side)).frame(width: side, height: side)
            Text(title).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
        }
        .padding(Tokens.Space.xs)
    }
}
