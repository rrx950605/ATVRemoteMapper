import CoreGraphics

enum MappedInputEvents {
    private static let source = CGEventSource(stateID: .privateState)
    private static let modifierKeys: [(CGEventFlags, CGKeyCode)] = [
        (.maskControl, 0x3b), (.maskAlternate, 0x3a),
        (.maskShift, 0x38), (.maskCommand, 0x37)
    ]

    static func keyPress(_ code: CGKeyCode, modifiers: CGEventFlags = []) -> [CGEvent] {
        var events: [CGEvent] = []
        var flags: CGEventFlags = []
        let held = modifierKeys.filter { modifiers.contains($0.0) }
        for (flag, modifierCode) in held {
            flags.insert(flag)
            guard let event = keyEvent(modifierCode, down: true, flags: flags, modifier: true) else { return [] }
            events.append(event)
        }
        guard let down = keyEvent(code, down: true, flags: flags),
              let up = keyEvent(code, down: false, flags: flags) else { return [] }
        events.append(contentsOf: [down, up])
        // A shortcut key-up still carries its modifiers. Release those keys too
        // so the next Dock click cannot become Command-click (Show in Finder).
        for (flag, modifierCode) in held.reversed() {
            flags.remove(flag)
            guard let event = keyEvent(modifierCode, down: false, flags: flags, modifier: true) else { return [] }
            events.append(event)
        }
        return events
    }

    private static func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags,
                                 modifier: Bool = false) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return nil }
        if modifier { event.type = .flagsChanged }
        event.flags = flags
        return event
    }

    static func mouseClick(at point: CGPoint, button: CGMouseButton) -> [CGEvent] {
        let downType: CGEventType = button == .left ? .leftMouseDown : (button == .right ? .rightMouseDown : .otherMouseDown)
        let upType: CGEventType = button == .left ? .leftMouseUp : (button == .right ? .rightMouseUp : .otherMouseUp)
        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) else { return [] }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
        }
        down.setDoubleValueField(.mouseEventPressure, value: 1)
        up.setDoubleValueField(.mouseEventPressure, value: 0)
        return [down, up]
    }
}
