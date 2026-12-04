import AVFoundation
import ApplicationServices
import Contacts
import EventKit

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

    /// Optional data Aethera works with, asked in onboarding (owner 2026-11-14): the next meeting in the notch and
    /// events by voice, reminders by voice, a contact's number or address when he says a name.
    enum Personal: CaseIterable, Sendable { case calendar, reminders, contacts }

    nonisolated static func granted(_ p: Personal) -> Bool {
        switch p {
        case .calendar: EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders: EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        case .contacts: CNContactStore.authorizationStatus(for: .contacts) == .authorized
        }
    }

    /// Never asked yet: the system prompt can still appear (after a "Don't Allow" only System Settings can change it).
    nonisolated static func undecided(_ p: Personal) -> Bool {
        switch p {
        case .calendar: EKEventStore.authorizationStatus(for: .event) == .notDetermined
        case .reminders: EKEventStore.authorizationStatus(for: .reminder) == .notDetermined
        case .contacts: CNContactStore.authorizationStatus(for: .contacts) == .notDetermined
        }
    }

    static func request(_ p: Personal) async -> Bool {
        switch p {
        case .calendar: (try? await EKEventStore().requestFullAccessToEvents()) ?? false
        case .reminders: (try? await EKEventStore().requestFullAccessToReminders()) ?? false
        case .contacts: (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        }
    }

    /// Shows the system prompt that opens System Settings → Privacy → Accessibility.
    static func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt"  // value of kAXTrustedCheckOptionPrompt (a non-Sendable global)
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}
