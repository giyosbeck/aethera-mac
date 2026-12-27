import SwiftUI

/// Liquid Glass in one place: every pane and control of Aethera Studio gets its surface here, so the macOS check and
/// what stands in for glass (below macOS 26, in snapshots) are written once.
enum GlassKind {
    /// Holds content: cards, lists, the composer.
    case pane
    /// Answers the pointer and the press: tiles, fields, tabs.
    case control
    /// The one main action or the chosen thing: lapis glass.
    case accent
}

enum GlassRendering {
    /// `--selftest-window` and `--selftest-notch` set it: a picture has no live backdrop, glass draws nothing there and
    /// every pane would vanish from the layout check.
    nonisolated(unsafe) static var flat = false
}

extension EnvironmentValues {
    /// Set by every pane for what lies on it: glass can't see through glass, so controls there are a light fill.
    @Entry var onGlass = false
}

extension View {
    /// The surface of `kind` in `shape`; on a pane, a light fill with a thin edge instead of glass on glass.
    func glassSurface(_ kind: GlassKind, in shape: some InsettableShape) -> some View {
        modifier(GlassSurface(kind: kind, shape: shape))
    }
}

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let kind: GlassKind
    let shape: S
    @Environment(\.onGlass) private var onGlass

    func body(content: Content) -> some View {
        if onGlass {
            content.background(kind == .accent ? Tokens.Glass.tint : Tokens.Glass.inset, in: shape).overlay(edge)
        } else if #available(macOS 26.0, *), !GlassRendering.flat {
            content.glassEffect(glass, in: shape)
        } else if kind == .accent {
            content.background(Tokens.Glass.tint, in: shape)
        } else if GlassRendering.flat {
            content.background(Tokens.Glass.flat, in: shape).overlay(edge)
        } else {
            content.background(.regularMaterial, in: shape).overlay(edge)
        }
    }

    private var edge: some View { shape.strokeBorder(Tokens.Glass.edge, lineWidth: Tokens.Glass.hairline) }

    @available(macOS 26.0, *)
    private var glass: Glass {
        switch kind {
        case .pane: .regular
        case .control: .regular.interactive()
        case .accent: .regular.tint(Tokens.Glass.tint).interactive()
        }
    }
}

/// Glass panes near each other, drawn together: they share one backdrop and flow into each other when they move.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = Tokens.Glass.merge
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *), !GlassRendering.flat {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

/// What lies under all the glass in every Aethera window: the desktop, softened by macOS, with lapis light over it. It
/// stands still, so it costs nothing; with Reduce Transparency macOS makes it opaque by itself.
struct StudioBackdrop: View {
    var body: some View {
        ZStack {
            DesktopBlur()
            Tokens.Glass.veil
            GeometryReader { geo in
                let reach = max(geo.size.width, geo.size.height)
                ZStack {
                    RadialGradient(colors: [Tokens.Glass.auroraTop, .clear], center: .topLeading,
                                   startRadius: 0, endRadius: reach * 0.7)
                    RadialGradient(colors: [Tokens.Glass.auroraSide, .clear], center: .init(x: 1, y: 0.35),
                                   startRadius: 0, endRadius: reach * 0.55)
                    RadialGradient(colors: [Tokens.Glass.auroraFoot, .clear], center: .init(x: 0.55, y: 1.1),
                                   startRadius: 0, endRadius: reach * 0.6)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct DesktopBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
