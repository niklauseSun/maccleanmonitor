import SwiftUI

struct SettingsView: View {
    @AppStorage("menuBarEnabled") private var menuBarEnabled: Bool = true

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
        }
        .frame(width: 460, height: 260)
    }

    private var generalTab: some View {
        Form {
            Section("Menu Bar") {
                Toggle("Show in menu bar", isOn: $menuBarEnabled)
                Text("Shows compact CPU, memory, and disk usage at a glance. Refreshes every 2 seconds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

#Preview {
    SettingsView()
}
