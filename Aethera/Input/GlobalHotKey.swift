import AppKit
import Carbon.HIToolbox

/// One system-wide shortcut through Carbon's RegisterEventHotKey: no Accessibility or Input Monitoring needed,
/// nothing runs until it is pressed, and the key press does not also reach the app in front.
@MainActor
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    /// One Carbon handler for every hot key of the app, so a press runs its action once.
    private static var handler: EventHandlerRef?
    private static var actions: [UInt32: @MainActor () -> Void] = [:]
    private static var releases: [UInt32: @MainActor () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private let id: UInt32

    /// `keyCode` is a virtual key (kVK_…); `modifiers` are Carbon flags (cmdKey | controlKey…). `release` runs when
    /// the key comes up (the dictation key is held).
    init?(keyCode: Int, modifiers: Int, action: @escaping @MainActor () -> Void,
          release: (@MainActor () -> Void)? = nil) {
        id = Self.nextID
        Self.nextID += 1
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let installed = Self.handler != nil ? noErr : InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let key = hotKeyID.id
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            MainActor.assumeIsolated { (released ? GlobalHotKey.releases[key] : GlobalHotKey.actions[key])?() }
            return noErr
        }, 2, &specs, nil, &Self.handler)
        let hotKeyID = EventHotKeyID(signature: OSType(0x4145_5448), id: id)  // "AETH"
        let registered = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
        guard installed == noErr, registered == noErr else {
            Log.input.error("hot key \(keyCode) not registered: handler=\(installed) key=\(registered)")
            return nil
        }
        Self.actions[id] = action
        Self.releases[id] = release
    }

    func invalidate() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.actions[id] = nil
        Self.releases[id] = nil
    }
}
