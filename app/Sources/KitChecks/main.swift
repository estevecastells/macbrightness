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

// MARK: Brightness refresh and write concurrency

final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) { self.value = value }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.withLock { body(&value) }
    }
}

final class MockTransport: DDCTransport, @unchecked Sendable {
    private let lock = NSLock()
    var reading: (current: Int, max: Int)?
    var onWrite: ((Int) -> Bool)?
    private(set) var written: [Int] = []
    private var activeWrites = 0
    private(set) var maxConcurrentWrites = 0

    init(reading: (current: Int, max: Int)?) {
        self.reading = reading
    }

    func read(_ vcp: UInt8) -> (current: Int, max: Int)? {
        lock.withLock { reading }
    }

    @discardableResult
    func write(_ vcp: UInt8, _ value: Int) -> Bool {
        let handler: ((Int) -> Bool)? = lock.withLock {
            activeWrites += 1
            if activeWrites > maxConcurrentWrites { maxConcurrentWrites = activeWrites }
            written.append(value)
            return onWrite
        }
        let ok = handler?(value) ?? true
        lock.withLock { activeWrites -= 1 }
        return ok
    }
}

func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 2.0) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline { return false }
        usleep(5_000)
    }
    return true
}

// 1. refresh() while an earlier set() write is still in flight must preserve level, isBusy, and single-sender invariant.
do {
    let channel = MockTransport(reading: (50, 100))
    let writeStarted = DispatchSemaphore(value: 0)
    let releaseWrite = DispatchSemaphore(value: 0)
    let gateLock = NSLock()
    var blockedFirst = false
    channel.onWrite = { _ in
        let shouldBlock: Bool = gateLock.withLock {
            if !blockedFirst { blockedFirst = true; return true }
            return false
        }
        if shouldBlock {
            writeStarted.signal()
            _ = releaseWrite.wait(timeout: .now() + 2)
        }
        return true
    }

    let info = Monitors.DisplayInfo(id: 1, vendor: 1, product: 1, serial: 1)
    let brightness = Brightness(scan: { [Brightness.ScanCandidate(display: info, channel: channel, identityName: "Mock")] },
                                log: { _ in })
    brightness.refresh()
    brightness.set(1, to: 0.75)
    check(writeStarted.wait(timeout: .now() + 2) == .success, "concurrency: first write entered transport")

    // Refresh while the write started *before* this refresh is still in flight (revision == scanRevision).
    brightness.refresh()
    check(abs((brightness.level(of: 1) ?? -1) - 0.75) < 1e-9,
          "concurrency: refresh does not clobber level while earlier write is still in flight")
    check(brightness.isBusy,
          "concurrency: refresh keeps isBusy true while earlier write is still in flight")

    // Queue another write while the first is still blocked: must NOT launch a second concurrent writer.
    brightness.set(1, to: 0.90)
    usleep(30_000)
    check(channel.maxConcurrentWrites == 1,
          "concurrency: single writer stays serialized after refresh during in-flight write")

    releaseWrite.signal()
    check(waitUntil { !brightness.isBusy }, "concurrency: writer finishes after unblock")
    check(channel.written == [75, 90], "concurrency: queued write after refresh lands in order")
}

// 2. Failed DDC write must not poison lastDDC so a subsequent set() targeting the same DDC value retries.
do {
    let channel = MockTransport(reading: (50, 100))
    let attemptsLock = NSLock()
    var attempts = 0
    channel.onWrite = { _ in
        attemptsLock.withLock {
            attempts += 1
            return attempts > 1
        }
    }
    let info = Monitors.DisplayInfo(id: 2, vendor: 1, product: 2, serial: 2)
    let brightness = Brightness(scan: { [Brightness.ScanCandidate(display: info, channel: channel, identityName: "Mock")] },
                                log: { _ in })
    brightness.refresh()
    brightness.set(2, to: 0.0)
    check(waitUntil { !brightness.isBusy }, "retry: failed write completes")

    // Stepping below 0 still targets DDC 0: must retry since the previous write failed.
    brightness.set(2, to: -0.25)
    check(waitUntil { !brightness.isBusy }, "retry: retry write completes")
    check(channel.written == [0, 0], "retry: failed write clears lastDDC so subsequent set retries")
}

// 3. Concurrent refresh() calls must serialize so an older slow scan cannot overwrite a newer scan.
do {
    let oldChannel = MockTransport(reading: (40, 100))
    let newChannel = MockTransport(reading: (80, 100))
    let oldInfo = Monitors.DisplayInfo(id: 10, vendor: 1, product: 10, serial: 10)
    let newInfo = Monitors.DisplayInfo(id: 20, vendor: 1, product: 20, serial: 20)
    let scanIndex = Locked(0)
    let scan1Started = DispatchSemaphore(value: 0)
    let releaseScan1 = DispatchSemaphore(value: 0)

    let brightness = Brightness(scan: {
        let index = scanIndex.withLock { count -> Int in
            count += 1
            return count
        }
        if index == 1 {
            scan1Started.signal()
            _ = releaseScan1.wait(timeout: .now() + 2)
            return [Brightness.ScanCandidate(display: oldInfo, channel: oldChannel, identityName: "Old")]
        }
        return [Brightness.ScanCandidate(display: newInfo, channel: newChannel, identityName: "New")]
    }, log: { _ in })

    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        brightness.refresh()
        group.leave()
    }
    check(scan1Started.wait(timeout: .now() + 2) == .success, "refresh order: first scan started")

    group.enter()
    DispatchQueue.global().async {
        brightness.refresh()
        group.leave()
    }
    usleep(30_000)
    releaseScan1.signal()
    check(group.wait(timeout: .now() + 3) == .success, "refresh order: both scans finish")
    check(brightness.monitors.map(\.id) == [20],
          "refresh order: newer scan wins instead of being overwritten by slower older scan")
    check(abs((brightness.level(of: 20) ?? -1) - 0.80) < 1e-9,
          "refresh order: newer scan's level is preserved")
}

// 4. Stale worker exiting after disconnect/reconnect of same display ID must not clear new worker's isBusy.
do {
    let oldChannel = MockTransport(reading: (50, 100))
    let newChannel = MockTransport(reading: (50, 100))
    let oldStarted = DispatchSemaphore(value: 0)
    let releaseOld = DispatchSemaphore(value: 0)
    oldChannel.onWrite = { _ in
        oldStarted.signal()
        _ = releaseOld.wait(timeout: .now() + 2)
        return true
    }
    let newStarted = DispatchSemaphore(value: 0)
    let releaseNew = DispatchSemaphore(value: 0)
    newChannel.onWrite = { _ in
        newStarted.signal()
        _ = releaseNew.wait(timeout: .now() + 2)
        return true
    }

    let info = Monitors.DisplayInfo(id: 30, vendor: 1, product: 30, serial: 30)
    let currentCandidates = Locked<[Brightness.ScanCandidate]>([
        Brightness.ScanCandidate(display: info, channel: oldChannel, identityName: "Reconnect")
    ])
    let brightness = Brightness(scan: { currentCandidates.withLock { $0 } }, log: { _ in })

    brightness.refresh()
    brightness.set(30, to: 0.75)
    check(oldStarted.wait(timeout: .now() + 2) == .success, "reconnect: old write started")

    // Disconnect then reconnect with the same display ID and a new channel.
    currentCandidates.withLock { $0 = [] }
    brightness.refresh()
    currentCandidates.withLock {
        $0 = [Brightness.ScanCandidate(display: info, channel: newChannel, identityName: "Reconnect")]
    }
    brightness.refresh()

    brightness.set(30, to: 0.90)
    check(newStarted.wait(timeout: .now() + 2) == .success, "reconnect: new write started")

    // Old worker finishes and exits while the new worker is still mid-write.
    releaseOld.signal()
    usleep(30_000)
    check(brightness.isBusy, "reconnect: exiting old worker does not clear new worker's isBusy")

    releaseNew.signal()
    check(waitUntil { !brightness.isBusy }, "reconnect: new worker completes cleanly")
    check(newChannel.written == [90], "reconnect: new channel received write")
}

// 5. Rescaling when reading.max changes during a concurrent set(), plus rejecting invalid max <= 0.
do {
    let info = Monitors.DisplayInfo(id: 40, vendor: 1, product: 40, serial: 40)
    let readEntered = DispatchSemaphore(value: 0)
    let releaseRead = DispatchSemaphore(value: 0)
    let scanCount = Locked(0)

    final class RescaleTransport: DDCTransport, @unchecked Sendable {
        let written = Locked<[Int]>([])
        let readEntered: DispatchSemaphore
        let releaseRead: DispatchSemaphore
        let scanCount: Locked<Int>

        init(readEntered: DispatchSemaphore, releaseRead: DispatchSemaphore, scanCount: Locked<Int>) {
            self.readEntered = readEntered
            self.releaseRead = releaseRead
            self.scanCount = scanCount
        }

        func read(_ vcp: UInt8) -> (current: Int, max: Int)? {
            let n = scanCount.withLock { c -> Int in c += 1; return c }
            if n == 1 { return (50, 100) }
            readEntered.signal()
            _ = releaseRead.wait(timeout: .now() + 2)
            return (80, 200)
        }

        @discardableResult
        func write(_ vcp: UInt8, _ value: Int) -> Bool {
            written.withLock { $0.append(value) }
            return true
        }
    }

    let rescaleChannel = RescaleTransport(readEntered: readEntered, releaseRead: releaseRead, scanCount: scanCount)
    let brightness = Brightness(scan: { [Brightness.ScanCandidate(display: info, channel: rescaleChannel, identityName: "Scale")] },
                                log: { _ in })
    brightness.refresh()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        brightness.refresh()
        done.signal()
    }
    check(readEntered.wait(timeout: .now() + 2) == .success, "rescale: second scan entered read")
    // User sets 50% on old max=100 while second scan is reading max=200.
    brightness.set(40, to: 0.50)
    check(waitUntil { !brightness.isBusy }, "rescale: initial write settled")
    releaseRead.signal()
    check(done.wait(timeout: .now() + 2) == .success, "rescale: second scan finished")
    check(waitUntil { !brightness.isBusy }, "rescale: rescaled write finished")
    check(abs((brightness.level(of: 40) ?? -1) - 0.50) < 1e-9, "rescale: user level preserved")
    check(rescaleChannel.written.withLock { $0.last } == 100, "rescale: user level resent on new max=200 scale")

    // Invalid max <= 0 from transport is rejected as no DDC answer.
    let badChannel = MockTransport(reading: (0, 0))
    let badInfo = Monitors.DisplayInfo(id: 41, vendor: 1, product: 41, serial: 41)
    let badBrightness = Brightness(scan: { [Brightness.ScanCandidate(display: badInfo, channel: badChannel, identityName: "Bad")] },
                                   log: { _ in })
    let found = badBrightness.refresh()
    check(found.count == 1 && !found[0].hasDDC && badBrightness.level(of: 41) == nil,
          "refresh: reading with max <= 0 is refused")
}

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
