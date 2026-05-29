import Foundation
import OSLog

struct FileScanner: Sendable {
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
            .isRegularFileKey, .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey, .contentModificationDateKey,
        ]

        let logger = Self.log
        guard let enumerator = FileManager.default.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { url, error in
                logger.notice("Cannot enter \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return true
            }
        ) else {
            throw DirectoryScanner.Failure.cannotReadRoot(resolvedRoot, reason: "Cannot create enumerator")
        }

        var entries: [ScannedFile] = []
        while let item = enumerator.nextObject() as? URL {
            try Task.checkCancellation()

            let values = try? item.resourceValues(forKeys: Set(keys))

            if values?.isSymbolicLink == true {
                continue
            }
            guard values?.isRegularFile == true else { continue }

            let classification = riskClassifier.classify(url: item)

            entries.append(ScannedFile(
                id: UUID(),
                url: item,
                name: item.lastPathComponent,
                size: Int64(values?.totalFileAllocatedSize ?? 0),
                category: classification.category,
                riskLevel: classification.riskLevel,
                modifiedAt: values?.contentModificationDate,
                canClean: pathGuard.canClean(item),
                defaultSelected: classification.defaultSelected
            ))
        }

        return entries
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "scanner.file")
}
