import Carbon.HIToolbox
import Foundation

/// Lightweight Carbon global hotkey manager supporting both `Option+Space` (HUD summon)
/// and `Option+V` (instant hands-free Voice Command toggle) without stealing foreground app focus.
@MainActor
final class GlobalHotKey {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var handlers: [UInt32: @MainActor () -> Void] = [:]

    init(
        onTogglePanel: @escaping @MainActor () -> Void,
        onToggleVoice: (@MainActor () -> Void)? = nil
    ) {
        handlers[1] = onTogglePanel
        if let onToggleVoice {
            handlers[2] = onToggleVoice
        }
        installCarbonHandler()
        registerKey(id: 1, keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
        if onToggleVoice != nil {
            registerKey(id: 2, keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(optionKey))
        }
    }

    private func installCarbonHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData, let eventRef else { return noErr }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr else { return noErr }
                let instance = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                let matchedID = hkID.id
                Task { @MainActor in
                    instance.handlers[matchedID]?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func registerKey(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F53_4B59), id: id) // "OSKY"
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }

    func unregister() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
