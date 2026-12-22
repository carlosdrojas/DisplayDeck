import SwiftUI
import CoreGraphics

/// In recent SDKs `@State` is a macro whose plugin only ships with full Xcode. Naming the property
/// wrapper type directly lets the app build with just the command line tools.
typealias ViewState<Value> = SwiftUI.State<Value>

struct PanelView: View {
    @EnvironmentObject var mgr: DisplayManager
    @AppStorage("reconnectOnQuit") private var reconnectOnQuit = true
    @ViewState private var launchAtLogin = LaunchAtLogin.isEnabled
    @ViewState private var contentHeight: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Displays").font(.headline)
                Spacer()
                Button { mgr.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Rescan displays")
            }

            if let err = mgr.lastError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(err).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { mgr.lastError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.yellow.opacity(0.12)))
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(mgr.displays.filter { !$0.isVirtual }) { DisplayCard(item: $0) }
                    VirtualSection()
                }
                .background(GeometryReader { geo in
                    Color.clear.preference(key: HeightKey.self, value: geo.size.height)
                })
            }
            .frame(height: min(max(contentHeight, 60), 600))
            .onPreferenceChange(HeightKey.self) { contentHeight = $0 }

            Divider()
            FooterView(reconnectOnQuit: $reconnectOnQuit, launchAtLogin: $launchAtLogin)
        }
        .padding(12)
        .frame(width: 360)
    }
}

// MARK: - Display card

struct DisplayCard: View {
    @EnvironmentObject var mgr: DisplayManager
    let item: DisplayItem
    @ViewState private var expanded = false

    private var connected: Binding<Bool> {
        Binding(get: { item.isConnected }, set: { mgr.setConnected(item.id, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.title2)
                    .frame(width: 28)
                    .foregroundStyle(item.isConnected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(item.name).fontWeight(.medium).lineLimit(1)
                        if item.isMain { Badge("Main") }
                        if mgr.hiDPITwins[item.id] != nil { Badge("HiDPI") }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: connected)
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .help(item.isConnected ? "Disconnect this display" : "Reconnect this display")
            }

            if item.isConnected {
                SliderRow(symbol: "sun.max", value: binding(mgr.brightness, mgr.setBrightness),
                          trailing: mgr.backends[item.id]?.rawValue)
                if mgr.supportsDDC(item.id, .contrast) {
                    SliderRow(symbol: "circle.lefthalf.filled", value: binding(mgr.contrast, mgr.setContrast), trailing: nil)
                }
                if mgr.supportsDDC(item.id, .volume) {
                    SliderRow(symbol: "speaker.wave.2", value: binding(mgr.volume, mgr.setVolume), trailing: nil)
                }

                DisclosureGroup(isExpanded: $expanded) {
                    OptionsView(item: item).padding(.top, 6)
                } label: {
                    Text("Options").font(.caption).foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(item.isConnected ? 0.05 : 0.02)))
        .opacity(item.isConnected ? 1 : 0.75)
    }

    private var subtitle: String {
        guard item.isConnected else { return "Disconnected" }
        if let m = item.mirrorOf { return "Mirroring \(mgr.display(m)?.name ?? "display")" }
        guard let c = item.current else { return "" }
        return "\(c.width)×\(c.height)\(c.hiDPI ? " HiDPI" : "") · \(c.refreshLabel)"
    }

    private func binding(_ dict: [CGDirectDisplayID: Double], _ set: @escaping (CGDirectDisplayID, Double) -> Void) -> Binding<Double> {
        let id = item.id
        return Binding(get: { dict[id] ?? 1 }, set: { set(id, $0) })
    }
}

struct Badge: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
            .foregroundStyle(Color.accentColor)
    }
}

struct SliderRow: View {
    let symbol: String
    @Binding var value: Double
    let trailing: String?
    init(symbol: String, value: Binding<Double>, trailing: String?) {
        self.symbol = symbol; self._value = value; self.trailing = trailing
    }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Slider(value: $value, in: 0...1).controlSize(.small)
            Text(trailing ?? "\(Int(value * 100))%")
                .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 52, alignment: .trailing)
        }
    }
}

// MARK: - Options

struct OptionsView: View {
    @EnvironmentObject var mgr: DisplayManager
    let item: DisplayItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.mirrorOf == nil {
                LabeledRow("Resolution") {
                    Menu(item.current?.resolutionLabel ?? "—") {
                        ForEach(item.resolutions) { m in
                            Button { mgr.setMode(item.id, m) } label: {
                                Text(m.resolutionLabel + (m.isNative ? "  (native)" : ""))
                                if m.resolutionKey == item.current?.resolutionKey { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                if item.refreshOptions.count > 1 {
                    LabeledRow("Refresh rate") {
                        Menu(item.current?.refreshLabel ?? "—") {
                            ForEach(item.refreshOptions) { m in
                                Button(m.refreshLabel) { mgr.setMode(item.id, m) }
                            }
                        }
                    }
                }
            }
            if item.canRotate {
                LabeledRow("Rotation") {
                    Picker("", selection: Binding(get: { item.rotation }, set: { mgr.setRotation(item.id, $0) })) {
                        ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
            }
            LabeledRow("Mirror of") {
                Menu(item.mirrorOf.flatMap { mgr.display($0)?.name } ?? "None") {
                    Button("None") { mgr.setMirror(item.id, of: nil) }
                    ForEach(mgr.displays.filter { $0.isConnected && $0.id != item.id && $0.mirrorOf == nil }) { d in
                        Button(d.name) { mgr.setMirror(item.id, of: d.id) }
                    }
                }
            }

            HStack(spacing: 6) {
                if !item.isMain && item.mirrorOf == nil {
                    Button("Make Main") { mgr.setMain(item.id) }
                }
                Toggle("Blackout", isOn: Binding(get: { mgr.blackedOut.contains(item.id) },
                                                 set: { mgr.setBlackout(item.id, $0) }))
                    .toggleStyle(.button)
                    .help("Turn the picture black while keeping the display connected")
                if !item.isBuiltin && !item.isVirtual {
                    Toggle("HiDPI", isOn: Binding(get: { mgr.hiDPITwins[item.id] != nil },
                                                  set: { $0 ? mgr.enableHiDPI(item.id) : mgr.disableHiDPI(item.id) }))
                        .toggleStyle(.button)
                        .help("Render at 2× through a virtual display and mirror this screen to it (sharper text)")
                }
            }
            .controlSize(.small)
        }
        .font(.callout)
    }
}

struct LabeledRow<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            content.fixedSize()
            Spacer(minLength: 0)
        }
        .controlSize(.small)
    }
}

// MARK: - Virtual displays

struct VirtualSection: View {
    @EnvironmentObject var mgr: DisplayManager
    private let presets: [(String, Int, Int, Bool)] = [
        ("1920 × 1080", 1920, 1080, false),
        ("2560 × 1440", 2560, 1440, false),
        ("3840 × 2160", 3840, 2160, false),
        ("1920 × 1080 HiDPI", 1920, 1080, true),
        ("2560 × 1440 HiDPI", 2560, 1440, true),
        ("1512 × 982 HiDPI", 1512, 982, true),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Virtual Displays").font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(presets, id: \.0) { p in
                        Button(p.0) {
                            mgr.createVirtualDisplay(name: "Virtual \(p.0)", width: p.1, height: p.2, hiDPI: p.3)
                        }
                    }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            let virtuals = mgr.displays.filter { $0.isVirtual }
            if virtuals.isEmpty {
                Text("Create dummy screens for screen sharing, headless use, or extra workspace.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(virtuals) { v in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "rectangle.dashed").foregroundStyle(.secondary)
                        Text(v.name).lineLimit(1)
                        Spacer()
                        if mgr.virtualDisplays[v.id] != nil {
                            Button { mgr.removeVirtualDisplay(v.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Remove virtual display")
                        }
                    }
                    if v.mirrorOf == nil, let c = v.current {
                        Menu("\(c.width)×\(c.height)\(c.hiDPI ? " HiDPI" : "")") {
                            ForEach(v.resolutions) { m in Button(m.resolutionLabel) { mgr.setMode(v.id, m) } }
                        }
                        .controlSize(.small).fixedSize()
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
        .padding(.top, 4)
    }
}

// MARK: - Footer

struct FooterView: View {
    @EnvironmentObject var mgr: DisplayManager
    @Binding var reconnectOnQuit: Bool
    @Binding var launchAtLogin: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                do { try LaunchAtLogin.set(on); launchAtLogin = on }
                catch { mgr.lastError = "Launch at login failed: \(error.localizedDescription)" }
            }))
            Toggle("Reconnect displays when quitting", isOn: $reconnectOnQuit)
            Text("⌃⌥⌘R reconnect all · ⌃⌥⌘↑/↓ brightness under pointer\n⌃⌥⌘6 tile Safari in sixths under pointer")
                .font(.caption2).foregroundStyle(.tertiary)
            HStack {
                Button("Reconnect All") { mgr.reconnectAll() }
                    .disabled(mgr.disconnected.isEmpty)
                Button("Reset Colors") { mgr.resetColors() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .toggleStyle(.checkbox)
        .font(.callout)
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
