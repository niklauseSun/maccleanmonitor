import Foundation
import SwiftUI
import Combine
import OSLog

/// Single source of truth for live system metrics — owns one instance each of
/// `CPUService`, `MemoryService`, `DiskService`, `NetworkService`, runs a
/// single 1 s sampling loop, and publishes snapshots that any number of views
/// can read.
///
/// ### Why a singleton
///
/// The old design had each ViewModel (`MonitorViewModel` for the main window,
/// `MenuBarMonitorViewModel` for the menu bar) spin up its own services.
/// Two problems:
///
/// 1. **Wrong CPU readings** — each `CPUService` actor holds its own
///    `previous` ticks. With two staggered samplers, each saw half the deltas.
///    Result: menu bar and main window disagreed and both ran low.
/// 2. **NWPathMonitor leaks** — every VM init created a new monitor on the
///    global queue. Toggling the menu bar repeatedly leaked them.
///
/// One coordinator, one CPU actor, one NWPathMonitor — both fixed.
///
/// ### Refcount-based start/stop
///
/// We don't want the sampling loop running when no UI is visible. Views call
/// `subscribeWhileVisible()` from a `.task { }` modifier; on first subscriber
/// the loop kicks off, on last unsubscriber it stops. View visibility maps
/// 1:1 to sampling — no leaks, no wasted CPU.
@MainActor
final class MonitorCoordinator: ObservableObject {
    static let shared = MonitorCoordinator()

    @Published private(set) var cpu: CPUUsage?
    @Published private(set) var memory: MemoryUsage?
    @Published private(set) var disk: DiskUsage?
    @Published private(set) var network: NetworkUsage?

    nonisolated let interval: TimeInterval

    private let cpuService = CPUService()
    private let memoryService = MemoryService()
    private let diskService = DiskService()
    private let networkService = NetworkService()

    private var subscriberCount: Int = 0
    private var samplingTask: Task<Void, Never>?

    init(interval: TimeInterval = 1.0) {
        self.interval = max(1.0, interval)
    }

    /// Drive the sampling loop while the calling view is visible. Use from a
    /// SwiftUI `.task { }` modifier:
    ///
    /// ```swift
    /// .task { await MonitorCoordinator.shared.subscribeWhileVisible() }
    /// ```
    ///
    /// On first subscriber, the loop starts (after a 1 s baseline for CPU).
    /// On view disappearance, `.task` cancels → the sleep below throws →
    /// defer drops the refcount → if no other subscribers remain, the loop
    /// stops.
    func subscribeWhileVisible() async {
        addSubscriber()
        defer { removeSubscriber() }
        // Park until the .task's parent Task is cancelled.
        try? await Task.sleep(nanoseconds: UInt64.max)
    }

    // MARK: - Refcount + loop control

    private func addSubscriber() {
        subscriberCount += 1
        if samplingTask == nil {
            Self.log.notice("Monitor sampling start (subscribers=1)")
            samplingTask = Task { [weak self] in
                await self?.runLoop()
            }
        }
    }

    private func removeSubscriber() {
        subscriberCount = max(0, subscriberCount - 1)
        if subscriberCount == 0 {
            Self.log.notice("Monitor sampling stop (subscribers=0)")
            samplingTask?.cancel()
            samplingTask = nil
        }
    }

    private nonisolated func runLoop() async {
        // CPU baseline — delta needs two reads.
        _ = try? await cpuService.sample()

        while !Task.isCancelled {
            let cpuValue = try? await cpuService.sample()
            let memValue = try? memoryService.sample()
            let diskValue = try? diskService.bootVolume()
            let netValue = try? await networkService.sample()

            await self.apply(cpu: cpuValue, memory: memValue, disk: diskValue, network: netValue)

            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
    }

    private func apply(cpu: CPUUsage?,
                       memory: MemoryUsage?,
                       disk: DiskUsage?,
                       network: NetworkUsage?) {
        if let cpu { self.cpu = cpu }
        if let memory { self.memory = memory }
        if let disk { self.disk = disk }
        if let network { self.network = network }
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "monitor.coordinator")
}
