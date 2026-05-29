import SwiftUI

struct DashboardView: View {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded(DiskUsage)
        case failed(String)
    }

    @State private var state: LoadState = .idle
    private let diskService = DiskService()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                diskSection
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await load() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Dashboard")
                    .font(.largeTitle.bold())
                Text("Storage and system overview")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await load() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(state == .loading)
        }
    }

    @ViewBuilder
    private var diskSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Disk Space")
                .font(.title2.bold())
            switch state {
            case .idle, .loading:
                ProgressCard(message: state == .loading ? "Reading disk…" : "Preparing…")
            case .loaded(let usage):
                DiskUsageCard(usage: usage)
            case .failed(let message):
                DiskUsageErrorCard(message: message) {
                    Task { await load() }
                }
            }
        }
    }

    private func load() async {
        state = .loading
        do {
            let usage = try diskService.bootVolume()
            state = .loaded(usage)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

private struct ProgressCard: View {
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct DiskUsageCard: View {
    let usage: DiskUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: usage.isRemovable ? "externaldrive" : "internaldrive")
                    .imageScale(.large)
                    .foregroundStyle(.secondary)
                Text(usage.volumeName)
                    .font(.title3.bold())
                Spacer()
                Text(percentageString)
                    .font(.title3.monospacedDigit().bold())
                    .foregroundStyle(usageColor)
            }

            ProgressView(value: usage.usedFraction)
                .tint(usageColor)

            HStack(spacing: 20) {
                Stat(label: "Total", value: format(usage.totalBytes))
                Stat(label: "Used", value: format(usage.usedBytes))
                Stat(label: "Available", value: format(usage.availableBytes))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var percentageString: String {
        let pct = (usage.usedFraction * 100).rounded()
        return "\(Int(pct))%"
    }

    private var usageColor: Color {
        switch usage.usedFraction {
        case ..<0.75: return .accentColor
        case ..<0.9:  return .orange
        default:      return .red
        }
    }

    private func format(_ bytes: Int64) -> String {
        Self.byteFormatter.string(fromByteCount: bytes)
    }

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB, .useTB]
        f.countStyle = .file
        return f
    }()
}

private struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.body.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DiskUsageErrorCard: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Couldn't read disk", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry", action: onRetry)
                .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

#Preview {
    DashboardView()
        .frame(width: 700, height: 500)
}
