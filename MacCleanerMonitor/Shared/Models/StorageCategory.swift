import Foundation

/// Top-level storage buckets shown in macOS "储存空间" (System Settings → General →
/// Storage). Matches the 6 colored segments of the macOS storage bar plus an
/// `.unknown` fallback for paths the classifier can't bucket.
///
/// This is a *coarse* classification used by the Dashboard's storage breakdown
/// view, distinct from [FileCategory] which classifies individual files for the
/// Cleaner (cache/log/download/duplicate/…). One scanned file has one
/// `FileCategory` and one `StorageCategory`; they describe different facets.
enum StorageCategory: String, Codable, Sendable, Hashable, CaseIterable {
    /// 应用程序 — /Applications, ~/Applications.
    case applications

    /// 开发者 — Xcode DerivedData, Archives, iOS DeviceSupport, language
    /// toolchain caches (CocoaPods, SwiftPM, npm, yarn, gradle, cargo, …),
    /// Docker.
    case developer

    /// 废纸篓 — ~/.Trash and per-volume `.Trashes/<uid>`.
    case trash

    /// 其他用户与共享 — /Users/Shared and other users' home directories that
    /// the current user can stat.
    case shared

    /// 系统数据 — /Library, /var, ~/Library (minus the developer / iCloud /
    /// app-data slices broken out elsewhere), swap, sleep image, etc.
    case systemData

    /// macOS — the sealed signed system volume (SSV): `/`, `/System`,
    /// `/Library/Apple` (Apple-managed support tree).
    case macOSSystem

    /// Path doesn't match any rule. Falls back to "系统数据" in the UI but kept
    /// as a distinct case so we can surface coverage gaps in tests.
    case unknown
}
