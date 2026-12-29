import AppKit
import Carbon.HIToolbox

extension HotkeySpec {
    /// Whether macOS can deliver this shortcut without any permission: one press of a key, with
    /// modifiers on either side. A modifier on its own, fn, double taps and mouse buttons cannot be.
    var isPlain: Bool {
        keyCode != nil && tapCount == 1 && requiredModifiers & HotkeySpec.fn == 0
            && requiredBits == requiredModifiers
    }

    /// The shortcut as a menu names it, or nil when it does nothing with the access alo has now.
    static func activeDisplayName(_ raw: String?, hasAccess: Bool, needsAccess: Bool = false) -> String? {
        guard let raw, let spec = try? parse(raw), hasAccess || (spec.isPlain && !needsAccess) else { return nil }
        return spec.displayName
    }

    /// The modifiers as Carbon writes them.
    var carbonModifiers: UInt32 {
        let flags = CGEventFlags(rawValue: requiredModifiers)
        var result = 0
        if flags.contains(.maskCommand) { result |= cmdKey }
        if flags.contains(.maskAlternate) { result |= optionKey }
        if flags.contains(.maskControl) { result |= controlKey }
        if flags.contains(.maskShift) { result |= shiftKey }
        return UInt32(result)
    }

    /// What starts a take without the permission: the user's own shortcuts that are plain, or else
    /// the first default that nothing else uses.
    static func plainDictation(
        from specs: [HotkeySpec], besides others: [HotkeySpec] = [], switchesInputSource: Bool = false
    ) -> [HotkeySpec] {
        let own = specs.filter(\.isPlain)
        guard own.isEmpty else { return own }
        // macOS keeps ⌃⌥Space for the next keyboard layout when there is more than one.
        let defaults = ["ctrl+opt+space", "ctrl+opt+d"].compactMap { try? parse($0) }
        let free = defaults.dropFirst(switchesInputSource ? 1 : 0)
            .first { spec in !others.contains { $0.sameKeys(as: spec) } }
        return [free ?? defaults[1]]
    }
}

/// Whether ⌃⌥Space changes the keyboard layout on this Mac. Main thread.
enum KeyboardLayouts {
    static var useControlOptionSpace: Bool {
        let filter = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
            kTISPropertyInputSourceIsSelectCapable: true,
        ] as CFDictionary
        let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        guard sources.count > 1 else { return false }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else {
            return true
        }
        return keys.contains {
            $0[kHISymbolicHotKeyCode as String] as? Int == kVK_Space
                && $0[kHISymbolicHotKeyModifiers as String] as? Int == controlKey | optionKey
                && $0[kHISymbolicHotKeyEnabled as String] as? Bool == true
        }
    }
}

/// Where plain shortcuts are registered. Replaced in tests.
protocol PlainShortcutRegistry: AnyObject {
    var onEvent: ((_ id: UInt32, _ isDown: Bool) -> Void)? { get set }
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> Bool
    func unregister(id: UInt32)
}

/// Shortcuts macOS itself watches for and hands over. alo sees these keys and no others, which is
/// why no permission is needed.
final class CarbonShortcutRegistry: PlainShortcutRegistry {
    var onEvent: ((UInt32, Bool) -> Void)?
    private var keys: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x7961_7021  // "yap!"

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> Bool {
        guard installHandler() else { return false }
        unregister(id: id)
        var key: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetEventDispatcherTarget(), 0, &key)
        guard status == noErr, let key else { return false }
        keys[id] = key
        return true
    }

    func unregister(id: UInt32) {
        if let key = keys.removeValue(forKey: id) { UnregisterEventHotKey(key) }
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        return InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr, key.signature == CarbonShortcutRegistry.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let registry = Unmanaged<CarbonShortcutRegistry>.fromOpaque(context).takeUnretainedValue()
                registry.onEvent?(key.id, GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            },
            kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    deinit {
        for key in keys.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// The shortcuts alo listens for while it does not have the permission (`PasteAccess`).
final class PlainShortcuts {
    private let registry: PlainShortcutRegistry
    private var actions: [UInt32: (Bool) -> Void] = [:]
    private var escapeIDs: [UInt32] = []
    private var nextID: UInt32 = 1

    init(registry: PlainShortcutRegistry = CarbonShortcutRegistry()) {
        self.registry = registry
        registry.onEvent = { [weak self] id, isDown in self?.actions[id]?(isDown) }
    }

    /// False when macOS refuses, as it does for a key another app holds for itself.
    @discardableResult
    func add(_ spec: HotkeySpec, action: @escaping (_ isDown: Bool) -> Void) -> Bool {
        guard spec.isPlain, let code = spec.keyCode else { return false }
        return add(keyCode: UInt32(code), modifiers: spec.carbonModifiers, action: action) != nil
    }

    private func add(keyCode: UInt32, modifiers: UInt32, action: @escaping (Bool) -> Void) -> UInt32? {
        let id = nextID
        guard registry.register(id: id, keyCode: keyCode, modifiers: modifiers) else { return nil }
        nextID += 1
        actions[id] = action
        return id
    }

    /// Takes Esc away from other apps, on its own and with the modifiers of a shortcut being held.
    func holdEscape(with specs: [HotkeySpec], action: @escaping () -> Void) {
        guard escapeIDs.isEmpty else { return }
        for modifiers in Set([0] + specs.map(\.carbonModifiers)) {
            if let id = add(keyCode: UInt32(kVK_Escape), modifiers: modifiers, action: { if $0 { action() } }) {
                escapeIDs.append(id)
            }
        }
    }

    func releaseEscape() {
        escapeIDs.forEach(remove)
        escapeIDs = []
    }

    func removeAll() {
        Array(actions.keys).forEach(remove)
        escapeIDs = []
    }

    private func remove(_ id: UInt32) {
        registry.unregister(id: id)
        actions[id] = nil
    }

    deinit { actions.keys.forEach(registry.unregister) }
}
