import Foundation
import Sparkle

/// Kapselt Sparkle (Update-Prüfung und -Installation).
///
/// Es gibt genau einen Updater pro App: Der Menüeintrag „Nach Updates suchen …“
/// und die Hintergrund-Prüfung (alle 24 Stunden) laufen über denselben
/// Controller. Findet Sparkle eine neue Version, zeigt es seinen eigenen
/// (lokalisierten, deutschen) Dialog zum Installieren. Die Signatur der
/// Updates prüft Sparkle mit dem öffentlichen Ed25519-Schlüssel aus der
/// Info.plist (erzeugt in scripts/make-app.sh).
enum UpdateChecking {
    /// Sparkle braucht eine echte .app mit Info.plist. Über `swift run`
    /// (Entwicklungsstart ohne Bundle) ist es bewusst nicht verfügbar.
    static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    private static var controller: SPUStandardUpdaterController?

    /// Updater früh starten (Hintergrund-Prüfung); nur in der .app.
    static func startIfNeeded() {
        guard isAvailable, controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    /// Manuelle Update-Prüfung; Fehler und Ergebnisse zeigt Sparkle selbst.
    static func checkForUpdates() {
        startIfNeeded()
        controller?.checkForUpdates(nil)
    }
}