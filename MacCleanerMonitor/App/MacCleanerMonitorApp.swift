import SwiftUI

@main
struct MacCleanerMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("menuBarEnabled") private var menuBarEnabled: Bool = true

    // Singleton observed by both MonitorView and the menu bar. We `@StateObject`
    // it here only so SwiftUI registers a dependency at the App scope; the
    // actual storage is `MonitorCoordinator.shared`.
    @StateObject private var monitor = MonitorCoordinator.shared

    var body: some Scene {
        WindowGroup(id: "main") {
            DashboardView()
                .frame(minWidth: 900, minHeight: 600)
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra(isInserted: $menuBarEnabled) {
            MenuBarContent(coordinator: monitor)
        } label: {
            MenuBarLabel(coordinator: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}
