import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings → Aethera → Telegram: one button for the user, then a QR code or phone number + code (+ 2FA password),
/// like any Telegram app. The app's own Telegram keys come with the build; the developer fields appear only when a
/// build has none.
struct TelegramSection: View {
    @Bindable var telegram: TelegramService
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var devID = ""
    @State private var devHash = ""

    var body: some View {
        section.task { if TelegramService.hasSession { telegram.connect() } }  // connect when shown, not at launch
    }

    private var section: some View {
        Section("Telegram") {
            switch telegram.state {
            case .notConfigured:
                Text("This build has no Telegram app keys yet.").font(Tokens.Text.caption).foregroundStyle(.secondary)
                DisclosureGroup("Developer: app keys from my.telegram.org") {
                    TextField("api_id", text: $devID)
                    SecureField("api_hash", text: $devHash)
                    Button("Save and connect") { telegram.save(apiID: devID, apiHash: devHash) }
                        .disabled(devID.isEmpty || devHash.isEmpty)
                }
            case .disconnected, .failed:
                if case .failed(let why) = telegram.state {
                    Text(why).font(Tokens.Text.caption).foregroundStyle(Tokens.Brand.redline)
                }
                Button("Connect Telegram") { telegram.connect() }
                Text("Aethera sends messages only after your yes, and reads new ones aloud word for word.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            case .connecting:
                Text("Connecting…").font(Tokens.Text.caption).foregroundStyle(.secondary)
            case .chooseLogin:
                Button("Log in with a QR code") { telegram.startQR() }
                HStack {
                    TextField("or phone number, e.g. +998 90 123 45 67", text: $phone)
                    Button("Send code") { telegram.submitPhone(phone) }.disabled(phone.filter(\.isNumber).count < 7)
                }
            case .waitQR(let link):
                HStack(alignment: .top, spacing: Tokens.Space.l) {
                    if let qr = Self.qr(link) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 160, height: 160)
                    }
                    Text("On your phone: Telegram → Settings → Devices → Link Desktop Device, then scan this code.")
                        .font(Tokens.Text.caption).foregroundStyle(.secondary)
                }
            case .waitCode:
                HStack {
                    TextField("Code from Telegram", text: $code)
                    Button("Log in") { telegram.submitCode(code) }.disabled(code.isEmpty)
                }
            case .waitPassword(let hint):
                HStack {
                    SecureField(hint.isEmpty ? "Two-step password" : "Two-step password (hint: \(hint))", text: $password)
                    Button("Continue") { telegram.submitPassword(password); password = "" }.disabled(password.isEmpty)
                }
            case .ready(let name):
                LabeledContent("Connected as \(name)") {
                    Button("Log out") { telegram.logOut() }
                }
            }
            Text("Aethera uses the Telegram API. Your session stays on this Mac.")
                .font(Tokens.Text.caption).foregroundStyle(.secondary)
        }
    }

    /// The tg://login link as a crisp QR image.
    static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.extent.width, height: out.extent.height))
    }
}
