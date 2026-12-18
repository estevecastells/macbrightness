import CoreGraphics
import Foundation

/// The external monitors' brightness, set over DDC. Reads and writes run off the main thread;
/// while a key is held or a slider dragged, only the newest level is sent, so the monitor never
/// falls behind.
public final class Brightness: @unchecked Sendable {
    private struct Entry {
        var monitor: Monitor
        var channel: DDC.Channel?
        /// Last level read or sent, 0...1.
        var level: Double?
        var maximum: Int = 100
        var pending: Int?
        var sending = false
    }

    private var entries: [CGDirectDisplayID: Entry] = [:]
    private let lock = NSLock()
    private let work = DispatchQueue(label: "macbrightness.brightness", attributes: .concurrent)

    public init() {}

    /// Look for monitors again and read their brightness. Slow (DDC answers take tens of
    /// milliseconds): call it off the main thread.
    /// `names` are the names macOS shows for displays (NSScreen's), by display id.
    @discardableResult
    public func refresh(names: [CGDirectDisplayID: String] = [:]) -> [Monitor] {
        let displays = Monitors.externalDisplays()
        let channels = DDC.channels()
        let pairs = Monitors.match(displays, channels.map(\.identity))
        var found: [CGDirectDisplayID: Entry] = [:]
        for display in displays {
            let channel = pairs[display.id].map { channels[$0] }
            let reading = channel?.read(DDC.brightness)
            let name = names[display.id] ?? channel?.identity?.name ?? "Display"
            var entry = Entry(monitor: Monitor(id: display.id, name: name, hasDDC: reading != nil), channel: reading == nil ? nil : channel)
            if let reading {
                entry.maximum = reading.max
                entry.level = Double(reading.current) / Double(reading.max)
            }
            found[display.id] = entry
            log("monitor \(name) (\(display.id)): " + (reading.map { "brightness \($0.current) of \($0.max)" } ?? "no DDC answer"))
        }
        lock.withLock { entries = found }
        return monitors
    }

    public var monitors: [Monitor] {
        lock.withLock { entries.values.map(\.monitor).sorted { $0.id < $1.id } }
    }

    /// The brightness last read or set, 0...1.
    public func level(of display: CGDirectDisplayID) -> Double? {
        lock.withLock { entries[display]?.level }
    }

    /// Set a monitor's brightness, 0...1. Returns at once; the monitor follows.
    public func set(_ display: CGDirectDisplayID, to level: Double) {
        let level = min(1, max(0, level))
        let start: Bool = lock.withLock {
            guard var entry = entries[display], entry.channel != nil else { return false }
            entry.level = level
            entry.pending = Int((level * Double(entry.maximum)).rounded())
            let start = !entry.sending
            entry.sending = true
            entries[display] = entry
            return start
        }
        if start { work.async { self.send(display) } }
    }

    /// One brightness key press: up or down by a sixteenth, as macOS does for the built-in
    /// screen, or by a sixty-fourth with Option and Shift held. Returns the new level.
    @discardableResult
    public func step(_ display: CGDirectDisplayID, up: Bool, fine: Bool) -> Double? {
        guard let current = level(of: display) else { return nil }
        let next = Self.stepped(current, up: up, steps: fine ? 64 : 16)
        set(display, to: next)
        return next
    }

    /// The next level on a grid of `steps`, snapping an off-grid level to the grid first.
    public static func stepped(_ level: Double, up: Bool, steps: Int) -> Double {
        let n = Double(steps)
        let position = level * n
        let next = up ? (position + 1e-6).rounded(.down) + 1 : (position - 1e-6).rounded(.up) - 1
        return min(1, max(0, next / n))
    }

    private func send(_ display: CGDirectDisplayID) {
        while true {
            let job: (DDC.Channel, Int)? = lock.withLock {
                guard var entry = entries[display], let channel = entry.channel, let value = entry.pending else {
                    entries[display]?.sending = false
                    return nil
                }
                entry.pending = nil
                entries[display] = entry
                return (channel, value)
            }
            guard let (channel, value) = job else { return }
            if !channel.write(DDC.brightness, value) { log("monitor \(display): couldn't send brightness \(value)") }
        }
    }

    /// Whether a monitor change is still being sent.
    public var isBusy: Bool {
        lock.withLock { entries.values.contains { $0.sending } }
    }

}
