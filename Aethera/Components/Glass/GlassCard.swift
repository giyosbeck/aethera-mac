import SwiftUI

/// Tier 2 — a glass pane on a page. What lies on it knows it is on glass (`onGlass`) and doesn't become glass again.
struct GlassCard<Content: View>: View {
    /// Stretch to the row's height (cards side by side in a grid line up).
    var fill = false
    var spacing = Tokens.Space.s
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content() }
            .padding(Tokens.Space.l)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .environment(\.onGlass, true)
            .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous))
    }
}

/// Tier 4 — one page of the Studio: a title, a line under it, buttons on the right, and the content under them, in one
/// column that scrolls under the glass around it.
struct StudioPage<Trailing: View, Content: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var width = Tokens.AppSize.pageMaxWidth
    /// Rows are made as they come into view; false for a page with fields, whose half-typed text must outlive scrolling.
    var lazy = true
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            stack
            .padding(.horizontal, Tokens.Space.xl).padding(.bottom, Tokens.Space.xl)
            .frame(maxWidth: width)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var stack: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: Tokens.Space.l) { rows }
        } else {
            VStack(alignment: .leading, spacing: Tokens.Space.l) { rows }
        }
    }

    @ViewBuilder private var rows: some View {
        PageHeader(title: title, subtitle: subtitle, trailing: trailing)
        content()
    }
}

extension StudioPage where Trailing == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey, width: CGFloat = Tokens.AppSize.pageMaxWidth, lazy: Bool = true,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, width: width, lazy: lazy, trailing: { EmptyView() }, content: content)
    }
}

/// Tier 2 — the title of a page, a line under it, and optional buttons on the right.
struct PageHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(title).font(Tokens.Text.largeTitle).foregroundStyle(Tokens.AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            trailing()
        }
    }
}

/// Tier 2 — nothing here yet: a symbol, what this place is for, and how to fill it.
struct EmptyState: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.system(size: Tokens.AppSize.symbol))
                .foregroundStyle(Tokens.AppColor.highlight).accessibilityHidden(true)
            Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
            Text(detail).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Tokens.Space.l)
    }
}

/// Tier 1 — a line of a long list: a light fill, not glass (a thousand panes of glass would be slow, and glass is for
/// what floats above the content).
struct ContentRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.m) { content() }
            .padding(.horizontal, Tokens.Space.l).padding(.vertical, Tokens.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.onGlass, true)
            .background(Tokens.Glass.inset, in: shape)
            .overlay(shape.strokeBorder(Tokens.Glass.edge, lineWidth: Tokens.Glass.hairline))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous) }
}
