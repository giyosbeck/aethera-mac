import SwiftUI

/// A created video, scene by scene: what is written, what is said, and a line to ask for another drawing. Every redrawn
/// scene is one step, so it can be taken back.
struct VideoScenes: View {
    let project: VideoProject
    let videos: VideoQueue
    @State private var open: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.Space.xs) {
                ForEach(Array((project.edit?.placed ?? []).enumerated()), id: \.element.clip.id) { i, placed in
                    if let scene = project.edit?.source(placed.clip.source)?.scene {
                        SceneRow(number: i + 1, scene: scene, open: open == placed.clip.id, busy: project.asking || project.stage.isWorking) {
                            open = open == placed.clip.id ? nil : placed.clip.id
                            project.selected = placed.clip.id
                            project.seek(placed.at + min(1.5, placed.clip.length / 2))
                        } redraw: { changed, wish in
                            videos.redraw(placed.clip.id, of: project, as: changed, wish: wish)
                        }
                        // The scene's own new words come into the fields after a redraw or an undo.
                        .id("\(placed.clip.id) \(placed.clip.source)")
                    }
                }
            }
            .padding(Tokens.Space.s)
        }
    }
}

private struct SceneRow: View {
    let number: Int
    let scene: FilmScene
    let open: Bool
    let busy: Bool
    let choose: () -> Void
    let redraw: (FilmScene, String) -> Void
    @State private var title: String
    @State private var say: String
    @State private var wish = ""

    init(number: Int, scene: FilmScene, open: Bool, busy: Bool, choose: @escaping () -> Void, redraw: @escaping (FilmScene, String) -> Void) {
        (self.number, self.scene, self.open, self.busy, self.choose, self.redraw) = (number, scene, open, busy, choose, redraw)
        _title = State(initialValue: scene.title)
        _say = State(initialValue: scene.say)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Button(action: choose) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s) {
                    Text(number.formatted()).font(Tokens.Text.caption.monospacedDigit()).foregroundStyle(Tokens.AppColor.highlight).frame(minWidth: 18, alignment: .trailing)
                    VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        Text(scene.title.replacingOccurrences(of: "*", with: "")).font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
                        if !open { Text(scene.say).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(2) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                        .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            if open { fields }
        }
        .padding(Tokens.Space.s)
        .background(open ? Tokens.Glass.selected : .clear, in: RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous))
    }

    @ViewBuilder private var fields: some View {
        field("On screen (*stars* mark the main words)", $title)
        field("Said aloud", $say)
        field("How should it be drawn? For example: show it as a map", $wish)
        Button("Draw this scene again") {
            var changed = scene
            (changed.title, changed.say) = (title, say)
            redraw(changed, wish.trimmingCharacters(in: .whitespacesAndNewlines))
            wish = ""
        }
        .buttonStyle(.glassPrimary).disabled(busy || (title.isEmpty && say.isEmpty))
    }

    private func field(_ name: LocalizedStringKey, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text(name).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).fixedSize(horizontal: false, vertical: true)
            GlassEditor(name, text: text, lines: 1...6).labelsHidden()
        }
    }
}
