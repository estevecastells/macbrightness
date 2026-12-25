// Checks for the DDC messages, matching displays to their DDC channels, brightness steps and the
// brightness keys: `swift run KitChecks`. Exits non-zero on failure. Touches no display.

import AppKit
import CoreGraphics
import Foundation
import MacBrightnessKit

var failures = 0
var passed = 0

func check(_ condition: Bool, _ name: String, line: UInt = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL \(name) (line \(line))")
    }
}

// MARK: DDC messages

check(DDC.getPacket(vcp: 0x10) == [0x82, 0x01, 0x10, 0xAC], "get brightness: bytes and checksum")
check(DDC.setPacket(vcp: 0x10, value: 60) == [0x84, 0x03, 0x10, 0x00, 0x3C, 0x94], "set brightness: value and checksum")
do {
    let packet = DDC.setPacket(vcp: 0x10, value: 300)
    check(packet[3] == 0x01 && packet[4] == 0x2C, "set: values above 255 use the high byte")
    check(packet[5] == packet[0..<5].reduce(0x6E ^ 0x51, ^), "set: checksum covers every byte")
    check(DDC.setPacket(vcp: 0x10, value: -5)[4] == 0, "set: negative values become 0")
}

// A reply read from an LG HDR 4K: brightness 73 of 100.
let lgReply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x49, 0x89, 0x00]
do {
    let value = DDC.parseReply(lgReply, vcp: 0x10)
    check(value?.current == 73 && value?.max == 100, "reply: current and maximum")
    check(DDC.parseReply(lgReply, vcp: 0x12) == nil, "reply: another code is refused")
    var bad = lgReply
    bad[9] = 0x50
    check(DDC.parseReply(bad, vcp: 0x10) == nil, "reply: a wrong checksum is refused")
    var unsupported = lgReply
    unsupported[3] = 0x01
    check(DDC.parseReply(unsupported, vcp: 0x10) == nil, "reply: an unsupported code is refused")
    check(DDC.parseReply([UInt8](repeating: 0, count: 12), vcp: 0x10) == nil, "reply: an empty read is refused")
    check(DDC.parseReply(Array(lgReply.prefix(6)), vcp: 0x10) == nil, "reply: a short read is refused")
}

// MARK: Matching displays to DDC channels

do {
    let lg = DDC.Identity(vendor: 7789, product: 30470, serial: 111, name: "LG HDR 4K")
    let lg2 = DDC.Identity(vendor: 7789, product: 30470, serial: 222, name: "LG HDR 4K")
    let dell = DDC.Identity(vendor: 4268, product: 41_234, serial: 0, name: "DELL")
    let displays = [
        Monitors.DisplayInfo(id: 5, vendor: 7789, product: 30470, serial: 222),
        Monitors.DisplayInfo(id: 6, vendor: 7789, product: 30470, serial: 111),
        Monitors.DisplayInfo(id: 7, vendor: 4268, product: 41_234, serial: 999),
    ]
    let match = Monitors.match(displays, [lg, dell, lg2])
    check(match[5] == 2 && match[6] == 0, "match: two of the same model go by serial")
    check(match[7] == 1, "match: vendor and product when the serial doesn't help")

    let one = Monitors.match([Monitors.DisplayInfo(id: 9, vendor: 1, product: 2, serial: 3)], [nil])
    check(one[9] == 0, "match: one display and one channel go together")
    let none = Monitors.match([Monitors.DisplayInfo(id: 9, vendor: 1, product: 2, serial: 3)], [])
    check(none.isEmpty, "match: no channel, no match")
    let two = Monitors.match([Monitors.DisplayInfo(id: 9, vendor: 1, product: 2, serial: 3),
                              Monitors.DisplayInfo(id: 10, vendor: 4, product: 5, serial: 6)], [nil, nil])
    check(two.isEmpty, "match: unknown channels aren't guessed between several displays")
}

// MARK: Steps and sub-zero dimming

do {
    check(abs(Brightness.stepped(0.5, up: true, steps: 16) - 9.0 / 16) < 1e-9, "step: up one sixteenth")
    check(abs(Brightness.stepped(0.5, up: false, steps: 16) - 7.0 / 16) < 1e-9, "step: down one sixteenth")
    check(Brightness.stepped(1, up: true, steps: 16) == 1, "step: stays at the top")
    check(abs(Brightness.stepped(0, up: false, steps: 16) - (-1.0 / 16)) < 1e-9, "step: crosses 0 into software dimming")
    check(Brightness.stepped(-1.0 / 16, up: true, steps: 16) == 0, "step: crosses back up to hardware 0")
    check(Brightness.stepped(Brightness.minLevel, up: false, steps: 16) == Brightness.minLevel, "step: stays at the bottom")
    check(abs(Brightness.stepped(Brightness.minLevel, up: true, steps: 16) - (-13.0 / 16)) < 1e-9, "step: steps back onto the grid from bottom")
    check(abs(Brightness.stepped(0.73, up: true, steps: 16) - 12.0 / 16) < 1e-9, "step: off the grid, up to the next mark")
    check(abs(Brightness.stepped(0.73, up: false, steps: 16) - 11.0 / 16) < 1e-9, "step: off the grid, down to the last mark")
    check(abs(Brightness.stepped(-0.10, up: true, steps: 16) - (-1.0 / 16)) < 1e-9, "step: off the grid below 0, up")
    check(abs(Brightness.stepped(-0.10, up: false, steps: 16) - (-2.0 / 16)) < 1e-9, "step: off the grid below 0, down")
    check(abs(Brightness.stepped(0.5, up: true, steps: 64) - 33.0 / 64) < 1e-9, "step: fine steps")
    check(abs(Brightness.stepped(0, up: false, steps: 64) - (-1.0 / 64)) < 1e-9, "step: fine step crosses 0")
    check(Brightness.stepped(-1.0 / 64, up: true, steps: 64) == 0, "step: fine step crosses back to 0")

    check(Brightness.clamp(1.5) == 1, "clamp: caps at 1")
    check(Brightness.clamp(-1.0) == Brightness.minLevel, "clamp: floors at minLevel")
    check(Brightness.clamp(-0.004) == 0, "clamp: tiny negative dust snaps to 0")
    check(abs(Brightness.clamp(-1.0 / 64) - (-1.0 / 64)) < 1e-9, "clamp: keeps fine negative step")

    check(Brightness.ddcFraction(for: 0.6) == 0.6 && Brightness.dimOpacity(for: 0.6) == 0, "split: positive is pure DDC")
    check(Brightness.ddcFraction(for: 0) == 0 && Brightness.dimOpacity(for: 0) == 0, "split: zero is hardware 0 without overlay")
    check(Brightness.ddcFraction(for: -0.4) == 0 && abs(Brightness.dimOpacity(for: -0.4) - 0.4) < 1e-9, "split: negative pins DDC to 0 and dims overlay")
    check(abs(Brightness.dimOpacity(for: -1.0) - (-Brightness.minLevel)) < 1e-9, "split: overlay opacity never exceeds safety ceiling")

    check(abs(Brightness.normalizedPosition(for: Brightness.minLevel) - 0) < 1e-9, "position: bottom is 0")
    check(abs(Brightness.normalizedPosition(for: 0) - Brightness.zeroPosition) < 1e-9, "position: 0 matches zeroPosition")
    check(abs(Brightness.normalizedPosition(for: 1) - 1) < 1e-9, "position: top is 1")

    check(abs(Brightness.resolvedLevel(hardwareCurrent: 0, hardwareMax: 100, previousLevel: -0.4) - (-0.4)) < 1e-9,
          "rescan: keeps sub-zero dimming when hardware still reads 0")
    check(abs(Brightness.resolvedLevel(hardwareCurrent: 25, hardwareMax: 100, previousLevel: -0.4) - 0.25) < 1e-9,
          "rescan: clears sub-zero dimming when monitor was raised via OSD")
    check(Brightness.resolvedLevel(hardwareCurrent: 0, hardwareMax: 100, previousLevel: 0.2) == 0,
          "rescan: hardware 0 stays 0 when previously positive")
    check(Brightness.resolvedLevel(hardwareCurrent: 0, hardwareMax: 100, previousLevel: nil) == 0,
          "rescan: hardware 0 on first scan is 0")

    check(Brightness.formatPercent(0.73) == "73 %", "format: positive percent")
    check(Brightness.formatPercent(0) == "0 %", "format: zero percent")
    check(Brightness.formatPercent(-0.002) == "0 %", "format: near-zero negative never formats as -0")
    check(Brightness.formatPercent(-0.35) == "−35 %", "format: negative percent uses minus sign")
    check(Brightness.formatNumber(-0.85) == "−85", "format: negative HUD number")
}

// MARK: Brightness keys

do {
    let up = BrightnessKeys.parse(data1: (2 << 16) | (0x0A << 8))
    check(up == BrightnessKeys.Press(up: true, down: true, isRepeat: false), "keys: brightness up, down")
    let downRepeat = BrightnessKeys.parse(data1: (3 << 16) | (0x0A << 8) | 1)
    check(downRepeat == BrightnessKeys.Press(up: false, down: true, isRepeat: true), "keys: brightness down, repeat")
    let release = BrightnessKeys.parse(data1: (2 << 16) | (0x0B << 8))
    check(release?.down == false, "keys: key up")
    check(BrightnessKeys.parse(data1: (16 << 16) | (0x0A << 8)) == nil, "keys: play/pause is left alone")
    check(BrightnessKeys.parse(data1: (21 << 16) | (0x0A << 8)) == nil, "keys: keyboard backlight is left alone")
    check(BrightnessKeys.direction(keyCode: 144) == true && BrightnessKeys.direction(keyCode: 145) == false,
          "keys: macOS 27's brightness key codes")
    check(BrightnessKeys.direction(keyCode: 122) == nil && BrightnessKeys.direction(keyCode: 107) == nil,
          "keys: F1 and F14 as plain function keys are left alone")

    // Modifier filtering: plain and Option+Shift are handled; system shortcuts pass through to macOS.
    check(BrightnessKeys.fineStep(for: CGEventFlags()) == false, "keys: plain CGEvent is normal step")
    check(BrightnessKeys.fineStep(for: [.maskAlphaShift, .maskSecondaryFn, .maskNumericPad]) == false,
          "keys: Caps Lock, Fn, and NumericPad do not block normal brightness keys")
    check(BrightnessKeys.fineStep(for: [.maskAlternate, .maskShift]) == true, "keys: Option+Shift CGEvent is fine step")
    check(BrightnessKeys.fineStep(for: [.maskAlternate, .maskShift, .maskSecondaryFn, .maskAlphaShift]) == true,
          "keys: Option+Shift with Fn and Caps Lock is fine step")
    check(BrightnessKeys.fineStep(for: [.maskAlternate]) == nil,
          "keys: Option+Brightness (Display Settings) passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.maskCommand]) == nil,
          "keys: Command+Brightness (Display Mirroring) passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.maskControl]) == nil,
          "keys: Control+Brightness passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.maskShift]) == nil,
          "keys: Shift+Brightness passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.maskCommand, .maskAlternate, .maskShift]) == nil,
          "keys: Command+Option+Shift+Brightness passes through to macOS")

    check(BrightnessKeys.fineStep(for: NSEvent.ModifierFlags()) == false, "keys: plain NSEvent is normal step")
    check(BrightnessKeys.fineStep(for: [.capsLock, .function, .numericPad]) == false,
          "keys: Caps Lock, Fn, and NumericPad NSEvent flags do not block normal brightness keys")
    check(BrightnessKeys.fineStep(for: [.option, .shift]) == true, "keys: Option+Shift NSEvent is fine step")
    check(BrightnessKeys.fineStep(for: [.option]) == nil,
          "keys: Option NSEvent passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.command]) == nil,
          "keys: Command NSEvent passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.control]) == nil,
          "keys: Control NSEvent passes through to macOS")
    check(BrightnessKeys.fineStep(for: [.shift]) == nil,
          "keys: Shift NSEvent passes through to macOS")

    // Dispatching key-down vs key-up when modifiers change before release.
    let keys = BrightnessKeys()
    var calls: [(BrightnessKeys.Press, Bool)] = []
    var kept: Set<Bool> = []
    keys.handler = { press, fine in
        calls.append((press, fine))
        if press.down {
            kept.insert(press.up)
            return true
        }
        return kept.remove(press.up) != nil
    }
    let upDown = BrightnessKeys.Press(up: true, down: true, isRepeat: false)
    let upRelease = BrightnessKeys.Press(up: true, down: false, isRepeat: false)
    check(keys.dispatch(upDown, fine: BrightnessKeys.fineStep(for: CGEventFlags([.maskAlternate]))) == false,
          "keys: Option+Brightness key down is not consumed")
    check(calls.isEmpty, "keys: Option+Brightness key down does not invoke handler")
    check(keys.dispatch(upDown, fine: BrightnessKeys.fineStep(for: CGEventFlags([.maskAlternate, .maskShift]))) == true,
          "keys: Option+Shift+Brightness key down is consumed")
    // User releases Shift while still holding Option, then releases Brightness Up: key up must still release cleanly.
    check(keys.dispatch(upRelease, fine: BrightnessKeys.fineStep(for: CGEventFlags([.maskAlternate]))) == true,
          "keys: key up still consumes matching kept press even if modifiers changed before release")
    check(kept.isEmpty, "keys: kept press cleared after key up")
    check(keys.dispatch(upRelease, fine: BrightnessKeys.fineStep(for: CGEventFlags())) == false,
          "keys: unkept key up passes through to macOS")
}

// MARK: Screen lookup at display edges

do {
    let frames = [
        CGRect(x: 0, y: 0, width: 1440, height: 900),
        CGRect(x: 1440, y: 0, width: 2560, height: 1440),
    ]
    check(Monitors.screenIndex(at: CGPoint(x: 700, y: 400), in: frames) == 0, "screen: interior of first display")
    check(Monitors.screenIndex(at: CGPoint(x: 2000, y: 700), in: frames) == 1, "screen: interior of second display")
    check(Monitors.screenIndex(at: CGPoint(x: 1440, y: 500), in: frames) == 1,
          "screen: shared border picks the display whose minX starts there")
    check(Monitors.screenIndex(at: CGPoint(x: 4000, y: 500), in: frames) == 1,
          "screen: outer right edge still hits the second display")
    check(Monitors.screenIndex(at: CGPoint(x: 2000, y: 1440), in: frames) == 1,
          "screen: outer top edge still hits the second display")
    check(Monitors.screenIndex(at: CGPoint(x: 4000, y: 1440), in: frames) == 1,
          "screen: outer top-right corner still hits the second display")
    check(Monitors.screenIndex(at: CGPoint(x: 5000, y: 5000), in: frames) == nil,
          "screen: point outside all displays returns nil")
}

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
