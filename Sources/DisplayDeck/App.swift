import SwiftUI
import AppKit
import Carbon
import ServiceManagement

@main
struct DisplayDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var manager = DisplayManager.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(manager)
        } label: {
            Image(systemName: manager.displays.contains { !$0.isConnected } ? "display.trianglebadge.exclamationmark" : "display.2")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--probe") { Diagnostics.run(); exit(0) }
        UserDefaults.standard.register(defaults: ["reconnectOnQuit": true])
        let mods = controlKey | optionKey | cmdKey
        // ⌃⌥⌘R — panic button: reconnect every display and restore colors.
        HotKeys.register(keyCode: kVK_ANSI_R, modifiers: mods) {
            Task { @MainActor in
                DisplayManager.shared.reconnectAll()
                DisplayManager.shared.resetColors()
            }
        }
        // ⌃⌥⌘6 — tile Safari into sixths on the display under the pointer.
        HotKeys.register(keyCode: kVK_ANSI_6, modifiers: mods) {
            Task { @MainActor in SafariTiler.tile() }
        }
        // ⌃⌥⌘↑ / ↓ — brightness of the display under the pointer.
        HotKeys.register(keyCode: kVK_UpArrow, modifiers: mods) {
            Task { @MainActor in DisplayManager.shared.adjustBrightnessUnderCursor(by: 0.0625) }
        }
        HotKeys.register(keyCode: kVK_DownArrow, modifiers: mods) {
            Task { @MainActor in DisplayManager.shared.adjustBrightnessUnderCursor(by: -0.0625) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            DisplayManager.shared.prepareForQuit(reconnect: UserDefaults.standard.bool(forKey: "reconnectOnQuit"))
        }
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

enum Diagnostics {
    @MainActor static func run() {
        let mgr = DisplayManager.shared
        for d in mgr.displays {
            print("[\(d.id)] \(d.name) builtin=\(d.isBuiltin) main=\(d.isMain) mirrorOf=\(String(describing: d.mirrorOf)) rotate=\(d.canRotate)")
            print("   current: \(d.current?.resolutionLabel ?? "-") @ \(d.current?.refreshLabel ?? "-"); \(d.resolutions.count) resolutions, \(d.refreshOptions.count) refresh options")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(2.5)) // let async DDC probes finish
        for d in mgr.displays {
            print("[\(d.id)] brightness backend=\(mgr.backends[d.id]?.rawValue ?? "?") value=\(mgr.brightness[d.id].map { String(format: "%.2f", $0) } ?? "-") contrast=\(mgr.contrast[d.id].map { String(format: "%.2f", $0) } ?? "-") volume=\(mgr.volume[d.id].map { String(format: "%.2f", $0) } ?? "-")")
        }
    }
}
