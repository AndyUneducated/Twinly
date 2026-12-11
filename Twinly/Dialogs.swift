import AppKit
import TwinlyCore

/// Small modal prompts. AppKit alerts work from a menu bar panel where SwiftUI sheets can't be presented.
@MainActor
enum Dialogs {
    static func askForName(current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Rename “\(current)”"
        alert.informativeText = "The new name is used in the menu, the Dock and Spotlight."
        let field = NSTextField(string: current)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard present(alert) == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Runs an alert as the active app, so it takes keyboard input (Return, Escape, typing).
    ///
    /// These alerts are opened from a menu action, while the menu is still tracking; an activation request made
    /// then is ignored. Activating again once the alert's modal loop is running fixes that.
    private static func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        WindowPresenter.activateApp()
        defer { WindowPresenter.returnToMenuBarIfIdle() }
        let window = alert.window
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated {
                WindowPresenter.becomeRegular()
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
        return alert.runModal()
    }

    /// Returns `nil` when cancelled, otherwise whether to remove the twin's data too.
    static func confirmDelete(_ twin: Twin) -> Bool? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(twin.name)”?"
        alert.informativeText = "This removes the twin from Twinly. The original app is not touched."
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Also move its data (accounts, settings) to the Bin"
        alert.suppressionButton?.state = .on
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard present(alert) == .alertFirstButtonReturn else { return nil }
        return alert.suppressionButton?.state == .on
    }
}
