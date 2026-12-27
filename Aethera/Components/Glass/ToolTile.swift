import SwiftUI

/// Tier 2 — one tool of the Studio on its first page: a glass tile that answers the press.
struct ToolTile: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                Image(systemName: symbol).font(.system(size: Tokens.AppSize.toolSymbol, weight: .semibold))
                    .foregroundStyle(Tokens.AppColor.highlight).frame(height: Tokens.Size.button).accessibilityHidden(true)
                Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                Text(detail).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Tokens.Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(shape)
            .glassSurface(.control, in: shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous) }
}

/// Tier 2 — a place to drop a file on, or to choose one: glass with a dashed edge that turns lapis under a carried file.
struct DropZone: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let choose: () -> Void
    let take: ([URL]) -> Void
    @State private var targeted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous)
        HStack(spacing: Tokens.Space.l) {
            Image(systemName: symbol).font(.system(size: Tokens.AppSize.symbol, weight: .light))
                .foregroundStyle(Tokens.AppColor.highlight).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                Text(detail).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Tokens.Space.m)
            Button("Choose a file…", action: choose).buttonStyle(.glassSecondary).controlSize(.large)
        }
        .padding(.horizontal, Tokens.Space.xl).padding(.vertical, Tokens.Space.l)
        .frame(maxWidth: .infinity, minHeight: Tokens.AppSize.dropZone)
        .environment(\.onGlass, true)
        .glassSurface(.pane, in: shape)
        .overlay(shape.inset(by: Tokens.Space.s).stroke(targeted ? Tokens.AppColor.highlight : Tokens.Glass.edge,
                                                         style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [6, 5])))
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { take(files) }
            return !files.isEmpty
        } isTargeted: { targeted = $0 }
    }
}
