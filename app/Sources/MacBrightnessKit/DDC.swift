import CoreFoundation
import Foundation
import IOKit

/// A transport capable of reading and writing VCP values for one display.
/// `DDC.Channel` talks to a real monitor through IOAVService; tests can supply a stub.
public protocol DDCTransport: AnyObject, Sendable {
    func read(_ vcp: UInt8) -> (current: Int, max: Int)?
    @discardableResult func write(_ vcp: UInt8, _ value: Int) -> Bool
}

/// DDC/CI, the protocol monitors take settings over, on Apple silicon: messages go through the
/// display's IOAVService. Those functions are private IOKit symbols, looked up at run time so a
/// macOS without them turns brightness control off instead of crashing.
public enum DDC {
    /// VCP code for the monitor's luminance (its own brightness setting).
    public static let brightness: UInt8 = 0x10

    // MARK: Packets (pure, checked by KitChecks)

    /// The host's DDC/CI source address and the monitor's destination address on the bus.
    static let hostAddress: UInt8 = 0x51
    static let displayAddress: UInt8 = 0x37

    /// "Get VCP feature" for `vcp`, without the source address byte (IOAVService adds it).
    public static func getPacket(vcp: UInt8) -> [UInt8] {
        var bytes: [UInt8] = [0x82, 0x01, vcp]
        bytes.append(checksum(bytes))
        return bytes
    }

    /// "Set VCP feature" for `vcp` to `value`.
    public static func setPacket(vcp: UInt8, value: Int) -> [UInt8] {
        let v = UInt16(clamping: max(0, value))
        var bytes: [UInt8] = [0x84, 0x03, vcp, UInt8(v >> 8), UInt8(v & 0xFF)]
        bytes.append(checksum(bytes))
        return bytes
    }

    /// The checksum is the XOR of the destination address (0x6E, i.e. 0x37 << 1), the source
    /// address and every byte of the message.
    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes.reduce(0x6E ^ hostAddress, ^)
    }

    /// The current and maximum value in a "VCP feature reply", or nil when the reply is for
    /// another code, reports an error, or doesn't check out.
    public static func parseReply(_ reply: [UInt8], vcp: UInt8) -> (current: Int, max: Int)? {
        guard reply.count >= 11, reply[1] & 0x80 != 0, reply[2] == 0x02, reply[3] == 0x00, reply[4] == vcp else { return nil }
        let length = Int(reply[1] & 0x7F)
        guard length >= 8, reply.count >= 3 + length else { return nil }
        let check = reply[0..<(2 + length)].reduce(0x50, ^)
        guard check == reply[2 + length] else { return nil }
        let maximum = Int(reply[6]) << 8 | Int(reply[7])
        let current = Int(reply[8]) << 8 | Int(reply[9])
        guard maximum > 0 else { return nil }
        return (current, maximum)
    }

    // MARK: IOAVService

    private typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias I2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private struct Symbols {
        let create: CreateFn
        let read: I2CFn
        let write: I2CFn
    }

    private static let symbols: Symbols? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let create = dlsym(handle, "IOAVServiceCreateWithService"),
              let read = dlsym(handle, "IOAVServiceReadI2C"),
              let write = dlsym(handle, "IOAVServiceWriteI2C") else { return nil }
        return Symbols(create: unsafeBitCast(create, to: CreateFn.self),
                       read: unsafeBitCast(read, to: I2CFn.self),
                       write: unsafeBitCast(write, to: I2CFn.self))
    }()

    /// Whether this macOS has the functions DDC needs.
    public static var isAvailable: Bool { symbols != nil }

    /// Who a monitor says it is, from its EDID.
    public struct Identity: Hashable, Sendable {
        public var vendor: UInt32
        public var product: UInt32
        public var serial: UInt32
        public var name: String

        public init(vendor: UInt32, product: UInt32, serial: UInt32, name: String) {
            self.vendor = vendor
            self.product = product
            self.serial = serial
            self.name = name
        }
    }

    /// One external monitor's DDC channel.
    public final class Channel: DDCTransport, @unchecked Sendable {
        public let identity: Identity?
        fileprivate let service: CFTypeRef
        /// One message at a time on a bus: DDC/CI has no way to tell replies apart.
        /// Shared across rescans by IORegistry entry ID so reads never collide with in-flight writes.
        private let queue: DispatchQueue

        fileprivate init(service: CFTypeRef, identity: Identity?, queue: DispatchQueue) {
            self.service = service
            self.identity = identity
            self.queue = queue
        }

        /// Read a VCP code: current and maximum. Monitors drop messages now and then, so it tries
        /// a few times.
        public func read(_ vcp: UInt8) -> (current: Int, max: Int)? {
            queue.sync {
                guard let symbols = DDC.symbols else { return nil }
                for attempt in 0..<4 {
                    if attempt > 0 { usleep(60_000) }
                    var message = DDC.getPacket(vcp: vcp)
                    let sent = message.withUnsafeMutableBytes {
                        symbols.write(service, UInt32(DDC.displayAddress), UInt32(DDC.hostAddress), $0.baseAddress!, UInt32($0.count))
                    }
                    guard sent == kIOReturnSuccess else { continue }
                    // The monitor needs about 40 ms to answer.
                    usleep(50_000)
                    var reply = [UInt8](repeating: 0, count: 12)
                    let got = reply.withUnsafeMutableBytes {
                        symbols.read(service, UInt32(DDC.displayAddress), UInt32(DDC.hostAddress), $0.baseAddress!, UInt32($0.count))
                    }
                    if got == kIOReturnSuccess, let value = DDC.parseReply(reply, vcp: vcp) { return value }
                }
                return nil
            }
        }

        /// Set a VCP code. There is no acknowledgement; it is sent twice, a moment apart, because
        /// some monitors drop the first message after a pause.
        @discardableResult
        public func write(_ vcp: UInt8, _ value: Int) -> Bool {
            queue.sync {
                guard let symbols = DDC.symbols else { return false }
                var ok = false
                for attempt in 0..<2 {
                    if attempt > 0 { usleep(10_000) }
                    var message = DDC.setPacket(vcp: vcp, value: value)
                    let sent = message.withUnsafeMutableBytes {
                        symbols.write(service, UInt32(DDC.displayAddress), UInt32(DDC.hostAddress), $0.baseAddress!, UInt32($0.count))
                    }
                    ok = ok || sent == kIOReturnSuccess
                }
                // Give the monitor time to apply it before the next message.
                usleep(20_000)
                return ok
            }
        }
    }

    private static let busQueuesLock = NSLock()
    private static var busQueues: [UInt64: DispatchQueue] = [:]

    private static func busQueue(for entry: io_registry_entry_t) -> DispatchQueue {
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &entryID) == KERN_SUCCESS else {
            return DispatchQueue(label: "macbrightness.ddc")
        }
        return busQueuesLock.withLock {
            if let existing = busQueues[entryID] { return existing }
            let queue = DispatchQueue(label: "macbrightness.ddc.\(entryID)")
            busQueues[entryID] = queue
            return queue
        }
    }

    /// The external monitors' channels, each with the identity of the monitor it reaches.
    /// The registry lists a display's framebuffer (with the monitor's EDID attributes) right
    /// before the AV service that talks to it.
    public static func channels() -> [Channel] {
        guard let symbols else { return [] }
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return [] }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(root, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [Channel] = []
        var lastIdentity: Identity?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var classBuffer = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(entry, &classBuffer)
            let className = String(cString: classBuffer)
            if className.contains("Framebuffer") || className.contains("CLCD") {
                if let attributes = property(entry, "DisplayAttributes") as? [String: Any],
                   let product = attributes["ProductAttributes"] as? [String: Any] {
                    lastIdentity = Identity(vendor: (product["LegacyManufacturerID"] as? NSNumber)?.uint32Value ?? 0,
                                            product: (product["ProductID"] as? NSNumber)?.uint32Value ?? 0,
                                            serial: (product["SerialNumber"] as? NSNumber)?.uint32Value ?? 0,
                                            name: product["ProductName"] as? String ?? "Display")
                }
            } else if className == "DCPAVServiceProxy" {
                // The built-in screen's service is "Embedded": skip it, and forget its identity.
                if property(entry, "Location") as? String == "External",
                   let service = symbols.create(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                    out.append(Channel(service: service, identity: lastIdentity, queue: busQueue(for: entry)))
                }
                lastIdentity = nil
            }
        }
        return out
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
