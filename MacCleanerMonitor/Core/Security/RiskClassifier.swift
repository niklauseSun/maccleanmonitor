import Foundation

struct RiskClassifier: Sendable {
    let ruleEngine: RuleEngine
    let pathGuard: PathGuard

    init(ruleEngine: RuleEngine = RuleEngine(), pathGuard: PathGuard = PathGuard()) {
        self.ruleEngine = ruleEngine
        self.pathGuard = pathGuard
    }

    func classify(url: URL) -> Classification {
        if pathGuard.isProtectedPath(url) {
            return Classification(category: .unknown, riskLevel: .protected, defaultSelected: false)
        }

        let raw = ruleEngine.classify(url: url)
        let defaultSelected: Bool
        if raw.category == .unknown || raw.riskLevel == .high || raw.riskLevel == .protected {
            defaultSelected = false
        } else {
            defaultSelected = raw.defaultSelected
        }
        return Classification(
            category: raw.category,
            riskLevel: raw.riskLevel,
            defaultSelected: defaultSelected
        )
    }
}
