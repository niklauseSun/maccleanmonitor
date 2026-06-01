import Foundation
import SwiftUI
import Combine

@MainActor
final class UninstallerViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum SortOrder: String, CaseIterable, Identifiable, Sendable {
        case sizeDesc  = "Largest first"
        case sizeAsc   = "Smallest first"
        case nameAsc   = "Name (A→Z)"
        case nameDesc  = "Name (Z→A)"

        var id: String { rawValue }
    }

    /// Summary of an executed uninstall, surfaced as an alert after Confirm.
    /// Identifiable so it can drive a sheet/alert via `item:` binding.
    struct UninstallSummary: Identifiable, Equatable {
        let id = UUID()
        let appName: String
        let successCount: Int
        let failureCount: Int
        let reclaimedBytes: Int64
        let firstFailureReason: String?
        /// "uninstall" vs "cache clear" — drives the alert title wording.
        let kind: Kind
        enum Kind: Equatable { case uninstall, cacheClear }
    }

    /// State payload for the "Clear cache" confirmation alert. Carries the
    /// pre-built plan so the alert only has to ask yes/no.
    struct PendingCacheClear: Identifiable, Equatable {
        let id = UUID()
        let app: InstalledApp
        let plan: UninstallPlan

        var totalSize: Int64 { plan.totalSize }
        var itemCount: Int { plan.items.count }

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @Published private(set) var state: LoadState = .idle
    @Published var apps: [InstalledApp] = []
    @Published var searchText: String = ""
    @Published var sortOrder: SortOrder = .sizeDesc
    /// True while bundle sizes are still being computed in the background. UI
    /// uses this to (a) show a "Calculating sizes…" indicator and (b) suppress
    /// the size-based sort (which would make the list jitter as sizes arrive).
    @Published private(set) var isCalculatingSizes: Bool = false

    /// Per-app `~/Library/Caches/<bundleID>` size in bytes. Filled in by a
    /// background stream after metadata loads. Missing key = "not computed
    /// yet" (UI shows "—"). Value of 0 = "computed, no cache or empty".
    @Published private(set) var cacheSizes: [URL: Int64] = [:]
    @Published private(set) var isCalculatingCacheSizes: Bool = false

    // MARK: - Uninstall flow state

    /// The plan that just finished preparing. Drives the preview sheet
    /// (`.sheet(item: ...)` consumes Identifiable optionals).
    @Published var pendingPlan: UninstallPlan?
    /// While we're scanning leftovers / building the plan for `app`. UI shows a
    /// progress indicator with the app name.
    @Published private(set) var preparingApp: InstalledApp?
    /// While the executor is running (per-item trash). UI shows a blocking
    /// progress indicator and disables further actions.
    @Published private(set) var isExecuting: Bool = false
    /// Result of the last completed uninstall — drives the result alert.
    @Published var lastSummary: UninstallSummary?
    /// Errors from the prepare phase (leftover scan failure, etc.) — drives an
    /// alert distinct from the result one.
    @Published var prepareError: String?
    /// Cache-clear confirmation pending the user's OK. Distinct from
    /// `pendingPlan` (which is the full Uninstall preview sheet).
    @Published var pendingCacheClear: PendingCacheClear?

    private let scanner: InstalledAppScanner
    private let leftoverScanner: LeftoverScanner
    private let planBuilder: UninstallPlanBuilder
    private let executor: UninstallExecutor
    private let historyStore: HistoryStore
    private let cacheCalculator: AppCacheCalculator

    private var sizingTask: Task<Void, Never>?
    private var cacheSizingTask: Task<Void, Never>?
    private var prepareTask: Task<Void, Never>?

    init(scanner: InstalledAppScanner = InstalledAppScanner(),
         leftoverScanner: LeftoverScanner = LeftoverScanner(),
         planBuilder: UninstallPlanBuilder = UninstallPlanBuilder(),
         executor: UninstallExecutor = UninstallExecutor(),
         historyStore: HistoryStore = HistoryStore(),
         cacheCalculator: AppCacheCalculator = AppCacheCalculator()) {
        self.scanner = scanner
        self.leftoverScanner = leftoverScanner
        self.planBuilder = planBuilder
        self.executor = executor
        self.historyStore = historyStore
        self.cacheCalculator = cacheCalculator
    }

    /// Cache size for a single app. `nil` = not computed yet (UI shows "—").
    func cacheSize(for app: InstalledApp) -> Int64? {
        cacheSizes[app.appURL]
    }

    var displayedApps: [InstalledApp] {
        // Stage 1: hide Apple-bundled / system apps. Even though the scanner
        // no longer descends into /System/Applications, /Applications itself
        // can still contain Apple bundles (Safari, Mail, Photos on some
        // macOS versions, or anything with a com.apple.* bundle ID) — strip
        // them here so the list only shows third-party / user-installed apps.
        let nonSystem = apps.filter { !$0.isSystemApp }

        // Stage 2: search.
        let q = searchText.trimmingCharacters(in: .whitespaces)
        let filtered: [InstalledApp]
        if q.isEmpty {
            filtered = nonSystem
        } else {
            filtered = nonSystem.filter { app in
                app.name.localizedCaseInsensitiveContains(q)
                    || (app.bundleIdentifier?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }

        // Stage 3: sort. While sizes are still streaming in, fall back to
        // name-asc so the list doesn't reshuffle on every (URL, size) update.
        // Once all sizes are in, honor the user's chosen sort.
        let effective: SortOrder = isCalculatingSizes ? .nameAsc : sortOrder
        return filtered.sorted { lhs, rhs in
            switch effective {
            case .nameAsc:  return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .nameDesc: return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedDescending
            case .sizeDesc: return lhs.size > rhs.size
            case .sizeAsc:  return lhs.size < rhs.size
            }
        }
    }

    /// How many scanned apps were dropped because they're system / Apple
    /// bundles. Surfaced in the toolbar as "(N system hidden)" so the user
    /// understands the list excludes built-in apps. Usually 0–3 (most Apple
    /// apps live under /System/Applications which we don't scan).
    var hiddenSystemAppCount: Int {
        apps.lazy.filter(\.isSystemApp).count
    }

    func load() async {
        // Cancel any prior background work so re-opening the view doesn't
        // pile concurrent walks on top of each other.
        sizingTask?.cancel()
        cacheSizingTask?.cancel()
        sizingTask = nil
        cacheSizingTask = nil

        state = .loading
        do {
            // Phase 1: metadata-only scan. Fast — Info.plist reads only, no
            // bundle walking. List renders immediately.
            let metadata = try await scanner.scanMetadata()
            apps = metadata
            cacheSizes.removeAll(keepingCapacity: true)
            state = .loaded

            // Phase 2a: parallel bundle-size computation. Updates `apps` in
            // place as each size lands.
            isCalculatingSizes = true
            sizingTask = Task { [weak self] in
                guard let self else { return }
                for await (url, size) in await scanner.sizeStream(for: metadata) {
                    if Task.isCancelled { break }
                    self.applySize(size, for: url)
                }
                if !Task.isCancelled {
                    self.isCalculatingSizes = false
                }
            }

            // Phase 2b: parallel cache-size computation. Independent of 2a —
            // a slow bundle walk doesn't hold up the cache pass and vice
            // versa. UI keys off `cacheSizes[appURL]` per row.
            isCalculatingCacheSizes = true
            cacheSizingTask = Task { [weak self] in
                guard let self else { return }
                for await (url, size) in await cacheCalculator.cacheSizeStream(for: metadata) {
                    if Task.isCancelled { break }
                    self.cacheSizes[url] = size
                }
                if !Task.isCancelled {
                    self.isCalculatingCacheSizes = false
                }
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    deinit {
        sizingTask?.cancel()
        cacheSizingTask?.cancel()
        prepareTask?.cancel()
    }

    /// In-place size update: rebuilds the one matching `InstalledApp` so
    /// SwiftUI's List diff only re-renders that single row.
    private func applySize(_ size: Int64, for url: URL) {
        guard let idx = apps.firstIndex(where: { $0.appURL == url }) else { return }
        apps[idx] = apps[idx].withSize(size)
    }

    // MARK: - Uninstall flow

    /// Kick off a per-app uninstall preparation. Sets `preparingApp` so the UI
    /// can show progress, runs LeftoverScanner + PlanBuilder off MainActor,
    /// and on success publishes `pendingPlan` to trigger the preview sheet.
    ///
    /// Refuses immediately for system / non-uninstallable apps — defense in
    /// depth alongside the UI button being hidden for those rows.
    func beginUninstall(for app: InstalledApp) {
        guard app.canUninstall else {
            prepareError = "\(app.name) is a system app and cannot be uninstalled."
            return
        }
        // Cancel any prior in-flight prepare. Two clicks in a row → second
        // wins.
        prepareTask?.cancel()
        preparingApp = app
        prepareTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.preparingApp == app { self.preparingApp = nil } }
            do {
                let leftovers = try await self.leftoverScanner.scan(for: app)
                if Task.isCancelled { return }
                let plan = self.planBuilder.build(for: app, leftovers: leftovers)
                self.pendingPlan = plan
            } catch is CancellationError {
                // dropped — user moved on
            } catch {
                self.prepareError = "Couldn't analyze \(app.name): \(error.localizedDescription)"
            }
        }
    }

    /// Dismiss the preview without executing. Bound to the Cancel button on
    /// UninstallPreviewView.
    func cancelPendingPlan() {
        pendingPlan = nil
    }

    /// Execute the (possibly user-edited) plan: run UninstallExecutor → record
    /// history → refresh app list → surface a result summary alert.
    ///
    /// The plan passed in is the *filtered* plan from the preview (only the
    /// items the user kept selected). The original `pendingPlan` may have had
    /// more items.
    func confirm(_ plan: UninstallPlan) {
        // Dismiss the sheet immediately so the user sees progress in the list,
        // not behind a modal.
        pendingPlan = nil
        isExecuting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.executor.execute(plan)
            self.isExecuting = false
            // Record to history (per project safety rules every executor run
            // is audited). Failures here aren't fatal — log and move on.
            do {
                try await self.historyStore.record(result)
            } catch {
                // History write failed; the trash already happened. Surface
                // via OS log; don't block the user.
            }
            self.lastSummary = UninstallSummary(
                appName: plan.app.name,
                successCount: result.items.filter(\.outcome.isSuccess).count,
                failureCount: result.items.filter { !$0.outcome.isSuccess }.count,
                reclaimedBytes: result.reclaimedBytes,
                firstFailureReason: Self.firstFailureReason(in: result.items),
                kind: .uninstall
            )
            // Refresh the app list — trashed bundles should disappear.
            await self.load()
        }
    }

    // MARK: - Clear cache flow

    /// Look up the app's safe cache directories, build a cache-only mini-plan,
    /// and stash it in `pendingCacheClear` to trigger the confirm alert.
    /// Synchronous — `AppCacheCalculator.cacheItems` walks one or two dirs
    /// inline, which is fast enough not to need a "preparing" indicator.
    func clearCache(for app: InstalledApp) {
        let items = cacheCalculator.cacheItems(for: app)
        guard !items.isEmpty else {
            prepareError = "\(app.name) has no cache directory to clear."
            return
        }
        let totalSize = items.reduce(0) { $0 + $1.size }
        // Build the plan manually (not via UninstallPlanBuilder) so we don't
        // accidentally include the app bundle. This is a cache-only operation.
        let plan = UninstallPlan(
            id: UUID(),
            app: app,
            items: items,
            totalSize: totalSize,
            highestRiskLevel: .safe,
            createdAt: Date()
        )
        pendingCacheClear = PendingCacheClear(app: app, plan: plan)
    }

    func cancelClearCache() {
        pendingCacheClear = nil
    }

    /// Execute the cache-only plan, write history, refresh cache size for
    /// that app, surface a result summary.
    func confirmClearCache(_ pending: PendingCacheClear) {
        pendingCacheClear = nil
        isExecuting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.executor.execute(pending.plan)
            self.isExecuting = false
            try? await self.historyStore.record(result)
            self.lastSummary = UninstallSummary(
                appName: pending.app.name,
                successCount: result.items.filter(\.outcome.isSuccess).count,
                failureCount: result.items.filter { !$0.outcome.isSuccess }.count,
                reclaimedBytes: result.reclaimedBytes,
                firstFailureReason: Self.firstFailureReason(in: result.items),
                kind: .cacheClear
            )
            // The cache dir was trashed; recompute (will be 0 unless the
            // app immediately re-created it). Reset to 0 optimistically so
            // the row re-renders without the Clear button.
            self.cacheSizes[pending.app.appURL] = 0
        }
    }

    private static func firstFailureReason(in items: [UninstallResultItem]) -> String? {
        for item in items {
            switch item.outcome {
            case .rejected(let r), .failed(let r): return r
            case .trashed, .noOp: continue
            }
        }
        return nil
    }
}
