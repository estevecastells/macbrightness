import CoreGraphics
import Foundation

/// An external monitor MacBrightness can see, and whether it answers DDC.
public struct Monitor: Identifiable, Hashable, Sendable {
    public let id: CGDirectDisplayID
    public var name: String
    public var hasDDC: Bool

    public init(id: CGDirectDisplayID, name: String, hasDDC: Bool) {
        self.id = id
        self.name = name
        self.hasDDC = hasDDC
    }
}

public enum Monitors {
    /// What CoreGraphics says a display is.
    public struct DisplayInfo: Equatable, Sendable {
        public var id: CGDirectDisplayID
        public var vendor: UInt32
        public var product: UInt32
        public var serial: UInt32

        public init(id: CGDirectDisplayID, vendor: UInt32, product: UInt32, serial: UInt32) {
            self.id = id
            self.vendor = vendor
            self.product = product
            self.serial = serial
        }
    }

    /// The active external displays (not the built-in one, not mirrored copies).
    public static func externalDisplays() -> [DisplayInfo] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count))
            .filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
            .map { DisplayInfo(id: $0, vendor: CGDisplayVendorNumber($0), product: CGDisplayModelNumber($0), serial: CGDisplaySerialNumber($0)) }
    }

    /// Whether the Mac's own screen is on (not closed, not turned off).
    public static var builtInIsActive: Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) != 0 }
    }

    /// Find the index of the screen frame containing `point`. Prefers standard half-open
    /// containment (`min <= coord < max`) so shared display borders resolve unambiguously, and
    /// falls back to closed bounds (`min <= coord <= max`) when the pointer sits on an outer top
    /// or right screen edge.
    public static func screenIndex(at point: CGPoint, in frames: [CGRect]) -> Int? {
        if let exact = frames.firstIndex(where: { $0.contains(point) }) {
            return exact
        }
        return frames.firstIndex {
            point.x >= $0.minX && point.x <= $0.maxX && point.y >= $0.minY && point.y <= $0.maxY
        }
    }

    /// Pair displays with DDC channels by the monitor's EDID: vendor and product first, then the
    /// serial number to tell two of the same model apart. With one display and one channel left
    /// over, they go together (some monitors report no usable EDID ids). Returns, for each
    /// display, the index of its channel.
    public static func match(_ displays: [DisplayInfo], _ identities: [DDC.Identity?]) -> [CGDirectDisplayID: Int] {
        var result: [CGDirectDisplayID: Int] = [:]
        var free = Set(identities.indices)
        // Exact matches (with serial), then vendor and product only.
        for exact in [true, false] {
            for display in displays where result[display.id] == nil {
                let candidates = free.sorted().filter { i in
                    guard let identity = identities[i] else { return false }
                    guard identity.vendor == display.vendor, identity.product == display.product else { return false }
                    return !exact || (identity.serial != 0 && identity.serial == display.serial)
                }
                if let first = candidates.first {
                    result[display.id] = first
                    free.remove(first)
                }
            }
        }
        let unmatched = displays.filter { result[$0.id] == nil }
        if unmatched.count == 1, free.count == 1 { result[unmatched[0].id] = free.first! }
        return result
    }
}
