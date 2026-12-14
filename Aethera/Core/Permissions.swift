import AVFoundation
import ApplicationServices

/// The two permissions dictation needs: Microphone (record) and Accessibility (global fn monitor + paste).
@MainActor
enum Permissions {
    static var microphoneGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Shows the system prompt that opens System Settings → Privacy → Accessibility.
    static func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt"  // value of kAXTrustedCheckOptionPrompt (a non-Sendable global)
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private static var promptedAccessibility = false

    /// Adds Aethera to the Accessibility list with the system prompt — only once per launch, so the dialog doesn't
    /// pop up again every time the button is pressed — and opens the list.
    static func askAccessibility() {
        if !promptedAccessibility {
            promptedAccessibility = true
            requestAccessibility()
        }
        SystemLinks.openAccessibility()
    }
}
