import SwiftUI
import AppKit

@main
struct HaushaltsbuchApp: App {
    private let startup: Result<AppModel, Error>

    init() {
        // Nötig, wenn die App über `swift run` statt als .app-Paket gestartet wird.
        NSApplication.shared.setActivationPolicy(.regular)
        // Sparkle-Updater früh starten, damit die Hintergrund-Prüfung läuft
        // (nur in der .app; über `swift run` fehlt die Info.plist).
        UpdateChecking.startIfNeeded()
        startup = Result { try AppModel.openDefault() }
    }

    var body: some Scene {
        WindowGroup("Digitales Haushaltsbuch") {
            switch startup {
            case .success(let model):
                ContentView().environment(model)
            case .failure(let error):
                StartupErrorView(message: error.localizedDescription)
            }
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            if UpdateChecking.isAvailable {
                CommandGroup(after: .appInfo) {
                    Button("Nach Updates suchen …") {
                        UpdateChecking.checkForUpdates()
                    }
                }
            }
        }
    }
}

private struct StartupErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text("Die Datenbank konnte nicht geöffnet werden").font(.headline)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("Ihre Daten wurden nicht verändert. Backups liegen im Ordner „backups“ neben der Datenbank.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(minWidth: 480, minHeight: 280)
    }
}
