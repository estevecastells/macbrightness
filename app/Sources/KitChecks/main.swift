// Checks for the DDC messages, matching displays to their DDC channels, brightness steps and the
// brightness keys: `swift run KitChecks`. Exits non-zero on failure. Touches no display.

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

// MARK: Steps

do {
    check(abs(Brightness.stepped(0.5, up: true, steps: 16) - 9.0 / 16) < 1e-9, "step: up one sixteenth")
    check(abs(Brightness.stepped(0.5, up: false, steps: 16) - 7.0 / 16) < 1e-9, "step: down one sixteenth")
    check(Brightness.stepped(1, up: true, steps: 16) == 1, "step: stays at the top")
    check(Brightness.stepped(0, up: false, steps: 16) == 0, "step: stays at the bottom")
    check(abs(Brightness.stepped(0.73, up: true, steps: 16) - 12.0 / 16) < 1e-9, "step: off the grid, up to the next mark")
    check(abs(Brightness.stepped(0.73, up: false, steps: 16) - 11.0 / 16) < 1e-9, "step: off the grid, down to the last mark")
    check(abs(Brightness.stepped(0.5, up: true, steps: 64) - 33.0 / 64) < 1e-9, "step: fine steps")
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
}

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
