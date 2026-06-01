import Foundation
import OSLog

struct LeftoverScanner: Sendable {
    let homeDirectory: URL

    static let sharedVendorDirNames: Set<String> = [
        // Third-party publishers with multi-product shared dirs.
        "Adobe",
        "Microsoft",
        "Google",
        "JetBrains",
        "Mozilla",
        "Zoom.us",
        "Logitech",
        "Citrix",
        "VMware",
        // Apple-vendor dirs — a third-party "Apple Foo" uninstaller scanning
        // for "Apple" must not blow away these. Same for iCloud / sync state.
        "Apple",
        "iCloud",
        "MobileSync",        // iOS device backups via iTunes / Music
        "CrashReporter",     // /Library/Application Support/CrashReporter is system
    ]

    private static let scanLocations: [(subPath: String, type: UninstallItemType)] = [
        ("Library/Application Support",     .applicationSupport),
        ("Library/Caches",                  .cache),
        ("Library/Preferences",             .preference),
        ("Library/Logs",                    .log),
        ("Library/Saved Application State", .savedState),
        ("Library/Containers",              .container),
        ("Library/Group Containers",        .groupContainer),
        ("Library/HTTPStorages",            .httpStorage),
        ("Library/WebKit",                  .webKit),
    ]

    init(homeDirectory: URL? = nil) {
        // Default to `URL.realUserHome` (NOT
        // `FileManager.homeDirectoryForCurrentUser`) — see UserHomeDirectory.swift.
        // Otherwise the scanner walks the sandbox container fake-home and
        // returns 0 leftovers for every app, breaking the Uninstall preview.
        let base = homeDirectory ?? URL.realUserHome
        self.homeDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
    }

    func scan(for app: InstalledApp) async throws -> [UninstallItem] {
        let criteria = MatchCriteria(
            bundleID: app.bundleIdentifier,
            executableName: app.executableName,
            appName: app.name
        )

        var items: [UninstallItem] = []
        for (subPath, type) in Self.scanLocations {
            try Task.checkCancellation()
            let root = homeDirectory.appendingPathComponent(subPath)
            items.append(contentsOf: await scanLocation(root: root, type: type, criteria: criteria))
        }
        return items
    }

    // MARK: - Per-location scan

    private func scanLocation(root: URL,
                              type: UninstallItemType,
                              criteria: MatchCriteria) async -> [UninstallItem] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }

        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .totalFileAllocatedSizeKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            Self.log.notice("Cannot list \(root.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }

        var items: [UninstallItem] = []
        for child in children {
            if Task.isCancelled { break }

            let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }

            let name = child.lastPathComponent

            // Shared vendor directory protection — only in Application Support,
            // and only when the app has some affinity to that vendor (its
            // bundle ID, name, or executable contains the vendor name).
            // Without this gate, scanning for "Chrome" would surface the
            // Microsoft and Adobe directories too — pure noise.
            if type == .applicationSupport,
               Self.sharedVendorDirNames.contains(name),
               hasAffinity(to: name, criteria: criteria) {
                items.append(UninstallItem(
                    id: UUID(),
                    url: child,
                    size: computeSize(of: child),
                    type: type,
                    riskLevel: .protected,
                    defaultSelected: false,
                    reason: "Shared vendor directory (\(name)) — used by multiple apps from the same publisher; never auto-removed."
                ))
                continue
            }

            // Try matching
            guard let matchKind = self.match(name: name, criteria: criteria, type: type) else {
                continue
            }

            let (risk, selected, reason) = riskAndSelection(for: type, matchKind: matchKind, name: name)
            items.append(UninstallItem(
                id: UUID(),
                url: child,
                size: computeSize(of: child),
                type: type,
                riskLevel: risk,
                defaultSelected: selected,
                reason: reason
            ))
        }

        return items
    }

    // MARK: - Matching

    private struct MatchCriteria: Sendable {
        let bundleID: String?
        let executableName: String?
        let appName: String
    }

    private enum MatchKind: Sendable, Equatable {
        case bundleIDExact
        case bundleIDPrefix
        case executableName
        case appNameExact
        case appNamePrefix
    }

    private func match(name: String, criteria: MatchCriteria, type: UninstallItemType) -> MatchKind? {
        let lower = name.lowercased()

        // Group Containers have a special naming: "group.<bundleID>" or "<teamID>.<bundleID>"
        if type == .groupContainer {
            return matchGroupContainer(lower: lower, criteria: criteria)
        }

        if let bid = criteria.bundleID, !bid.isEmpty {
            let lowerBid = bid.lowercased()
            if lower == lowerBid { return .bundleIDExact }
            if lower.hasPrefix(lowerBid + ".") { return .bundleIDPrefix }
        }

        if let exe = criteria.executableName, !exe.isEmpty {
            let lowerExe = exe.lowercased()
            if lower == lowerExe { return .executableName }
            // Executable.<ext> form (rare but possible)
            if lower.hasPrefix(lowerExe + ".") { return .executableName }
        }

        let lowerApp = criteria.appName.lowercased()
        if !lowerApp.isEmpty {
            if lower == lowerApp { return .appNameExact }
            if lower.hasPrefix(lowerApp + " ") || lower.hasPrefix(lowerApp + ".") {
                return .appNamePrefix
            }
        }

        return nil
    }

    private func matchGroupContainer(lower: String, criteria: MatchCriteria) -> MatchKind? {
        guard let bid = criteria.bundleID, !bid.isEmpty else { return nil }
        let lowerBid = bid.lowercased()

        // Direct bundle ID (uncommon for group containers but defensive)
        if lower == lowerBid { return .bundleIDExact }

        // group.<bundleID>
        if lower == "group." + lowerBid { return .bundleIDExact }

        // <TEAMID>.<bundleID>
        let parts = lower.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: true)
        if parts.count == 2, String(parts[1]) == lowerBid {
            return .bundleIDExact
        }

        return nil
    }

    private func hasAffinity(to vendorName: String, criteria: MatchCriteria) -> Bool {
        let lowerVendor = vendorName.lowercased()
        // Whole-word match: split each identifier into tokens by '.', space,
        // '-', '_'. The vendor must equal at least one token. Prevents false
        // positives like bundle ID "com.apple-tools.foo" matching vendor
        // "Apple", or app name "Snapple" matching vendor "Apple".
        if let bid = criteria.bundleID, Self.tokens(of: bid).contains(lowerVendor) {
            return true
        }
        if Self.tokens(of: criteria.appName).contains(lowerVendor) {
            return true
        }
        if let exe = criteria.executableName, Self.tokens(of: exe).contains(lowerVendor) {
            return true
        }
        return false
    }

    private static let affinityTokenSeparators: CharacterSet = {
        var s = CharacterSet(charactersIn: ".-_")
        s.formUnion(.whitespaces)
        return s
    }()

    private static func tokens(of identifier: String) -> Set<String> {
        Set(identifier
            .lowercased()
            .components(separatedBy: affinityTokenSeparators)
            .filter { !$0.isEmpty })
    }

    // MARK: - Risk and selection policy

    private func riskAndSelection(for type: UninstallItemType,
                                   matchKind: MatchKind,
                                   name: String) -> (RiskLevel, Bool, String) {
        let confidence = Self.confidenceLabel(matchKind)
        let location = Self.locationLabel(type)

        let isExactBundleID = (matchKind == .bundleIDExact || matchKind == .bundleIDPrefix)
        let isFuzzy = !isExactBundleID

        let risk: RiskLevel
        let selected: Bool

        switch type {
        case .cache, .log, .savedState:
            risk = isExactBundleID ? .safe : .high
            selected = isExactBundleID
        case .preference, .applicationSupport:
            risk = isExactBundleID ? .medium : .high
            selected = false
        case .container, .httpStorage, .webKit:
            risk = .high
            selected = false
        case .groupContainer:
            risk = .high
            selected = false
        case .appBundle, .unknownLeftover:
            risk = .high
            selected = false
        }

        let suffix = isFuzzy ? " (fuzzy)" : ""
        let reason = "\(confidence) in \(location)\(suffix)"
        return (risk, selected, reason)
    }

    private static func confidenceLabel(_ k: MatchKind) -> String {
        switch k {
        case .bundleIDExact:  return "Exact Bundle ID match"
        case .bundleIDPrefix: return "Bundle ID prefix match"
        case .executableName: return "Executable name match"
        case .appNameExact:   return "App name match"
        case .appNamePrefix:  return "App name prefix match"
        }
    }

    private static func locationLabel(_ t: UninstallItemType) -> String {
        switch t {
        case .applicationSupport: return "Application Support"
        case .cache:              return "Caches"
        case .preference:         return "Preferences"
        case .log:                return "Logs"
        case .savedState:         return "Saved Application State"
        case .container:          return "Containers"
        case .groupContainer:     return "Group Containers"
        case .httpStorage:        return "HTTPStorages"
        case .webKit:             return "WebKit"
        case .appBundle:          return "Application Bundle"
        case .unknownLeftover:    return "Unknown"
        }
    }

    // MARK: - Size

    private func computeSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey])
        if values?.isDirectory == true {
            return computeDirectorySize(of: url)
        } else {
            return Int64(values?.totalFileAllocatedSize ?? 0)
        }
    }

    private func computeDirectorySize(of url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        for case let item as URL in enumerator {
            if Task.isCancelled { break }
            let v = try? item.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            ])
            if v?.isSymbolicLink == true { continue }
            if v?.isRegularFile == true {
                total += Int64(v?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "uninstaller.leftover")
}
