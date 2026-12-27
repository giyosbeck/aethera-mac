import AppKit
import SwiftUI

/// One option the owner can pick for where the notch UI lives.
struct PlacementOption: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let mode: PlacementMode

    /// Generic modes first, then every connected display by name.
    @MainActor
    static func all(for displays: [DisplayInfo]) -> [PlacementOption] {
        let generic = [
            PlacementOption(id: "active", title: String(localized: "Screen I'm working on"),
                            detail: String(localized: "Moves to the display under the pointer when you start talking"),
                            mode: .active),
            PlacementOption(id: "primary", title: String(localized: "Main display"),
                            detail: String(localized: "The display with the menu bar"), mode: .primary),
            PlacementOption(id: "builtIn", title: String(localized: "MacBook screen"),
                            detail: String(localized: "Real notch; uses the main display when the lid is closed"),
                            mode: .builtIn),
        ]
        let specific = displays.map { d in
            PlacementOption(id: d.id, title: d.name,
                            detail: [d.isBuiltIn ? String(localized: "built-in") : String(localized: "external"),
                                     d.hasNotch ? String(localized: "notch") : nil,
                                     d.isPrimary ? String(localized: "menu bar") : nil].compactMap { $0 }
                                .joined(separator: " · "),
                            mode: .specific(id: d.id))
        }
        return generic + specific
    }
}

struct ScreenPickerView: View {
    let options: [PlacementOption]
    let current: PlacementMode?
    let onPick: (PlacementMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Where should Aethera live?").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary)
            SettingNote("Several displays are connected. You can change this later in the menu bar → Screen.")
            ChoiceList {
                ForEach(options) { o in
                    ChoiceRow(title: o.title, detail: o.detail, isSelected: o.mode == current) { onPick(o.mode) }
                }
            }
        }
        .padding(Tokens.Space.l)
        .frame(width: Tokens.Window.screenPicker)
        .background { StudioBackdrop() }
    }
}

/// Shows the picker as a small floating window, once per new desk setup (and on demand from the menu).
@MainActor
final class ScreenPickerController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: PlacementStore
    private let onChange: @MainActor () -> Void

    init(store: PlacementStore, onChange: @escaping @MainActor () -> Void) {
        self.store = store
        self.onChange = onChange
    }

    func present() {
        let displays = DisplayInfo.current()
        let key = ScreenPlacement.configurationKey(displays)
        let view = ScreenPickerView(options: PlacementOption.all(for: displays), current: store.mode) { [weak self] mode in
            self?.store.mode = mode
            self?.store.markAsked(key)
            self?.window?.close()
            self?.onChange()
        }
        let w = window ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        w.title = AppName.studio
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentView = NSHostingView(rootView: view)
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        // Closing without choosing still counts as asked — never nag; the default (main display) stays.
        store.markAsked(key)
    }
}
