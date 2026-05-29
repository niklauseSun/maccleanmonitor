import SwiftUI
import AppKit

struct UninstallPreviewView: View {
    let plan: UninstallPlan
    let onConfirm: (UninstallPlan) -> Void
    let onCancel: () -> Void

    @State private var selectedItemIDs: Set<UUID>
    @State private var isRunning: Bool = false

    private let detector = RunningAppDetector()

    init(plan: UninstallPlan,
         onConfirm: @escaping (UninstallPlan) -> Void = { _ in },
         onCancel: @escaping () -> Void = {}) {
        self.plan = plan
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        let initial = Set(plan.items.filter { $0.defaultSelected }.map(\.id))
        _selectedItemIDs = State(initialValue: initial)
    }

    private static let riskOrder: [RiskLevel] = [.safe, .medium, .high, .protected]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                appHeader

                if isRunning {
                    RunningAppBanner(appName: plan.app.name)
                }
                if hasHighRiskSelected {
                    HighRiskBanner(count: selectedItems(where: { $0.riskLevel == .high }).count)
                }
                trashNotice

                if plan.items.isEmpty {
                    emptyState
                } else {
                    itemsByRisk
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .navigationTitle("Confirm Uninstall")
        .onAppear { refreshRunning() }
    }

    // MARK: - Header

    private var appHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: plan.app.appURL.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 6) {
                Text(plan.app.name).font(.title.bold())

                if let bid = plan.app.bundleIdentifier {
                    Text(bid)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Text(plan.app.appURL.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                HStack(spacing: 16) {
                    if let ver = plan.app.version {
                        metadata(label: "Version", value: ver)
                    }
                    metadata(label: "App bundle size",
                             value: UninstallFormatters.bytes(plan.app.size))
                }
            }

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func metadata(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // MARK: - Banners

    private var trashNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .foregroundStyle(Color.accentColor)
                .font(.title3)
            Text("Selected items will be moved to the Trash. You can restore them from there.")
                .font(.callout)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Items

    @ViewBuilder
    private var itemsByRisk: some View {
        ForEach(Self.riskOrder, id: \.self) { level in
            let items = plan.items.filter { $0.riskLevel == level }
            if !items.isEmpty {
                ItemsSection(
                    level: level,
                    items: items,
                    selectedIDs: $selectedItemIDs
                )
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing to remove").font(.headline)
            Text("This app's bundle is protected and no leftovers were found. There is nothing for this plan to do.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                let sel = selectedItems(where: { _ in true })
                Text("\(sel.count) of \(plan.items.count) selected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(UninstallFormatters.bytes(sel.reduce(0) { $0 + $1.size }))
                    .font(.title3.monospacedDigit().bold())
            }
            Spacer()
            Button("Cancel") { onCancel() }
                .keyboardShortcut(.cancelAction)
            confirmButton
        }
        .padding()
        .background(.regularMaterial)
    }

    private var confirmButton: some View {
        let count = selectedItems(where: { _ in true }).count
        return Button {
            onConfirm(filteredPlan)
        } label: {
            Text(count == 1 ? "Move 1 item to Trash" : "Move \(count) items to Trash")
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return)
        .disabled(count == 0)
    }

    // MARK: - State helpers

    private func selectedItems(where predicate: (UninstallItem) -> Bool) -> [UninstallItem] {
        plan.items.filter { selectedItemIDs.contains($0.id) && predicate($0) }
    }

    private var hasHighRiskSelected: Bool {
        !selectedItems(where: { $0.riskLevel == .high }).isEmpty
    }

    private var filteredPlan: UninstallPlan {
        let selected = plan.items.filter { selectedItemIDs.contains($0.id) }
        let highest = selected.map(\.riskLevel).max(by: { Self.severity($0) < Self.severity($1) }) ?? .safe
        return UninstallPlan(
            id: plan.id,
            app: plan.app,
            items: selected,
            totalSize: selected.reduce(0) { $0 + $1.size },
            highestRiskLevel: highest,
            createdAt: plan.createdAt
        )
    }

    private static func severity(_ r: RiskLevel) -> Int {
        switch r {
        case .safe:      return 0
        case .medium:    return 1
        case .high:      return 2
        case .protected: return 3
        }
    }

    private func refreshRunning() {
        isRunning = detector.isRunning(plan.app)
    }
}

// MARK: - Section + Row

private struct ItemsSection: View {
    let level: RiskLevel
    let items: [UninstallItem]
    @Binding var selectedIDs: Set<UUID>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(headerLabel)
                    .font(.headline)
                Text("\(items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                RiskBadge(level: level)
            }

            VStack(spacing: 4) {
                ForEach(items) { item in
                    ItemRow(
                        item: item,
                        isSelected: selectedIDs.contains(item.id),
                        onToggle: { toggle(item) }
                    )
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var headerLabel: String {
        switch level {
        case .safe:      return "Safe to remove"
        case .medium:    return "Medium risk"
        case .high:      return "High risk — review carefully"
        case .protected: return "Protected — cannot be selected"
        }
    }

    private func toggle(_ item: UninstallItem) {
        if item.riskLevel == .protected { return }
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }
}

private struct ItemRow: View {
    let item: UninstallItem
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            checkboxOrLock

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent)
                        .font(.callout)
                        .textSelection(.enabled)
                    Text("[\(typeLabel)]")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(item.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.url.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer()

            Text(UninstallFormatters.bytes(item.size))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .opacity(item.riskLevel == .protected ? 0.55 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.riskLevel != .protected {
                onToggle()
            }
        }
    }

    @ViewBuilder
    private var checkboxOrLock: some View {
        if item.riskLevel == .protected {
            Image(systemName: "lock.fill")
                .foregroundStyle(.orange)
                .frame(width: 22)
                .imageScale(.large)
                .help("Protected — cannot be selected")
        } else {
            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 22)
                .imageScale(.large)
        }
    }

    private var typeLabel: String {
        switch item.type {
        case .appBundle:          return "App"
        case .applicationSupport: return "App Support"
        case .cache:              return "Cache"
        case .preference:         return "Preferences"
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

// MARK: - Badges

private struct RiskBadge: View {
    let level: RiskLevel

    var body: some View {
        Text(level.rawValue.uppercased())
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color, in: Capsule())
    }

    private var color: Color {
        switch level {
        case .safe:      return .green
        case .medium:    return .orange
        case .high:      return .red
        case .protected: return .gray
        }
    }
}

private struct RunningAppBanner: View {
    let appName: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(appName) is running")
                    .font(.headline)
                Text("Quit it manually before continuing so files aren't locked.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.4), lineWidth: 1)
        )
    }
}

private struct HighRiskBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("High-risk items selected (\(count))")
                    .font(.headline)
                Text("These may contain user data. Review each one before confirming.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.red.opacity(0.4), lineWidth: 1)
        )
    }
}

// MARK: - Formatter helper

private enum UninstallFormatters {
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

// MARK: - Preview

#Preview("Regular App") {
    NavigationStack {
        UninstallPreviewView(plan: PreviewFixtures.chromePlan)
    }
    .frame(width: 760, height: 800)
}

#Preview("System App (no bundle)") {
    NavigationStack {
        UninstallPreviewView(plan: PreviewFixtures.systemAppPlan)
    }
    .frame(width: 760, height: 800)
}

private enum PreviewFixtures {
    static let chromeApp = InstalledApp(
        id: UUID(),
        appURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
        name: "Google Chrome",
        bundleIdentifier: "com.google.Chrome",
        version: "148.0.7778.215",
        executableName: "Google Chrome",
        size: 350_000_000,
        isSystemApp: false,
        canUninstall: true
    )

    static let chromePlan: UninstallPlan = {
        let items: [UninstallItem] = [
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                          size: 350_000_000, type: .appBundle, riskLevel: .safe,
                          defaultSelected: true, reason: "Application bundle"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Caches/com.google.Chrome"),
                          size: 50_000_000, type: .cache, riskLevel: .safe,
                          defaultSelected: true, reason: "Exact Bundle ID match in Caches"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Saved Application State/com.google.Chrome.savedState"),
                          size: 12_000, type: .savedState, riskLevel: .safe,
                          defaultSelected: true, reason: "Bundle ID prefix match in Saved Application State"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Preferences/com.google.Chrome.plist"),
                          size: 4_096, type: .preference, riskLevel: .medium,
                          defaultSelected: false, reason: "Bundle ID prefix match in Preferences"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Application Support/com.google.Chrome"),
                          size: 5_000_000, type: .applicationSupport, riskLevel: .medium,
                          defaultSelected: false, reason: "Exact Bundle ID match in Application Support"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Containers/com.google.Chrome"),
                          size: 100_000, type: .container, riskLevel: .high,
                          defaultSelected: false, reason: "Exact Bundle ID match in Containers"),
            UninstallItem(id: UUID(),
                          url: URL(fileURLWithPath: "~/Library/Application Support/Google"),
                          size: 20_000_000, type: .applicationSupport, riskLevel: .protected,
                          defaultSelected: false,
                          reason: "Shared vendor directory (Google) — used by multiple apps from the same publisher."),
        ]
        return UninstallPlan(
            id: UUID(), app: chromeApp, items: items,
            totalSize: items.reduce(0) { $0 + $1.size },
            highestRiskLevel: .protected,
            createdAt: Date()
        )
    }()

    static let systemApp = InstalledApp(
        id: UUID(),
        appURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"),
        name: "Calculator",
        bundleIdentifier: "com.apple.calculator",
        version: "10.16",
        executableName: "Calculator",
        size: 8_000_000,
        isSystemApp: true,
        canUninstall: false
    )

    static let systemAppPlan = UninstallPlan(
        id: UUID(), app: systemApp, items: [],
        totalSize: 0, highestRiskLevel: .safe, createdAt: Date()
    )
}
