import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts (⌃⌥ + key). Uses the Carbon hot-key API,
/// which needs no Accessibility permission.
@MainActor
final class HotKeys {
    static let shared = HotKeys()

    struct Shortcut {
        let keyCode: UInt32
        let label: String
        let action: @MainActor () -> Void
    }

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var handlerInstalled = false

    /// ⌃⌥ — Control + Option.
    static let modifiers = UInt32(controlKey | optionKey)

    func register(_ shortcuts: [Shortcut]) {
        unregisterAll()
        installHandler()
        for (i, s) in shortcuts.enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x5650_4C53), id: id) // 'VPLS'
            let status = RegisterEventHotKey(s.keyCode, Self.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = s.action
            }
        }
    }

    func unregisterAll() {
        for r in refs { UnregisterEventHotKey(r) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeys.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

extension HotKeys {
    /// Key codes for the shortcuts VoxelPulse uses.
    enum Key {
        static let right = UInt32(kVK_RightArrow)
        static let left = UInt32(kVK_LeftArrow)
        static let l = UInt32(kVK_ANSI_L)
        static let s = UInt32(kVK_ANSI_S)
        static let p = UInt32(kVK_ANSI_P)
        static let leftBracket = UInt32(kVK_ANSI_LeftBracket)
        static let rightBracket = UInt32(kVK_ANSI_RightBracket)
        static let comma = UInt32(kVK_ANSI_Comma)
        static let t = UInt32(kVK_ANSI_T)
        static let space = UInt32(kVK_Space)
        static let n = UInt32(kVK_ANSI_N)
        static let b = UInt32(kVK_ANSI_B)
    }
}
