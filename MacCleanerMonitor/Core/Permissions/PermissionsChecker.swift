import Foundation

enum PermissionKind: Sendable {
    case fullDiskAccess
    case userSelectedFolder(URL)
    case launchAtLogin
}

enum PermissionState: Sendable {
    case granted
    case denied
    case undetermined
}

protocol PermissionsChecker: Sendable {
    func state(of kind: PermissionKind) async -> PermissionState
}
