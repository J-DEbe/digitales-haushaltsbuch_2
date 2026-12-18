import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HBCore
import HBStore

/// „Hilfe“: Wo die Daten liegen, Sicherungen, Import einer bestehenden Datenbank, Kurzinfos zur App.
struct HelpView: View {
    @Environment(AppModel.self) private var model
    @State private var message: String?
    @State private var importSummary: String?
    @State private var importCandidate: URL?
    @State private var relocationCandidate: URL?
    @State private var relocationMerges = false
    @State private var deleteOriginals = false
    @State private var relocationSummary: String?
    @State private var resetCandidate: URL?
    @State private var resetSummary: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                dataSection
                backupSection
                resetSection
                importSection
                aboutSection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Hilfe")
        .errorAlert($message)
        .alert("Import abgeschlossen", isPresented: Binding(
            get: { importSummary != nil },
            set: { if !$0 { importSummary = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importSummary ?? "")
        }
        .alert("Datenbank importieren", isPresented: Binding(
            get: { importCandidate != nil },
            set: { if !$0 { importCandidate = nil } }
        )) {
            Button("Abbrechen", role: .cancel) {}
            Button("Importieren") {
                let url = importCandidate
                importCandidate = nil
                if let url { runImport(url) }
            }
        } message: {
            Text("„\(importCandidate?.lastPathComponent ?? "")“ wird in die aktuelle Datenbank übernommen. "
                + "Vorhandene Daten bleiben erhalten, bereits vorhandene Buchungen werden übersprungen. "
                + "Die gewählte Datei selbst bleibt unverändert; vorher wird automatisch ein Backup erstellt.")
        }
        .alert("Alles gelöscht", isPresented: Binding(
            get: { resetSummary != nil },
            set: { if !$0 { resetSummary = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resetSummary ?? "")
        }
        .alert("Datenort geändert", isPresented: Binding(
            get: { relocationSummary != nil },
            set: { if !$0 { relocationSummary = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(relocationSummary ?? "")
        }
        .sheet(isPresented: Binding(
            get: { relocationCandidate != nil },
            set: { if !$0 { relocationCandidate = nil } }
        )) {
            if let url = relocationCandidate { relocationSheet(url) }
        }
        .sheet(isPresented: Binding(
            get: { resetCandidate != nil },
            set: { if !$0 { resetCandidate = nil } }
        )) {
            if let folder = resetCandidate { resetSheet(folder) }
        }
    }

    // MARK: Meine Daten

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Meine Daten").font(.title2.weight(.semibold))
            Text("Alle Daten liegen in einer einzigen Datei auf diesem Mac – ohne Cloud.")
                .foregroundStyle(.secondary)
            pathBox(model.manager.databaseURL.path)
            Button("Datenbank im Finder zeigen") { reveal(model.manager.databaseURL) }
            Button("Backup-Ordner im Finder zeigen") { reveal(model.manager.backupDirectory) }
            Button("Datenort ändern …", action: chooseNewLocation)
                .disabled(DatabaseManager.isDirectoryLockedByEnvironment)
            if DatabaseManager.isDirectoryLockedByEnvironment {
                Text("Der Datenort ist über die Umgebungsvariable HAUSHALTSBUCH_DATA_DIR festgelegt "
                    + "und kann hier nicht geändert werden.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Der Datenort lässt sich in einen anderen Ordner verschieben – die App läuft danach "
                    + "nahtlos weiter, ein Neustart ist nicht nötig.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Sicherungen

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sicherungen").font(.title2.weight(.semibold))
            Text("Backups werden automatisch erstellt: einmal täglich, vor jedem Update und vor jedem Import. "
                + "Sie liegen im Ordner „backups“ neben der Datenbank. Auf Wunsch auch mit dem Knopf unten.")
                .foregroundStyle(.secondary)
            Button("Backup jetzt erstellen", action: backupNow)
        }
    }

    // MARK: Von vorn beginnen

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Von vorn beginnen").font(.title2.weight(.semibold))
            Text("Entfernt sämtliche Daten – Buchungen, Kategorien, Stichwort-Regeln, Budgets und "
                + "Einstellungen. Vorher wird eine Sicherung in einen von dir gewählten Ordner gelegt; "
                + "die App liest dort nie selbst. Zurückholen lässt sich die Sicherung jederzeit über "
                + "„Datenbank importieren“.")
                .foregroundStyle(.secondary)
            Button("Alles löschen …", role: .destructive, action: chooseResetFolder)
        }
    }

    // MARK: Datenbank-Import

    private var importSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Datenbank importieren").font(.title2.weight(.semibold))
            Text("Bestehende Daten aus einer anderen Datei übernehmen – zum Beispiel ein Backup oder die "
                + "Datenbank eines anderen Mac. Die Daten werden zusammengeführt: Vorhandenes bleibt erhalten, "
                + "gleiche Buchungen werden übersprungen. Auch ältere Datei-Versionen werden automatisch "
                + "aktualisiert (das Original bleibt unverändert).")
                .foregroundStyle(.secondary)
            Button("Datenbankdatei wählen …", action: chooseFile)
        }
    }

    // MARK: Über diese App

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Über diese App").font(.title2.weight(.semibold))
            Text("Digitales Haushaltsbuch \(appVersion) – für den eigenen Mac, ohne Cloud und ohne Frembdienste.")
            Text("• Gelöschtes landet im Papierkorb und lässt sich wiederherstellen.")
                .foregroundStyle(.secondary)
            Text("• Kategorien lassen sich deaktivieren oder löschen – beim Löschen werden Buchungen und Budgets auf eine andere Kategorie umgebucht.")
                .foregroundStyle(.secondary)
            Text("• Beträge sind ganze Cent; Auswertungen zählen nur wirksame Buchungen (ohne Papierkorb).")
                .foregroundStyle(.secondary)
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    // MARK: Aktionen

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func backupNow() {
        do {
            let url = try model.manager.backupNow()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            message = error.localizedDescription
        }
    }

    private func chooseResetFolder() {
        let panel = NSOpenPanel()
        panel.message = "Wähle den Ordner, in dem die Sicherung vor dem Löschen gespeichert wird."
        panel.prompt = "Hierher sichern"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.manager.databaseURL.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            resetCandidate = url
        }
    }

    @ViewBuilder
    private func resetSheet(_ folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Alles löschen?").font(.title3.weight(.semibold))
            Text("Sämtliche Daten – Buchungen, Kategorien, Stichwort-Regeln, Budgets und Einstellungen – "
                + "werden endgültig entfernt. Die App startet danach so leer wie neu.")
                .foregroundStyle(.secondary)
            Text("Vorher wird eine Sicherung hier abgelegt:\n\(folder.appendingPathComponent("vor-dem-Neustart-….sqlite").path)")
                .font(.callout)
            Text("Die App liest in diesem Ordner nie selbst. Zurückholen lässt sich die Sicherung "
                + "jederzeit über „Datenbank importieren“.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { resetCandidate = nil }.keyboardShortcut(.cancelAction)
                Button("Alles löschen", role: .destructive) { performReset(folder) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func performReset(_ folder: URL) {
        do {
            let url = try model.manager.resetEverything(backupTo: folder)
            resetCandidate = nil
            resetSummary = "Alle Daten wurden gelöscht. Die Sicherung liegt hier:\n\(url.path)"
            model.didChange()
            reveal(url)
        } catch {
            resetCandidate = nil
            message = error.localizedDescription
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.message = "Wähle eine Datenbankdatei des Haushaltsbuchs (.sqlite oder .db)."
        panel.prompt = "Auswählen"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let types = ["sqlite", "db", "sqlite3"].compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty { panel.allowedContentTypes = types }
        if panel.runModal() == .OK, let url = panel.url {
            importCandidate = url
        }
    }

    private func runImport(_ url: URL) {
        do {
            let report = try model.manager.importDatabase(from: url)
            importSummary = """
                \(report.bookingsImported) Buchungen übernommen, \(report.bookingsSkipped) gleiche Buchungen übersprungen.
                \(report.categoriesAdded) neue Kategorien, \(report.rulesAdded) neue Stichwort-Regeln, \(report.budgetsAdded) neue Budgets.
                """
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }

    private func chooseNewLocation() {
        let panel = NSOpenPanel()
        panel.message = "Wähle den Ordner, in dem die Datenbank künftig liegen soll."
        panel.prompt = "Hierher umziehen"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            relocationMerges = DatabaseManager.hasDatabase(in: url)
            deleteOriginals = false
            relocationCandidate = url
        }
    }

    @ViewBuilder
    private func relocationSheet(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Datenort ändern").font(.title3.weight(.semibold))
            if relocationMerges {
                Text("Im Ordner „\(url.path)“ liegt bereits eine Datenbank des Haushaltsbuchs. "
                    + "Die Daten beider Datenbanken werden zusammengeführt: Vorhandenes bleibt erhalten, "
                    + "gleiche Buchungen werden übersprungen. Die Zieldatenbank wird vorher gesichert. "
                    + "Danach liegt die zusammengeführte Datenbank in diesem Ordner.")
            } else {
                Text("Die Datenbank (inklusive Backups) wird in den Ordner „\(url.path)“ kopiert "
                    + "und ab sofort von dort verwendet. Die App läuft weiter, ein Neustart ist nicht nötig.")
            }
            Toggle("Dateien am bisherigen Ort löschen", isOn: $deleteOriginals)
            Text("Ohne Löschen bleiben die bisherigen Dateien als Sicherheitskopie liegen.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Abbrechen", role: .cancel) { relocationCandidate = nil }
                Spacer()
                Button(relocationMerges ? "Zusammenführen und umziehen" : "Umziehen") {
                    let target = url
                    relocationCandidate = nil
                    runRelocation(target)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
    }

    private func runRelocation(_ url: URL) {
        let oldPath = model.manager.databaseURL.deletingLastPathComponent().path
        do {
            let (newManager, report) = try model.manager.relocate(to: url, deleteOriginals: deleteOriginals)
            var lines: [String] = []
            if report.merged {
                lines.append("""
                    Daten zusammengeführt und umgezogen: \(report.bookingsImported) Buchungen übernommen, \
                    \(report.bookingsSkipped) gleiche Buchungen übersprungen.
                    """)
            } else {
                lines.append("Die Datenbank liegt jetzt in „\(url.path)“.")
            }
            if deleteOriginals {
                lines.append(report.originalsDeleted
                    ? "Die Dateien am bisherigen Ort („\(oldPath)“) wurden gelöscht."
                    : "Die Dateien am bisherigen Ort konnten nicht vollständig gelöscht werden.")
            } else {
                lines.append("Die Dateien am bisherigen Ort („\(oldPath)“) bleiben liegen.")
            }
            relocationSummary = lines.joined(separator: "\n")
            model.use(newManager)
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Bausteine

    private func pathBox(_ text: String) -> some View {
        Text(text)
            .font(.callout).textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}