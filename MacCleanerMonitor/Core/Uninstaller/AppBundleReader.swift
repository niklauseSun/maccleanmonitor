import Foundation

struct AppBundleReader: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case notABundle(URL)
        case noInfoPlist(URL)
        case malformedInfoPlist(URL, reason: String)

        var errorDescription: String? {
            switch self {
            case .notABundle(let url):
                return "Not a .app bundle: \(url.path)"
            case .noInfoPlist(let url):
                return "Missing Contents/Info.plist: \(url.path)"
            case .malformedInfoPlist(let url, let reason):
                return "Malformed Info.plist at \(url.path): \(reason)"
            }
        }
    }

    init() {}

    func read(at url: URL) throws -> InstalledApp {
        guard url.pathExtension == "app" else {
            throw Failure.notABundle(url)
        }

        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")

        let data: Data
        do {
            data = try Data(contentsOf: infoPlistURL)
        } catch {
            throw Failure.noInfoPlist(url)
        }

        let plist: [String: Any]
        do {
            let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = obj as? [String: Any] else {
                throw Failure.malformedInfoPlist(url, reason: "Info.plist root is not a dictionary")
            }
            plist = dict
        } catch let f as Failure {
            throw f
        } catch {
            throw Failure.malformedInfoPlist(url, reason: error.localizedDescription)
        }

        let bundleId = plist["CFBundleIdentifier"] as? String
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
        let executable = plist["CFBundleExecutable"] as? String

        let size = Self.computeBundleSize(at: url)
        let isSystem = Self.isSystemApp(url: url, bundleID: bundleId)

        return InstalledApp(
            id: UUID(),
            appURL: url,
            name: name,
            bundleIdentifier: bundleId,
            version: version,
            executableName: executable,
            size: size,
            isSystemApp: isSystem,
            canUninstall: !isSystem
        )
    }

    static func isSystemApp(url: URL, bundleID: String?) -> Bool {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath().path
        if resolved.hasPrefix("/System/") { return true }
        if resolved.hasPrefix("/Library/Apple/") { return true }
        if let id = bundleID, id.hasPrefix("com.apple.") { return true }
        return false
    }

    private static func computeBundleSize(at url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            ])
            if values?.isSymbolicLink == true { continue }
            if values?.isRegularFile == true {
                total += Int64(values?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}
