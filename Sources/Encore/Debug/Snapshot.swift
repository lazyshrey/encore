#if DEBUG
import AppKit
import SwiftUI

/// `--snapshot <file>` saves the app's own window a few seconds after launch, then quits: for checking the interface from scripts
@MainActor
enum Snapshot {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func runIfAsked(_ model: AppModel) {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--close-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { NSApp.windows.first { $0.frame.width > 600 }?.close() }
        }
        guard let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count else { return }
        let path = arguments[index + 1]
        NSApp.activate(ignoringOtherApps: true)
        if arguments.contains("--daylight") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.buds.setNoise(.transparency) } }
        if let index = arguments.firstIndex(of: "--open"), index + 1 < arguments.count, let page = Page(rawValue: arguments[index + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { model.page = page }
        }
        let wantsPanel = arguments.contains("--panel")
        if wantsPanel {
            let window = NSWindow(contentViewController: NSHostingController(rootView: MenuPanel().environment(model)))
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
        let delay = arguments.firstIndex(of: "--after").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            save(to: path, panel: wantsPanel)
            // Not exit(): earbuds that stream have to go back to macOS first
            RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
    }

    static func save(to path: String, panel: Bool = false) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && (panel ? 200...600 : 601...9999).contains($0.frame.width) }) else {
            return print("snapshot: no window in", NSApp.windows.map { "\($0.identifier?.rawValue ?? "?") \($0.frame) \($0.isVisible)" })
        }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("snapshot: no image") }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
#endif
