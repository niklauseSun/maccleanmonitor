import Foundation

struct DiskService: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case capacityUnavailable
        case readFailed(reason: String)

        var errorDescription: String? {
            switch self {
            case .capacityUnavailable:
                return "Volume capacity information is unavailable."
            case .readFailed(let reason):
                return reason
            }
        }
    }

    func bootVolume() throws -> DiskUsage {
        try readVolume(at: URL(fileURLWithPath: "/"))
    }

    func mountedVolumes() throws -> [DiskUsage] {
        let keys: [URLResourceKey] = [
            .volumeLocalizedNameKey,
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }
        return urls.compactMap { try? readVolume(at: $0) }
    }

    private func readVolume(at url: URL) throws -> DiskUsage {
        let keys: Set<URLResourceKey> = [
            .volumeLocalizedNameKey,
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
        ]
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: keys)
        } catch {
            throw Failure.readFailed(reason: error.localizedDescription)
        }

        guard let totalInt = values.volumeTotalCapacity else {
            throw Failure.capacityUnavailable
        }
        let total = Int64(totalInt)

        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage {
            available = important
        } else if let raw = values.volumeAvailableCapacity {
            available = Int64(raw)
        } else {
            throw Failure.capacityUnavailable
        }

        let name: String
        if let localized = values.volumeLocalizedName, !localized.isEmpty {
            name = localized
        } else if let raw = values.volumeName, !raw.isEmpty {
            name = raw
        } else if url.path == "/" {
            name = "Macintosh HD"
        } else {
            name = url.lastPathComponent
        }

        return DiskUsage(
            volumeName: name,
            mountPoint: url,
            totalBytes: total,
            availableBytes: available,
            isInternal: values.volumeIsInternal ?? false,
            isRemovable: values.volumeIsRemovable ?? false
        )
    }
}
