// swift-tools-version: 5.9
import PackageDescription

// Drei Bausteine, Abhängigkeiten zeigen nur nach unten:
//   App  ->  HBStore  ->  HBCore
// HBCore kennt weder SQLite noch SwiftUI.
let package = Package(
    name: "Haushaltsbuch",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Haushaltsbuch", targets: ["HaushaltsbuchApp"]),
    ],
    targets: [
        .target(name: "HBCore"),
        .target(name: "HBStore", dependencies: ["HBCore"]),
        .executableTarget(name: "HaushaltsbuchApp", dependencies: ["HBCore", "HBStore"], path: "Sources/App"),
        .testTarget(name: "HBCoreTests", dependencies: ["HBCore"]),
        .testTarget(name: "HBStoreTests", dependencies: ["HBStore", "HBCore"]),
    ]
)
