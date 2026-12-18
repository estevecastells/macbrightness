// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacBrightness",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacBrightness", targets: ["MacBrightness"]),
    ],
    targets: [
        // The engine: DDC, the external displays, their brightness and the brightness keys. No SwiftUI.
        .target(name: "MacBrightnessKit"),
        // The menu bar panel, the on-screen level and the app model.
        .target(name: "MacBrightnessUI", dependencies: ["MacBrightnessKit"]),
        // The menu bar app.
        .executableTarget(name: "MacBrightness", dependencies: ["MacBrightnessUI", "MacBrightnessKit"]),
        // Renders the README screenshot from the real views: `swift run RenderScreenshots ../docs/images`.
        .executableTarget(name: "RenderScreenshots", dependencies: ["MacBrightnessUI", "MacBrightnessKit"]),
        // Self-checking test runner for the DDC messages, display matching, steps and keys. XCTest isn't available with
        // the Command Line Tools alone, so `swift run KitChecks` works on any setup.
        .executableTarget(name: "KitChecks", dependencies: ["MacBrightnessKit"]),
    ]
)
