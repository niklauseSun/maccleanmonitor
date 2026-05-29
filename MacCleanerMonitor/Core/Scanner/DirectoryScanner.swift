import Foundation
import OSLog

struct DirectoryScanner: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case cannotReadRoot(URL, reason: String)

        var errorDescription: String? {
            switch self {
            case .cannotReadRoot(let url, let reason):
                return "Cannot scan \(url.path): \(reason)"
            }
        }
    }

    let pathGuard: PathGuard
    let riskClassifier: RiskClassifier

    init(pathGuard: PathGuard = PathGuard(),
         riskClassifier: RiskClassifier? = nil) {
        self.pathGuard = pathGuard
        self.riskClassifier = riskClassifier ?? RiskClassifier(
            ruleEngine: RuleEngine(),
            pathGuard: pathGuard
        )
    }

    func scan(at root: URL) async throws -> [ScannedFile] {
        try Task.checkCancellation()

        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()

        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey, .contentModificationDateKey,
        ]

        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: resolvedRoot,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )
        } catch {
            Self.log.error("Cannot read root \(resolvedRoot.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw Failure.cannotReadRoot(resolvedRoot, reason: error.localizedDescription)
        }

        var entries: [ScannedFile] = []
        entries.reserveCapacity(children.count)

        for child in children {
            try Task.checkCancellation()

            let values = try? child.resourceValues(forKeys: Set(keys))

            if values?.isSymbolicLink == true { continue }

            let isDir = values?.isDirectory ?? false
            let size: Int64 = isDir
                ? computeDirectorySize(at: child)
                : Int64(values?.totalFileAllocatedSize ?? 0)

            try Task.checkCancellation()

            let classification = riskClassifier.classify(url: child)

            entries.append(ScannedFile(
                id: UUID(),
                url: child,
                name: child.lastPathComponent,
                size: size,
                category: classification.category,
                riskLevel: classification.riskLevel,
                modifiedAt: values?.contentModificationDate,
                canClean: pathGuard.canClean(child),
                defaultSelected: classification.defaultSelected
            ))
        }

        return entries
    }

    private func computeDirectorySize(at url: URL) -> Int64 {
        var total: Int64 = 0
        let logger = Self.log
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles],
            errorHandler: { itemURL, error in
                logger.notice("Cannot enter \(itemURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return true
            }
        ) else {
            return 0
        }

        for case let item as URL in enumerator {
            if Task.isCancelled { break }
            let values = try? item.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            ])
            if values?.isSymbolicLink == true {
                continue
            }
            if values?.isRegularFile == true {
                total += Int64(values?.totalFileAllocatedSize ?? 0)
            }
        }

        return total
    }

    static let log = Logger(subsystem: "MacCleanerMonitor", category: "scanner.directory")
}
