import SwiftUI
import HBCore

/// Editor für einen Auswertungs-Tab: Name und Kategorie-Auswahl (alle / alle außer … /
/// nur …). `tab == nil` steht für einen neuen Tab; beim Speichern entsteht er mit neuer ID.
struct ReportTabEditor: View {
    /// Anzeigemodus; wird beim Speichern auf `ReportCategoryScope` abgebildet.
    private enum Mode {
        case all, excluding, only
    }

    let tab: ReportTab?
    let categories: [BookingCategory]
    let onSave: (ReportTab) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var mode: Mode
    @State private var pickedIDs: Set<Int64>
    @State private var errorMessage: String?

    init(tab: ReportTab?, categories: [BookingCategory], onSave: @escaping (ReportTab) -> Void) {
        self.tab = tab
        self.categories = categories
        self.onSave = onSave
        let scope = tab?.scope ?? .all
        var startMode: Mode
        var startIDs: Set<Int64>
        switch scope {
        case .all:
            startMode = .all; startIDs = []
        case let .excluding(ids):
            startMode = .excluding; startIDs = ids
        case let .only(ids):
            startMode = .only; startIDs = ids
        }
        _name = State(initialValue: tab?.name ?? "Neuer Tab")
        _mode = State(initialValue: startMode)
        _pickedIDs = State(initialValue: startIDs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tab == nil ? "Neuen Tab anlegen" : "Tab bearbeiten")
                .font(.headline)
            TextField("Name", text: $name).onSubmit(submit)
            Picker("Kategorien", selection: $mode) {
                Text("Alle Kategorien").tag(Mode.all)
                Text("Alle außer …").tag(Mode.excluding)
                Text("Nur …").tag(Mode.only)
            }
            .pickerStyle(.radioGroup)
            if mode != .all {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Kind.allCases) { kind in
                            let group = categories
                                .filter { $0.kind == kind }
                                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                            if !group.isEmpty {
                                Text(kind.pluralLabel)
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(group) { category in
                                    Toggle(isOn: binding(for: category.id)) {
                                        Text(category.isActive ? category.name : "\(category.name) (inaktiv)")
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .frame(maxHeight: 220)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern", action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func binding(for id: Int64) -> Binding<Bool> {
        Binding(
            get: { pickedIDs.contains(id) },
            set: { isOn in if isOn { pickedIDs.insert(id) } else { pickedIDs.remove(id) } }
        )
    }

    private func submit() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { errorMessage = "Bitte einen Namen angeben."; return }
        let scope: ReportCategoryScope
        switch mode {
        case .all:
            scope = .all
        case .excluding where pickedIDs.isEmpty:
            errorMessage = "Bitte mindestens eine Kategorie auswählen."
            return
        case .excluding:
            scope = .excluding(categoryIDs: pickedIDs)
        case .only where pickedIDs.isEmpty:
            errorMessage = "Bitte mindestens eine Kategorie auswählen."
            return
        case .only:
            scope = .only(categoryIDs: pickedIDs)
        }
        onSave(ReportTab(id: tab?.id ?? UUID(), name: clean, scope: scope))
        dismiss()
    }
}