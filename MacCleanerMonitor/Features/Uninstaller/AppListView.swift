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
        // Block all interaction while the executor is running so the user
        // can't fire a second uninstall mid-trash.
        .disabled(viewModel.isExecuting)
        .overlay {
            if viewModel.isExecuting {
                executingOverlay
            }
        }
        // Preview sheet: appears when LeftoverScanner + PlanBuilder finish.
        // Inner NavigationStack gives UninstallPreviewView its own toolbar
        // (navigationTitle "Confirm Uninstall") without nesting into the
        // outer Dashboard stack.
        .sheet(item: $viewModel.pendingPlan) { plan in
            NavigationStack {
                UninstallPreviewView(
                    plan: plan,
                    onConfirm: { confirmed in viewModel.confirm(confirmed) },
                    onCancel:  { viewModel.cancelPendingPlan() }
                )
            }
            .frame(minWidth: 760, minHeight: 700)
        }
        // Result alert: shown after the executor finishes.
        .alert(
            resultAlertTitle,
            isPresented: Binding(
                get: { viewModel.lastSummary != nil },
                set: { if !$0 { viewModel.lastSummary = nil } }
            ),
            presenting: viewModel.lastSummary
        ) { _ in
            Button("OK") { viewModel.lastSummary = nil }
        } message: { summary in
            Text(resultAlertMessage(for: summary))
        }
        // Prepare-error alert: leftover scan blew up. Distinct from the
        // result alert so the user can retry.
        .alert(
            "Couldn't prepare uninstall",
            isPresented: Binding(
                get: { viewModel.prepareError != nil },
                set: { if !$0 { viewModel.prepareError = nil } }
            ),
            presenting: viewModel.prepareError
        ) { _ in
            Button("OK") { viewModel.prepareError = nil }
        } message: { msg in
            Text(msg)
        }
        // Cache-clear confirmation alert. Simpler than the full Uninstall
        // preview — cache items are inherently `.safe` and always
        // `defaultSelected`, so per-item review is overkill.
        .alert(
            "Clear cache",
            isPresented: Binding(
                get: { viewModel.pendingCacheClear != nil },
                set: { if !$0 { viewModel.pendingCacheClear = nil } }
            ),
            presenting: viewModel.pendingCacheClear
        ) { pending in
            Button("Cancel", role: .cancel) { viewModel.cancelClearCache() }
            Button("Move to Trash") { viewModel.confirmClearCache(pending) }
        } message: { pending in
            Text("Move \(pending.itemCount) cache item(s) — about \(Self.byteFormatter.string(fromByteCount: pending.totalSize)) — for \(pending.app.name) to the Trash. You can restore them from there.")
        }
    }

    // MARK: - Overlay + alert helpers

    private var executingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Moving items to Trash…")
                .font(.headline)
            Text("Please don't quit the app until this finishes.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15))
    }

    private var resultAlertTitle: String {
        guard let s = viewModel.lastSummary else { return "Done" }
        let noun = s.kind == .cacheClear ? "Clear cache" : "Uninstall"
        if s.failureCount == 0 {
            return "\(noun) complete"
        } else if s.successCount == 0 {
            return "\(noun) failed"
        } else {
            return "\(noun) finished with errors"
        }
    }

    private func resultAlertMessage(for s: UninstallerViewModel.UninstallSummary) -> String {
        let bytes = Self.byteFormatter.string(fromByteCount: s.reclaimedBytes)
        let action = s.kind == .cacheClear ? "Cleared" : ""
        var lines: [String] = []
        if s.kind == .cacheClear {
            lines.append("\(action) \(s.successCount) cache item(s) for \(s.appName), \(s.failureCount) failed.")
        } else {
            lines.append("\(s.appName): \(s.successCount) item(s) moved to Trash, \(s.failureCount) failed.")
        }
        if s.reclaimedBytes > 0 {
            lines.append("Reclaimed about \(bytes).")
        }
        if let reason = s.firstFailureReason {
            lines.append("First failure: \(reason)")
        }
        return lines.joined(separator: "\n")
    }

    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .file
        return f
    }()

    private var toolbar: some View {
        HStack(spacing: 10) {
            countLabel
            if viewModel.isCalculatingSizes {
                ProgressView()
                    .controlSize(.small)
                Text("Calculating sizes…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let app = viewModel.preparingApp {
                ProgressView()
                    .controlSize(.small)
                Text("Analyzing \(app.name) leftovers…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Sort by", selection: $viewModel.sortOrder) {
                ForEach(UninstallerViewModel.SortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 200)
            .disabled(viewModel.isCalculatingSizes)
            .help(viewModel.isCalculatingSizes
                  ? "Sort is locked to Name while bundle sizes are still being computed."
                  : "")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var countLabel: some View {
        let displayed = viewModel.displayedApps.count
        let hidden = viewModel.hiddenSystemAppCount
        HStack(spacing: 4) {
            Text("\(displayed) app\(displayed == 1 ? "" : "s")")
                .font(.callout)
                .foregroundStyle(.secondary)
            if hidden > 0 {
                Text("(\(hidden) built-in hidden)")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .help("Built-in / Apple apps are hidden. They live under /System/Applications and aren't user-managed.")
            }
        }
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
        // Row layout (left → right):
        //   - whole-row link → AppDetail (flexible width)
        //   - "Clear cache" button (only when cache size known and > 0)
        //   - "Uninstall" button (only for non-system apps)
        //
        // Both buttons are Buttons (NOT NavigationLinks): they trigger
        // ViewModel state changes (alerts / sheets), not navigation.
        List(viewModel.displayedApps) { app in
            HStack(spacing: 8) {
                NavigationLink(value: app) {
                    AppListRow(app: app, cacheSize: viewModel.cacheSize(for: app))
                        .opacity(app.canUninstall ? 1.0 : 0.55)
                }
                .buttonStyle(.plain)

                if let cs = viewModel.cacheSize(for: app), cs > 0 {
                    Button {
                        viewModel.clearCache(for: app)
                    } label: {
                        Label("Clear cache", systemImage: "xmark.bin")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(viewModel.preparingApp != nil)
                    .help("Move ~/Library/Caches/\(app.bundleIdentifier ?? app.name) to the Trash")
                }

                if app.canUninstall {
                    Button {
                        viewModel.beginUninstall(for: app)
                    } label: {
                        Label("Uninstall", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(viewModel.preparingApp != nil)
                }
            }
        }
        .listStyle(.inset)
    }
}

private struct AppListRow: View {
    let app: InstalledApp
    let cacheSize: Int64?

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
                // app.size == 0 means the parallel sizing pass hasn't reached
                // this bundle yet. Show a placeholder instead of "Zero KB".
                if app.size > 0 {
                    Text(Self.byteFormatter.string(fromByteCount: app.size))
                        .font(.callout.monospacedDigit())
                } else {
                    Text("—")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                // Cache size sub-line: shown only when computed AND > 0. If
                // 0 (computed, no cache) or nil (not computed yet), skip the
                // row so we don't waste vertical space.
                if let cs = cacheSize, cs > 0 {
                    Text("\(Self.byteFormatter.string(fromByteCount: cs)) cache")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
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
