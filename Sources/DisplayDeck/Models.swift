import AppKit
import CoreGraphics

struct DisplayMode: Identifiable, Hashable {
    let mode: CGDisplayMode
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refresh: Double
    let isNative: Bool

    init(_ m: CGDisplayMode) {
        mode = m
        width = m.width; height = m.height
        pixelWidth = m.pixelWidth; pixelHeight = m.pixelHeight
        refresh = m.refreshRate
        isNative = (m.ioFlags & UInt32(kDisplayModeNativeFlag)) != 0
    }

    var hiDPI: Bool { pixelWidth > width }
    var id: String { "\(width)x\(height)/\(pixelWidth)x\(pixelHeight)@\(Int(refresh.rounded()))" }
    var resolutionKey: String { "\(width)x\(height)/\(hiDPI ? 1 : 0)" }
    var resolutionLabel: String { "\(width) × \(height)\(hiDPI ? "  HiDPI" : "")" }
    var refreshLabel: String { refresh > 0 ? "\(Int(refresh.rounded())) Hz" : "Default" }

    static func == (a: DisplayMode, b: DisplayMode) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum BrightnessBackend: String {
    case native = "Hardware"
    case ddc = "DDC"
    case software = "Software"
}

struct DisplayItem: Identifiable, Equatable {
    let id: CGDirectDisplayID
    var name: String
    var isBuiltin: Bool
    var isMain: Bool
    var isConnected: Bool
    var isVirtual: Bool
    var mirrorOf: CGDirectDisplayID?
    var current: DisplayMode?
    var modes: [DisplayMode]
    var rotation: Int
    var canRotate: Bool

    var symbol: String {
        if isVirtual { return "rectangle.dashed" }
        if isBuiltin { return "laptopcomputer" }
        return "display"
    }

    /// One entry per distinct resolution (preferring the current refresh rate, else the highest).
    var resolutions: [DisplayMode] {
        var byKey: [String: DisplayMode] = [:]
        for m in modes {
            if let existing = byKey[m.resolutionKey] {
                let curHz = current?.refresh ?? 0
                if m.refresh == curHz || (existing.refresh != curHz && m.refresh > existing.refresh) { byKey[m.resolutionKey] = m }
            } else { byKey[m.resolutionKey] = m }
        }
        return byKey.values.sorted { ($0.width, $0.hiDPI ? 1 : 0) > ($1.width, $1.hiDPI ? 1 : 0) }
    }

    var refreshOptions: [DisplayMode] {
        guard let c = current else { return [] }
        var seen = Set<Int>()
        return modes.filter { $0.width == c.width && $0.height == c.height && $0.pixelWidth == c.pixelWidth }
            .sorted { $0.refresh > $1.refresh }
            .filter { seen.insert(Int($0.refresh.rounded())).inserted }
    }

    static func == (a: DisplayItem, b: DisplayItem) -> Bool {
        a.id == b.id && a.name == b.name && a.isMain == b.isMain && a.isConnected == b.isConnected
            && a.mirrorOf == b.mirrorOf && a.current == b.current && a.rotation == b.rotation && a.modes.count == b.modes.count
    }
}
