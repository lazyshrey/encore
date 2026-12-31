import SwiftUI

@main
struct EncoreApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Encore", id: "main") {
            MainWindow()
                .environment(delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 980, height: 588)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, page in
                    Button(page.title) { delegate.model.page = page }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
        }

        MenuBarExtra {
            MenuPanel()
                .environment(delegate.model)
        } label: {
            Image(nsImage: Icon.image("menubar", size: 18))
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.start()
        model.launch()
        #if DEBUG
        Snapshot.runIfAsked(model)
        SelfTest.runIfAsked(model)
        StageCheck.runIfAsked(finish: model.finish)
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The earbuds go back to macOS before the app exits, but quitting never hangs on it
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isQuitting else { return .terminateLater }
        isQuitting = true
        var replied = false
        let reply: @MainActor @Sendable () -> Void = {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        // Giving the earbuds back takes some seconds; the app looks closed meanwhile
        sender.hide(nil)
        DispatchQueue.main.async { self.model.quit(then: reply) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 22, execute: reply)
        return .terminateLater
    }
}
