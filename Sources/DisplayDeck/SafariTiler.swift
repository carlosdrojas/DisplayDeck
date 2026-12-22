import AppKit

/// Tiles Safari into sixths (3 over 3) on the display under the pointer.
@MainActor
enum SafariTiler {
    private static var running = false

    static func tile() {
        guard !running else { return }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty else {
            return fail("Safari isn't running.")
        }
        guard let script = Bundle.main.url(forResource: "TileSafari", withExtension: "applescript") else {
            return fail("The Safari tiling script is missing from the app.")
        }
        let pointer = NSEvent.mouseLocation
        guard let primary = NSScreen.screens.first,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main else { return }
        // AppKit's origin is bottom-left; Safari's window bounds use top-left of the primary display.
        let f = screen.visibleFrame, h = primary.frame.maxY
        let full = screen.frame
        let edges = [f.minX, h - f.maxY, f.maxX, h - f.minY, full.minX, h - full.maxY, full.maxX, h - full.minY]
            .map { String(Int($0.rounded())) }

        let process = Process()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [script.path] + edges
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        process.terminationHandler = { p in
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let status = p.terminationStatus
            DispatchQueue.main.async {
                running = false
                if status == 0 { DisplayManager.shared.lastError = nil }
                else if text.contains("-1743") {
                    fail("Allow DisplayDeck to control Safari in System Settings → Privacy & Security → Automation.")
                } else {
                    fail("Couldn't tile Safari: " + (text.components(separatedBy: "error: ").last ?? text)
                        .trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        do { running = true; try process.run() }
        catch { running = false; fail("Couldn't tile Safari: \(error.localizedDescription)") }
    }

    private static func fail(_ message: String) {
        NSSound.beep()
        DisplayManager.shared.lastError = message
    }
}
