import SwiftUI
import AppKit
import Combine

/// Menu bar label and content for the `MenuBarExtra` Scene. Both views read
/// from the single `MonitorCoordinator.shared` — when the menu bar is enabled,
/// `MenuBarLabel.task` increments the coordinator's subscriber count and the
/// shared sampling loop runs. When the user disables menu bar in Settings,
/// `MenuBarExtra` removes the label, `.task` cancels, the count drops, and the
/// loop stops (if no other views — like an open `MonitorView` — are also
/// subscribed).
///
/// There is no longer a separate `MenuBarMonitorViewModel`: the coordinator IS
/// the model. Removing the indirection eliminated two bugs (independent
/// `CPUService` actors disagreeing on ticks; `NWPathMonitor` leak per VM
/// init).
struct MenuBarLabel: View {
    @ObservedObject var coordinator: MonitorCoordinator

    var body: some View {
        Text(displayText)
            .task {
                await coordinator.subscribeWhileVisible()
            }
    }

    var displayText: String {
        let parts: [String?] = [
            coordinator.cpu.map    { "C\(Self.percent($0.totalUsage))" },
            coordinator.memory.map { "M\(Self.percent($0.usedFraction))" },
            coordinator.disk.map   { "D\(Self.percent($0.usedFraction))" },
        ]
        let compact = parts.compactMap { $0 }
        return compact.isEmpty ? "···" : compact.joined(separator: " ")
    }

    static func percent(_ f: Double) -> String {
        "\(Int((f * 100).rounded()))%"
    }
}

struct MenuBarContent: View {
    @ObservedObject var coordinator: MonitorCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MacCleanerMonitor")
                .font(.headline)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                metricRow(label: "CPU",    percent: coordinator.cpu?.totalUsage)
                metricRow(label: "Memory", percent: coordinator.memory?.usedFraction)
                metricRow(label: "Disk",   percent: coordinator.disk?.usedFraction)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Label("Open MacCleanerMonitor", systemImage: "macwindow")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)

                Button(role: .destructive) {
                    NSApp.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("q")
            }
        }
        .padding(12)
        .frame(width: 260)
    }

    private func metricRow(label: String, percent: Double?) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)

            if let percent {
                ProgressView(value: percent)
                    .tint(color(for: percent))
                Text("\(Int((percent * 100).rounded()))%")
                    .font(.callout.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
            } else {
                ProgressView()
                    .controlSize(.small)
                Text("—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    private func color(for percent: Double) -> Color {
        switch percent {
        case ..<0.75: return .accentColor
        case ..<0.9:  return .orange
        default:      return .red
        }
    }
}
