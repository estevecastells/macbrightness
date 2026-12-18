import AppKit
import CoreGraphics
import Foundation

/// The keyboard's brightness keys. macOS 27 sends an Apple keyboard's as key events with their own
/// key codes; older versions and other keyboards send "system defined" events (subtype 8, the
/// auxiliary control buttons). An event tap at the hardware level sees both before macOS acts on
/// them, and can keep them from it. An active tap needs the Accessibility permission.
public final class BrightnessKeys {
    public struct Press: Equatable, Sendable {
        public var up: Bool
        public var down: Bool
        public var isRepeat: Bool

        public init(up: Bool, down: Bool, isRepeat: Bool) {
            self.up = up
            self.down = down
            self.isRepeat = isRepeat
        }
    }

    /// NX_KEYTYPE_BRIGHTNESS_UP and NX_KEYTYPE_BRIGHTNESS_DOWN.
    static let brightnessUp = 2
    static let brightnessDown = 3

    /// The brightness keys' own key codes (an Apple keyboard on macOS 27): true for brighter, false
    /// for darker, nil for any other key.
    public static func direction(keyCode: Int64) -> Bool? {
        switch keyCode {
        case 144: true
        case 145: false
        default: nil
        }
    }

    /// The brightness key in an auxiliary control event's data1, or nil for any other key. `up`
    /// is the direction (brighter); `down` says whether the key went down (true) or up (false).
    public static func parse(data1: Int) -> Press? {
        let key = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        let state = (flags & 0xFF00) >> 8
        guard key == brightnessUp || key == brightnessDown, state == 0x0A || state == 0x0B else { return nil }
        return Press(up: key == brightnessUp, down: state == 0x0A, isRepeat: flags & 0x1 != 0)
    }

    /// Called on the main thread for every brightness key event, down and up, with whether Option
    /// and Shift were held. Return true to keep it from macOS.
    public var handler: (_ press: Press, _ fine: Bool) -> Bool = { _, _ in false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init() {}

    public var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Start listening. Fails without the Accessibility permission.
    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        // NX_SYSDEFINED, plus key downs and ups: some keyboards send the brightness keys as keys.
        let mask = (CGEventMask(1) << 14) | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<BrightnessKeys>.fromOpaque(refcon).takeUnretainedValue()
            return keys.received(type, event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func received(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS turns a tap off when it is slow or the user turns input off; turn it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown || type == .keyUp {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard let up = Self.direction(keyCode: code) else { return Unmanaged.passUnretained(event) }
            let press = Press(up: up, down: type == .keyDown,
                              isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            let fine = event.flags.contains([.maskAlternate, .maskShift])
            return handler(press, fine) ? nil : Unmanaged.passUnretained(event)
        }
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        guard let press = Self.parse(data1: ns.data1) else { return Unmanaged.passUnretained(event) }
        let fine = ns.modifierFlags.contains([.option, .shift])
        return handler(press, fine) ? nil : Unmanaged.passUnretained(event)
    }
}
