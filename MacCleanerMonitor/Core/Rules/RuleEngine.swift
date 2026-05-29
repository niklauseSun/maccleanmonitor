import Foundation

struct Classification: Sendable, Equatable, Hashable, Codable {
    let category: FileCategory
    let riskLevel: RiskLevel
    let defaultSelected: Bool
}

enum Predicate: Sendable, Equatable, Hashable {
    case pathPrefix(String)
    case fileExtension(String)
    case directoryName(String)
}

struct Rule: Sendable, Equatable, Hashable {
    let id: String
    let pathPrefix: String?
    let fileExtension: String?
    let directoryName: String?
    let include: [Predicate]
    let exclude: [Predicate]
    let category: FileCategory
    let riskLevel: RiskLevel
    let defaultSelected: Bool

    init(id: String,
         pathPrefix: String? = nil,
         fileExtension: String? = nil,
         directoryName: String? = nil,
         include: [Predicate] = [],
         exclude: [Predicate] = [],
         category: FileCategory,
         riskLevel: RiskLevel,
         defaultSelected: Bool) {
        self.id = id
        self.pathPrefix = pathPrefix
        self.fileExtension = fileExtension
        self.directoryName = directoryName
        self.include = include
        self.exclude = exclude
        self.category = category
        self.riskLevel = riskLevel
        self.defaultSelected = defaultSelected
    }
}

struct RuleEngine: Sendable {
    let rules: [Rule]
    let homeDirectory: URL

    init(rules: [Rule] = RuleEngine.builtinRules, homeDirectory: URL? = nil) {
        self.rules = rules
        let base = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        self.homeDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
    }

    func classify(url: URL) -> Classification {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = resolved.path
        let ext = resolved.pathExtension
        for rule in rules {
            if matches(rule, path: path, ext: ext) {
                return Classification(
                    category: rule.category,
                    riskLevel: rule.riskLevel,
                    defaultSelected: rule.defaultSelected
                )
            }
        }
        return Classification(category: .unknown, riskLevel: .high, defaultSelected: false)
    }

    private func matches(_ rule: Rule, path: String, ext: String) -> Bool {
        if let prefix = rule.pathPrefix, !path.hasPrefix(expand(prefix)) { return false }
        if let ruleExt = rule.fileExtension, ext.caseInsensitiveCompare(ruleExt) != .orderedSame { return false }
        if let dir = rule.directoryName, !hasComponent(path, named: dir) { return false }
        for inc in rule.include where !matchesPredicate(inc, path: path, ext: ext) { return false }
        for exc in rule.exclude where matchesPredicate(exc, path: path, ext: ext) { return false }
        return true
    }

    private func matchesPredicate(_ pred: Predicate, path: String, ext: String) -> Bool {
        switch pred {
        case .pathPrefix(let p):    return path.hasPrefix(expand(p))
        case .fileExtension(let e): return ext.caseInsensitiveCompare(e) == .orderedSame
        case .directoryName(let d): return hasComponent(path, named: d)
        }
    }

    private func expand(_ prefix: String) -> String {
        if prefix == "~" { return homeDirectory.path }
        if prefix.hasPrefix("~/") {
            return homeDirectory.path + "/" + String(prefix.dropFirst(2))
        }
        return prefix
    }

    private func hasComponent(_ path: String, named name: String) -> Bool {
        for part in path.split(separator: "/", omittingEmptySubsequences: true) where part == name {
            return true
        }
        return false
    }
}

extension RuleEngine {
    static let builtinRules: [Rule] = [
        // Specific dev caches override generic Library Caches
        Rule(id: "dev.xcode.deriveddata",
             pathPrefix: "~/Library/Developer/Xcode/DerivedData/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.xcode.archives",
             pathPrefix: "~/Library/Developer/Xcode/Archives/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.xcode.devicesupport",
             pathPrefix: "~/Library/Developer/Xcode/iOS DeviceSupport/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.cocoapods",
             pathPrefix: "~/Library/Caches/CocoaPods/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.swiftpm",
             pathPrefix: "~/Library/Caches/org.swift.swiftpm/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.npm",
             pathPrefix: "~/.npm/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.pnpm-store",
             pathPrefix: "~/.pnpm-store/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.yarn.cache",
             pathPrefix: "~/.yarn/cache/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.gradle.caches",
             pathPrefix: "~/.gradle/caches/",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),
        Rule(id: "dev.node_modules",
             directoryName: "node_modules",
             category: .developerCache, riskLevel: .medium, defaultSelected: false),

        // Browser caches
        Rule(id: "browser.safari",
             pathPrefix: "~/Library/Caches/com.apple.Safari/",
             category: .browserCache, riskLevel: .safe, defaultSelected: true),
        Rule(id: "browser.chrome",
             pathPrefix: "~/Library/Caches/Google/Chrome/",
             category: .browserCache, riskLevel: .safe, defaultSelected: true),

        // Generic safe Library Caches/Logs
        Rule(id: "user.library.logs",
             pathPrefix: "~/Library/Logs/",
             category: .log, riskLevel: .safe, defaultSelected: true),
        Rule(id: "user.library.caches",
             pathPrefix: "~/Library/Caches/",
             category: .cache, riskLevel: .safe, defaultSelected: true),

        // Downloads — specific extensions, then generic
        Rule(id: "user.downloads.partial",
             pathPrefix: "~/Downloads/",
             fileExtension: "crdownload",
             category: .download, riskLevel: .medium, defaultSelected: false),
        Rule(id: "user.downloads.dmg",
             pathPrefix: "~/Downloads/",
             fileExtension: "dmg",
             category: .download, riskLevel: .medium, defaultSelected: false),
        Rule(id: "user.downloads",
             pathPrefix: "~/Downloads/",
             category: .download, riskLevel: .medium, defaultSelected: false),

        // Protected user data trees
        Rule(id: "protected.documents",
             pathPrefix: "~/Documents/",
             category: .unknown, riskLevel: .protected, defaultSelected: false),
        Rule(id: "protected.desktop",
             pathPrefix: "~/Desktop/",
             category: .unknown, riskLevel: .protected, defaultSelected: false),
        Rule(id: "protected.pictures",
             pathPrefix: "~/Pictures/",
             category: .unknown, riskLevel: .protected, defaultSelected: false),
        Rule(id: "protected.movies",
             pathPrefix: "~/Movies/",
             category: .unknown, riskLevel: .protected, defaultSelected: false),
        Rule(id: "protected.music",
             pathPrefix: "~/Music/",
             category: .unknown, riskLevel: .protected, defaultSelected: false),
    ]
}
