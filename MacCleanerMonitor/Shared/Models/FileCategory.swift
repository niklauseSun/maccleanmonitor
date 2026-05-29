import Foundation

enum FileCategory: String, Codable, Sendable {
    case cache
    case log
    case download
    case largeFile
    case duplicate
    case developerCache
    case wechatFile
    case browserCache
    case appLeftover
    case dockerCache
    case unknown
}
