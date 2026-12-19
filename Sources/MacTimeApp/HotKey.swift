import AppKit
import Carbon
import TimeCore

final class HotKeyManager {
    static let shared = HotKeyManager()
    private var reference: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var active: HotKey?
    var onFire: (() -> Void)?
    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context -> OSStatus in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(context).takeUnretainedValue()
            manager.onFire?(); return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }
    deinit { if let reference { UnregisterEventHotKey(reference) }; if let eventHandler { RemoveEventHandler(eventHandler) } }
    func replace(_ key: HotKey) throws {
        if active == key, reference != nil { return }
        guard key.modifiers & UInt32(cmdKey | controlKey) != 0 else { throw CoreError.invalid("快捷键需要 Command 或 Control 修饰键") }
        var new: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4D54494D, id: 1)
        let result = RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &new)
        guard result == noErr, let new else { throw CoreError.invalid("快捷键被占用或无法注册（\(result)），原快捷键保留") }
        if let reference { UnregisterEventHotKey(reference) }; reference = new; active = key
    }
    func restoreRegistration() throws {
        guard let key = active else { return }
        if let reference { UnregisterEventHotKey(reference) }; reference = nil; active = nil
        try replace(key)
    }
}

struct HotKeyRecorder: NSViewRepresentable {
    @Binding var value: HotKey
    func makeNSView(context: Context) -> RecorderView { let view = RecorderView(); view.onCapture = { value = $0 }; return view }
    func updateNSView(_ view: RecorderView, context: Context) { view.onCapture = { value = $0 } }
    final class RecorderView: NSView {
        var onCapture: ((HotKey) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in if let self { window?.makeFirstResponder(self) } } }
        override func keyDown(with event: NSEvent) {
            guard event.keyCode != 53, event.modifierFlags.intersection([.command, .control]).isEmpty == false else { return }
            var key = HotKey(); key.keyCode = UInt32(event.keyCode); key.modifiers = 0
            var label = ""
            for (flag, code, symbol): (NSEvent.ModifierFlags, Int, String) in [(.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] {
                if event.modifierFlags.contains(flag) { key.modifiers |= UInt32(code); label += symbol }
            }
            guard let character = event.charactersIgnoringModifiers?.uppercased(), !character.isEmpty else { return }
            key.label = label + character; onCapture?(key)
        }
    }
}

import SwiftUI
