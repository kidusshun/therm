// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ThermMonitoring",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ThermMonitoring", targets: ["ThermMonitoring"]),
        .library(name: "ThermUI", targets: ["ThermUI"]),
    ],
    targets: [
        // Reuse the exact validated SMC sources, with all hardware writes compiled out.
        .target(
            name: "ThermSMC", path: "SMC",
            exclude: ["Helper", "LegacyHelperClient.swift", "main.swift", "Makefile"],
            sources: ["smc.swift", "ThermalSensors.swift"],
            swiftSettings: [.define("THERM_READ_ONLY"), .swiftLanguageMode(.v5)]
        ),
        .target(name: "ThermMonitoring", dependencies: ["ThermSMC"]),
        .testTarget(name: "ThermMonitoringTests", dependencies: ["ThermMonitoring"]),
        .target(name: "ThermUI", dependencies: ["ThermMonitoring"]),
        .testTarget(name: "ThermUITests", dependencies: ["ThermUI"]),
        // Renders every interface style from mock data to PNG files. Not part of the app.
        .executableTarget(name: "ThermGallery", dependencies: ["ThermUI"]),
        // Drives the real controller, menu-bar item and sensors, and records its own windows. Not part of the app.
        .executableTarget(name: "ThermAcceptance", dependencies: ["ThermUI"]),
        .executableTarget(
            name: "ThermSnapshotProbe",
            dependencies: [ "ThermMonitoring" ]
        ),
    ]
)
