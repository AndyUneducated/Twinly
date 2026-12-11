import AppKit

/// Brings Twinly's windows and dialogs to the front and makes them take keyboard input.
///
/// Twinly normally runs as a menu-bar-only (accessory) app. Since macOS 14, such an app can't make itself the
/// active app while another app is in front: its window shows up, but typing still goes to the other app.
/// So while a window or dialog is open Twinly becomes a regular app (with a Dock icon), and it goes back to
/// menu-bar-only once nothing is open.
@MainActor
enum WindowPresenter {
    private static var observer: NSObjectProtocol?

    static func activateApp() {
        becomeRegular()
        NSApp.activate()
        watchForClosedWindows()
    }

    static func becomeRegular() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    /// Call right after `openWindow(id:)`; SwiftUI creates the window on the next run loop pass.
    static func bringToFront(title: String) {
        activateApp()
        DispatchQueue.main.async {
            for window in NSApp.windows where window.title == title {
                window.makeKeyAndOrderFront(nil)
            }
            NSApp.activate()
        }
    }

    /// Back to menu-bar-only when no ordinary window is visible any more.
    static func returnToMenuBarIfIdle() {
        DispatchQueue.main.async {
            // A running alert counts as open; the menu bar panel closing while it opens must not end it.
            guard NSApp.modalWindow == nil else { return }
            let hasOpenWindow = NSApp.windows.contains { window in
                window.isVisible && !(window is NSPanel) && window.level == .normal && window.styleMask.contains(.titled)
            }
            if !hasOpenWindow, NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private static func watchForClosedWindows() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { returnToMenuBarIfIdle() }
        }
    }
}
