import SwiftUI
import AppKit

struct UninstallerView: View {
    @StateObject private var viewModel = UninstallerViewModel()

    var body: some View {
        // Intentionally NOT wrapped in NavigationStack — this view is pushed
        // onto Dashboard's NavigationStack, and a nested stack on macOS swallows
        // the outer push (the inner one takes over the toolbar/back navigation,
        // so the user clicks "Applications" and the page never appears). The
        // `.navigationDestination` below binds to Dashboard's outer stack and
        // handles AppList → AppDetail drill from there.
        AppListView(viewModel: viewModel)
            .navigationTitle("Applications")
            .navigationDestination(for: InstalledApp.self) { app in
                AppDetailView(app: app)
            }
            .task { await viewModel.load() }
    }
}

private struct AppDetailView: View {
    let app: InstalledApp

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .file
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                metadataCard
                if !app.canUninstall {
                    systemAppBanner
                }
                placeholderCard
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(app.name)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title.bold())
                if let ver = app.version {
                    Text("Version \(ver)").foregroundStyle(.secondary)
                }
                if let bid = app.bundleIdentifier {
                    Text(bid)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer()
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            DetailRow(label: "Path", value: app.appURL.path)
            DetailRow(label: "Size", value: Self.byteFormatter.string(fromByteCount: app.size))
            if let exe = app.executableName {
                DetailRow(label: "Executable", value: exe)
            }
            DetailRow(label: "Type", value: app.isSystemApp ? "System app" : "Third-party app")
            DetailRow(label: "Can uninstall", value: app.canUninstall ? "Yes" : "No (protected)")
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var systemAppBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.orange)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("System app").font(.headline)
                Text("This app is part of macOS and cannot be uninstalled.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var placeholderCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Leftover scan").font(.headline)
            Text("A future task will scan ~/Library for caches, preferences, application support, containers, and saved state belonging to this app. Per-item review and explicit confirmation will be required before any deletion.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
            Spacer()
        }
    }
}

#Preview {
    // UninstallerView no longer owns a NavigationStack, so the standalone
    // preview needs to provide one (in the running app it's provided by
    // DashboardView's NavigationStack).
    NavigationStack {
        UninstallerView()
    }
    .frame(width: 800, height: 600)
}
