import Foundation

/// The app is Aethera Studio (owner 2026-12-27); the assistant living in it is still Aethera. On disk the app stays
/// Aethera.app with the bundle id uz.aethera.mac: copies up to build 77 update themselves from a DMG that must hold
/// exactly that name, and Claude's settings, macOS permissions, the login item and the owner's data all hang on it.
/// People see the name from InfoPlist.xcstrings (Finder, the Dock, permission questions) and from here (windows).
enum AppName {
    nonisolated static let studio = "Aethera Studio"
}
