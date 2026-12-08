import Foundation
import CoreGraphics
import ApplicationServices
import Carbon.HIToolbox

public final class InputController: @unchecked Sendable {
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var isLeftDragging = false

    public init() {}

    public static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    public static func requestAccessibilityPermission() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func mainScreenBounds() -> CGRect {
        CGDisplayBounds(CGMainDisplayID())
    }

    private func currentCursorLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? CGPoint(x: 100, y: 100)
    }

    private func clampToScreen(_ point: CGPoint) -> CGPoint {
        let bounds = mainScreenBounds()
        let x = min(max(point.x, bounds.minX), bounds.maxX - 1)
        let y = min(max(point.y, bounds.minY), bounds.maxY - 1)
        return CGPoint(x: x, y: y)
    }

    public func moveMouseRelative(dx: Double, dy: Double) {
        let current = currentCursorLocation()
        let target = clampToScreen(CGPoint(x: current.x + dx, y: current.y + dy))
        let eventType: CGEventType = isLeftDragging ? .leftMouseDragged : .mouseMoved
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: eventType,
            mouseCursorPosition: target,
            mouseButton: .left
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    public func moveMouseNormalized(nx: Double, ny: Double) {
        let bounds = mainScreenBounds()
        let target = clampToScreen(CGPoint(
            x: bounds.minX + nx * bounds.width,
            y: bounds.minY + ny * bounds.height
        ))
        let eventType: CGEventType = isLeftDragging ? .leftMouseDragged : .mouseMoved
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: eventType,
            mouseCursorPosition: target,
            mouseButton: .left
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    public func clickMouse(button: String, clickCount: Int = 1, nx: Double? = nil, ny: Double? = nil) {
        if let nx, let ny {
            moveMouseNormalized(nx: nx, ny: ny)
        }
        let pos = currentCursorLocation()
        let (downType, upType, cgButton) = resolveButton(button)

        for count in 1...max(1, clickCount) {
            if let down = CGEvent(mouseEventSource: eventSource, mouseType: downType, mouseCursorPosition: pos, mouseButton: cgButton) {
                down.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(mouseEventSource: eventSource, mouseType: upType, mouseCursorPosition: pos, mouseButton: cgButton) {
                up.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                up.post(tap: .cghidEventTap)
            }
        }
    }

    public func setMouseButton(button: String, isDown: Bool) {
        let pos = currentCursorLocation()
        let (downType, upType, cgButton) = resolveButton(button)
        if cgButton == .left {
            isLeftDragging = isDown
        }
        let eventType = isDown ? downType : upType
        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: eventType, mouseCursorPosition: pos, mouseButton: cgButton) else {
            return
        }
        event.post(tap: .cghidEventTap)
    }

    public func scroll(dx: Double, dy: Double) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(dy),
            wheel2: Int32(dx),
            wheel3: 0
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    public func typeText(_ text: String) {
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" {
                pressKey(keyCode: Int(kVK_Return), modifiers: [])
                continue
            }
            if scalar == "\t" {
                pressKey(keyCode: Int(kVK_Tab), modifiers: [])
                continue
            }
            var utf16 = Array(String(scalar).utf16)
            if let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    public func pressKey(keyCode: Int, modifiers: [String]) {
        let flags = resolveModifiers(modifiers)
        let vk = CGKeyCode(keyCode)
        if let down = CGEvent(keyboardEventSource: eventSource, virtualKey: vk, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: eventSource, virtualKey: vk, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private func resolveButton(_ button: String) -> (CGEventType, CGEventType, CGMouseButton) {
        switch button.lowercased() {
        case "right":
            return (.rightMouseDown, .rightMouseUp, .right)
        case "middle":
            return (.otherMouseDown, .otherMouseUp, .center)
        default:
            return (.leftMouseDown, .leftMouseUp, .left)
        }
    }

    private func resolveModifiers(_ modifiers: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for mod in modifiers {
            switch mod.lowercased() {
            case "cmd", "command", "meta":
                flags.insert(.maskCommand)
            case "opt", "option", "alt":
                flags.insert(.maskAlternate)
            case "ctrl", "control":
                flags.insert(.maskControl)
            case "shift":
                flags.insert(.maskShift)
            case "fn":
                flags.insert(.maskSecondaryFn)
            default:
                break
            }
        }
        return flags
    }
}
