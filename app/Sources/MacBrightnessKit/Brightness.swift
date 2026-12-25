import CoreGraphics
import Foundation

/// The external monitors' brightness, set over DDC from 0 to 100 % and dimmed further in software
/// below 0 %. Reads and writes run off the main thread; while a key is held or a slider dragged,
/// only the newest DDC level is sent, so the monitor never falls behind.
public final class Brightness: @unchecked Sendable {
    /// Lowest combined level: hardware DDC at 0 plus an 85 % dimming overlay, leaving 15 % so the
    /// screen can never be blacked out completely.
    public static let minLevel: Double = -0.85
    public static let maxLevel: Double = 1.0

    /// One external display and its matched DDC transport, returned by a scan.
    public struct ScanCandidate: Sendable {
        public var display: Monitors.DisplayInfo
        public var channel: (any DDCTransport)?
        public var identityName: String?

        public init(display: Monitors.DisplayInfo, channel: (any DDCTransport)?, identityName: String? = nil) {
            self.display = display
            self.channel = channel
            self.identityName = identityName
        }
    }

    private struct Entry {
        var monitor: Monitor
        var channel: (any DDCTransport)?
        /// Last level read or set, `minLevel...maxLevel` (`0...1` is DDC, `< 0` adds software dim).
        var level: Double?
        var maximum: Int = 100
        /// Last DDC value read from or queued for the monitor, to avoid redundant DDC writes while
        /// moving within the sub-zero overlay range.
        var lastDDC: Int?
        var pending: Int?
        /// Token identifying the active `send` worker for this entry, or nil when idle.
        var activeSender: UInt64?
        var revision: UInt64 = 0
    }

    private var entries: [CGDirectDisplayID: Entry] = [:]
    private var revision: UInt64 = 0
    private var nextSender: UInt64 = 0
    private let lock = NSLock()
    /// Serializes rescans so overlapping hotplug/wake/panel scans never race or overwrite newer state.
    private let refreshQueue = DispatchQueue(label: "macbrightness.brightness.refresh")
    private let work = DispatchQueue(label: "macbrightness.brightness", attributes: .concurrent)
    private let scan: @Sendable () -> [ScanCandidate]
    private let emitLog: @Sendable (String) -> Void

    public init() {
        self.scan = { Self.defaultScan() }
        self.emitLog = { Log.write($0) }
    }

    public init(scan: @escaping @Sendable () -> [ScanCandidate], log: @escaping @Sendable (String) -> Void = { Log.write($0) }) {
        self.scan = scan
        self.emitLog = log
    }

    private static func defaultScan() -> [ScanCandidate] {
        let displays = Monitors.externalDisplays()
        let channels = DDC.channels()
        let pairs = Monitors.match(displays, channels.map(\.identity))
        return displays.map { display in
            let channel = pairs[display.id].map { channels[$0] }
            return ScanCandidate(display: display, channel: channel, identityName: channel?.identity?.name)
        }
    }

    /// Clamp a level to `minLevel...maxLevel`, snapping sub-half-percent negative dust cleanly to 0
    /// so the UI never displays "0 %" while an invisible overlay remains active.
    public static func clamp(_ level: Double) -> Double {
        let clamped = min(maxLevel, max(minLevel, level))
        return clamped < 0 && clamped > -0.005 ? 0 : clamped
    }

    /// The hardware DDC fraction (`0...1`) for a combined level.
    public static func ddcFraction(for level: Double) -> Double {
        min(1, max(0, clamp(level)))
    }

    /// The software black-overlay opacity (`0...(-minLevel)`) for a combined level.
    public static func dimOpacity(for level: Double) -> Double {
        min(-minLevel, max(0, -clamp(level)))
    }

    /// The normalized position (`0...1`) of `level` across `minLevel...maxLevel`.
    public static func normalizedPosition(for level: Double) -> Double {
        (clamp(level) - minLevel) / (maxLevel - minLevel)
    }

    /// Where hardware 0 % sits along `minLevel...maxLevel` (`0...1`).
    public static var zeroPosition: Double {
        -minLevel / (maxLevel - minLevel)
    }

    /// Resolve a fresh hardware DDC reading against the monitor's previous level: if the monitor
    /// still reports 0 and was dimmed below 0 in software, keep that sub-zero level; if its
    /// hardware brightness was raised above 0 (e.g. via OSD buttons), follow the hardware.
    public static func resolvedLevel(hardwareCurrent: Int, hardwareMax: Int, previousLevel: Double?) -> Double {
        if hardwareCurrent == 0, let previousLevel, previousLevel < 0 {
            return clamp(previousLevel)
        }
        return clamp(Double(hardwareCurrent) / Double(hardwareMax))
    }

    /// Format a level as a signed percentage string (e.g. "73 %", "0 %", "−35 %").
    public static func formatPercent(_ level: Double) -> String {
        "\(formatNumber(level)) %"
    }

    /// Format a level as a signed integer string without the percent sign (e.g. "73", "0", "−35").
    public static func formatNumber(_ level: Double) -> String {
        let pct = Int((clamp(level) * 100).rounded())
        return pct < 0 ? "−\(-pct)" : "\(pct)"
    }

    /// Look for monitors again and read their brightness. Slow (DDC answers take tens of
    /// milliseconds): call it off the main thread.
    /// `names` are the names macOS shows for displays (NSScreen's), by display id.
    @discardableResult
    public func refresh(names: [CGDirectDisplayID: String] = [:]) -> [Monitor] {
        refreshQueue.sync {
            let scanRevision = lock.withLock { revision }
            let candidates = scan()
            var scanned: [(Monitor, (any DDCTransport)?, (current: Int, max: Int)?)] = []
            for candidate in candidates {
                let display = candidate.display
                let reading = candidate.channel?.read(DDC.brightness).flatMap { $0.max > 0 ? $0 : nil }
                let name = names[display.id] ?? candidate.identityName ?? "Display"
                let monitor = Monitor(id: display.id, name: name, hasDDC: reading != nil)
                scanned.append((monitor, reading == nil ? nil : candidate.channel, reading))
                emitLog("monitor \(name) (\(display.id)): " + (reading.map { "brightness \($0.current) of \($0.max)" } ?? "no DDC answer"))
            }
            let toStart: [(CGDirectDisplayID, UInt64)] = lock.withLock {
                var found: [CGDirectDisplayID: Entry] = [:]
                var toStart: [(CGDirectDisplayID, UInt64)] = []
                for (monitor, channel, reading) in scanned {
                    let previous = entries[monitor.id]
                    var entry = Entry(monitor: monitor, channel: channel)
                    if let reading {
                        entry.maximum = reading.max
                        if let previous,
                           previous.revision > scanRevision || previous.activeSender != nil || previous.pending != nil {
                            // A slider drag or key press landed while this scan was reading DDC, or
                            // an earlier write is still in flight: keep the user's level and worker.
                            entry.level = previous.level
                            entry.activeSender = previous.activeSender
                            entry.revision = previous.revision
                            if let level = previous.level, previous.maximum != reading.max {
                                let scaled = Int((Self.ddcFraction(for: level) * Double(reading.max)).rounded())
                                entry.lastDDC = scaled
                                entry.pending = scaled
                            } else {
                                entry.lastDDC = previous.lastDDC
                                entry.pending = previous.pending
                            }
                            if entry.pending != nil, entry.activeSender == nil {
                                nextSender &+= 1
                                entry.activeSender = nextSender
                                toStart.append((monitor.id, nextSender))
                            }
                        } else {
                            entry.level = Self.resolvedLevel(hardwareCurrent: reading.current, hardwareMax: reading.max, previousLevel: previous?.level)
                            entry.lastDDC = reading.current
                        }
                    }
                    found[monitor.id] = entry
                }
                entries = found
                return toStart
            }
            for (display, token) in toStart {
                work.async { self.send(display, token: token) }
            }
            return monitors
        }
    }

    public var monitors: [Monitor] {
        lock.withLock { entries.values.map(\.monitor).sorted { $0.id < $1.id } }
    }

    /// The brightness last read or set, `minLevel...maxLevel`.
    public func level(of display: CGDirectDisplayID) -> Double? {
        lock.withLock { entries[display]?.level }
    }

    /// Set a monitor's brightness, `minLevel...maxLevel`. Returns the clamped level at once; the
    /// monitor follows over DDC when the hardware portion changes.
    @discardableResult
    public func set(_ display: CGDirectDisplayID, to level: Double) -> Double {
        let level = Self.clamp(level)
        let startToken: UInt64? = lock.withLock {
            guard var entry = entries[display], entry.channel != nil else { return nil }
            revision &+= 1
            entry.revision = revision
            entry.level = level
            let ddcValue = Int((Self.ddcFraction(for: level) * Double(entry.maximum)).rounded())
            var startToken: UInt64?
            if entry.lastDDC != ddcValue {
                entry.lastDDC = ddcValue
                entry.pending = ddcValue
                if entry.activeSender == nil {
                    nextSender &+= 1
                    entry.activeSender = nextSender
                    startToken = nextSender
                }
            }
            entries[display] = entry
            return startToken
        }
        if let startToken { work.async { self.send(display, token: startToken) } }
        return level
    }

    /// One brightness key press: up or down by a sixteenth, as macOS does for the built-in
    /// screen, or by a sixty-fourth with Option and Shift held. Returns the new level.
    @discardableResult
    public func step(_ display: CGDirectDisplayID, up: Bool, fine: Bool) -> Double? {
        guard let current = level(of: display) else { return nil }
        let next = Self.stepped(current, up: up, steps: fine ? 64 : 16)
        return set(display, to: next)
    }

    /// The next level on a grid of `steps`, snapping an off-grid level to the grid first.
    public static func stepped(_ level: Double, up: Bool, steps: Int) -> Double {
        let n = Double(steps)
        let position = level * n
        let next = up ? (position + 1e-6).rounded(.down) + 1 : (position - 1e-6).rounded(.up) - 1
        return clamp(next / n)
    }

    private func send(_ display: CGDirectDisplayID, token: UInt64) {
        while true {
            let job: (any DDCTransport, Int)? = lock.withLock {
                guard var entry = entries[display], entry.activeSender == token else { return nil }
                guard let channel = entry.channel, let value = entry.pending else {
                    entry.activeSender = nil
                    entries[display] = entry
                    return nil
                }
                entry.pending = nil
                entries[display] = entry
                return (channel, value)
            }
            guard let (channel, value) = job else { return }
            if !channel.write(DDC.brightness, value) {
                emitLog("monitor \(display): couldn't send brightness \(value)")
                lock.withLock {
                    if var entry = entries[display], entry.activeSender == token,
                       entry.pending == nil, entry.lastDDC == value {
                        entry.lastDDC = nil
                        entries[display] = entry
                    }
                }
            }
        }
    }

    /// Whether a monitor change is still being sent.
    public var isBusy: Bool {
        lock.withLock { entries.values.contains { $0.activeSender != nil } }
    }

}
