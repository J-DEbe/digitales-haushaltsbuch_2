// swift-tools-version: 5.9
import PackageDescription

// Drei Bausteine, Abhängigkeiten zeigen nur nach unten:
//   App  ->  HBStore  ->  HBCore
// HBCore kennt weder SQLite noch SwiftUI.
//
// Einzige externe Abhängigkeit: Sparkle (Update-Prüfung/-Installation).
// Der "gute Grund" für Regel 8: ein erprobter Updater ersetzt selbst beim
// Laufzeit-Austausch der App keine Eigenbauten.
let package = Package(
    name: "Haushaltsbuch",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .target(name: "HBCore"),
        .target(name: "HBStore", dependencies: ["HBCore"]),
        .executableTarget(
            name: "HaushaltsbuchApp",
            dependencies: ["HBCore", "HBStore", "Sparkle"],
            path: "Sources/App",
            // Zwei Rpath-Einträge für Sparkle.framework:
            //   1. in der .app: Contents/Frameworks (siehe scripts/make-app.sh)
            //   2. im Entwurf (`swift run`): unverändert aus .build/artifacts
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@loader_path/../Frameworks"]),
                .unsafeFlags([
                    "-Xlinker", "-rpath", "-Xlinker",
                    "@loader_path/../../artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64",
                ]),
            ]
        ),
        .testTarget(name: "HBCoreTests", dependencies: ["HBCore"]),
        .testTarget(name: "HBStoreTests", dependencies: ["HBStore", "HBCore"]),
    ]
)
