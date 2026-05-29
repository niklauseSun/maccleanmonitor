import SwiftUI
import AppKit

struct AppListView: View {
    @ObservedObject var viewModel: UninstallerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            content
        }
        .searchable(text: $viewModel.searchText, prompt: "Search by name or bundle ID")
    }

    private var toolbar: some View {
        HStack {
            Text("\(viewModel.displayedApps.count) of \(viewModel.apps.count) apps")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Picker("Sort by", selection: $viewModel.sortOrder) {
                ForEach(UninstallerViewModel.SortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 200)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            loadingState
        case .loaded:
            if viewModel.displayedApps.isEmpty {
                emptyState
            } else {
                appList
            }
        case .failed(let message):
            failedState(message: message)
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Scanning Applications…").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No apps found").font(.headline)
            Text(viewModel.searchText.isEmpty
                 ? "No installed apps were scanned."
                 : "No apps match \"\(viewModel.searchText)\".")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func failedState(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle).foregroundStyle(.orange)
            Text("Couldn't scan applications").font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var appList: some View {
        List(viewModel.displayedApps) { app in
            if app.canUninstall {
                NavigationLink(value: app) {
                    AppListRow(app: app)
                }
            } else {
                AppListRow(app: app)
                    .opacity(0.55)
            }
        }
        .listStyle(.inset)
    }
}

private struct AppListRow: View {
    let app: InstalledApp

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .file
        return f
    }()

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name).font(.headline)
                    if app.isSystemApp {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.orange)
                            .help("System app — cannot be uninstalled")
                    }
                }
                if let bid = app.bundleIdentifier {
                    Text(bid)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(Self.byteFormatter.string(fromByteCount: app.size))
                    .font(.callout.monospacedDigit())
                if let ver = app.version {
                    Text("v\(ver)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
