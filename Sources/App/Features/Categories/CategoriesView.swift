import SwiftUI
import HBCore

private enum PromptRequest: Identifiable {
    case newCategory
    case rename(BookingCategory)
    case newRule(BookingCategory)

    var id: String {
        switch self {
        case .newCategory: return "new"
        case .rename(let category): return "rename-\(category.id)"
        case .newRule(let category): return "rule-\(category.id)"
        }
    }
}

/// Kategorien verwalten (deaktivieren oder löschen) und Stichwort-Regeln für die automatische Zuordnung pflegen.
struct CategoriesView: View {
    @Environment(AppModel.self) private var model
    @State private var categories: [BookingCategory] = []
    @State private var rules: [KeywordRule] = []
    /// Abgeleitete Nutzung je Kategorie (aus den wirksamen Buchungen) für die Badges.
    @State private var usedKinds: [Int64: Set<Kind>] = [:]
    @State private var categorySelection: BookingCategory.ID?
    @State private var ruleSelection: KeywordRule.ID?
    @State private var prompt: PromptRequest?
    @State private var confirmDeactivate: BookingCategory?
    @State private var deleteCandidate: BookingCategory?
    @State private var message: String?

    private var selectedCategory: BookingCategory? { categories.first { $0.id == categorySelection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Kategorien").font(.headline)
                    HStack {
                        Button("Hinzufügen") { prompt = .newCategory }
                        Button("Umbenennen") { if let c = selectedCategory { prompt = .rename(c) } }
                            .disabled(selectedCategory == nil)
                        Button(selectedCategory?.isActive == false ? "Aktivieren" : "Deaktivieren", action: toggleActive)
                            .disabled(selectedCategory == nil)
                        Button("Löschen") { if let c = selectedCategory { deleteCandidate = c } }
                            .disabled(selectedCategory == nil)
                    }
                    List(categories, selection: $categorySelection) { category in
                        HStack {
                            Text(category.name)
                            Spacer()
                            Text(usageBadge(for: category.id)).foregroundStyle(.secondary)
                            if !category.isActive { Text("deaktiviert").foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(.trailing, 8).frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Automatische Zuordnung").font(.headline)
                    Text("Enthält die Beschreibung einer Buchung ein Stichwort, wird die Kategorie vorgeschlagen.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button("Stichwort für gewählte Kategorie …") { if let c = selectedCategory { prompt = .newRule(c) } }
                            .disabled(selectedCategory == nil)
                        Button("Regel löschen", action: deleteRule).disabled(ruleSelection == nil)
                    }
                    List(rules, selection: $ruleSelection) { rule in
                        HStack {
                            Text(rule.keyword)
                            Spacer()
                            Text("→ \(rule.categoryName)").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 8).frame(minWidth: 300)
            }
        }
        .padding()
        .navigationTitle("Kategorien")
        .task(id: model.revision) { load() }
        .sheet(item: $prompt) { request in promptSheet(for: request) }
        .sheet(item: $deleteCandidate) { category in
            DeleteCategorySheet(category: category,
                                candidates: categories.filter { $0.id != category.id }) { targetID in
                try model.ledger.deleteCategory(id: category.id, reassignTo: targetID)
                if categorySelection == category.id { categorySelection = nil }
                model.didChange()
            }
        }
        .confirmationDialog("Kategorie deaktivieren?", isPresented: Binding(
            get: { confirmDeactivate != nil }, set: { if !$0 { confirmDeactivate = nil } }
        ), presenting: confirmDeactivate) { category in
            Button("Deaktivieren") { setActive(category, false) }
            Button("Abbrechen", role: .cancel) {}
        } message: { category in
            Text("„\(category.name)“ kann dann nicht mehr für neue Buchungen gewählt werden. Bestehende Buchungen bleiben unverändert.")
        }
        .errorAlert($message)
    }

    @ViewBuilder
    private func promptSheet(for request: PromptRequest) -> some View {
        switch request {
        case .newCategory:
            PromptSheet(title: "Kategorie hinzufügen", label: "Name:", submitTitle: "Hinzufügen") { name in
                _ = try model.ledger.addCategory(name: name)
                model.didChange()
            }
        case .rename(let category):
            PromptSheet(title: "Kategorie umbenennen", label: "Neuer Name:", initial: category.name, submitTitle: "Umbenennen") { name in
                try model.ledger.renameCategory(id: category.id, name: name)
                model.didChange()
            }
        case .newRule(let category):
            PromptSheet(title: "Stichwort hinzufügen",
                        label: "Buchungen mit diesem Stichwort in der Beschreibung werden „\(category.name)“ zugeordnet:",
                        submitTitle: "Hinzufügen") { keyword in
                try model.ledger.addRule(keyword: keyword, categoryID: category.id)
                model.didChange()
            }
        }
    }

    /// Abgeleiteter Hinweis, welche Arten die Kategorie tatsächlich enthält.
    private func usageBadge(for categoryID: Int64) -> String {
        switch usedKinds[categoryID] {
        case .some(let kinds) where kinds.contains(.income) && kinds.contains(.expense):
            return "Einnahmen + Ausgaben"
        case .some(let kinds) where kinds.contains(.income):
            return "Einnahmen"
        case .some(let kinds) where kinds.contains(.expense):
            return "Ausgaben"
        default:
            return "noch keine Buchungen"
        }
    }

    private func load() {
        do {
            categories = try model.ledger.categories(includeInactive: true)
            rules = try model.ledger.rules()
            usedKinds = try model.ledger.usedKindsByCategory()
        } catch {
            message = error.localizedDescription
        }
    }

    private func toggleActive() {
        guard let category = selectedCategory else { return }
        if category.isActive { confirmDeactivate = category } else { setActive(category, true) }
    }

    private func setActive(_ category: BookingCategory, _ active: Bool) {
        do {
            try model.ledger.setCategoryActive(id: category.id, isActive: active)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }

    private func deleteRule() {
        guard let id = ruleSelection else { return }
        do {
            try model.ledger.deleteRule(id: id)
            ruleSelection = nil
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Fenster zum endgültigen Löschen einer Kategorie. Zielkategorie für die Umbuchung von
/// Buchungen und Budgets wählen – oder ohne Ziel löschen (gelingt nur bei ungenutzten
/// Kategorien; die Datenbank sagt sonst „Kategorie wird noch verwendet“).
private struct DeleteCategorySheet: View {
    let category: BookingCategory
    /// Alle anderen Kategorien (art-neutral – jede Kategorie ist ein gültiges Ziel).
    let candidates: [BookingCategory]
    /// Löscht die Kategorie; wirft einen Fehler, wenn das nicht (ohne oder mit Ziel) geht.
    let onDelete: (Int64?) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var targetID: Int64?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kategorie „\(category.name)“ löschen").font(.headline)
            Text("Buchungen und Budgets werden auf die Zielkategorie umgebucht; Budgets derselben Monate werden addiert. Die Stichwort-Regeln der Kategorie werden gelöscht.")
                .foregroundStyle(.secondary)
            Picker("Zielkategorie", selection: $targetID) {
                Text("— keine —").tag(Int64?.none)
                ForEach(candidates) { candidate in
                    Text(candidate.isActive ? candidate.name : "\(candidate.name) (deaktiviert)").tag(Optional(candidate.id))
                }
            }
            .labelsHidden()
            Text("Ohne Zielkategorie lässt sich nur löschen, was nicht gebraucht wird.")
                .font(.callout).foregroundStyle(.secondary)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Löschen", role: .destructive, action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func submit() {
        do {
            try onDelete(targetID)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
