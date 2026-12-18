import SwiftUI
import HBCore

/// Editor für einen Auswertungs-Tab: Name und Kategorie-Auswahl (alle / alle außer … /
/// nur …). `tab == nil` steht für einen neuen Tab; beim Speichern entsteht er mit neuer ID.
///
/// Wichtig für macOS: Das Sheet ändert seine Größe nie nach dem Erscheinen. Der
/// Kategorie-Block ist deshalb immer sichtbar (bei „Alle Kategorien“ deaktiviert) und
/// Fehlermeldungen kommen als Hinweisfenster, nicht als zusätzliche Zeile im Layout.
/// Hintergrund: macOS-Sheets passen sich neu eingebautem Inhalt sonst nicht an – der
/// Bereich bliebe leer. Die feste Höhe der Liste verhindert zusätzlich das Kollabieren.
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
    @State private var search = ""
    @State private var message: String?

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
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Kategorie suchen", text: $search)
                        .textFieldStyle(.roundedBorder)
                    Text("\(pickedIDs.count) von \(categories.count) ausgewählt")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if categories.isEmpty {
                            Text("Keine Kategorien vorhanden.")
                                .foregroundStyle(.secondary)
                        } else {
                            section(.income)
                            section(.expense)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                // Feste Höhe: im Sheet würde maxHeight sonst auf null kollabieren.
                .frame(height: 240)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(mode == .all)
            .opacity(mode == .all ? 0.45 : 1)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern", action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .errorAlert($message)
    }

    /// Abschnitt einer Art: Überschrift plus Auswahlzeilen, nur wenn es solchen gibt.
    @ViewBuilder
    private func section(_ kind: Kind) -> some View {
        if !categories(of: kind).isEmpty {
            Text(kind.pluralLabel)
                .font(.caption).foregroundStyle(.secondary)
            ForEach(categories(of: kind)) { category in
                Toggle(isOn: binding(for: category.id)) {
                    Text(category.isActive ? category.name : "\(category.name) (inaktiv)")
                }
            }
        }
    }

    /// Kategorien einer Art, durchsucht und alphabetisch sortiert.
    private func categories(of kind: Kind) -> [BookingCategory] {
        categories
            .filter { $0.kind == kind && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func binding(for id: Int64) -> Binding<Bool> {
        Binding(
            get: { pickedIDs.contains(id) },
            set: { isOn in if isOn { pickedIDs.insert(id) } else { pickedIDs.remove(id) } }
        )
    }

    private func submit() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { message = "Bitte einen Namen angeben."; return }
        let scope: ReportCategoryScope
        switch mode {
        case .all:
            scope = .all
        case .excluding where pickedIDs.isEmpty:
            message = "Bitte mindestens eine Kategorie auswählen."
            return
        case .excluding:
            scope = .excluding(categoryIDs: pickedIDs)
        case .only where pickedIDs.isEmpty:
            message = "Bitte mindestens eine Kategorie auswählen."
            return
        case .only:
            scope = .only(categoryIDs: pickedIDs)
        }
        onSave(ReportTab(id: tab?.id ?? UUID(), name: clean, scope: scope))
        dismiss()
    }
}