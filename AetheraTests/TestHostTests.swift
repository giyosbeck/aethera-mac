import Foundation
import Testing
@testable import Aethera

/// The tests run inside the app itself: these fail when a test could reach the owner's real settings or data (a test
/// host once wrote his `dictation.key` and migrated his live aethera.sqlite, 2026-12-14).
@Suite("Test host isolation")
struct TestHostTests {
    @Test("This run knows it is a test run, and its settings domain is not the owner's")
    func settingsDomain() {
        #expect(TestHost.isActive)
        #expect(Bundle.main.bundleIdentifier != TestHost.ownerBundleID)
        #expect(TestHost.problem(bundleID: Bundle.main.bundleIdentifier) == nil)
        // The owner's app as a test host is refused before the first test.
        #expect(TestHost.problem(bundleID: TestHost.ownerBundleID) != nil)
    }

    @Test("History, memory, shelf and vocabulary live in a throwaway folder, not the owner's Application Support")
    @MainActor
    func dataFolder() {
        let real = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path
        for url in [EventLog.defaultURL(), MemoryStore.defaultURL(), ShelfStore.url, Vocabulary.fileURL] {
            #expect(!url.path.hasPrefix(real + "/"), "\(url.path)")
            #expect(url.path.hasPrefix(AppPaths.support.path + "/"), "\(url.path)")
        }
    }

    @Test("Any of Xcode's test variables marks a test run; a normal launch has none")
    func detection() {
        #expect(TestHost.runsTests(["XCTestConfigurationFilePath": "/x.xctestconfiguration"]))
        #expect(TestHost.runsTests(["XCTestSessionIdentifier": "1"]))
        #expect(!TestHost.runsTests(["HOME": "/Users/someone"]))
    }
}
