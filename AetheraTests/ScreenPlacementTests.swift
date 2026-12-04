import Foundation
import Testing
@testable import Aethera

@Suite("ScreenPlacement")
struct ScreenPlacementTests {
    let mac = DisplayInfo(id: "MAC", name: "Built-in Retina", isBuiltIn: true, hasNotch: true,
                          isPrimary: false, containsPointer: false)
    let dell = DisplayInfo(id: "DELL", name: "DELL U2723QE", isBuiltIn: false, hasNotch: false,
                           isPrimary: true, containsPointer: true)

    @Test("MacBook alone: no question, the UI goes on its notch")
    func singleDisplayNeverAsks() {
        let solo = DisplayInfo(id: "MAC", name: "Built-in", isBuiltIn: true, hasNotch: true,
                               isPrimary: true, containsPointer: true)
        let d = ScreenPlacement.resolve(displays: [solo], mode: nil, askedConfigurations: [])
        #expect(d == .init(displayID: "MAC", shouldAsk: false, usedFallback: false))
    }

    @Test("A monitor is plugged in for the first time: ask once, meanwhile use the menu-bar display")
    func newSetupAsksOnce() {
        let first = ScreenPlacement.resolve(displays: [mac, dell], mode: nil, askedConfigurations: [])
        #expect(first.shouldAsk)
        #expect(first.displayID == "DELL")
        let key = ScreenPlacement.configurationKey([mac, dell])
        let again = ScreenPlacement.resolve(displays: [mac, dell], mode: nil, askedConfigurations: [key])
        #expect(!again.shouldAsk)
    }

    @Test("Same desk setup in a different order is the same setup — no second question")
    func keyIgnoresOrder() {
        #expect(ScreenPlacement.configurationKey([mac, dell]) == ScreenPlacement.configurationKey([dell, mac]))
    }

    @Test("Chosen monitor unplugged: fall back to the main display without asking, keep the choice")
    func specificDisconnected() {
        let solo = DisplayInfo(id: "MAC", name: "Built-in", isBuiltIn: true, hasNotch: true,
                               isPrimary: true, containsPointer: true)
        let d = ScreenPlacement.resolve(displays: [solo], mode: .specific(id: "DELL"), askedConfigurations: [])
        #expect(d == .init(displayID: "MAC", shouldAsk: false, usedFallback: true))
    }

    @Test("Chosen monitor plugged back in: the UI returns to it automatically")
    func specificReconnected() {
        let d = ScreenPlacement.resolve(displays: [mac, dell], mode: .specific(id: "DELL"), askedConfigurations: [])
        #expect(d == .init(displayID: "DELL", shouldAsk: false, usedFallback: false))
    }

    @Test("'Screen I'm working on' follows the pointer")
    func activeFollowsPointer() {
        let macWithPointer = DisplayInfo(id: "MAC", name: "Built-in", isBuiltIn: true, hasNotch: true,
                                         isPrimary: false, containsPointer: true)
        let dellNoPointer = DisplayInfo(id: "DELL", name: "Dell", isBuiltIn: false, hasNotch: false,
                                        isPrimary: true, containsPointer: false)
        let d = ScreenPlacement.resolve(displays: [macWithPointer, dellNoPointer], mode: .active,
                                        askedConfigurations: [])
        #expect(d.displayID == "MAC")
    }

    @Test("'MacBook screen' with the lid closed (built-in gone) uses the main external display")
    func builtInClamshell() {
        let d = ScreenPlacement.resolve(displays: [dell], mode: .builtIn, askedConfigurations: [])
        #expect(d.displayID == "DELL")
    }

    @Test("No displays (sleep/transition) yields no placement instead of crashing")
    func noDisplays() {
        let d = ScreenPlacement.resolve(displays: [], mode: .active, askedConfigurations: [])
        #expect(d.displayID == nil)
    }
}

@MainActor
@Suite("PlacementStore")
struct PlacementStoreTests {
    @Test("The owner's choice survives an app restart (persisted, including the specific display id)")
    func persists() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = PlacementStore(defaults: defaults)
        a.mode = .specific(id: "DELL")
        a.markAsked("DELL+MAC")
        let b = PlacementStore(defaults: defaults)
        #expect(b.mode == .specific(id: "DELL"))
        #expect(b.askedConfigurations == ["DELL+MAC"])
    }
}
