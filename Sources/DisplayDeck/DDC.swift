import Foundation
import IOKit
import CoreGraphics
import CPrivate

/// VCP codes from the MCCS standard.
enum VCP: UInt8 {
    case brightness = 0x10
    case contrast = 0x12
    case volume = 0x62
    case input = 0x60
    case power = 0xD6
}

/// One external display's DDC/CI channel (Apple Silicon IOAVService).
final class DDCChannel: @unchecked Sendable {
    let service: CFTypeRef
    init(service: CFTypeRef) { self.service = service }

    private static let chip: UInt32 = 0x37
    private static let offset: UInt32 = 0x51

    @discardableResult
    func write(_ code: UInt8, _ value: UInt16) -> Bool {
        var data: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        data[5] = 0x6E ^ 0x51 ^ data[0] ^ data[1] ^ data[2] ^ data[3] ^ data[4]
        var ok = false
        for _ in 0..<2 { // many monitors need the command twice
            usleep(10_000)
            if DD_AVServiceWriteI2C(service, Self.chip, Self.offset, &data, UInt32(data.count)) == kIOReturnSuccess { ok = true }
        }
        return ok
    }

    func read(_ code: UInt8) -> (current: UInt16, max: UInt16)? {
        for attempt in 0..<4 {
            var req: [UInt8] = [0x82, 0x01, code, 0]
            req[3] = 0x6E ^ 0x51 ^ req[0] ^ req[1] ^ req[2]
            usleep(10_000)
            guard DD_AVServiceWriteI2C(service, Self.chip, Self.offset, &req, UInt32(req.count)) == kIOReturnSuccess else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            guard DD_AVServiceReadI2C(service, Self.chip, attempt % 2 == 0 ? 0 : Self.offset, &reply, UInt32(reply.count)) == kIOReturnSuccess else { continue }
            // [0]=src [1]=len [2]=0x02 [3]=result [4]=code [5]=type [6..7]=max [8..9]=cur [10]=chk
            guard reply[2] == 0x02, reply[3] == 0x00, reply[4] == code else { continue }
            let maxV = UInt16(reply[6]) << 8 | UInt16(reply[7])
            let cur = UInt16(reply[8]) << 8 | UInt16(reply[9])
            if maxV > 0 { return (cur, maxV) }
        }
        return nil
    }
}

/// Walks the IORegistry and pairs external DCPAVServiceProxy nodes with CoreGraphics display IDs.
enum DDCDiscovery {
    private struct Candidate {
        var vendor: UInt32?
        var product: UInt32?
        var serial: UInt32?
        var name: String?
        var service: CFTypeRef
    }

    static func discover(displays: [CGDirectDisplayID]) -> (channels: [CGDirectDisplayID: DDCChannel], names: [CGDirectDisplayID: String]) {
        var candidates: [Candidate] = []
        var iterator = io_iterator_t()
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return ([:], [:])
        }
        defer { IOObjectRelease(iterator) }

        var lastAttrs: [String: Any]?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuf = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(entry, &nameBuf)
            let cls = String(cString: nameBuf)
            if cls == "AppleCLCD2" || cls == "IOMobileFramebufferShim" {
                if let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                    lastAttrs = attrs["ProductAttributes"] as? [String: Any]
                }
            } else if cls == "DCPAVServiceProxy" {
                let loc = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                guard loc == "External", let svc = DD_AVServiceCreate(entry) else { continue }
                candidates.append(Candidate(
                    vendor: (lastAttrs?["LegacyManufacturerID"] as? NSNumber)?.uint32Value,
                    product: (lastAttrs?["ProductID"] as? NSNumber)?.uint32Value,
                    serial: (lastAttrs?["SerialNumber"] as? NSNumber)?.uint32Value,
                    name: lastAttrs?["ProductName"] as? String,
                    service: svc))
                lastAttrs = nil
            }
        }

        var channels: [CGDirectDisplayID: DDCChannel] = [:]
        var names: [CGDirectDisplayID: String] = [:]
        let externals = displays.filter { CGDisplayIsBuiltin($0) == 0 }
        var remaining = candidates
        for d in externals {
            let v = CGDisplayVendorNumber(d), p = CGDisplayModelNumber(d), s = CGDisplaySerialNumber(d)
            var best: (idx: Int, score: Int)?
            for (i, c) in remaining.enumerated() {
                var score = 0
                if c.vendor == v { score += 1 }
                if c.product == p { score += 2 }
                if let cs = c.serial, cs != 0, cs == s { score += 4 }
                if score >= 3, score > (best?.score ?? 0) { best = (i, score) }
            }
            if let b = best {
                channels[d] = DDCChannel(service: remaining[b.idx].service)
                if let n = remaining[b.idx].name { names[d] = n }
                remaining.remove(at: b.idx)
            }
        }
        // Fallback: exactly one unmatched external and one unmatched service.
        let unmatched = externals.filter { channels[$0] == nil && CGDisplayVendorNumber($0) != 0xDDDC }
        if unmatched.count == 1, remaining.count == 1 {
            channels[unmatched[0]] = DDCChannel(service: remaining[0].service)
            if let n = remaining[0].name { names[unmatched[0]] = n }
        }
        return (channels, names)
    }
}
