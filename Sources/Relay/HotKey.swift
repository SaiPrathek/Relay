import Carbon
import RelayCore

/// A global shortcut. Step away is Option+Shift+R, held only while a window is watched;
/// the study console's marks are Control+Option+1…8, so the researcher can mark events
/// without taking focus from the participant's window.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerRef: EventHandlerRef?
    private let id: UInt32
    private let keyCode: UInt32
    private let modifiers: UInt32
    private var hotKeyRef: EventHotKeyRef?
    /// False when another app already owns the shortcut; the UI then says so.
    private(set) var registered = false

    init(keyCode: Int = kVK_ANSI_R, modifiers: Int = optionKey | shiftKey, action: @escaping () -> Void) {
        id = HotKey.nextID
        HotKey.nextID += 1
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
        HotKey.actions[id] = action
        HotKey.installHandler()
        if keyCode == kVK_ANSI_R { Shortcut.key = Self.keyLabel() ?? "R" }
    }

    /// One handler for every shortcut, dispatching on the shortcut's id.
    private static func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            DispatchQueue.main.async { HotKey.actions[id]?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    /// Registers the shortcut; returns false when another app owns it.
    @discardableResult
    func register() -> Bool {
        guard hotKeyRef == nil else { return true }
        let hotKeyID = EventHotKeyID(signature: OSType(0x524C_4159), id: id) // "RLAY"
        registered = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
        if !registered { hotKeyRef = nil }
        return registered
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        registered = false
    }

    /// The letter the R key types on the current keyboard layout.
    static func keyLabel() -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, UInt16(kVK_ANSI_R), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let text = String(utf16CodeUnits: chars, count: length).uppercased()
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }
    }

    deinit {
        unregister()
        HotKey.actions[id] = nil
    }
}
