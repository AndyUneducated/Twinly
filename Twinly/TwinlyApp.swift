import SwiftUI

@main
struct TwinlyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Twinly", systemImage: "square.on.square") {
            MenuView()
                .environment(appDelegate.model)
        }
        .menuBarExtraStyle(.window)

        Window(WindowID.addTitle, id: WindowID.add) {
            AddTwinView()
                .environment(appDelegate.model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

enum WindowID {
    static let add = "add"
    static let addTitle = "Add a Twin"
}
