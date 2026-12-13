import AppKit
import TwinlyCore

/// Small modal prompts. AppKit alerts work from a menu bar panel where SwiftUI sheets can't be presented.
@MainActor
enum Dialogs {
    /// Asks for a new name. `problem` says why a name can't be used; the dialog then asks again,
    /// so the user fixes it on the spot instead of finding an error in the menu later.
    static func askForName(current: String, problem: (String) -> String?) -> String? {
        var proposed = current
        var hint = "The new name is used in the menu, the Dock and Spotlight."
        while true {
            guard let name = askForName(title: "Rename “\(current)”", hint: hint, text: proposed) else { return nil }
            if name == current { return nil }
            guard let issue = problem(name) else { return name }
            proposed = name
            hint = issue
        }
    }

    private static func askForName(title: String, hint: String, text: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = hint
        let field = NSTextField(string: text)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard present(alert) == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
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
