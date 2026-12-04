import AppKit
import SwiftUI

/// Gmail connected directly (IMAP/SMTP, app password): set up once, then the newest mails and a search.
struct MailPage: View {
    @State private var connected = GmailDirect.isSetUp

    var body: some View {
        if connected { MailList { connected = false } } else { MailSetup { connected = true } }
    }
}

private struct MailSetup: View {
    let onConnected: () -> Void
    @State private var address = ""
    @State private var password = ""
    @State private var working = false
    @State private var signingIn = false
    @State private var problem: String?

    private func signIn() {
        signingIn = true
        problem = nil
        Task {
            let failed = await GmailDirect.signInWithGoogle()
            signingIn = false
            if let failed { problem = failed } else { onConnected() }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                PageHeader(title: "Mail", subtitle: "Connect Gmail directly — Aethera reads, searches, summarizes and sends without the browser.")
                AppCard {
                    Text("Sign in with Google").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    Text("Pick your Google account in the browser and allow Aethera — that's all.")
                        .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    HStack {
                        Button(signingIn ? LocalizedStringKey("Waiting for Google…") : "Sign in with Google") { signIn() }
                            .buttonStyle(.borderedProminent).disabled(signingIn || !GmailDirect.googleAvailable)
                        if !GmailDirect.googleAvailable {
                            Text("Not in this build yet (developer step).").font(Tokens.Text.caption)
                                .foregroundStyle(Tokens.AppColor.textSecondary)
                        }
                    }
                }
                DisclosureGroup("Other way: an app password") {
                AppCard {
                    Text("1. Create an app password").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    Text("Google gives a 16-letter password just for Aethera (2-Step Verification must be on). It stays in this Mac's Keychain and can be removed in Google anytime.")
                        .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    Button("Open Google app passwords") {
                        if let url = URL(string: "https://myaccount.google.com/apppasswords") { NSWorkspace.shared.open(url) }
                    }
                }
                AppCard {
                    Text("2. Connect").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    TextField("Gmail address", text: $address).textFieldStyle(.roundedBorder)
                    SecureField("App password", text: $password).textFieldStyle(.roundedBorder)
                    HStack {
                        Button(working ? LocalizedStringKey("Connecting…") : "Connect") { connect() }
                            .buttonStyle(.borderedProminent).disabled(working || address.isEmpty || password.isEmpty)
                    }
                }
                }
                if let problem { Text(problem).font(Tokens.Text.caption).foregroundStyle(Tokens.Color.danger) }
            }
            .padding(Tokens.Space.xl)
            .frame(maxWidth: Tokens.AppSize.pageMaxWidth, alignment: .leading)
        }
    }

    private func connect() {
        working = true
        problem = nil
        let a = address, p = password
        Task {
            let failed = await GmailDirect.connect(user: a, password: p)
            working = false
            password = ""
            if let failed { problem = failed } else { onConnected() }
        }
    }
}

private struct MailList: View {
    let onDisconnected: () -> Void
    @State private var mails: [IMAPClient.Mail] = []
    @State private var query = ""
    @State private var loading = true
    @State private var unreachable = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Tokens.Space.s) {
                TextField("Search Gmail (from:anvar, invoice, app store…)", text: $query)
                    .textFieldStyle(.roundedBorder).onSubmit { load() }
                Button { load() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
                Menu {
                    Text(GmailDirect.user ?? "")
                    Button("Disconnect Gmail", role: .destructive) { GmailDirect.disconnect(); onDisconnected() }
                } label: { Image(systemName: "person.crop.circle") }.menuStyle(.borderlessButton).fixedSize()
            }
            .padding(Tokens.Space.m)
            if loading && mails.isEmpty {
                EmptyState(symbol: "envelope", title: "Loading Gmail…", detail: "")
            } else if unreachable {
                EmptyState(symbol: "wifi.exclamationmark", title: "Couldn't reach Gmail", detail: "Check the connection and try again.")
            } else if mails.isEmpty {
                EmptyState(symbol: "tray", title: "Nothing found", detail: "Try other words.")
            } else {
                List(Array(mails.enumerated()), id: \.offset) { _, m in MailRow(mail: m) }
            }
        }
        .task { load() }
    }

    private func load() {
        loading = true
        let q = query
        Task {
            let found = await GmailDirect.mails(search: q.isEmpty ? nil : q)
            unreachable = found == nil
            mails = found ?? []
            loading = false
        }
    }
}

private struct MailRow: View {
    let mail: IMAPClient.Mail

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack {
                Text(mail.from).font(mail.unread ? Tokens.Text.headline : Tokens.Text.body)
                    .foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
                Spacer()
                if mail.unread { Circle().fill(Tokens.AppColor.highlight).frame(width: Tokens.Space.s, height: Tokens.Space.s) }
            }
            Text(mail.subject).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
            Text(mail.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
                .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(2)
        }
        .padding(.vertical, Tokens.Space.xs)
    }
}
