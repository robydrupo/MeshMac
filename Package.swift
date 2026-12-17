// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeshCoreKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MeshCoreKit", targets: ["MeshCoreKit"]),
        .library(name: "MeshStore", targets: ["MeshStore"]),
        .executable(name: "MeshMac", targets: ["MeshMac"]),
        .executable(name: "meshcore-cli-swift", targets: ["meshcore-cli-swift"]),
    ],
    targets: [
        // MARK: App code

        // Protocol: transport, codec, client, models. No UI.
        .target(name: "MeshCoreKit"),
        // Observable app state, driven by the UI and by the acceptance tests.
        .target(name: "MeshStore", dependencies: ["MeshCoreKit"]),
        // SwiftUI app (development build: SwiftPM executable, Info.plist embedded for Bluetooth, no sandbox).
        .executableTarget(
            name: "MeshMac",
            // MeshMacAdapter: the radio twin, for demo mode (`--demo`, fictional mesh, nothing transmitted).
            dependencies: ["MeshStore", "MeshCoreKit", "MeshMacAdapter", "SpecKit"],
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", Context.packageDirectory + "/Sources/MeshMac/Info.plist",
            ])]
        ),
        // CLI: BLE scan/info/record. Info.plist is embedded so macOS can ask for Bluetooth permission.
        .executableTarget(
            name: "meshcore-cli-swift",
            dependencies: ["MeshCoreKit"],
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", Context.packageDirectory + "/Sources/meshcore-cli-swift/Info.plist",
            ])]
        ),

        // MARK: Acceptance tests (Specs/scenarios)

        // Generic Tests-as-Data engine: parser, scenario model, comparator, runner.
        // Depends on nothing in the app: the scenarios outlive any implementation.
        .target(name: "SpecKit"),
        // The only bridge between scenarios and the app: TwinWorld, Printers, RadioTwin.
        .target(name: "MeshMacAdapter", dependencies: ["SpecKit", "MeshStore", "MeshCoreKit"]),
        // Turns Specs/scenarios into one named Swift test per scenario.
        .executableTarget(name: "AcceptanceTestGen", dependencies: ["SpecKit"]),
        .plugin(
            name: "AcceptanceTestsGenerator",
            capability: .buildTool(),
            dependencies: ["AcceptanceTestGen"]
        ),
        .testTarget(
            name: "AcceptanceTests",
            dependencies: ["SpecKit", "MeshMacAdapter"],
            plugins: ["AcceptanceTestsGenerator"]
        ),

        // MARK: Unit tests (internal code, never mixed with scenarios)

        .testTarget(name: "SpecKitTests", dependencies: ["SpecKit"]),
        .testTarget(name: "MeshCoreKitTests", dependencies: ["MeshCoreKit"]),
        .testTarget(name: "MeshStoreTests", dependencies: ["MeshStore", "MeshCoreKit"]),
    ]
)
