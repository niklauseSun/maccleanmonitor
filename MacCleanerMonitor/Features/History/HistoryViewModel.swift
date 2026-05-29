import Foundation
import SwiftUI
import Combine

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var cleanRecords: [CleanHistoryRecord] = []
    @Published private(set) var uninstallRecords: [UninstallHistoryRecord] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?

    private let store: HistoryStore

    init(store: HistoryStore = HistoryStore()) {
        self.store = store
    }

    func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let clean = try await store.cleanRecords()
            let uninstall = try await store.uninstallRecords()
            // Newest first
            cleanRecords = clean.sorted { $0.executedAt > $1.executedAt }
            uninstallRecords = uninstall.sorted { $0.executedAt > $1.executedAt }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
