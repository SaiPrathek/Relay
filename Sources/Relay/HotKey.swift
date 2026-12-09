import Carbon

/// Global shortcuts that work from any app, full-screen ones included:
/// Option+Shift+R toggles monitoring, and Option+Shift+N lets the researcher mark
/// "Noticed update" in a study without switching away from the tester's app.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    /// `key` is a virtual key code such as `kVK_ANSI_R`; `id` must be unique per shortcut.
    init(key: Int, modifiers: Int = optionKey | shiftKey, id: UInt32, action: @escaping () -> Void) {
        HotKey.installHandler()
        HotKey.actions[id] = action
        let hotKeyID = EventHotKeyID(signature: OSType(0x524C_4159), id: id) // "RLAY"
        RegisterEventHotKey(UInt32(key), UInt32(modifiers), hotKeyID,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    /// One handler for every shortcut; it reads which one was pressed from the event.
    private static func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let id = pressed.id
            DispatchQueue.main.async { HotKey.actions[id]?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
    }
}
