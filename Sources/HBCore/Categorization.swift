import Foundation

/// Austauschbare Strategie für „welche Kategorie passt zu dieser Beschreibung?“.
public protocol CategorizationStrategy {
    func suggest(description: String, kind: Kind, rules: [KeywordRule]) -> Int64?
}

/// Enthält die Beschreibung ein Stichwort, gewinnt das längste Stichwort (bei Gleichstand die älteste Regel).
/// Regeln deaktivierter Kategorien werden ignoriert.
public struct KeywordStrategy: CategorizationStrategy {
    public init() {}

    public func suggest(description: String, kind: Kind, rules: [KeywordRule]) -> Int64? {
        let text = description.lowercased()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var best: KeywordRule?
        for rule in rules where rule.kind == kind && rule.categoryIsActive && text.contains(rule.keyword) {
            guard let current = best else { best = rule; continue }
            if rule.keyword.count > current.keyword.count
                || (rule.keyword.count == current.keyword.count && rule.id < current.id) {
                best = rule
            }
        }
        return best?.categoryID
    }
}
