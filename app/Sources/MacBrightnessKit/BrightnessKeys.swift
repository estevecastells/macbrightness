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

    /// Whether a brightness key press with these modifier flags should be handled by
    /// MacBrightness: `false` for normal steps (no Command/Control/Option/Shift), `true` for fine
    /// steps (Option+Shift only), or `nil` when another modifier combination is held (such as
    /// Option alone for Display Settings or Command for Display Mirroring) so macOS handles it.
    public static func fineStep(for flags: CGEventFlags) -> Bool? {
        let active = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        if active.isEmpty { return false }
        if active == [.maskAlternate, .maskShift] { return true }
        return nil
    }

    /// Same modifier classification for AppKit `NSEvent.ModifierFlags` (used by `NX_SYSDEFINED`).
    public static func fineStep(for flags: NSEvent.ModifierFlags) -> Bool? {
        let active = flags.intersection([.command, .control, .option, .shift])
        if active.isEmpty { return false }
        if active == [.option, .shift] { return true }
        return nil
    }

    /// Route a parsed brightness key event to `handler`. Key downs with unhandled modifier
    /// combinations (`fine == nil`) pass through to macOS; key ups are always forwarded so a
    /// previously consumed key down releases cleanly even if modifiers changed before release.
    public func dispatch(_ press: Press, fine: Bool?) -> Bool {
        if press.down {
            guard let fine else { return false }
            return handler(press, fine)
        }
        return handler(press, fine ?? false)
    }

    /// Called on the main thread for every brightness key event, down and up, with whether Option
    /// and Shift were held. Return true to keep it from macOS.
    public var handler: (_ press: Press, _ fine: Bool) -> Bool = { _, _ in false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init() {}

    deinit {
        stop()
    }

    public var isRunning: Bool {
        tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    /// Start listening. Fails without the Accessibility permission.
    @discardableResult
    public func start() -> Bool {
        if let tap {
            if CFMachPortIsValid(tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                return isRunning
            }
            stop()
        }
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
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    private func received(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS turns a tap off when it is slow or the user turns input off; turn it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, CFMachPortIsValid(tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown || type == .keyUp {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard let up = Self.direction(keyCode: code) else { return Unmanaged.passUnretained(event) }
            let press = Press(up: up, down: type == .keyDown,
                              isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            let fine = Self.fineStep(for: event.flags)
            return dispatch(press, fine: fine) ? nil : Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14,
              let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        guard let press = Self.parse(data1: ns.data1) else { return Unmanaged.passUnretained(event) }
        let fine = Self.fineStep(for: ns.modifierFlags)
        return dispatch(press, fine: fine) ? nil : Unmanaged.passUnretained(event)
    }
}
