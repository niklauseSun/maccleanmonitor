import SwiftUI

struct HistoryView: View {
    @StateObject private var viewModel = HistoryViewModel()
    @State private var selectedTab: HistoryTab = .clean

    enum HistoryTab: String, Hashable, CaseIterable {
        case clean = "Cleaning"
        case uninstall = "Uninstall"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Picker("History type", selection: $selectedTab) {
                ForEach(HistoryTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            content
        }
        .padding(.vertical)
        .task { await viewModel.reload() }
    }

    private var header: some View {
        HStack {
            Text("History").font(.largeTitle.bold())
            Spacer()
            Button {
                Task { await viewModel.reload() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isLoading)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var content: some View {
        if let error = viewModel.errorMessage {
            ContentBox(systemImage: "exclamationmark.triangle.fill", color: .orange,
                       title: "Couldn't load history", message: error)
        } else if viewModel.isLoading {
            ProgressView("Loading history…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch selectedTab {
            case .clean:
                if viewModel.cleanRecords.isEmpty { empty(for: .clean) }
                else { cleanList }
            case .uninstall:
                if viewModel.uninstallRecords.isEmpty { empty(for: .uninstall) }
                else { uninstallList }
            }
        }
    }

    @ViewBuilder
    private func empty(for tab: HistoryTab) -> some View {
        let message: String = {
            switch tab {
            case .clean:     return "No cleaning runs recorded yet."
            case .uninstall: return "No uninstall runs recorded yet."
            }
        }()
        ContentBox(systemImage: "clock.arrow.circlepath", color: .secondary,
                   title: "No history", message: message)
    }

    private var cleanList: some View {
        List(viewModel.cleanRecords) { record in
            CleanRecordRow(record: record)
        }
        .listStyle(.inset)
    }

    private var uninstallList: some View {
        List(viewModel.uninstallRecords) { record in
            UninstallRecordRow(record: record)
        }
        .listStyle(.inset)
    }
}

// MARK: - Rows

private struct CleanRecordRow: View {
    let record: CleanHistoryRecord
    @State private var failuresExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.executedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.headline)
                Spacer()
                Text(HistoryFormatters.bytes(record.reclaimedBytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(record.failureCount > 0 ? Color.orange : Color.secondary)
            }
            HStack(spacing: 12) {
                Label("\(record.successCount) succeeded", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                if record.failureCount > 0 {
                    Label("\(record.failureCount) failed", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
                Spacer()
                Text(String(format: "%.2fs", record.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !record.failures.isEmpty {
                DisclosureGroup(isExpanded: $failuresExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(record.failures) { failure in
                            FailureRow(path: failure.path, reason: failure.reason, type: nil)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Show \(record.failures.count) failed item\(record.failures.count == 1 ? "" : "s")")
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct UninstallRecordRow: View {
    let record: UninstallHistoryRecord
    @State private var failuresExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.appName).font(.headline)
                if record.bundleRemoved {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .help("App bundle removed")
                }
                Spacer()
                Text(record.executedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let bid = record.appBundleIdentifier {
                Text(bid)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 12) {
                Label("\(record.successCount) succeeded", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                if record.failureCount > 0 {
                    Label("\(record.failureCount) failed", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
                Spacer()
                Text(HistoryFormatters.bytes(record.reclaimedBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !record.failures.isEmpty {
                DisclosureGroup(isExpanded: $failuresExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(record.failures) { failure in
                            FailureRow(path: failure.path, reason: failure.reason, type: failure.type)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Show \(record.failures.count) failed item\(record.failures.count == 1 ? "" : "s")")
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct FailureRow: View {
    let path: String
    let reason: String
    let type: UninstallItemType?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .imageScale(.small)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let type {
                        Text("[\(typeLabel(type))]")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func typeLabel(_ t: UninstallItemType) -> String {
        switch t {
        case .appBundle:          return "App"
        case .applicationSupport: return "App Support"
        case .cache:              return "Cache"
        case .preference:         return "Pref"
        case .log:                return "Log"
        case .savedState:         return "Saved State"
        case .container:          return "Container"
        case .groupContainer:     return "Group Container"
        case .httpStorage:        return "HTTP Storage"
        case .webKit:             return "WebKit"
        case .unknownLeftover:    return "Unknown"
        }
    }
}

// MARK: - Helpers

private struct ContentBox: View {
    let systemImage: String
    let color: Color
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.largeTitle).foregroundStyle(color)
            Text(title).font(.headline)
            Text(message)
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

private enum HistoryFormatters {
    static let bytesFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .file
        return f
    }()

    static func bytes(_ size: Int64) -> String {
        bytesFormatter.string(fromByteCount: size)
    }
}

#Preview {
    HistoryView().frame(width: 700, height: 600)
}
