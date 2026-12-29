import AppKit
import SwiftUI
import TwinlyCore

/// `Twinly --preview` shows the menu panel and the Add window as ordinary windows.
/// Used to check the UI from scripts and to take README screenshots, which a menu bar panel makes awkward.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = TwinlyModel()
    private var previewWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--preview") else { return }
        let menu = window(title: "Twinly Menu", content: MenuView().environment(model), origin: NSPoint(x: 120, y: 260))
        let add = window(title: "Add a Twin", content: AddTwinView().environment(model), origin: NSPoint(x: 480, y: 120))
        previewWindows = [menu, add]
        WindowPresenter.activateApp()
    }

    /// Quitting in the middle of a build or a rename would leave a twin's app half made, so Twinly
    /// finishes that first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isWorking else { return .terminateNow }
        Task {
            await model.waitUntilIdle()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func window(title: String, content: some View, origin: NSPoint) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.setFrameOrigin(origin)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        return window
    }
}
