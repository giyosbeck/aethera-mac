import SwiftUI

/// Every permission Aethera uses, in one list — Settings → Permissions and the welcome tour show the same one
/// (owner 2026-12-14). Microphone and Accessibility are needed to dictate and talk; macOS asks for the rest the first
/// time a feature uses them, so they are only listed here, never asked for in advance.
struct PermissionList: View {
    @State private var mic = Permissions.microphoneGranted
    @State private var ax = Permissions.accessibilityGranted
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            PermissionRow("Microphone", detail: "Only while you dictate or talk to Aethera.", granted: mic) {
                Button("Allow") {
                    Task {
                        if !(await Permissions.requestMicrophone()) { SystemLinks.openMicrophone() }
                        mic = Permissions.microphoneGranted
                    }
                }
            }
            PermissionRow("Accessibility", detail: "To notice the dictation key and type your words into any app.",
                          granted: ax) {
                Button("Open settings", action: Permissions.askAccessibility)
                Button("Restart Aethera", action: AppRelauncher.relaunch)
            }
            if !ax {
                Text("Already switched on? Restart Aethera — macOS applies it after a restart.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("Asked the first time you use them").font(Tokens.Text.caption.weight(.semibold))
            PermissionRow("Music and Spotify", detail: "Show and control what's playing.")
            PermissionRow("Safari and Chrome", detail: "Play and full screen for a YouTube video in front.")
            PermissionRow("Finder", detail: "A dashboard from the file selected in Finder.")
            PermissionRow("Documents folder", detail: "Dashboards are saved in Documents → Aethera.")
            Button("Open Privacy & Security", action: SystemLinks.openAutomation)
        }
        .onReceive(tick) { _ in
            mic = Permissions.microphoneGranted
            ax = Permissions.accessibilityGranted
        }
    }
}

/// One permission: its name, what it is for, and — for the ones Aethera needs — whether it is allowed.
struct PermissionRow<Actions: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    /// nil: asked by macOS when first used, no status to show.
    let granted: Bool?
    @ViewBuilder let actions: () -> Actions

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, granted: Bool? = nil,
         @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.granted = granted
        self.actions = actions
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s) {
            if granted == nil {
                // Only listed: name and use on one line, so the whole list fits the welcome tour.
                Text(title).font(Tokens.Text.body.weight(.medium))
                Text(detail).font(Tokens.Text.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(title).font(Tokens.Text.body.weight(.medium))
                    Text(detail).font(Tokens.Text.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Tokens.Space.s)
            if let granted {
                StatusPill(text: granted ? String(localized: "Allowed") : String(localized: "Not allowed yet"),
                           kind: granted ? .ok : .needed)
                if !granted { actions() }
            }
        }
    }
}
