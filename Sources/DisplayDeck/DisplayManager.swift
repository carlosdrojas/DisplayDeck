import AppKit
import CoreGraphics
import Combine
import CPrivate

@MainActor
final class DisplayManager: ObservableObject {
    static let shared = DisplayManager()

    @Published private(set) var displays: [DisplayItem] = []
    @Published var brightness: [CGDirectDisplayID: Double] = [:]
    @Published var contrast: [CGDirectDisplayID: Double] = [:]
    @Published var volume: [CGDirectDisplayID: Double] = [:]
    @Published private(set) var backends: [CGDirectDisplayID: BrightnessBackend] = [:]
    @Published private(set) var blackedOut: Set<CGDirectDisplayID> = []
    @Published private(set) var virtualDisplays: [CGDirectDisplayID: DDVirtualDisplay] = [:]
    /// physical display -> virtual display it currently mirrors for HiDPI
    @Published private(set) var hiDPITwins: [CGDirectDisplayID: CGDirectDisplayID] = [:]
    @Published var lastError: String?

    /// Displays we disconnected (they vanish from CoreGraphics lists, so we remember them).
    @Published private(set) var disconnected: [CGDirectDisplayID: String] = [:]

    private var nameCache: [CGDirectDisplayID: String] = [:]
    private var ddc: [CGDirectDisplayID: DDCChannel] = [:]
    private var ddcMax: [CGDirectDisplayID: [UInt8: UInt16]] = [:]
    private var softwareLevel: [CGDirectDisplayID: Double] = [:]
    private var pendingDDC: [String: DispatchWorkItem] = [:]
    private let ddcQueue = DispatchQueue(label: "displaydeck.ddc")
    private var refreshScheduled = false
    private var knownIDs: Set<CGDirectDisplayID> = []
    private var nextVirtualSerial: UInt32 = 1

    private init() {
        if let saved = UserDefaults.standard.dictionary(forKey: "disconnected") as? [String: String] {
            for (k, v) in saved { if let id = UInt32(k) { disconnected[id] = v } }
        }
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback({ _, flags, info in
            guard !flags.contains(.beginConfigurationFlag), let info else { return }
            let mgr = Unmanaged<DisplayManager>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { mgr.scheduleRefresh() }
        }, ptr)
        refresh()
    }

    // MARK: - Enumeration

    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.refreshScheduled = false
            self?.refresh()
        }
    }

    func refresh() {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        ids = Array(ids.prefix(Int(count)))

        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                nameCache[n.uint32Value] = screen.localizedName
            }
        }
        for (id, vd) in virtualDisplays { nameCache[id] = vd.name }

        let idSet = Set(ids)
        if idSet != knownIDs {
            knownIDs = idSet
            let found = DDCDiscovery.discover(displays: ids)
            ddc = found.channels
            for (id, n) in found.names where nameCache[id] == nil { nameCache[id] = n }
            recoverIfNoScreen()
        }

        // A display we disconnected that is back online is no longer disconnected.
        for id in ids where disconnected[id] != nil { disconnected[id] = nil }
        persistDisconnected()

        var items: [DisplayItem] = ids.map { id in
            let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
            let modes = ((CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode]) ?? [])
                .filter { $0.isUsableForDesktopGUI() }
                .map(DisplayMode.init)
            let mirror = CGDisplayMirrorsDisplay(id)
            return DisplayItem(
                id: id,
                name: nameCache[id] ?? (CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)"),
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                isMain: CGDisplayIsMain(id) != 0,
                isConnected: true,
                isVirtual: virtualDisplays[id] != nil || CGDisplayVendorNumber(id) == 0xDDDC,
                mirrorOf: mirror == kCGNullDirectDisplay ? nil : mirror,
                current: CGDisplayCopyDisplayMode(id).map(DisplayMode.init),
                modes: modes,
                rotation: Int(CGDisplayRotation(id)),
                canRotate: DD_CanRotate(id))
        }
        for (id, name) in disconnected.sorted(by: { $0.key < $1.key }) {
            items.append(DisplayItem(id: id, name: name, isBuiltin: false, isMain: false, isConnected: false,
                                     isVirtual: false, mirrorOf: nil, current: nil, modes: [], rotation: 0, canRotate: false))
        }
        items.sort { a, b in
            if a.isConnected != b.isConnected { return a.isConnected }
            if a.isVirtual != b.isVirtual { return !a.isVirtual }
            if a.isBuiltin != b.isBuiltin { return a.isBuiltin }
            return a.id < b.id
        }
        if items != displays { displays = items }

        for id in ids where backends[id] == nil { probeBrightness(id) }
        // Clean up state for displays that went away.
        for id in backends.keys where !idSet.contains(id) { backends[id] = nil }
        for (phys, virt) in hiDPITwins where !idSet.contains(phys) || !idSet.contains(virt) {
            if !idSet.contains(phys) { removeVirtualDisplay(virt) }
            hiDPITwins[phys] = nil
        }
        reapplyGamma()
    }

    private func persistDisconnected() {
        let dict = Dictionary(uniqueKeysWithValues: disconnected.map { (String($0.key), $0.value) })
        UserDefaults.standard.set(dict, forKey: "disconnected")
    }

    func display(_ id: CGDirectDisplayID) -> DisplayItem? { displays.first { $0.id == id } }

    // MARK: - Configuration helper

    @discardableResult
    private func configure(_ option: CGConfigureOption = .permanently, _ body: (CGDisplayConfigRef) -> CGError) -> Bool {
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { lastError = "Could not begin display configuration"; return false }
        let err = body(cfg)
        guard err == .success else {
            CGCancelDisplayConfiguration(cfg)
            lastError = "Display configuration failed (\(err.rawValue))"
            return false
        }
        let done = CGCompleteDisplayConfiguration(cfg, option)
        if done != .success { lastError = "Could not apply configuration (\(done.rawValue))"; return false }
        lastError = nil
        scheduleRefresh()
        return true
    }

    // MARK: - Connect / disconnect

    func setConnected(_ id: CGDirectDisplayID, _ on: Bool) {
        if !on {
            guard let item = display(id) else { return }
            let isPrimaryActive = item.mirrorOf == nil && !item.isVirtual
            let othersVisible = displays.contains {
                $0.id != id && $0.isConnected && $0.mirrorOf == nil && !$0.isVirtual && !blackedOut.contains($0.id)
            }
            if isPrimaryActive && !othersVisible {
                lastError = "Can't disconnect your only visible display."
                return
            }
            if let twin = hiDPITwins[id] { disableHiDPI(id); _ = twin }
            disconnected[id] = item.name
            persistDisconnected()
            if !configure(.forSession, { DD_ConfigureDisplayEnabled($0, id, false) }) {
                disconnected[id] = nil
                persistDisconnected()
            }
        } else {
            if configure(.forSession, { DD_ConfigureDisplayEnabled($0, id, true) }) {
                disconnected[id] = nil
                persistDisconnected()
            }
        }
        refresh()
    }

    func reconnectAll() {
        guard !disconnected.isEmpty else { return }
        // One transaction per display, so one failure can't block the others. Displays that
        // fail stay in the list and can be tried again.
        var failed: [String] = []
        for (id, name) in disconnected {
            if configure(.forSession, { DD_ConfigureDisplayEnabled($0, id, true) }) { disconnected[id] = nil }
            else { failed.append(name) }
        }
        persistDisconnected()
        if !failed.isEmpty { lastError = "Couldn't reconnect \(failed.sorted().joined(separator: ", "))." }
        refresh()
    }

    /// True if a real (not virtual) display is online.
    private func hasPhysicalDisplay() -> Bool {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.prefix(Int(count)).contains { virtualDisplays[$0] == nil && CGDisplayVendorNumber($0) != 0xDDDC }
    }

    /// If the last connected screen is unplugged, bring back the ones we turned off.
    /// Waits first, because displays can drop out briefly during sleep, wake and mode changes.
    private func recoverIfNoScreen(attemptsLeft: Int = 5) {
        guard attemptsLeft > 0, !disconnected.isEmpty, !hasPhysicalDisplay() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.disconnected.isEmpty, !self.hasPhysicalDisplay() else { return }
            self.reconnectAll()
            self.recoverIfNoScreen(attemptsLeft: attemptsLeft - 1)
        }
    }

    // MARK: - Modes, arrangement, rotation

    func setMode(_ id: CGDirectDisplayID, _ mode: DisplayMode) {
        configure { CGConfigureDisplayWithDisplayMode($0, id, mode.mode, nil) }
    }

    func setMain(_ id: CGDirectDisplayID) {
        let newOrigin = CGDisplayBounds(id).origin
        let active = displays.filter { $0.isConnected && $0.mirrorOf == nil }
        configure { cfg in
            for d in active {
                let b = CGDisplayBounds(d.id)
                let err = CGConfigureDisplayOrigin(cfg, d.id, Int32(b.origin.x - newOrigin.x), Int32(b.origin.y - newOrigin.y))
                if err != .success { return err }
            }
            return .success
        }
    }

    func setMirror(_ id: CGDirectDisplayID, of master: CGDirectDisplayID?) {
        configure { CGConfigureDisplayMirrorOfDisplay($0, id, master ?? kCGNullDirectDisplay) }
    }

    func setRotation(_ id: CGDirectDisplayID, _ degrees: Int) {
        if !DD_SetRotation(id, Int32(degrees)) { lastError = "Rotation isn't supported for this display." }
        scheduleRefresh()
    }

    // MARK: - Brightness / contrast / volume

    private func probeBrightness(_ id: CGDirectDisplayID) {
        if DD_CanChangeBrightness(id) {
            backends[id] = .native
            var v: Float = 1
            if DD_GetBrightness(id, &v) { brightness[id] = Double(v) }
            return
        }
        backends[id] = .software
        brightness[id] = softwareLevel[id] ?? 1
        guard let ch = ddc[id] else { return }
        ddcQueue.async { [weak self] in
            let b = ch.read(VCP.brightness.rawValue)
            let c = ch.read(VCP.contrast.rawValue)
            let vol = ch.read(VCP.volume.rawValue)
            DispatchQueue.main.async {
                guard let self, let b else { return }
                self.backends[id] = .ddc
                self.ddcMax[id] = [VCP.brightness.rawValue: b.max]
                self.brightness[id] = Double(b.current) / Double(b.max)
                if let c { self.ddcMax[id]?[VCP.contrast.rawValue] = c.max; self.contrast[id] = Double(c.current) / Double(c.max) }
                if let vol { self.ddcMax[id]?[VCP.volume.rawValue] = vol.max; self.volume[id] = Double(vol.current) / Double(vol.max) }
            }
        }
    }

    func supportsDDC(_ id: CGDirectDisplayID, _ code: VCP) -> Bool { ddcMax[id]?[code.rawValue] != nil }

    func setBrightness(_ id: CGDirectDisplayID, _ value: Double) {
        let v = min(max(value, 0), 1)
        brightness[id] = v
        switch backends[id] ?? .software {
        case .native: _ = DD_SetBrightness(id, Float(v))
        case .ddc: sendDDC(id, .brightness, v)
        case .software:
            softwareLevel[id] = max(v, 0.08) // never fully black via the slider; use Blackout for that
            reapplyGamma()
        }
    }

    func setContrast(_ id: CGDirectDisplayID, _ value: Double) { contrast[id] = value; sendDDC(id, .contrast, value) }
    func setVolume(_ id: CGDirectDisplayID, _ value: Double) { volume[id] = value; sendDDC(id, .volume, value) }

    private func sendDDC(_ id: CGDirectDisplayID, _ code: VCP, _ value: Double) {
        guard let ch = ddc[id] else { return }
        let maxV = Double(ddcMax[id]?[code.rawValue] ?? 100)
        let raw = UInt16((value * maxV).rounded())
        let key = "\(id)-\(code.rawValue)"
        pendingDDC[key]?.cancel()
        let work = DispatchWorkItem { ch.write(code.rawValue, raw) }
        pendingDDC[key] = work
        ddcQueue.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    func adjustBrightnessUnderCursor(by delta: Double) {
        let loc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }),
              let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let id = n.uint32Value
        setBrightness(id, (brightness[id] ?? 1) + delta)
    }

    // MARK: - Gamma (software dimming + blackout)

    func setBlackout(_ id: CGDirectDisplayID, _ on: Bool) {
        if on {
            let othersLit = displays.filter { $0.isConnected && $0.id != id && !blackedOut.contains($0.id) && $0.mirrorOf == nil }
            if othersLit.isEmpty { lastError = "Can't black out your only visible display."; return }
            blackedOut.insert(id)
        } else { blackedOut.remove(id) }
        reapplyGamma()
    }

    private var gammaTouched = false

    private func reapplyGamma() {
        let anyDimmed = !blackedOut.isEmpty || softwareLevel.values.contains { $0 < 1 }
        // Leave color tables alone unless we've changed them (avoids clobbering other apps like f.lux).
        guard anyDimmed || gammaTouched else { return }
        CGDisplayRestoreColorSyncSettings()
        gammaTouched = anyDimmed
        for d in displays where d.isConnected {
            let level: Double = blackedOut.contains(d.id) ? 0 : (backends[d.id] == .software ? (softwareLevel[d.id] ?? 1) : 1)
            guard level < 1 else { continue }
            let f = CGGammaValue(level)
            CGSetDisplayTransferByFormula(d.id, 0, f, 1, 0, f, 1, 0, f, 1)
        }
    }

    func resetColors() {
        blackedOut.removeAll()
        softwareLevel.removeAll()
        for (id, b) in backends where b == .software { brightness[id] = 1 }
        CGDisplayRestoreColorSyncSettings()
        gammaTouched = false
    }

    // MARK: - Virtual displays

    @discardableResult
    func createVirtualDisplay(name: String, width: Int, height: Int, hiDPI: Bool, refresh: Double = 60) -> CGDirectDisplayID? {
        let pw = hiDPI ? width * 2 : width, ph = hiDPI ? height * 2 : height
        guard let vd = DDVirtualDisplay(name: name, pixelWidth: UInt32(pw), pixelHeight: UInt32(ph),
                                        refreshRate: refresh, hiDPI: hiDPI, serial: nextVirtualSerial) else {
            lastError = "Could not create a virtual display."
            return nil
        }
        nextVirtualSerial += 1
        let id = vd.displayID
        virtualDisplays[id] = vd
        nameCache[id] = name
        // Select the intended HiDPI mode once the system has registered it.
        if hiDPI {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.selectMode(id, width: width, height: height, preferHiDPI: true)
            }
        }
        scheduleRefresh()
        return id
    }

    private func selectMode(_ id: CGDirectDisplayID, width: Int, height: Int, preferHiDPI: Bool) {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = ((CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode]) ?? []).map(DisplayMode.init)
        if let m = modes.first(where: { $0.width == width && $0.height == height && $0.hiDPI == preferHiDPI })
            ?? modes.first(where: { $0.width == width && $0.height == height }) {
            setMode(id, m)
        }
    }

    func removeVirtualDisplay(_ id: CGDirectDisplayID) {
        for (phys, virt) in hiDPITwins where virt == id {
            hiDPITwins[phys] = nil
            setMirror(phys, of: nil)
        }
        virtualDisplays[id] = nil // releasing the CGVirtualDisplay removes it
        nameCache[id] = nil
        scheduleRefresh()
    }

    /// The classic trick for HiDPI on low-PPI monitors: create a 2x virtual display and mirror the real one to it.
    func enableHiDPI(_ id: CGDirectDisplayID) {
        guard let item = display(id), hiDPITwins[id] == nil else { return }
        let native = item.modes.filter { !$0.hiDPI }.max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
        let w = native?.pixelWidth ?? Int(CGDisplayPixelsWide(id)), h = native?.pixelHeight ?? Int(CGDisplayPixelsHigh(id))
        guard let vid = createVirtualDisplay(name: "\(item.name) (HiDPI)", width: w, height: h, hiDPI: true,
                                             refresh: item.current?.refresh ?? 60) else { return }
        hiDPITwins[id] = vid
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.setMirror(id, of: vid)
        }
    }

    func disableHiDPI(_ id: CGDirectDisplayID) {
        guard let vid = hiDPITwins[id] else { return }
        hiDPITwins[id] = nil
        setMirror(id, of: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.removeVirtualDisplay(vid) }
    }

    // MARK: - Shutdown

    func prepareForQuit(reconnect: Bool) {
        for phys in Array(hiDPITwins.keys) { setMirror(phys, of: nil) }
        if reconnect { reconnectAll() }
        CGDisplayRestoreColorSyncSettings()
        virtualDisplays.removeAll()
    }
}
