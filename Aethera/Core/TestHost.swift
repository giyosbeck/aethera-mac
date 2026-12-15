import Foundation

/// The unit tests run inside the app itself (Aethera.app hosts AetheraTests), so whatever the app touches at launch
/// or behind a default argument would reach the owner's real settings, history and memory: a test host once wrote
/// `dictation.key` into his settings and ran a migration on his live aethera.sqlite (2026-12-14). Under tests:
/// - the app starts nothing (AppDelegate.applicationDidFinishLaunching);
/// - data files go to a throwaway folder (`AppPaths.support`);
/// - settings: tests build in Debug, whose bundle id (project.yml) is not the owner's, so `UserDefaults.standard` is
///   another domain — a host that is the owner's app stops before the first test runs.
/// scripts/build.sh --test also fails when the owner's settings or databases changed during the run.
enum TestHost {
    /// The installed app's identifier: its settings domain is the owner's.
    nonisolated static let ownerBundleID = "uz.aethera.mac"

    nonisolated static let isActive: Bool = runsTests(ProcessInfo.processInfo.environment)

    nonisolated static func runsTests(_ environment: [String: String]) -> Bool {
        ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"].contains { environment[$0] != nil }
    }

    /// Why this process must not host tests, or nil when it may.
    nonisolated static func problem(bundleID: String?) -> String? {
        guard bundleID == ownerBundleID else { return nil }
        return "the test host is \(ownerBundleID), whose settings are the owner's — run the tests in the Debug configuration"
    }
}

/// Application Support, where Aethera keeps its own data (history, memory, shelf, vocabulary) under "Aethera/" — a
/// throwaway folder while tests run (in the user's own temporary folder, under a name nobody can guess ahead) and for
/// `--selftest-turns`, which holds whole conversations: its questions must not land in the owner's history or memory.
/// Models are read from the real folder (ModelPaths): the app only reads them.
enum AppPaths {
    nonisolated static let support: URL = TestHost.isActive
        || !Set(CommandLine.arguments).isDisjoint(with: ["--selftest-turns", "--selftest-requests"])
        ? FileManager.default.temporaryDirectory
            .appendingPathComponent("aethera-test-host-\(UUID().uuidString)", isDirectory: true)
        : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
}
