import SwiftUI

struct MonitorView: View {
    // The coordinator is a singleton; @ObservedObject hooks into its
    // objectWillChange publisher so view re-renders on each new sample.
    @ObservedObject private var coordinator = MonitorCoordinator.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                cpuSection
                memorySection
                networkSection
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            // Refcount-based: first subscriber kicks off sampling; this view
            // disappearing decrements the count and lets the loop stop iff
            // no other view (e.g. menu bar label) is also subscribed.
            await coordinator.subscribeWhileVisible()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Monitor").font(.largeTitle.bold())
            Text("Live CPU, memory, and network")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var cpuSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CPU").font(.title2.bold())
            if let usage = coordinator.cpu {
                CPUCard(usage: usage)
            } else {
                PendingCard(message: "Sampling CPU…")
            }
        }
    }

    @ViewBuilder
    private var memorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Memory").font(.title2.bold())
            if let usage = coordinator.memory {
                MemoryCard(usage: usage)
            } else {
                PendingCard(message: "Sampling memory…")
            }
        }
    }

    @ViewBuilder
    private var networkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Network").font(.title2.bold())
            if let usage = coordinator.network {
                NetworkCard(usage: usage)
            } else {
                PendingCard(message: "Sampling network…")
            }
        }
    }
}

private struct CPUCard: View {
    let usage: CPUUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Total", systemImage: "cpu")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(percent(usage.totalUsage))
                    .font(.title.monospacedDigit().bold())
                    .foregroundStyle(color(for: usage.totalUsage))
            }
            ProgressView(value: usage.totalUsage)
                .tint(color(for: usage.totalUsage))

            if !usage.perCoreUsage.isEmpty {
                Divider()
                Text("Per Core")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110), spacing: 10)],
                    spacing: 8
                ) {
                    ForEach(usage.perCoreUsage.indices, id: \.self) { idx in
                        let fraction = usage.perCoreUsage[idx]
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("#\(idx)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(percent(fraction))
                                    .font(.caption2.monospacedDigit())
                            }
                            ProgressView(value: fraction)
                                .tint(color(for: fraction))
                        }
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func color(for value: Double) -> Color {
        switch value {
        case ..<0.5:  return .accentColor
        case ..<0.85: return .orange
        default:      return .red
        }
    }
}

private struct MemoryCard: View {
    let usage: MemoryUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("RAM", systemImage: "memorychip")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                PressureBadge(pressure: usage.pressure)
                Text(percentString)
                    .font(.title.monospacedDigit().bold())
                    .foregroundStyle(color)
            }
            ProgressView(value: usage.usedFraction).tint(color)

            HStack(spacing: 18) {
                MetricCell(label: "Total",      value: format(usage.totalBytes))
                MetricCell(label: "Used",       value: format(usage.usedBytes))
                MetricCell(label: "Active",     value: format(usage.activeBytes))
                MetricCell(label: "Wired",      value: format(usage.wiredBytes))
                MetricCell(label: "Compressed", value: format(usage.compressedBytes))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var percentString: String {
        "\(Int((usage.usedFraction * 100).rounded()))%"
    }

    private var color: Color {
        switch usage.pressure {
        case .normal:   return .accentColor
        case .warning:  return .orange
        case .critical: return .red
        }
    }

    private func format(_ bytes: UInt64) -> String {
        Self.byteFormatter.string(fromByteCount: Int64(clamping: bytes))
    }

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB, .useTB]
        f.countStyle = .memory
        return f
    }()
}

private struct PressureBadge: View {
    let pressure: MemoryPressure

    var body: some View {
        Text(label)
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(badgeColor, in: Capsule())
    }

    private var label: String {
        switch pressure {
        case .normal:   return "OK"
        case .warning:  return "Warning"
        case .critical: return "Critical"
        }
    }

    private var badgeColor: Color {
        switch pressure {
        case .normal:   return .green
        case .warning:  return .orange
        case .critical: return .red
        }
    }
}

private struct MetricCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PendingCard: View {
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(message).foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct NetworkCard: View {
    let usage: NetworkUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Total", systemImage: "network")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                PathBadge(status: usage.pathStatus, isExpensive: usage.isExpensive)
            }

            HStack(spacing: 24) {
                RateCell(label: "Download",
                         icon: "arrow.down.circle.fill",
                         bytesPerSec: usage.totalBytesInPerSec,
                         color: .blue)
                RateCell(label: "Upload",
                         icon: "arrow.up.circle.fill",
                         bytesPerSec: usage.totalBytesOutPerSec,
                         color: .green)
            }

            if !usage.interfaces.isEmpty {
                Divider()
                Text("Per Interface")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    ForEach(usage.interfaces) { iface in
                        InterfaceRow(iface: iface)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct RateCell: View {
    let label: String
    let icon: String
    let bytesPerSec: UInt64
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(color)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Text(MonitorFormatters.rate(bytesPerSec))
                .font(.title2.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InterfaceRow: View {
    let iface: InterfaceTraffic

    var body: some View {
        HStack(spacing: 8) {
            Text(iface.name)
                .font(.caption.monospaced())
                .frame(width: 72, alignment: .leading)
            Text(kindLabel(iface.kind))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Spacer()
            Image(systemName: "arrow.down")
                .font(.caption2)
                .foregroundStyle(.blue)
            Text(MonitorFormatters.rate(iface.bytesInPerSec))
                .font(.caption.monospacedDigit())
                .frame(width: 88, alignment: .trailing)
            Image(systemName: "arrow.up")
                .font(.caption2)
                .foregroundStyle(.green)
            Text(MonitorFormatters.rate(iface.bytesOutPerSec))
                .font(.caption.monospacedDigit())
                .frame(width: 88, alignment: .trailing)
        }
    }

    private func kindLabel(_ kind: InterfaceKind) -> String {
        switch kind {
        case .wifi:     return "Wi-Fi"
        case .ethernet: return "Ethernet"
        case .cellular: return "Cellular"
        case .loopback: return "Loopback"
        case .other:    return "Other"
        }
    }
}

private struct PathBadge: View {
    let status: NetworkPathStatus
    let isExpensive: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(label)
        }
        .font(.caption.bold())
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.15), in: Capsule())
    }

    private var icon: String {
        switch status {
        case .satisfied:          return isExpensive ? "wifi.exclamationmark" : "wifi"
        case .unsatisfied:        return "wifi.slash"
        case .requiresConnection: return "wifi.exclamationmark"
        case .unknown:            return "questionmark.circle"
        }
    }

    private var label: String {
        switch status {
        case .satisfied:          return isExpensive ? "Expensive" : "Online"
        case .unsatisfied:        return "Offline"
        case .requiresConnection: return "Needs Connection"
        case .unknown:            return "Unknown"
        }
    }

    private var color: Color {
        switch status {
        case .satisfied:          return isExpensive ? .orange : .green
        case .unsatisfied:        return .red
        case .requiresConnection: return .orange
        case .unknown:            return .gray
        }
    }
}

private enum MonitorFormatters {
    static let rateFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .binary
        return f
    }()

    static func rate(_ bytesPerSec: UInt64) -> String {
        rateFormatter.string(fromByteCount: Int64(clamping: bytesPerSec)) + "/s"
    }
}

#Preview {
    MonitorView().frame(width: 800, height: 600)
}
