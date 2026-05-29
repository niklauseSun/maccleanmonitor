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

    @Published private(set) var state: LoadState = .idle
    @Published var apps: [InstalledApp] = []
    @Published var searchText: String = ""
    @Published var sortOrder: SortOrder = .sizeDesc

    private let scanner: InstalledAppScanner

    init(scanner: InstalledAppScanner = InstalledAppScanner()) {
        self.scanner = scanner
    }

    var displayedApps: [InstalledApp] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        let filtered: [InstalledApp]
        if q.isEmpty {
            filtered = apps
        } else {
            filtered = apps.filter { app in
                app.name.localizedCaseInsensitiveContains(q)
                    || (app.bundleIdentifier?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .nameAsc:  return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .nameDesc: return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedDescending
            case .sizeDesc: return lhs.size > rhs.size
            case .sizeAsc:  return lhs.size < rhs.size
            }
        }
    }

    func load() async {
        state = .loading
        do {
            // scanner.scan() is nonisolated async on a Sendable struct — runs
            // off MainActor without an explicit Task.detached. Direct await
            // preserves structured cancellation, so closing the Uninstaller
            // view mid-scan actually stops the scan.
            let scanned = try await scanner.scan()
            apps = scanned
            state = .loaded
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
